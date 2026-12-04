import { readFileSync } from "node:fs";
import { join } from "node:path";

/** The same fixture the Swift tests use, so both sides agree on what's valid. */
export const sampleDocument = JSON.parse(
  readFileSync(join(import.meta.dirname, "../../../EbbKit/Tests/EbbKitTests/Fixtures/sample-document.json"), "utf8"),
);
