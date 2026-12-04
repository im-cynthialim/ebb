// The ebb document validator, ported from EbbKit (Validation.swift plus the
// decoding rules in Component.swift, Condition.swift and EbbDocument.swift).
//
// Swift checks a document in two steps: JSON decoding (types, required fields)
// and then validation (the rules in Validation.swift). Here both happen in one
// walk over the raw JSON, so every problem is reported at once with a path in
// the same style: "surfaces.widget.children[1].signal".
//
// Like Swift, fields this version doesn't know are ignored.

import { isWeekday, parseTimeOfDay, TIME_OF_DAY_FORMAT, WEEKDAYS } from "./time";

export interface ValidationIssue {
  path: string;
  message: string;
}

export const CURRENT_VERSION = 1;
/** Deepest nesting allowed, counting the surface root as 1. */
export const MAX_DEPTH = 12;
/** Most components allowed in one surface. */
export const MAX_NODES_PER_SURFACE = 200;
export const SURFACE_NAMES = ["widget", "home"] as const;
export const KNOWN_TYPES = [
  "Column", "Row", "Text", "Check", "Gate", "Link", "DotTracker", "AppList", "Divider", "Spacer",
] as const;

/**
 * Signal and habit ids: 1–40 of lowercase letters, digits, "-" and "_",
 * starting with a letter or digit. Same as `DocumentLimits.isValidIdentifier`.
 */
export function isValidIdentifier(value: unknown): value is string {
  return typeof value === "string" && /^[a-z0-9][a-z0-9_-]{0,39}$/.test(value);
}

/** Every problem found in `input`, or an empty list if it's a valid document. */
export function validateDocument(input: unknown): ValidationIssue[] {
  return new Validator().run(input);
}

// MARK: - Conditions

type Condition =
  | { kind: "signal"; name: string }
  | { kind: "between"; from: string; to: string }
  | { kind: "days"; days: string[] }
  | { kind: "all" | "any"; items: Condition[] }
  | { kind: "not"; inner: Condition };

const CONDITION_KEYS = ["signal", "between", "days", "all", "any", "not"];

function signalNames(c: Condition): string[] {
  switch (c.kind) {
    case "signal": return [c.name];
    case "between": case "days": return [];
    case "all": case "any": return c.items.flatMap(signalNames);
    case "not": return signalNames(c.inner);
  }
}

function usesTime(c: Condition): boolean {
  switch (c.kind) {
    case "signal": return false;
    case "between": case "days": return true;
    case "all": case "any": return c.items.some(usesTime);
    case "not": return usesTime(c.inner);
  }
}

// MARK: - Helpers

type JSONObject = Record<string, unknown>;

function isObject(value: unknown): value is JSONObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Absent and null both mean "not given", as with Swift's decodeIfPresent. */
function given(obj: JSONObject, key: string): boolean {
  return obj[key] !== undefined && obj[key] !== null;
}

const show = (value: unknown) => JSON.stringify(value);

class Validator {
  issues: ValidationIssue[] = [];
  seenIDs = new Map<string, string>(); // id → path where first seen
  habits: JSONObject = {};

  run(doc: unknown): ValidationIssue[] {
    if (!isObject(doc)) {
      this.issue("document", "The document must be a JSON object.");
      return this.issues;
    }

    if (!given(doc, "version")) {
      this.issue("version", `Required. Use ${CURRENT_VERSION}.`);
    } else if (doc.version !== CURRENT_VERSION) {
      this.issue("version", `This app understands version ${CURRENT_VERSION}, got ${show(doc.version)}.`);
    }

    const surfaces = doc.surfaces;
    if (!given(doc, "surfaces")) {
      this.issue("surfaces", "Required: an object with \"widget\" and/or \"home\".");
    } else if (!isObject(surfaces)) {
      this.issue("surfaces", "Expected an object with \"widget\" and/or \"home\".");
    } else if (!SURFACE_NAMES.some((name) => given(surfaces, name))) {
      this.issue("surfaces", "Add at least one surface (widget or home).");
    }

    if (given(doc, "habits")) {
      if (isObject(doc.habits)) {
        this.habits = doc.habits;
        for (const id of Object.keys(this.habits).sort()) this.checkHabit(id, this.habits[id]);
      } else {
        this.issue("habits", "Expected an object of habit id → habit.");
      }
    }

    if (isObject(surfaces)) {
      for (const name of SURFACE_NAMES) {
        if (!given(surfaces, name)) continue;
        const counter = { count: 0 };
        this.walk(surfaces[name], `surfaces.${name}`, 1, false, counter);
        if (counter.count > MAX_NODES_PER_SURFACE) {
          this.issue(`surfaces.${name}`, `Too many components (${counter.count}); the limit is ${MAX_NODES_PER_SURFACE}.`);
        }
      }
    }
    return this.issues;
  }

