// Routes and auth, against the real queries (see helpers/d1.ts).

import { eq } from "drizzle-orm";
import { drizzle } from "drizzle-orm/d1";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { app, type Env } from "../src/app";
import { hashKey } from "../src/auth";
import { keys as keysTable, plans as plansTable, ticks as ticksTable } from "../src/schema";
import { createTestD1 } from "./helpers/d1";
import { sampleDocument } from "./helpers/fixtures";

const SETUP_CODE = "correct-horse-battery-staple-0123456789";
const TICK_ID = "6f1c2b9a-3d4e-4f5a-8b6c-7d8e9f0a1b2c";

/** Cloudflare's env, faked: a fresh database each test. */
let env: Env["Bindings"];

/** Sets the relay's clock. */
const setClock = (time: string) => vi.setSystemTime(new Date(time));

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  setClock("2026-12-01T04:00:00Z");
  env = { DB: createTestD1(), SETUP_CODE };
});

afterEach(() => {
  vi.useRealTimers();
});

/** A limiter that always says no, recording the keys it was asked about. */
function refusingLimiter(seen: string[] = []): RateLimit {
  return { limit: async ({ key }) => { seen.push(key); return { success: false }; } } as RateLimit;
}

function call(method: string, path: string, options: { key?: string; body?: unknown; raw?: string; headers?: Record<string, string> } = {}) {
  const headers: Record<string, string> = { ...options.headers };
  if (options.key) headers.Authorization = `Bearer ${options.key}`;
  const body = options.raw ?? (options.body === undefined ? undefined : JSON.stringify(options.body));
  return app.request(`https://relay.test${path}`, { method, headers, body }, env);
}

async function registerDevice(name = "iPhone"): Promise<string> {
  const res = await call("POST", "/v1/devices", { body: { setupCode: SETUP_CODE, name } });
  expect(res.status).toBe(201);
  return ((await res.json()) as { key: string }).key;
}

async function instinctKey(device: string): Promise<string> {
  const res = await call("POST", "/v1/keys/instinct", { key: device });
  expect(res.status).toBe(201);
  return ((await res.json()) as { key: string }).key;
}

async function keys() {
  const device = await registerDevice();
  return { device, instinct: await instinctKey(device) };
}

async function errorCode(res: Response) {
  return ((await res.json()) as { error: { code: string } }).error.code;
}

