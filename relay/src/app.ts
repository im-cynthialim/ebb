// The relay's API on Hono, with its data in D1 through Drizzle. See docs/api.md
// and openapi.yaml for the contract. Handler names (resource.action) match the
// operationIds in openapi.yaml.

import { and, asc, count, desc, eq, gt, gte, inArray, isNull, lt, max, or, sql } from "drizzle-orm";
import { drizzle, type DrizzleD1Database } from "drizzle-orm/d1";
import { Hono, type Context } from "hono";
import { bodyLimit } from "hono/body-limit";
import openapi from "../openapi.json";
import { base64url, bearerToken, constantTimeEqual, hashKey, randomToken } from "./auth";
import { HttpError, MAX_BODY_BYTES, errorResponse, readJSON, rejectIssues } from "./http";
import * as schema from "./schema";
import { keys, plans, ticks, type KeyRow, type NewTick, type Role } from "./schema";
import { isValidIdentifier, validateDocument, type ValidationIssue } from "./validation/document";
import { formatTimestamp, parseTimestamp } from "./validation/time";

/** Cloudflare's env (see wrangler.toml), and what each request sets up. */
export type Env = {
  Bindings: {
    DB: D1Database;
    /** Secret (`wrangler secret put SETUP_CODE`, 32+ characters) that lets a device pair. */
    SETUP_CODE?: string;
    /** "true" lets another device pair while one is already paired. */
    PAIRING_OPEN?: string;
    /** Rate limits per client address. Missing (as in `wrangler dev` without them) means no limit. */
    RATE_LIMITER?: RateLimit;
    PAIR_LIMITER?: RateLimit;
  };
  Variables: { db: Db };
};
export type Db = DrizzleD1Database<typeof schema>;
type C = Context<Env>;
type Handler = (c: C) => Promise<Response>;

export const MIN_SETUP_CODE_LENGTH = 32;
export const TICKS_PAGE = { default: 500, max: 1000 };
const MAX_TICKS_PER_REQUEST = 500;
const MAX_DEVICE_NAME = 60;
const SEEN_INTERVAL_MS = 60 * 60 * 1000;
/** How many past plans to keep besides the current one. */
const PLAN_HISTORY = 50;
/** D1 allows at most 100 bound parameters per query. */
const MAX_PARAMS = 100;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The current time as a UTC timestamp, to the second. */
const now = () => formatTimestamp(new Date());

// MARK: - Auth

async function authenticate(c: C, ...roles: Role[]): Promise<KeyRow> {
  const { db } = c.var;
  const token = bearerToken(c.req.raw);
  const key = token
    ? await db.query.keys.findFirst({ where: and(eq(keys.hash, await hashKey(token)), isNull(keys.revokedAt)) })
    : undefined;
  if (!key) {
    throw new HttpError(401, "unauthorized", "Send a valid key as \"Authorization: Bearer <key>\".", undefined, {
      "WWW-Authenticate": "Bearer",
    });
  }
  if (!roles.includes(key.role)) {
    throw new HttpError(403, "forbidden", `This needs a ${roles.join(" or ")} key; this is a ${key.role} key.`);
  }
  // Record use, but write at most once an hour per key.
  const time = now();
  if (!key.lastSeenAt || Date.parse(time) - Date.parse(key.lastSeenAt) >= SEEN_INTERVAL_MS) {
    await db.update(keys).set({ lastSeenAt: time }).where(eq(keys.id, key.id));
  }
  return key;
}

/**
 * Creates a key and returns it in plain text (the only time it's ever shown).
 * An Instinct key replaces any earlier one, in the same transaction.
 */
async function issueKey(db: Db, role: Role, name: string): Promise<{ id: string; key: string }> {
  const id = randomToken(9);
  const key = randomToken(32);
  const time = now();
  const insert = db.insert(keys).values({ id, hash: await hashKey(key), role, name, createdAt: time });
  if (role === "instinct") {
    const revoke = db.update(keys).set({ revokedAt: time }).where(and(eq(keys.role, role), isNull(keys.revokedAt)));
    await db.batch([revoke, insert]);
  } else {
    await insert;
  }
  return { id, key };
}

const activeDevice = (id?: string) =>
  and(eq(keys.role, "device"), isNull(keys.revokedAt), id === undefined ? undefined : eq(keys.id, id));

// MARK: - Helpers

function object(body: unknown, example: string): Record<string, unknown> {
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw new HttpError(422, "invalid_request", `Expected a JSON object like ${example}.`);
  }
  return body as Record<string, unknown>;
}