  checkHabit(id: string, habit: unknown) {
    const path = `habits.${id}`;
    this.checkIdentifier(id, path, "Habit id");
    if (!isObject(habit)) {
      this.issue(path, "Expected an object like {\"countsWhen\": \"gym\"}.");
      return;
    }
    this.optionalString(habit, "name", path);
    if (!given(habit, "countsWhen")) {
      this.issue(`${path}.countsWhen`, "Required: which signals make a day count, like \"gym\".");
      return;
    }
    const rule = this.parseCondition(habit.countsWhen, `${path}.countsWhen`);
    if (!rule) return;
    this.checkCondition(rule, `${path}.countsWhen`);
    if (usesTime(rule)) {
      this.issue(`${path}.countsWhen`, "Habit rules can only use signals, all, any and not (no between or days).");
    }
    if (signalNames(rule).length === 0) {
      this.issue(`${path}.countsWhen`, "A habit rule needs at least one signal.");
    }
  }

  // MARK: Components

  walk(node: unknown, path: string, depth: number, insideGate: boolean, counter: { count: number }) {
    counter.count += 1;
    if (depth > MAX_DEPTH) {
      this.issue(path, `Nested too deeply; the limit is ${MAX_DEPTH} levels.`);
      return;
    }
    if (!isObject(node)) {
      this.issue(path, "Expected a component: an object with a \"type\".");
      return;
    }

    if (given(node, "id")) {
      const id = node.id;
      if (typeof id !== "string") {
        this.issue(`${path}.id`, "Expected a string.");
      } else if (id === "") {
        this.issue(`${path}.id`, "An id can't be empty.");
      } else if (this.seenIDs.has(id)) {
        this.issue(`${path}.id`, `The id "${id}" is already used at ${this.seenIDs.get(id)}.`);
      } else {
        this.seenIDs.set(id, path);
      }
    }
    if (given(node, "visible")) {
      const visible = this.parseCondition(node.visible, `${path}.visible`);
      if (visible) this.checkCondition(visible, `${path}.visible`);
    }

    const type = node.type;
    if (typeof type !== "string") {
      this.issue(`${path}.type`, `Required: one of ${KNOWN_TYPES.join(", ")}.`);
      return;
    }

    let children: unknown[] = [];
    switch (type) {
      case "Column":
      case "Row":
        children = this.requiredList(node, "children", path) ?? [];
        this.optionalEnum(node, "spacing", path, ["none", "small", "medium", "large"]);
        if (Array.isArray(node.children) && children.length === 0) {
          this.issue(`${path}.children`, `A ${type} needs at least one child.`);
        }
        break;

      case "Text":
        this.notBlank(this.requiredString(node, "text", path), `${path}.text`);
        this.optionalEnum(node, "style", path, ["eyebrow", "title", "body", "caption"]);
        break;

      case "Check": {
        this.notBlank(this.requiredString(node, "title", path), `${path}.title`);
        this.optionalString(node, "detail", path);
        const signal = this.requiredString(node, "signal", path);
        if (signal !== null) this.checkIdentifier(signal, `${path}.signal`, "Signal");
        if (given(node, "link")) this.checkLink(node.link, `${path}.link`);
        break;
      }

      case "Gate": {
        this.optionalString(node, "eyebrow", path);
        const list = this.requiredList(node, "children", path);
        children = list ?? [];
        const except = this.parseLocks(node, path);
        if (insideGate) this.issue(path, "A Gate can't be inside another Gate.");
        if (list && !containsCheck(list)) {
          this.issue(`${path}.children`, "A Gate needs at least one Check, otherwise it can never be done.");
        }
        except?.forEach((app, i) => {
          if (typeof app === "string" && app.trim() === "") {
            this.issue(`${path}.locks.except[${i}]`, "App names can't be empty.");
          }
        });
        break;
      }

      case "Link":
        this.checkLink(node, path);
        break;

      case "DotTracker": {
        const habit = this.requiredString(node, "habit", path);
        this.optionalString(node, "label", path);
        if (given(node, "showStreak") && typeof node.showStreak !== "boolean") {
          this.issue(`${path}.showStreak`, "Expected true or false.");
        }
        if (habit !== null && !Object.hasOwn(this.habits, habit)) {
          this.issue(`${path}.habit`, `No habit called "${habit}" in "habits".`);
        }
        break;
      }

      case "AppList":
        this.checkAppList(node, path);
        break;

      case "Divider":
      case "Spacer":
        break;

      default:
        this.issue(`${path}.type`, `Unknown component type "${type}". Known types: ${KNOWN_TYPES.join(", ")}.`);
    }

    children.forEach((child, i) => {
      this.walk(child, `${path}.children[${i}]`, depth + 1, insideGate || type === "Gate", counter);
    });
  }

