// A small in-memory stand-in for Cloudflare D1, backed by Node's built-in SQLite.
// It runs the real migrations, so the tests run the relay's real queries (made by Drizzle).
// Only the parts of the D1 API the relay uses are implemented.

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { DatabaseSync, type SQLInputValue } from "node:sqlite";

const migrationsDir = join(import.meta.dirname, "../../migrations");

class Statement {
  constructor(private db: DatabaseSync, private sql: string, private params: SQLInputValue[] = []) {}

  bind(...params: SQLInputValue[]) {
    return new Statement(this.db, this.sql, params);
  }

  async first<T>(): Promise<T | null> {
    const row = this.db.prepare(this.sql).get(...this.params);
    return row ? ({ ...row } as T) : null;
  }

  async all<T>() {
    const rows = this.db.prepare(this.sql).all(...this.params);
    return { success: true, results: rows.map((r) => ({ ...r }) as T), meta: {} };
  }

  async run() {
    this.db.prepare(this.sql).run(...this.params);
    return { success: true, results: [], meta: {} };
  }

  /** Rows as arrays of values, in column order (what Drizzle reads). */
  async raw<T>(): Promise<T[]> {
    const statement = this.db.prepare(this.sql);
    statement.setReturnArrays(true);
    return statement.all(...this.params) as T[];
  }
}

export function createTestD1(): D1Database {
  const db = new DatabaseSync(":memory:");
  for (const file of readdirSync(migrationsDir).filter((f) => f.endsWith(".sql")).sort()) {
    db.exec(readFileSync(join(migrationsDir, file), "utf8"));
  }
  const fake = {
    prepare: (sql: string) => new Statement(db, sql),
    async batch(statements: Statement[]) {
      db.exec("BEGIN");
      try {
        const results = [];
        for (const s of statements) results.push(await s.all());
        db.exec("COMMIT");
        return results;
      } catch (error) {
        db.exec("ROLLBACK");
        throw error;
      }
    },
  };
  return fake as unknown as D1Database;
}
