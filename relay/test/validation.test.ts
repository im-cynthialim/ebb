// Mirrors EbbKit/Tests/EbbKitTests/ValidationTests.swift, plus the decoding
// rules Swift enforces through Codable.

import { describe, expect, it } from "vitest";
import { isValidIdentifier, MAX_DEPTH, validateDocument } from "../src/validation/document";
import { sampleDocument } from "./helpers/fixtures";

/** Wraps a widget root in a minimal document. */
function doc(widget: unknown, habits: Record<string, unknown> = {}) {
  return { version: 1, surfaces: { widget }, habits };
}
const paths = (d: unknown) => validateDocument(d).map((i) => i.path);
const check = { type: "Check", title: "gym", signal: "gym" };
const column = (...children: unknown[]) => ({ type: "Column", children });

describe("validateDocument", () => {
  it("accepts the sample document", () => {
    expect(validateDocument(sampleDocument)).toEqual([]);
  });

  it("rejects a non-object document", () => {
    expect(paths([])).toEqual(["document"]);
    expect(paths("hi")).toEqual(["document"]);
  });

  it("rejects wrong version and no surfaces", () => {
    expect(paths({ version: 2, surfaces: {} })).toEqual(["version", "surfaces"]);
    expect(paths({ surfaces: { widget: check } })).toEqual(["version"]);
    expect(paths({ version: 1 })).toEqual(["surfaces"]);
    expect(validateDocument({ version: 2, surfaces: {} })[0].message).toBe("This app understands version 1, got 2.");
  });

  it("allows habits to be missing", () => {
    expect(paths({ version: 1, surfaces: { home: check } })).toEqual([]);
    expect(paths({ version: 1, surfaces: { home: check }, habits: [] })).toEqual(["habits"]);
  });

  it("rejects unknown types with their path", () => {
    const issues = validateDocument(doc(column(check, { type: "Carousel" })));
    expect(issues.map((i) => i.path)).toEqual(["surfaces.widget.children[1].type"]);
    expect(issues[0].message).toContain("Carousel");
    expect(issues[0].message).toContain("Known types: Column, Row");
  });

  it("requires a type", () => {
    expect(paths(doc({ title: "x" }))).toEqual(["surfaces.widget.type"]);
    expect(paths(doc(column("Check")))).toEqual(["surfaces.widget.children[0]"]);
  });

  it("rejects bad signal names", () => {
    expect(paths(doc({ ...check, signal: "Gym Day" }))).toEqual(["surfaces.widget.signal"]);
    expect(paths(doc({ ...check, signal: "" }))).toEqual(["surfaces.widget.signal"]);
    expect(paths(doc({ type: "Check", title: "gym" }))).toEqual(["surfaces.widget.signal"]);
  });

  it("checks identifiers like DocumentLimits.isValidIdentifier", () => {
    for (const ok of ["gym", "0", "a-b_c", "x".repeat(40)]) expect(isValidIdentifier(ok)).toBe(true);
    for (const bad of ["", "-gym", "_gym", "Gym", "gym day", "x".repeat(41), "gým", 5]) {
      expect(isValidIdentifier(bad)).toBe(false);
    }
  });

  it("rejects empty and duplicate ids, across surfaces too", () => {
    expect(paths(doc(column({ id: "a", type: "Divider" }, { id: "a", type: "Spacer" })))).toEqual([
      "surfaces.widget.children[1].id",
    ]);
    expect(paths(doc({ id: "", type: "Divider" }))).toEqual(["surfaces.widget.id"]);
    const both = { version: 1, surfaces: { widget: { id: "a", ...check }, home: { id: "a", type: "Divider" } } };
    const issues = validateDocument(both);
    expect(issues.map((i) => i.path)).toEqual(["surfaces.home.id"]);
    expect(issues[0].message).toBe('The id "a" is already used at surfaces.widget.');
  });

  it("needs stacks to have children", () => {
    expect(paths(doc(column()))).toEqual(["surfaces.widget.children"]);
    expect(paths(doc({ type: "Row", children: [] }))).toEqual(["surfaces.widget.children"]);
    expect(paths(doc({ type: "Row" }))).toEqual(["surfaces.widget.children"]);
    expect(paths(doc({ ...column(check), spacing: "huge" }))).toEqual(["surfaces.widget.spacing"]);
  });

  it("needs text", () => {
    expect(paths(doc({ type: "Text", text: "  \n" }))).toEqual(["surfaces.widget.text"]);
    expect(paths(doc({ type: "Text", text: "hi", style: "loud" }))).toEqual(["surfaces.widget.style"]);
    expect(paths(doc({ ...check, title: "" }))).toEqual(["surfaces.widget.title"]);
  });

  it("gates need a check and can't nest", () => {
    const gate = (...children: unknown[]) => ({ type: "Gate", children });
    expect(paths(doc(gate({ type: "Text", text: "hi" })))).toEqual(["surfaces.widget.children"]);
    expect(paths(doc(gate(column(check))))).toEqual([]); // a Check inside a Column counts
    expect(paths(doc(gate(check, gate(check))))).toEqual(["surfaces.widget.children[1]"]);
    expect(paths(doc(gate(check, column(gate(check)))))).toEqual(["surfaces.widget.children[1].children[0]"]);
  });

  it("checks gate locks", () => {
    const gate = (locks: unknown) => doc({ type: "Gate", children: [check], locks });
    expect(paths(gate({ except: ["spotify", " "] }))).toEqual(["surfaces.widget.locks.except[1]"]);
    expect(paths(gate({ except: [] }))).toEqual([]);
    expect(paths(gate({}))).toEqual(["surfaces.widget.locks.except"]);
    expect(paths(gate("all"))).toEqual(["surfaces.widget.locks"]);
  });

  it("dot trackers must reference a known habit", () => {
    expect(paths(doc({ type: "DotTracker", habit: "gym" }))).toEqual(["surfaces.widget.habit"]);
    expect(paths(doc({ type: "DotTracker", habit: "gym" }, { gym: { countsWhen: "gym" } }))).toEqual([]);
    expect(paths(doc({ type: "DotTracker", habit: "toString" }))).toEqual(["surfaces.widget.habit"]);
    expect(paths(doc({ type: "DotTracker", habit: "gym", showStreak: "yes" }, { gym: { countsWhen: "gym" } }))).toEqual([
      "surfaces.widget.showStreak",
    ]);
  });

  it("habit rules can't use time and need a signal", () => {
    expect(paths(doc(check, { gym: { countsWhen: { all: ["gym", { days: ["mon"] }] } } }))).toEqual([
      "habits.gym.countsWhen",
    ]);
    expect(paths(doc(check, { gym: { countsWhen: { any: [] } } }))).toContain("habits.gym.countsWhen");
    expect(paths(doc(check, { Gym: { countsWhen: "gym" } }))).toEqual(["habits.Gym"]);
    expect(paths(doc(check, { gym: {} }))).toEqual(["habits.gym.countsWhen"]);
    expect(paths(doc(check, { gym: { name: 3, countsWhen: "gym" } }))).toEqual(["habits.gym.name"]);
  });

  it("reports habits in id order", () => {
    expect(paths(doc(check, { zz: { countsWhen: "Z" }, aa: { countsWhen: "A" } }))).toEqual([
      "habits.aa.countsWhen",
      "habits.zz.countsWhen",
    ]);
  });

  it("accepts every condition form", () => {
    const visible = {
      any: [
        "gym",
        { signal: "devo" },
        { between: ["17:00", "24:00"] },
        { days: ["sat", "sun"] },
        { all: [{ not: "gym" }] },
      ],
    };
    expect(paths(doc({ ...check, visible }))).toEqual([]);
  });

  it("rejects malformed conditions", () => {
    const visible = (v: unknown) => paths(doc({ ...check, visible: v }));
    expect(visible({ between: ["21:00", "17:00"] })).toEqual(["surfaces.widget.visible"]);
    expect(visible({ between: ["17:00", "17:00"] })).toEqual(["surfaces.widget.visible"]);
    expect(visible({ between: ["17:00"] })).toEqual(["surfaces.widget.visible.between"]);
    expect(visible({ between: ["5pm", "21:00"] })).toEqual(["surfaces.widget.visible.between[0]"]);
    expect(visible({ days: [] })).toEqual(["surfaces.widget.visible"]);
    expect(visible({ days: ["monday"] })).toEqual(["surfaces.widget.visible.days[0]"]);
    expect(visible({ all: [] })).toEqual(["surfaces.widget.visible"]);
    expect(visible({ any: ["gym", "Bad"] })).toEqual(["surfaces.widget.visible[1]"]);
    expect(visible({ not: { not: "Bad" } })).toEqual(["surfaces.widget.visible.not.not"]);
    expect(visible({ signal: 4 })).toEqual(["surfaces.widget.visible.signal"]);
    expect(visible({})).toEqual(["surfaces.widget.visible"]);
    expect(visible({ when: "gym" })).toEqual(["surfaces.widget.visible"]);
    expect(visible({ signal: "gym", days: ["mon"] })).toEqual(["surfaces.widget.visible"]);
    expect(visible(42)).toEqual(["surfaces.widget.visible"]);
    expect(visible(null)).toEqual([]); // null means "always visible", like an absent field
  });

  it("rejects links without a scheme or with unsafe schemes", () => {
    const link = (url: string) => paths(doc({ type: "Link", label: "x", url }));
    expect(link("hevy")).toEqual(["surfaces.widget.url"]);
    expect(link("javascript:alert(1)")).toEqual(["surfaces.widget.url"]);
    expect(link("JavaScript:alert(1)")).toEqual(["surfaces.widget.url"]);
    expect(link("file:///etc/passwd")).toEqual(["surfaces.widget.url"]);
    expect(link("data:text/html,hi")).toEqual(["surfaces.widget.url"]);
    expect(link("https://example.com/a b")).toEqual(["surfaces.widget.url"]);
    expect(link("hevy://")).toEqual([]);
    expect(link("https://hevy.com/routine/1")).toEqual([]);
    expect(link("mailto:me@example.com")).toEqual([]);
    expect(paths(doc({ type: "Link", label: "", url: "hevy://" }))).toEqual(["surfaces.widget.label"]);
    expect(paths(doc({ ...check, link: { label: "open", url: "nope" } }))).toEqual(["surfaces.widget.link.url"]);
    expect(paths(doc({ ...check, link: "hevy://" }))).toEqual(["surfaces.widget.link"]);
  });

  it("checks app lists", () => {
    const apps = (value: unknown) => paths(doc({ type: "AppList", apps: value }));
    expect(paths(doc({ type: "AppList" }))).toEqual([]);
    expect(apps("mine")).toEqual([]);
    expect(apps("yours")).toEqual(["surfaces.widget.apps"]);
    expect(apps([])).toEqual(["surfaces.widget.apps"]);
    expect(apps([{ name: "", url: "x" }])).toEqual(["surfaces.widget.apps[0].name", "surfaces.widget.apps[0].url"]);
    expect(apps([{ name: "hevy", url: "hevy://" }])).toEqual([]);
  });

  it("enforces the depth limit", () => {
    let node: unknown = check;
    for (let i = 0; i < MAX_DEPTH - 1; i++) node = column(node);
    expect(paths(doc(node))).toEqual([]); // exactly 12 levels
    const issues = validateDocument(doc(column(node)));
    expect(issues).toHaveLength(1);
    expect(issues[0].message).toBe("Nested too deeply; the limit is 12 levels.");
  });

  it("enforces the component limit per surface", () => {
    const fine = column(...Array.from({ length: 199 }, () => ({ type: "Divider" })));
    expect(paths(doc(fine))).toEqual([]);
    const tooMany = column(...Array.from({ length: 200 }, () => ({ type: "Divider" })));
    const issues = validateDocument(doc(tooMany));
    expect(issues).toEqual([{ path: "surfaces.widget", message: "Too many components (201); the limit is 200." }]);
  });

  it("reports every problem at once", () => {
    const bad = { version: 1, surfaces: { widget: column({ ...check, title: "", signal: "Gym" }, { type: "Nope" }) } };
    expect(paths(bad)).toEqual([
      "surfaces.widget.children[0].title",
      "surfaces.widget.children[0].signal",
      "surfaces.widget.children[1].type",
    ]);
  });
});