describe("devices and keys", () => {
  it("registers a device with the setup code and returns a random key once", async () => {
    const res = await call("POST", "/v1/devices", { body: { setupCode: SETUP_CODE, name: "iPhone" } });
    expect(res.status).toBe(201);
    const body = (await res.json()) as { key: string; role: string; name: string };
    expect(body.role).toBe("device");
    expect(body.name).toBe("iPhone");
    expect(body.key).toMatch(/^[A-Za-z0-9_-]{43}$/); // 32 bytes, base64url
    // Only the hash is stored.
    const byHash = (hash: string) => drizzle(env.DB).select().from(keysTable).where(eq(keysTable.hash, hash)).get();
    expect(await byHash(body.key)).toBeUndefined();
    expect(await byHash(await hashKey(body.key))).toMatchObject({ role: "device", name: "iPhone" });
  });

  it("rejects a wrong setup code, a missing name, and disabled setup", async () => {
    expect((await call("POST", "/v1/devices", { body: { setupCode: "nope", name: "x" } })).status).toBe(403);
    expect((await call("POST", "/v1/devices", { body: { name: "x" } })).status).toBe(403);
    expect((await call("POST", "/v1/devices", { body: { setupCode: SETUP_CODE, name: " " } })).status).toBe(422);
    env.SETUP_CODE = undefined;
    const res = await call("POST", "/v1/devices", { body: { setupCode: "", name: "x" } });
    expect(res.status).toBe(503);
    expect(await errorCode(res)).toBe("setup_disabled");
  });

  it("needs a setup code of at least 32 characters", async () => {
    env.SETUP_CODE = "short";
    const res = await call("POST", "/v1/devices", { body: { setupCode: "short", name: "x" } });
    expect(res.status).toBe(503);
    expect(await errorCode(res)).toBe("setup_disabled");
  });

  it("closes pairing once a device is paired, unless PAIRING_OPEN is set", async () => {
    const first = await registerDevice("iPhone");
    const again = await call("POST", "/v1/devices", { body: { setupCode: SETUP_CODE, name: "iPad" } });
    expect(again.status).toBe(403);
    expect(await errorCode(again)).toBe("pairing_closed");

    env.PAIRING_OPEN = "true";
    await registerDevice("iPad");
    env.PAIRING_OPEN = undefined;

    // Revoking every device opens pairing again.
    const { devices } = (await (await call("GET", "/v1/devices", { key: first })).json()) as {
      devices: { id: string; current: boolean }[];
    };
    devices.sort((x, y) => Number(x.current) - Number(y.current)); // revoke itself last
    for (const d of devices) {
      expect((await call("DELETE", `/v1/devices/${d.id}`, { key: first })).status).toBe(200);
    }
    expect((await call("GET", "/v1/status", { key: first })).status).toBe(401);
    await registerDevice("iPhone again");
  });

  it("lists devices, marks the caller, and tracks lastSeenAt hourly", async () => {
    const a = await registerDevice("iPhone");
    env.PAIRING_OPEN = "true";
    setClock("2026-12-01T04:10:00Z");
    const b = await registerDevice("iPad");
    const list = async (key: string) =>
      ((await (await call("GET", "/v1/devices", { key })).json()) as { devices: Record<string, unknown>[] }).devices;

    expect(await list(a)).toEqual([
      { id: expect.any(String), name: "iPhone", createdAt: "2026-12-01T04:00:00Z", lastSeenAt: "2026-12-01T04:10:00Z", current: true },
      { id: expect.any(String), name: "iPad", createdAt: "2026-12-01T04:10:00Z", lastSeenAt: null, current: false },
    ]);
    const shape = await (await call("GET", "/v1/devices", { key: a })).json();
    expect(Object.keys(shape as object).sort()).toEqual(["devices", "nextCursor"]);
    expect((shape as { nextCursor: unknown }).nextCursor).toBeNull();
    setClock("2026-12-01T04:50:00Z"); // under an hour later: not rewritten
    expect((await list(a))[0].lastSeenAt).toBe("2026-12-01T04:10:00Z");
    setClock("2026-12-01T05:10:00Z"); // an hour later: updated
    await list(a);
    expect((await list(b))[0].lastSeenAt).toBe("2026-12-01T05:10:00Z");
  });

  it("revokes a device, including itself", async () => {
    const a = await registerDevice("iPhone");
    env.PAIRING_OPEN = "true";
    const b = await registerDevice("iPad");
    const devices = ((await (await call("GET", "/v1/devices", { key: a })).json()) as { devices: { id: string; current: boolean }[] }).devices;
    const other = devices.find((d) => !d.current)!;
    const me = devices.find((d) => d.current)!;

    const res = await call("DELETE", `/v1/devices/${other.id}`, { key: a });
    expect(await res.json()).toEqual({ id: other.id, revoked: true });
    expect((await call("GET", "/v1/status", { key: b })).status).toBe(401);
    expect((await call("DELETE", `/v1/devices/${other.id}`, { key: a })).status).toBe(404);

    expect((await call("DELETE", `/v1/devices/${me.id}`, { key: a })).status).toBe(200);
    expect((await call("GET", "/v1/status", { key: a })).status).toBe(401);
  });

  it("doesn't revoke the instinct key through the devices endpoint", async () => {
    const device = await registerDevice();
    const res = await call("POST", "/v1/keys/instinct", { key: device });
    const { id, key: instinct } = (await res.json()) as { id: string; key: string };
    expect((await call("DELETE", `/v1/devices/${id}`, { key: device })).status).toBe(404);
    expect((await call("GET", "/v1/devices", { key: instinct })).status).toBe(403);
  });

  it("allows several devices", async () => {
    const a = await registerDevice("iPhone");
    env.PAIRING_OPEN = "true";
    const b = await registerDevice("iPad");
    expect((await call("GET", "/v1/status", { key: a })).status).toBe(200);
    expect((await call("GET", "/v1/status", { key: b })).status).toBe(200);
  });

  it("keeps one instinct key: a new one revokes the old", async () => {
    const device = await registerDevice();
    const first = await instinctKey(device);
    expect((await call("POST", "/v1/plan/validate", { key: first, body: sampleDocument })).status).toBe(200);
    const second = await instinctKey(device);
    expect(second).not.toBe(first);
    expect((await call("POST", "/v1/plan/validate", { key: first, body: sampleDocument })).status).toBe(401);
    expect((await call("POST", "/v1/plan/validate", { key: second, body: sampleDocument })).status).toBe(200);
  });

  it("needs a valid key with the right role", async () => {
    const { device, instinct } = await keys();
    const none = await call("GET", "/v1/plan");
    expect(none.status).toBe(401);
    expect(none.headers.get("WWW-Authenticate")).toBe("Bearer");
    expect((await call("GET", "/v1/plan", { key: "made-up" })).status).toBe(401);
    expect((await call("POST", "/v1/plan/validate", { key: device, body: sampleDocument })).status).toBe(403);
    expect((await call("POST", "/v1/keys/instinct", { key: instinct })).status).toBe(403);
    expect((await call("GET", "/v1/status", { key: instinct })).status).toBe(403);
  });
});