  /** Returns `locks.except` if it decodes, after reporting any shape problems. */
  parseLocks(node: JSONObject, path: string): unknown[] | null {
    if (!given(node, "locks")) return null;
    const locks = node.locks;
    if (!isObject(locks)) {
      this.issue(`${path}.locks`, "Expected an object like {\"except\": [\"spotify\"]}.");
      return null;
    }
    const except = this.requiredList(locks, "except", `${path}.locks`);
    except?.forEach((app, i) => {
      if (typeof app !== "string") this.issue(`${path}.locks.except[${i}]`, "Expected a string.");
    });
    return except;
  }

  checkAppList(node: JSONObject, path: string) {
    if (!given(node, "apps") || node.apps === "mine") return;
    const apps = node.apps;
    if (!Array.isArray(apps)) {
      this.issue(`${path}.apps`, "\"apps\" must be \"mine\" or a list of {name, url}.");
      return;
    }
    if (apps.length === 0) this.issue(`${path}.apps`, "Use \"mine\" or list at least one app.");
    apps.forEach((app, i) => {
      const appPath = `${path}.apps[${i}]`;
      if (!isObject(app)) {
        this.issue(appPath, "Expected an object like {\"name\": \"hevy\", \"url\": \"hevy://\"}.");
        return;
      }
      this.notBlank(this.requiredString(app, "name", appPath), `${appPath}.name`);
      const url = this.requiredString(app, "url", appPath);
      if (url !== null) this.checkURL(url, `${appPath}.url`);
    });
  }

  // MARK: Conditions

  /** Decodes a condition, reporting shape problems. Returns null if it doesn't decode. */
  parseCondition(value: unknown, path: string): Condition | null {
    if (typeof value === "string") return { kind: "signal", name: value };
    const keys = isObject(value) ? Object.keys(value) : [];
    // Stricter than Swift, which ignores extra unknown keys next to a known one.
    if (!isObject(value) || keys.length !== 1 || !CONDITION_KEYS.includes(keys[0])) {
      this.issue(path, "A condition needs exactly one of: signal, between, days, all, any, not (or a signal name as a string).");
      return null;
    }
    const key = keys[0];
    const arg = value[key];
    switch (key) {
      case "signal":
        if (typeof arg !== "string") {
          this.issue(`${path}.signal`, "Expected a signal name.");
          return null;
        }
        return { kind: "signal", name: arg };

      case "between": {
        if (!Array.isArray(arg) || arg.length !== 2) {
          this.issue(`${path}.between`, "\"between\" takes two times, like [\"17:00\", \"21:00\"].");
          return null;
        }
        let ok = true;
        arg.forEach((t, i) => {
          if (typeof t !== "string" || parseTimeOfDay(t) === null) {
            this.issue(`${path}.between[${i}]`, `Expected ${TIME_OF_DAY_FORMAT}, got ${show(t)}.`);
            ok = false;
          }
        });
        return ok ? { kind: "between", from: arg[0], to: arg[1] } : null;
      }

      case "days": {
        if (!Array.isArray(arg)) {
          this.issue(`${path}.days`, `Expected a list of weekdays (${WEEKDAYS.join(", ")}).`);
          return null;
        }
        let ok = true;
        arg.forEach((d, i) => {
          if (!isWeekday(d)) {
            this.issue(`${path}.days[${i}]`, `Expected one of ${WEEKDAYS.join(", ")}, got ${show(d)}.`);
            ok = false;
          }
        });
        return ok ? { kind: "days", days: arg } : null;
      }

      case "all":
      case "any": {
        if (!Array.isArray(arg)) {
          this.issue(`${path}.${key}`, "Expected a list of conditions.");
          return null;
        }
        const items = arg.map((item, i) => this.parseCondition(item, `${path}[${i}]`));
        return items.every((c) => c !== null) ? { kind: key, items: items as Condition[] } : null;
      }

      default: {
        const inner = this.parseCondition(arg, `${path}.not`);
        return inner ? { kind: "not", inner } : null;
      }
    }
  }

