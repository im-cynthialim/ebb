// Time formats, ported from EbbKit/Sources/EbbKit/Model/Primitives.swift.
//
// - Timestamp: a moment, always UTC to the whole second: "2026-12-01T04:00:00Z".
//   Milliseconds (".250") are accepted and dropped. Offsets like "-05:00" are rejected.
// - LocalDate: a calendar day with no zone: "2026-11-30".
// - TimeOfDay: "HH:mm", 24-hour; "24:00" means end of day.
// - Weekday: "mon" ... "sun".
//
// Swift parses numbers with Int(), which also takes a sign ("+5"); here only
// digits are accepted (the stricter reading).

export const TIMESTAMP_FORMAT = 'a UTC time like "2026-12-01T04:00:00Z"';
export const LOCAL_DATE_FORMAT = 'a date like "2026-12-01"';
export const TIME_OF_DAY_FORMAT = 'a time like "17:00"';

export const WEEKDAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"] as const;
export type Weekday = (typeof WEEKDAYS)[number];

export function isWeekday(value: unknown): value is Weekday {
  return typeof value === "string" && (WEEKDAYS as readonly string[]).includes(value);
}

function isLeapYear(year: number): boolean {
  return (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0;
}

function daysInMonth(year: number, month: number): number {
  return [31, isLeapYear(year) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1];
}

function isValidDay(year: number, month: number, day: number): boolean {
  return year >= 1 && month >= 1 && month <= 12 && day >= 1 && day <= daysInMonth(year, month);
}

/** Returns the canonical "yyyy-MM-dd" string, or null if it isn't a real day. */
export function parseLocalDate(value: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!m) return null;
  return isValidDay(Number(m[1]), Number(m[2]), Number(m[3])) ? value : null;
}

/**
 * Returns the canonical UTC timestamp (milliseconds dropped), or null.
 * Accepts "yyyy-MM-ddTHH:mm:ssZ" and "yyyy-MM-ddTHH:mm:ss.SSSZ" only.
 */
export function parseTimestamp(value: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d{3})?Z$/.exec(value);
  if (!m) return null;
  const [year, month, day, hour, minute, second] = m.slice(1, 7).map(Number);
  if (!isValidDay(year, month, day) || hour > 23 || minute > 59 || second > 59) return null;
  return value.slice(0, 19) + "Z";
}

/** Formats a JS Date as a canonical timestamp (to the whole second). */
export function formatTimestamp(date: Date): string {
  return date.toISOString().slice(0, 19) + "Z";
}

/** Minutes since midnight, or null. "24:00" is allowed and gives 1440. */
export function parseTimeOfDay(value: string): number | null {
  const m = /^(\d{2}):(\d{2})$/.exec(value);
  if (!m) return null;
  const hour = Number(m[1]);
  const minute = Number(m[2]);
  if ((hour <= 23 && minute <= 59) || (hour === 24 && minute === 0)) return hour * 60 + minute;
  return null;
}
