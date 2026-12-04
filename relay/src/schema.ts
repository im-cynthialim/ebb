// The relay's tables (Cloudflare D1, which is SQLite). Migrations in
// migrations/ are generated from this file: `npm run db:generate`.
// All times are UTC timestamps like "2026-12-01T04:00:00Z", so text order is time order.

import { sql } from "drizzle-orm";
import { check, index, integer, sqliteTable, text } from "drizzle-orm/sqlite-core";

export type Role = "instinct" | "device";

/** API keys, stored only as SHA-256 hashes (hex). */
export const keys = sqliteTable(
  "keys",
  {
    id: text("id").primaryKey(),
    hash: text("hash").notNull().unique(),
    role: text("role", { enum: ["instinct", "device"] }).notNull(),
    name: text("name").notNull(),
    createdAt: text("created_at").notNull(),
    /** Updated at most once an hour. */
    lastSeenAt: text("last_seen_at"),
    revokedAt: text("revoked_at"),
  },
  (table) => [check("keys_role", sql`${table.role} IN ('instinct', 'device')`)],
);

/** Every plan stored. The highest version is the current one. */
export const plans = sqliteTable("plans", {
  version: integer("version").primaryKey({ autoIncrement: true }),
  /** The document as JSON text, exactly as stored. */
  document: text("document").notNull(),
  updatedAt: text("updated_at").notNull(),
});

/** Habit signals. Undoing a tick keeps it as a tombstone (`deleted`). */
export const ticks = sqliteTable(
  "ticks",
  {
    id: text("id").primaryKey(),
    signal: text("signal").notNull(),
    at: text("at").notNull(),
    deleted: integer("deleted", { mode: "boolean" }).notNull().default(false),
    createdAt: text("created_at").notNull(),
    updatedAt: text("updated_at").notNull(),
  },
  (table) => [index("ticks_by_at").on(table.at, table.id)],
);

export type KeyRow = typeof keys.$inferSelect;
export type NewTick = Pick<typeof ticks.$inferSelect, "id" | "signal" | "at">;
export type Tick = NewTick & { deleted: boolean };
