// Writes openapi.json from openapi.yaml (the source). The Worker imports the JSON
// to serve GET /v1/openapi.json; test/openapi.test.ts fails if the two drift.
// Run: npm run openapi:json

import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parse } from "yaml";

const root = join(import.meta.dirname, "..");
const spec = parse(readFileSync(join(root, "openapi.yaml"), "utf8"));
writeFileSync(join(root, "openapi.json"), JSON.stringify(spec, null, 2) + "\n");
console.log("Wrote openapi.json");
