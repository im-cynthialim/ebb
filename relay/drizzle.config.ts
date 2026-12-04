// Drizzle Kit: generates SQL migrations from src/schema.ts into migrations/,
// which `wrangler d1 migrations apply` runs.
import { defineConfig } from "drizzle-kit";

export default defineConfig({
  dialect: "sqlite",
  schema: "./src/schema.ts",
  out: "./migrations",
});