const sameTick = (a: NewTick, b: NewTick) => a.signal === b.signal && a.at === b.at;

/** A page cursor: base64url of JSON `[at, id]` for the last tick on the page. */
export function encodeCursor(tick: { at: string; id: string }): string {
  return base64url(new TextEncoder().encode(JSON.stringify([tick.at, tick.id])));
}

export function decodeCursor(cursor: string): { at: string; id: string } {
  const bad = () => new HttpError(400, "bad_cursor", "That cursor isn't one the relay gave out. Start again without it.");
  if (!/^[A-Za-z0-9_-]+$/.test(cursor)) throw bad();
  try {
    const binary = atob(cursor.replace(/-/g, "+").replace(/_/g, "/"));
    const value = JSON.parse(new TextDecoder().decode(Uint8Array.from(binary, (c) => c.charCodeAt(0))));
    if (Array.isArray(value) && value.length === 2 && typeof value[0] === "string" && typeof value[1] === "string" &&
        parseTimestamp(value[0]) === value[0] && UUID.test(value[1])) {
      return { at: value[0], id: value[1].toLowerCase() };
    }
  } catch {
    // fall through
  }
  throw bad();
}

// MARK: - Devices and keys

const devicesCreate: Handler = async (c) => {
  const { db } = c.var;
  const setupCode = c.env.SETUP_CODE;
  const body = object(await readJSON(c.req.raw), '{"setupCode": "…", "name": "iPhone"}');
  if (!setupCode || setupCode.length < MIN_SETUP_CODE_LENGTH) {
    throw new HttpError(503, "setup_disabled",
      `Pairing is off: the relay's SETUP_CODE secret must be set to at least ${MIN_SETUP_CODE_LENGTH} characters.`);
  }
  // Once a device is paired, the code alone isn't enough, so a guessed code is useless.
  if (c.env.PAIRING_OPEN !== "true" && (await db.$count(keys, activeDevice())) > 0) {
    throw new HttpError(403, "pairing_closed",
      "A device is already paired. Set PAIRING_OPEN=true on the relay to pair another, or revoke all devices.");
  }
  const code = typeof body.setupCode === "string" ? body.setupCode : "";
  if (!(await constantTimeEqual(code, setupCode))) {
    throw new HttpError(403, "forbidden", "Wrong setup code.");
  }
  const name = typeof body.name === "string" ? body.name.trim() : "";
  if (name === "" || name.length > MAX_DEVICE_NAME) {
    rejectIssues([{ path: "name", message: `Give the device a name of 1–${MAX_DEVICE_NAME} characters.` }],
      "invalid_request", "The request");
  }
  const { id, key } = await issueKey(db, "device", name);
  return c.json({ id, name, role: "device", key }, 201);
};

const devicesIndex: Handler = async (c) => {
  const me = await authenticate(c, "device");
  const devices = await c.var.db
    .select({ id: keys.id, name: keys.name, createdAt: keys.createdAt, lastSeenAt: keys.lastSeenAt })
    .from(keys)
    .where(activeDevice())
    .orderBy(asc(keys.createdAt), asc(keys.id));
  return c.json({ devices: devices.map((d) => ({ ...d, current: d.id === me.id })), nextCursor: null });
};

const devicesDestroy: Handler = async (c) => {
  await authenticate(c, "device");
  const id = c.req.param("id")!;
  const revoked = await c.var.db
    .update(keys)
    .set({ revokedAt: now() })
    .where(activeDevice(id))
    .returning({ id: keys.id });
  if (revoked.length === 0) throw new HttpError(404, "not_found", `No device with id "${id}".`);
  return c.json({ id, revoked: true });
};

const instinctKeyCreate: Handler = async (c) => {
  await authenticate(c, "device");
  const { id, key } = await issueKey(c.var.db, "instinct", "Instinct");
  return c.json({ id, role: "instinct", key }, 201);
};

// MARK: - Plan

async function validatedPlan(request: Request): Promise<unknown> {
  const document = await readJSON(request);
  rejectIssues(validateDocument(document), "invalid_document", "The document");
  return document;
}

const etag = (version: number) => `"${version}"`;

const latestPlan = (db: Db) => db.query.plans.findFirst({ orderBy: desc(plans.version) });