describe("plan", () => {
  it("keeps the current plan and the 50 before it", async () => {
    const { instinct } = await keys();
    for (let i = 0; i < 53; i++) await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });
    const versions = (await drizzle(env.DB).select({ v: plansTable.version }).from(plansTable).all()).map((r) => r.v);
    expect(versions.length).toBe(51);
    expect(Math.min(...versions)).toBe(3);
    expect(Math.max(...versions)).toBe(53);
  });

  it("takes an edit from the phone, only on top of the version it started from", async () => {
    const { device, instinct } = await keys();
    await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });

    // Edited from version 1: stored as version 2.
    const edit = await call("PUT", "/v1/plan", { key: device, body: sampleDocument, headers: { "If-Match": '"1"' } });
    expect(edit.status).toBe(200);
    expect(edit.headers.get("ETag")).toBe('"2"');

    // Another edit still claiming version 1 would overwrite version 2: refused.
    const stale = await call("PUT", "/v1/plan", { key: device, body: sampleDocument, headers: { "If-Match": '"1"' } });
    expect(stale.status).toBe(412);
    expect(await errorCode(stale)).toBe("plan_conflict");

    // Without If-Match (Instinct's usual write), the latest simply wins.
    expect((await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument })).status).toBe(200);
  });

  it("refuses an If-Match edit when there's no plan yet", async () => {
    const { device } = await keys();
    const res = await call("PUT", "/v1/plan", { key: device, body: sampleDocument, headers: { "If-Match": '"1"' } });
    expect(res.status).toBe(412);
  });

  it("is 404 before Instinct stores one", async () => {
    const { device } = await keys();
    const res = await call("GET", "/v1/plan", { key: device });
    expect(res.status).toBe(404);
    expect(await errorCode(res)).toBe("no_plan");
  });

  it("stores a valid document with an increasing version", async () => {
    const { device, instinct } = await keys();
    const first = await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });
    expect(first.status).toBe(200);
    expect(await first.json()).toEqual({ version: 1, updatedAt: "2026-12-01T04:00:00Z" });

    setClock("2026-12-01T05:00:00Z");
    const second = await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });
    expect(await second.json()).toEqual({ version: 2, updatedAt: "2026-12-01T05:00:00Z" });

    const res = await call("GET", "/v1/plan", { key: device });
    expect(res.status).toBe(200);
    expect(res.headers.get("ETag")).toBe('"2"');
    expect(res.headers.get("Ebb-Plan-Version")).toBe("2");
    expect(await res.json()).toEqual(sampleDocument);
  });

  it("honors If-None-Match", async () => {
    const { device, instinct } = await keys();
    await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });
    const same = await call("GET", "/v1/plan", { key: device, headers: { "If-None-Match": '"1"' } });
    expect(same.status).toBe(304);
    expect(same.headers.get("ETag")).toBe('"1"');
    expect(await same.text()).toBe("");
    const weak = await call("GET", "/v1/plan", { key: instinct, headers: { "If-None-Match": 'W/"0", W/"1"' } });
    expect(weak.status).toBe(304);
    const stale = await call("GET", "/v1/plan", { key: device, headers: { "If-None-Match": '"0"' } });
    expect(stale.status).toBe(200);
  });

  it("rejects an invalid document with 422 and Swift-style issues, storing nothing", async () => {
    const { device, instinct } = await keys();
    const bad = { version: 1, surfaces: { widget: { type: "Check", title: "", signal: "Gym" } } };
    const res = await call("PUT", "/v1/plan", { key: instinct, body: bad });
    expect(res.status).toBe(422);
    expect(await res.json()).toEqual({
      error: {
        code: "invalid_document",
        message: 'The document has 2 problems. See "issues".',
        issues: [
          { path: "surfaces.widget.title", message: "Can't be empty." },
          { path: "surfaces.widget.signal", message: 'Signal "Gym" must be 1–40 lowercase letters, digits, - or _.' },
        ],
      },
    });
    expect((await call("GET", "/v1/plan", { key: device })).status).toBe(404);
  });

  it("validates without storing", async () => {
    const { device, instinct } = await keys();
    const ok = await call("POST", "/v1/plan/validate", { key: instinct, body: sampleDocument });
    expect(await ok.json()).toEqual({ valid: true });
    const bad = await call("POST", "/v1/plan/validate", { key: instinct, body: { version: 2, surfaces: {} } });
    expect(bad.status).toBe(422);
    expect((await call("GET", "/v1/plan", { key: device })).status).toBe(404);
  });
});

