// Mirrors EbbKit/Tests/EbbKitTests/TimeTests.swift for the parsing rules.

import { describe, expect, it } from "vitest";
import { formatTimestamp, parseLocalDate, parseTimeOfDay, parseTimestamp } from "../src/validation/time";

describe("Timestamp", () => {
  it("accepts UTC only", () => {
    expect(parseTimestamp("2026-12-01T04:00:00Z")).toBe("2026-12-01T04:00:00Z");
    expect(parseTimestamp("2026-12-01T04:00:00-05:00")).toBeNull(); // offsets aren't accepted
    expect(parseTimestamp("2026-12-01T04:00:00+00:00")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:00:00")).toBeNull(); // nor a missing zone
    expect(parseTimestamp("2026-12-01")).toBeNull(); // a day isn't a moment
    expect(parseTimestamp("soon")).toBeNull();
  });

  it("drops milliseconds", () => {
    for (const s of ["2026-12-01T04:00:00.250Z", "2026-12-01T04:00:00.000Z", "2026-12-01T04:00:00.999Z"]) {
      expect(parseTimestamp(s)).toBe("2026-12-01T04:00:00Z");
    }
  });

  it("rejects impossible or loose values", () => {
    expect(parseTimestamp("2026-02-30T04:00:00Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T24:00:00Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:60:00Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:00:60Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:00:00z")).toBeNull();
    expect(parseTimestamp("2026-12-01 04:00:00Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:00Z")).toBeNull();
    expect(parseTimestamp("2026-12-01T04:00:00.5Z")).toBeNull(); // milliseconds are 3 digits
  });

  it("formats dates to the whole second", () => {
    expect(formatTimestamp(new Date("2026-12-01T04:00:00.750Z"))).toBe("2026-12-01T04:00:00Z");
  });
});

describe("LocalDate", () => {
  it("parses real days only", () => {
    expect(parseLocalDate("2026-11-30")).toBe("2026-11-30");
    expect(parseLocalDate("2028-02-29")).toBe("2028-02-29");
    expect(parseLocalDate("2026-02-29")).toBeNull();
    expect(parseLocalDate("2100-02-29")).toBeNull();
    expect(parseLocalDate("2026-13-01")).toBeNull();
    expect(parseLocalDate("2026-1-01")).toBeNull();
    expect(parseLocalDate("2026-11-30T00:00:00Z")).toBeNull();
    expect(parseLocalDate("+202-11-30")).toBeNull();
  });
});

describe("TimeOfDay", () => {
  it("parses HH:mm and 24:00", () => {
    expect(parseTimeOfDay("00:00")).toBe(0);
    expect(parseTimeOfDay("17:30")).toBe(17 * 60 + 30);
    expect(parseTimeOfDay("24:00")).toBe(24 * 60);
    expect(parseTimeOfDay("24:01")).toBeNull();
    expect(parseTimeOfDay("7:00")).toBeNull();
    expect(parseTimeOfDay("17:60")).toBeNull();
    expect(parseTimeOfDay("+5:00")).toBeNull();
  });
});