  checkCondition(c: Condition, path: string) {
    switch (c.kind) {
      case "signal":
        this.checkIdentifier(c.name, path, "Signal");
        break;
      case "between":
        if (!(parseTimeOfDay(c.from)! < parseTimeOfDay(c.to)!)) {
          this.issue(path, `"between" needs the start (${c.from}) before the end (${c.to}).`);
        }
        break;
      case "days":
        if (c.days.length === 0) this.issue(path, "\"days\" needs at least one weekday.");
        break;
      case "all":
      case "any":
        if (c.items.length === 0) this.issue(path, "\"all\" and \"any\" need at least one condition.");
        c.items.forEach((item, i) => this.checkCondition(item, `${path}[${i}]`));
        break;
      case "not":
        this.checkCondition(c.inner, `${path}.not`);
        break;
    }
  }

  // MARK: Checks

  checkIdentifier(value: string, path: string, kind: string) {
    if (!isValidIdentifier(value)) {
      this.issue(path, `${kind} "${value}" must be 1–40 lowercase letters, digits, - or _.`);
    }
  }

  notBlank(value: string | null, path: string) {
    if (value !== null && value.trim() === "") this.issue(path, "Can't be empty.");
  }

  checkLink(link: unknown, path: string) {
    if (!isObject(link)) {
      this.issue(path, "Expected an object like {\"label\": \"open hevy\", \"url\": \"hevy://\"}.");
      return;
    }
    this.notBlank(this.requiredString(link, "label", path), `${path}.label`);
    const url = this.requiredString(link, "url", path);
    if (url !== null) this.checkURL(url, `${path}.url`);
  }

  checkURL(value: string, path: string) {
    // Swift uses URL(string:) and requires a scheme. Here: an RFC 3986 scheme,
    // and no spaces or control characters anywhere (the stricter reading).
    const scheme = /^([A-Za-z][A-Za-z0-9+.-]*):/.exec(value)?.[1];
    if (!scheme || /[\s\u0000-\u001f\u007f]/.test(value)) {
      this.issue(path, `"${value}" isn't a URL with a scheme, like "hevy://" or "https://…".`);
      return;
    }
    if (["javascript", "file", "data"].includes(scheme.toLowerCase())) {
      this.issue(path, `"${scheme}:" links aren't allowed.`);
    }
  }

  // MARK: Field decoding

  requiredString(obj: JSONObject, key: string, path: string): string | null {
    if (!given(obj, key)) {
      this.issue(`${path}.${key}`, "Required.");
      return null;
    }
    if (typeof obj[key] !== "string") {
      this.issue(`${path}.${key}`, "Expected a string.");
      return null;
    }
    return obj[key] as string;
  }

  optionalString(obj: JSONObject, key: string, path: string) {
    if (given(obj, key) && typeof obj[key] !== "string") this.issue(`${path}.${key}`, "Expected a string.");
  }

  requiredList(obj: JSONObject, key: string, path: string): unknown[] | null {
    if (!given(obj, key)) {
      this.issue(`${path}.${key}`, "Required: a list.");
      return null;
    }
    if (!Array.isArray(obj[key])) {
      this.issue(`${path}.${key}`, "Expected a list.");
      return null;
    }
    return obj[key] as unknown[];
  }

  optionalEnum(obj: JSONObject, key: string, path: string, values: string[]) {
    if (given(obj, key) && !values.includes(obj[key] as string)) {
      this.issue(`${path}.${key}`, `Expected one of ${values.join(", ")}, got ${show(obj[key])}.`);
    }
  }

  issue(path: string, message: string) {
    this.issues.push({ path, message });
  }
}

/** Whether any node in `nodes` (looking inside Column, Row and Gate) is a Check. */
function containsCheck(nodes: unknown[]): boolean {
  return nodes.some((node) => {
    if (!isObject(node)) return false;
    if (node.type === "Check") return true;
    const nested = ["Column", "Row", "Gate"].includes(node.type as string) && Array.isArray(node.children);
    return nested ? containsCheck(node.children as unknown[]) : false;
  });
}