const planUpdate: Handler = async (c) => {
  const { db } = c.var;
  // Instinct writes plans; the phone saves edits made in the app.
  await authenticate(c, "instinct", "device");
  const document = await validatedPlan(c.req.raw);
  // With If-Match, only replace the version the editor started from, so an
  // edit never overwrites a newer plan it hasn't seen.
  const ifMatch = c.req.header("If-Match");
  if (ifMatch) {
    const current = await latestPlan(db);
    const tags = ifMatch.split(",").map((t) => t.trim().replace(/^W\//, ""));
    if (!tags.includes("*") && !(current && tags.includes(etag(current.version)))) {
      throw new HttpError(412, "plan_conflict",
        "The plan changed since this edit started. Fetch the latest plan and edit that.");
    }
  }
  // Store it, and drop versions beyond the history kept, in one transaction.
  const [[saved]] = await db.batch([
    db.insert(plans)
      .values({ document: JSON.stringify(document), updatedAt: now() })
      .returning({ version: plans.version, updatedAt: plans.updatedAt }),
    db.delete(plans).where(lt(plans.version, sql`(${db.select({ v: max(plans.version) }).from(plans)}) - ${PLAN_HISTORY}`)),
  ]);
  return c.json(saved, 200, { ETag: etag(saved.version) });
};

const planValidate: Handler = async (c) => {
  await authenticate(c, "instinct");
  await validatedPlan(c.req.raw);
  return c.json({ valid: true });
};

const planShow: Handler = async (c) => {
  await authenticate(c, "device", "instinct");
  const plan = await latestPlan(c.var.db);
  if (!plan) throw new HttpError(404, "no_plan", "Instinct hasn't stored a plan yet.");
  const headers = {
    ETag: etag(plan.version),
    "Ebb-Plan-Version": String(plan.version),
    "Ebb-Plan-Updated-At": plan.updatedAt,
    "Cache-Control": "no-cache",
  };
  const ifNoneMatch = c.req.header("If-None-Match");
  if (ifNoneMatch) {
    const tags = ifNoneMatch.split(",").map((t) => t.trim().replace(/^W\//, ""));
    if (tags.includes("*") || tags.includes(headers.ETag)) return c.body(null, 304, headers);
  }
  // The document goes out exactly as stored.
  return c.body(plan.document, 200, { "Content-Type": "application/json; charset=utf-8", ...headers });
};

// MARK: - Ticks

function parseTicks(body: Record<string, unknown>): NewTick[] {
  const issues: ValidationIssue[] = [];
  const ticks: NewTick[] = [];
  if (!Array.isArray(body.ticks) || body.ticks.length === 0) {
    issues.push({ path: "ticks", message: "Expected a list of at least one tick." });
  } else if (body.ticks.length > MAX_TICKS_PER_REQUEST) {
    issues.push({ path: "ticks", message: `Send at most ${MAX_TICKS_PER_REQUEST} ticks per request.` });
  } else {
    body.ticks.forEach((raw: unknown, i: number) => {
      const path = `ticks[${i}]`;
      const tick = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
      const id = typeof tick.id === "string" && UUID.test(tick.id) ? tick.id.toLowerCase() : null;
      const at = typeof tick.at === "string" ? parseTimestamp(tick.at) : null;
      if (!id) issues.push({ path: `${path}.id`, message: `Expected a UUID, got ${JSON.stringify(tick.id)}.` });
      if (!isValidIdentifier(tick.signal)) {
        issues.push({ path: `${path}.signal`, message: `Signal ${JSON.stringify(tick.signal)} must be 1–40 lowercase letters, digits, - or _.` });
      }
      if (!at) {
        issues.push({ path: `${path}.at`, message: `Expected a UTC time like "2026-12-01T04:00:00Z", got ${JSON.stringify(tick.at)}.` });
      }
      if (id && at && isValidIdentifier(tick.signal)) ticks.push({ id, signal: tick.signal, at });
    });
  }
  rejectIssues(issues, "invalid_request", "The request");
  return ticks;
}

const ticksCreate: Handler = async (c) => {
  const { db } = c.var;
  await authenticate(c, "device", "instinct");
  const body = object(await readJSON(c.req.raw), '{"ticks": [{"id": "…", "signal": "devo", "at": "…"}]}');

  // The same id may come again (a retry) only with the same signal and time.
  const byId = new Map<string, NewTick>();
  const conflicts = new Set<string>();
  for (const tick of parseTicks(body)) {
    const seen = byId.get(tick.id);
    if (!seen) byId.set(tick.id, tick);
    else if (!sameTick(seen, tick)) conflicts.add(tick.id);
  }
  const ids = [...byId.keys()];
  for (let i = 0; i < ids.length; i += MAX_PARAMS) {
    const stored = await db.select({ id: ticks.id, signal: ticks.signal, at: ticks.at })
      .from(ticks).where(inArray(ticks.id, ids.slice(i, i + MAX_PARAMS)));
    for (const tick of stored) if (!sameTick(tick, byId.get(tick.id)!)) conflicts.add(tick.id);
  }
  if (conflicts.size > 0) {
    throw new HttpError(409, "tick_conflict",
      "These tick ids are already used with a different signal or time. Use a new id for a new tick.",
      undefined, {}, { ids: [...conflicts] });
  }

  // Ids already stored (deleted or not) are left as they are. Five values a
  // row, so a statement holds at most 20 rows; all of them in one transaction.
  const time = now();
  const rows = [...byId.values()].map((t) => ({ ...t, createdAt: time, updatedAt: time }));
  const inserts = [];
  for (let i = 0; i < rows.length; i += MAX_PARAMS / 5) {
    inserts.push(db.insert(ticks).values(rows.slice(i, i + MAX_PARAMS / 5)).onConflictDoNothing());
  }
  const [first, ...rest] = inserts;
  if (first) await db.batch([first, ...rest]);
  return c.json({ received: byId.size });
};

const ticksIndex: Handler = async (c) => {
  await authenticate(c, "device", "instinct");
  const query = (name: string) => c.req.query(name) ?? null;

  const rawSince = query("since");
  const since = rawSince === null ? null : parseTimestamp(rawSince);
  if (rawSince !== null && since === null) {
    throw new HttpError(400, "invalid_request", `"since" must be a UTC time like "2026-12-01T04:00:00Z".`);
  }
  const rawLimit = query("limit");
  const limit = rawLimit === null ? TICKS_PAGE.default : /^\d+$/.test(rawLimit) ? Number(rawLimit) : NaN;
  if (!(limit >= 1 && limit <= TICKS_PAGE.max)) {
    throw new HttpError(400, "invalid_request", `"limit" must be a whole number from 1 to ${TICKS_PAGE.max}.`);
  }
  const rawCursor = query("cursor");
  const after = rawCursor === null ? null : decodeCursor(rawCursor);

  // Ordered by (at, id), deleted included; a cursor continues strictly after
  // its tick, so paging stays stable while ticks are added. One extra row says
  // whether there's another page.
  const rows = await c.var.db
    .select({ id: ticks.id, signal: ticks.signal, at: ticks.at, deleted: ticks.deleted })
    .from(ticks)
    .where(and(
      since ? gte(ticks.at, since) : undefined,
      after ? or(gt(ticks.at, after.at), and(eq(ticks.at, after.at), gt(ticks.id, after.id))) : undefined,
    ))
    .orderBy(asc(ticks.at), asc(ticks.id))
    .limit(limit + 1);
  const page = rows.slice(0, limit);
  const nextCursor = rows.length > limit ? encodeCursor(page[page.length - 1]) : null;
  return c.json({ ticks: page, nextCursor });
};

const ticksDestroy: Handler = async (c) => {
  await authenticate(c, "device", "instinct");
  const raw = c.req.param("id")!;
  const id = raw.toLowerCase();
  // A tombstone keeps the time it was first deleted.
  const [tick] = UUID.test(id)
    ? await c.var.db
      .update(ticks)
      .set({ deleted: true, updatedAt: sql`CASE ${ticks.deleted} WHEN 1 THEN ${ticks.updatedAt} ELSE ${now()} END` })
      .where(eq(ticks.id, id))
      .returning({ id: ticks.id, signal: ticks.signal, at: ticks.at })
    : [];
  if (!tick) throw new HttpError(404, "not_found", `No tick with id "${raw}".`);
  return c.json({ ...tick, deleted: true });
};

// MARK: - Status and docs

const statusShow: Handler = async (c) => {
  await authenticate(c, "device");
  const { db } = c.var;
  const [plan, tickCount] = await Promise.all([latestPlan(db), db.$count(ticks, eq(ticks.deleted, false))]);
  return c.json({ planVersion: plan?.version ?? null, planUpdatedAt: plan?.updatedAt ?? null, tickCount });
};

const specShow: Handler = async (c) => c.json(openapi, 200, { "Cache-Control": "public, max-age=300" });

/** Swagger UI pinned to one version, from a CDN; it reads the spec above. */
const SWAGGER_UI = "https://cdn.jsdelivr.net/npm/swagger-ui-dist@5.17.14";

const docsPage = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ebb relay API</title>
<link rel="stylesheet" href="${SWAGGER_UI}/swagger-ui.css">
<style>body{margin:0}.opblock .authorization__btn{display:none}</style>
</head>
<body>
<div id="docs"></div>
<script src="${SWAGGER_UI}/swagger-ui-bundle.js"></script>
<script>
SwaggerUIBundle({ url: "/v1/openapi.json", dom_id: "#docs", deepLinking: true, persistAuthorization: false });
</script>
</body>
</html>
`;

/** The API docs as a page to browse and try (Authorize takes a key). */
const docsShow: Handler = async (c) => c.html(docsPage, 200, { "Cache-Control": "public, max-age=300" });

// MARK: - Routing

/** Every route. `name` is its operationId in openapi.yaml (a test keeps them in step). */
export const routes: { method: string; path: string; name: string; handler: Handler }[] = [
  { method: "GET", path: "/v1/devices", name: "devices.index", handler: devicesIndex },
  { method: "POST", path: "/v1/devices", name: "devices.create", handler: devicesCreate },
  { method: "DELETE", path: "/v1/devices/:id", name: "devices.destroy", handler: devicesDestroy },
  { method: "POST", path: "/v1/keys/instinct", name: "instinctKey.create", handler: instinctKeyCreate },
  { method: "GET", path: "/v1/plan", name: "plan.show", handler: planShow },
  { method: "PUT", path: "/v1/plan", name: "plan.update", handler: planUpdate },
  { method: "POST", path: "/v1/plan/validate", name: "plan.validate", handler: planValidate },
  { method: "GET", path: "/v1/ticks", name: "ticks.index", handler: ticksIndex },
  { method: "POST", path: "/v1/ticks", name: "ticks.create", handler: ticksCreate },
  { method: "DELETE", path: "/v1/ticks/:id", name: "ticks.destroy", handler: ticksDestroy },
  { method: "GET", path: "/v1/status", name: "status.show", handler: statusShow },
  { method: "GET", path: "/v1/openapi.json", name: "spec.show", handler: specShow },
  { method: "GET", path: "/v1/docs", name: "docs.show", handler: docsShow },
];

/** Whether `pathname` fits a route path like "/v1/ticks/:id". */
export function matchesPath(path: string, pathname: string): boolean {
  return new RegExp(`^${path.replace(/:[^/]+/g, "[^/]+")}$`).test(pathname);
}

const rateLimited = () =>
  new HttpError(429, "rate_limited", "Too many requests. Wait a minute and try again.", undefined, {
    "Retry-After": "60",
  });

export const app = new Hono<Env>();

// The database for this request.
app.use(async (c, next) => {
  c.set("db", drizzle(c.env.DB, { schema }));
  await next();
});

// Responses aren't cached unless a route says otherwise.
app.use(async (c, next) => {
  await next();
  if (!c.res.headers.has("Cache-Control")) c.res.headers.set("Cache-Control", "no-store");
});

// One rate-limit bucket per client address for everything, and a tighter one
// for pairing, so setup codes can't be guessed quickly.
const client = (c: C) => c.req.header("cf-connecting-ip") ?? "unknown";
const allowed = async (limiter: RateLimit | undefined, c: C) => !limiter || (await limiter.limit({ key: client(c) })).success;

app.use(async (c, next) => {
  if (!(await allowed(c.env.RATE_LIMITER, c))) throw rateLimited();
  await next();
});
app.post("/v1/devices", async (c, next) => {
  if (!(await allowed(c.env.PAIR_LIMITER, c))) throw rateLimited();
  await next();
});

app.use(bodyLimit({
  maxSize: MAX_BODY_BYTES,
  onError: () => {
    throw new HttpError(413, "payload_too_large", `The body is larger than ${MAX_BODY_BYTES / 1024} KB.`);
  },
}));

for (const route of routes) app.on(route.method, route.path, route.handler);

// Unknown path: 404. Known path, wrong method: 405 with the methods it takes.
app.notFound((c) => {
  const allow = [...new Set(routes.filter((r) => matchesPath(r.path, c.req.path)).map((r) => r.method))];
  if (allow.length === 0) return errorResponse(new HttpError(404, "not_found", `No route ${c.req.path}.`));
  return errorResponse(new HttpError(405, "method_not_allowed", `Use ${allow.join(", ")} for ${c.req.path}.`,
    undefined, { Allow: allow.join(", ") }));
});

// Errors become the relay's error JSON; anything unexpected is a 500.
app.onError((error) => {
  if (error instanceof HttpError) return errorResponse(error);
  console.error(error);
  return errorResponse(new HttpError(500, "internal", "Something went wrong on the relay."));
});

export default app;