describe("ticks", () => {
  const tick = (id: string, at: string, signal = "devo") => ({ id, signal, at });
  const id2 = "00000000-0000-4000-8000-000000000002";

  it("stores ticks idempotently and lists them by time", async () => {
    const { device, instinct } = await keys();
    const body = { ticks: [tick(TICK_ID.toUpperCase(), "2026-12-01T09:00:00.250Z"), tick(id2, "2026-11-30T09:00:00Z", "gym")] };
    const res = await call("POST", "/v1/ticks", { key: device, body });
    expect(await res.json()).toEqual({ received: 2 });
    await call("POST", "/v1/ticks", { key: device, body }); // re-sending is fine

    const list = await call("GET", "/v1/ticks", { key: instinct });
    expect(await list.json()).toEqual({
      ticks: [
        { id: id2, signal: "gym", at: "2026-11-30T09:00:00Z", deleted: false },
        { id: TICK_ID, signal: "devo", at: "2026-12-01T09:00:00Z", deleted: false },
      ],
      nextCursor: null,
    });
    const since = await call("GET", "/v1/ticks?since=2026-12-01T00:00:00Z", { key: device });
    expect(((await since.json()) as { ticks: unknown[] }).ticks).toHaveLength(1);
    const status = await call("GET", "/v1/status", { key: device });
    expect(await status.json()).toEqual({ planVersion: null, planUpdatedAt: null, tickCount: 2 });
  });

  describe("paging", () => {
    type Page = { ticks: { id: string; at: string; deleted: boolean }[]; nextCursor: string | null };
    const uuid = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
    const minute = (m: number) => `2026-12-01T10:${String(m).padStart(2, "0")}:00Z`;

    async function page(key: string, query: string): Promise<Page> {
      const res = await call("GET", `/v1/ticks?${query}`, { key });
      expect(res.status).toBe(200);
      return (await res.json()) as Page;
    }

    /** Follows nextCursor until it's null; returns every id seen and the page sizes. */
    async function all(key: string, query: string, between?: () => Promise<void>) {
      const ids: string[] = [];
      const sizes: number[] = [];
      let cursor: string | null = null;
      do {
        const p: Page = await page(key, query + (cursor ? `&cursor=${cursor}` : ""));
        ids.push(...p.ticks.map((t) => t.id));
        sizes.push(p.ticks.length);
        cursor = p.nextCursor;
        if (between) await between();
      } while (cursor);
      return { ids, sizes };
    }

    it("pages through every tick in (at, id) order, tombstones included", async () => {
      const { device } = await keys();
      // Ticks 1–7; 3 and 4 share a time so the id breaks the tie. Tick 5 is deleted.
      const ats = [minute(1), minute(2), minute(3), minute(3), minute(4), minute(5), minute(6)];
      await call("POST", "/v1/ticks", { key: device, body: { ticks: ats.map((at, i) => tick(uuid(7 - i), at)) } });
      await call("DELETE", `/v1/ticks/${uuid(3)}`, { key: device });

      const { ids, sizes } = await all(device, "limit=3");
      expect(sizes).toEqual([3, 3, 1]);
      expect(ids).toEqual([uuid(7), uuid(6), uuid(4), uuid(5), uuid(3), uuid(2), uuid(1)]);
      const deleted = (await page(device, "limit=1000")).ticks.filter((t) => t.deleted).map((t) => t.id);
      expect(deleted).toEqual([uuid(3)]);

      // An exact fit has no extra empty page.
      expect((await page(device, "limit=7")).nextCursor).toBeNull();
      // since and cursor combine.
      expect((await all(device, `since=${minute(4)}&limit=2`)).ids).toEqual([uuid(3), uuid(2), uuid(1)]);
    });

    it("stays stable when ticks are added between pages", async () => {
      const { device } = await keys();
      await call("POST", "/v1/ticks", { key: device, body: { ticks: [1, 2, 3, 4].map((n) => tick(uuid(n), minute(n * 10))) } });
      let added = 0;
      const { ids } = await all(device, "limit=2", async () => {
        added += 1;
        // One tick before everything (already paged past) and one after everything.
        await call("POST", "/v1/ticks", {
          key: device, body: { ticks: [tick(uuid(100 + added), minute(0)), tick(uuid(200 + added), minute(50 + added))] },
        });
      });
      // No repeats or skips among the originals; earlier inserts don't shift pages; later ones show up.
      expect(new Set(ids).size).toBe(ids.length);
      expect(ids.slice(0, 4)).toEqual([uuid(1), uuid(2), uuid(3), uuid(4)]);
      const earlier = Array.from({ length: added }, (_, i) => uuid(101 + i));
      expect(ids.filter((id) => earlier.includes(id))).toEqual([]);
      expect(ids).toContain(uuid(201));
    });

    it("rejects bad limits and cursors", async () => {
      const { device } = await keys();
      for (const limit of ["0", "1001", "-1", "abc", "2.5", ""]) {
        const res = await call("GET", `/v1/ticks?limit=${limit}`, { key: device });
        expect(res.status, limit).toBe(400);
        expect(await errorCode(res)).toBe("invalid_request");
      }
      expect((await call("GET", "/v1/ticks?limit=1000", { key: device })).status).toBe(200);
      expect((await call("GET", "/v1/ticks?limit=1", { key: device })).status).toBe(200);

      const forged = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
      for (const cursor of ["not*base64", "abc", forged(["2026-12-01T10:00:00Z"]), forged(["soon", uuid(1)]),
        forged(["2026-12-01T10:00:00Z", "nope"]), forged({ at: "2026-12-01T10:00:00Z" })]) {
        const res = await call("GET", `/v1/ticks?cursor=${encodeURIComponent(cursor)}`, { key: device });
        expect(res.status, cursor).toBe(400);
        expect(await errorCode(res)).toBe("bad_cursor");
      }
      const valid = forged(["2026-12-01T10:00:00Z", uuid(1)]);
      expect((await call("GET", `/v1/ticks?cursor=${valid}`, { key: device })).status).toBe(200);
    });
  });

  it("409s an id reused with a different signal or time", async () => {
    const { device } = await keys();
    await call("POST", "/v1/ticks", { key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z")] } });
    // Same values, even with milliseconds or uppercase id: still a no-op.
    const same = await call("POST", "/v1/ticks", {
      key: device, body: { ticks: [tick(TICK_ID.toUpperCase(), "2026-12-01T09:00:00.400Z")] },
    });
    expect(same.status).toBe(200);

    const res = await call("POST", "/v1/ticks", {
      key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T10:00:00Z"), tick(id2, "2026-12-01T09:00:00Z", "gym")] },
    });
    expect(res.status).toBe(409);
    const body = (await res.json()) as { error: { code: string; ids: string[] } };
    expect(body.error.code).toBe("tick_conflict");
    expect(body.error.ids).toEqual([TICK_ID]);
    // Nothing from a rejected request is stored.
    const list = (await (await call("GET", "/v1/ticks", { key: device })).json()) as { ticks: unknown[] };
    expect(list.ticks).toHaveLength(1);

    const sigConflict = await call("POST", "/v1/ticks", { key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z", "gym")] } });
    expect(sigConflict.status).toBe(409);
  });

  it("409s conflicting ids within one request, and dedupes identical ones", async () => {
    const { device } = await keys();
    const dupes = await call("POST", "/v1/ticks", {
      key: device, body: { ticks: [tick(id2, "2026-12-01T09:00:00Z"), tick(id2, "2026-12-01T09:00:00Z")] },
    });
    expect(await dupes.json()).toEqual({ received: 1 });
    const res = await call("POST", "/v1/ticks", {
      key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z"), tick(TICK_ID, "2026-12-01T09:00:01Z")] },
    });
    expect(res.status).toBe(409);
    expect(((await res.json()) as { error: { ids: string[] } }).error.ids).toEqual([TICK_ID]);
  });

  it("rejects bad ticks with paths", async () => {
    const { device } = await keys();
    const res = await call("POST", "/v1/ticks", {
      key: device,
      body: { ticks: [tick("nope", "2026-12-01T04:00:00-05:00", "Devo Time")] },
    });
    expect(res.status).toBe(422);
    const issues = ((await res.json()) as { error: { issues: { path: string }[] } }).error.issues;
    expect(issues.map((i) => i.path)).toEqual(["ticks[0].id", "ticks[0].signal", "ticks[0].at"]);
    expect((await call("POST", "/v1/ticks", { key: device, body: { ticks: [] } })).status).toBe(422);
    expect((await call("GET", "/v1/ticks?since=yesterday", { key: device })).status).toBe(400);
  });

  it("keeps when a tick was first deleted", async () => {
    const { device } = await keys();
    await call("POST", "/v1/ticks", { key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z")] } });
    setClock("2026-12-01T10:00:00Z");
    await call("DELETE", `/v1/ticks/${TICK_ID}`, { key: device });
    setClock("2026-12-01T11:00:00Z");
    await call("DELETE", `/v1/ticks/${TICK_ID}`, { key: device });
    const row = await drizzle(env.DB).select().from(ticksTable).where(eq(ticksTable.id, TICK_ID)).get();
    expect(row).toMatchObject({ deleted: true, createdAt: "2026-12-01T04:00:00Z", updatedAt: "2026-12-01T10:00:00Z" });
  });

  it("deletes as a tombstone that stays deleted", async () => {
    const { device } = await keys();
    await call("POST", "/v1/ticks", { key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z")] } });
    const res = await call("DELETE", `/v1/ticks/${TICK_ID}`, { key: device });
    expect(await res.json()).toEqual({ id: TICK_ID, signal: "devo", at: "2026-12-01T09:00:00Z", deleted: true });
    expect((await call("DELETE", `/v1/ticks/${TICK_ID}`, { key: device })).status).toBe(200); // again is fine

    // Re-sending the tick doesn't bring it back.
    await call("POST", "/v1/ticks", { key: device, body: { ticks: [tick(TICK_ID, "2026-12-01T09:00:00Z")] } });
    const list = (await (await call("GET", "/v1/ticks", { key: device })).json()) as { ticks: { deleted: boolean }[] };
    expect(list.ticks).toEqual([expect.objectContaining({ id: TICK_ID, deleted: true })]);
    expect(await (await call("GET", "/v1/status", { key: device })).json()).toMatchObject({ tickCount: 0 });

    expect((await call("DELETE", `/v1/ticks/${id2}`, { key: device })).status).toBe(404);
    expect((await call("DELETE", "/v1/ticks/not-a-uuid", { key: device })).status).toBe(404);
    expect((await call("DELETE", "/v1/ticks/%E0%A4%A", { key: device })).status).toBe(404);
  });
});

describe("status", () => {
  it("reports the plan version", async () => {
    const { device, instinct } = await keys();
    await call("PUT", "/v1/plan", { key: instinct, body: sampleDocument });
    const res = await call("GET", "/v1/status", { key: device });
    expect(await res.json()).toEqual({ planVersion: 1, planUpdatedAt: "2026-12-01T04:00:00Z", tickCount: 0 });
  });
});

describe("HTTP errors", () => {
  it("404s unknown routes and 405s wrong methods", async () => {
    const { device } = await keys();
    const missing = await call("GET", "/v1/nope", { key: device });
    expect(missing.status).toBe(404);
    expect(await errorCode(missing)).toBe("not_found");
    const wrong = await call("DELETE", "/v1/plan", { key: device });
    expect(wrong.status).toBe(405);
    expect(wrong.headers.get("Allow")).toBe("GET, PUT");
  });

  it("400s bad JSON and 413s big bodies", async () => {
    const { instinct } = await keys();
    const bad = await call("PUT", "/v1/plan", { key: instinct, raw: "{nope" });
    expect(bad.status).toBe(400);
    expect(await errorCode(bad)).toBe("bad_json");
    expect((await call("PUT", "/v1/plan", { key: instinct, raw: "" })).status).toBe(400);
    const big = await call("PUT", "/v1/plan", { key: instinct, raw: JSON.stringify({ x: "a".repeat(300 * 1024) }) });
    expect(big.status).toBe(413);
    expect(await errorCode(big)).toBe("payload_too_large");
  });

  it("422s a body that isn't a document object", async () => {
    const { instinct } = await keys();
    const res = await call("PUT", "/v1/plan", { key: instinct, body: [1, 2] });
    expect(res.status).toBe(422);
  });
});

describe("rate limits", () => {
  it("answers 429 with Retry-After when a client is over the limit", async () => {
    env.RATE_LIMITER = refusingLimiter();
    const res = await call("GET", "/v1/openapi.json");
    expect(res.status).toBe(429);
    expect(res.headers.get("Retry-After")).toBe("60");
    expect(((await res.json()) as { error: { code: string } }).error.code).toBe("rate_limited");
  });

  it("limits pairing more tightly, by client address", async () => {
    const seen: string[] = [];
    env.PAIR_LIMITER = refusingLimiter(seen);
    const res = await call("POST", "/v1/devices", {
      body: { setupCode: SETUP_CODE, name: "iPhone" },
      headers: { "cf-connecting-ip": "203.0.113.7" },
    });
    expect(res.status).toBe(429);
    expect(seen).toEqual(["203.0.113.7"]);
    // Other routes don't use the pairing limit.
    expect((await call("GET", "/v1/openapi.json")).status).toBe(200);
  });
});

