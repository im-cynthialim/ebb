// Keeps openapi.yaml, openapi.json and the routes in src/app.ts in step.

import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { parse } from "yaml";
import openapiJSON from "../openapi.json";
import { app, matchesPath, routes } from "../src/app";
import { createTestD1 } from "./helpers/d1";

const spec = parse(readFileSync(join(import.meta.dirname, "../openapi.yaml"), "utf8"));
const HTTP_METHODS = ["get", "put", "post", "delete", "patch", "head", "options"];

/** A route path in the spec's style: "/v1/ticks/:id" → "/v1/ticks/{id}". */
const specPath = (path: string) => path.replace(/:([^/]+)/g, "{$1}");

/** "GET /v1/plan plan.show" for every route in app.ts. */
const fromApp = routes.map((r) => `${r.method} ${specPath(r.path)} ${r.name}`).sort();
/** The same, from the spec's paths and operationIds. */
const fromSpec = Object.entries(spec.paths as Record<string, Record<string, { operationId?: string }>>)
  .flatMap(([path, item]) =>
    Object.entries(item)
      .filter(([k]) => HTTP_METHODS.includes(k))
      .map(([method, op]) => `${method.toUpperCase()} ${path} ${op.operationId}`))
  .sort();

describe("openapi.yaml", () => {
  it("is OpenAPI 3.1", () => {
    expect(spec.openapi).toBe("3.1.0");
  });

  it("lists exactly the routes app.ts serves, with matching operationIds", () => {
    expect(fromSpec).toEqual(fromApp);
  });

  it("gives every route its own name", () => {
    const names = routes.map((r) => r.name);
    expect(new Set(names).size).toBe(names.length);
  });

  it("matches concrete paths to their routes", () => {
    for (const r of routes) expect(matchesPath(r.path, specPath(r.path).replace(/\{[^}]+\}/g, "abc"))).toBe(true);
    expect(matchesPath("/v1/ticks/:id", "/v1/ticks")).toBe(false);
  });

  it("resolves every $ref", () => {
    const refs = JSON.stringify(spec).match(/"\$ref":"[^"]+"/g) ?? [];
    expect(refs.length).toBeGreaterThan(0);
    for (const ref of refs) {
      const parts = ref.slice('"$ref":"'.length, -1).replace(/^#\//, "").split("/");
      let node: unknown = spec;
      for (const part of parts) node = (node as Record<string, unknown> | undefined)?.[part];
      expect(node, ref).toBeDefined();
    }
  });
});

describe("openapi.json", () => {
  it("equals the parsed openapi.yaml (run `npm run openapi:json` after editing the yaml)", () => {
    expect(openapiJSON).toEqual(spec);
  });

  it("is browsable at GET /v1/docs without a key", async () => {
    const res = await app.request("https://relay.test/v1/docs", {}, { DB: createTestD1() });
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toContain("text/html");
    expect(await res.text()).toContain('url: "/v1/openapi.json"');
  });

  it("is served at GET /v1/openapi.json without a key", async () => {
    const res = await app.request("https://relay.test/v1/openapi.json", {}, { DB: createTestD1() });
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toContain("application/json");
    expect(await res.json()).toEqual(spec);
  });
});
