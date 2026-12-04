# ebb relay API

The relay sits between Instinct and the user's iPhone running ebb.

- **Instinct** designs the phone setup as a JSON **document** and stores it with `PUT /v1/plan`.
- **The phone** pulls the document, draws the widget and home page from it, and pushes **ticks**: habit signals such as `devo` or `gym`, each with the time it happened.
- Either side can read, add and delete ticks. To fix a day by hand, add a tick for that day (at local noon is a safe choice) or delete one.

The relay only stores and validates. It doesn't work out streaks, days or time zones; the phone does that.

All requests and responses are JSON. The base URL is wherever the Worker is deployed, e.g. `https://ebb-relay.<account>.workers.dev`. A machine-readable version of this document (OpenAPI 3.1) is served at `GET /v1/openapi.json`, which needs no key; its source is `relay/openapi.yaml`.

Each endpoint has a name such as `ticks.index`, used in the headings below and as its `operationId` in the OpenAPI document.

---

## Contents

1. [Auth](#auth)
2. [Time formats](#time-formats)
3. [Errors](#errors)
4. [Lists and pagination](#lists-and-pagination)
5. [Endpoints](#endpoints)
6. [The document format](#the-document-format)
7. [How to fix a 422](#how-to-fix-a-422)

---

## Auth

Every endpoint except `POST /v1/devices` (pairing), `GET /v1/openapi.json` and `GET /v1/docs` needs a key:

```
Authorization: Bearer <key>
```

Keys are 43-character random strings (32 bytes, base64url). The relay stores only a SHA-256 hash of each key, so a lost key can't be recovered, only replaced. A key is shown once, in the response that creates it.

There are two roles:

| Role       | Who                  | How many                                  | Gets it from                    |
|------------|----------------------|-------------------------------------------|---------------------------------|
| `device`   | the ebb app          | one per device                            | `POST /v1/devices` (pairing)    |
| `instinct` | Instinct (the agent) | one active key; a new one revokes the old | `POST /v1/keys/instinct`        |

Setup, once:

1. The relay owner sets the `SETUP_CODE` secret on the Worker. It must be at least 32 characters; otherwise pairing is off.
2. The app pairs with `POST /v1/devices` and that code, and gets a device key.
3. The app calls `POST /v1/keys/instinct` and gives the key to Instinct.

### Pairing

Pairing is open only while **no device is paired**, or while the Worker has the variable `PAIRING_OPEN=true`. After the first phone pairs, the setup code alone does nothing, so a guessed code is useless. Otherwise `POST /v1/devices` returns `403 pairing_closed`.

- **To pair a second device:** set `PAIRING_OPEN=true` on the Worker, pair the device, then remove the variable.
- **To re-pair after losing a phone:** revoke the old device with `DELETE /v1/devices/:id` from another paired device. Once no device is left, pairing opens again. Alternatively, set `PAIRING_OPEN=true`.

| Name                 | Endpoint                     | device | instinct |
|----------------------|------------------------------|:------:|:--------:|
| `plan.update`        | `PUT /v1/plan`               |   ✓    |    ✓     |
| `plan.validate`      | `POST /v1/plan/validate`     |        |    ✓     |
| `plan.show`          | `GET /v1/plan`               |   ✓    |    ✓     |
| `ticks.create`       | `POST /v1/ticks`             |   ✓    |    ✓     |
| `ticks.index`        | `GET /v1/ticks`              |   ✓    |    ✓     |
| `ticks.destroy`      | `DELETE /v1/ticks/:id`       |   ✓    |    ✓     |
| `devices.create`     | `POST /v1/devices`           | no key (setup code) | |
| `devices.index`      | `GET /v1/devices`            |   ✓    |          |
| `devices.destroy`    | `DELETE /v1/devices/:id`     |   ✓    |          |
| `instinctKey.create` | `POST /v1/keys/instinct`     |   ✓    |          |
| `status.show`        | `GET /v1/status`             |   ✓    |          |
| `spec.show`          | `GET /v1/openapi.json`       | no key needed |   |
| `docs.show`          | `GET /v1/docs`               | no key needed |   |

A missing or unknown key gives `401 unauthorized`. A valid key with the wrong role gives `403 forbidden`.

---

## Time formats

The relay never converts time zones.

| Kind        | Format                 | Example                  | Used for                         |
|-------------|------------------------|--------------------------|----------------------------------|
| Moment      | `YYYY-MM-DDTHH:MM:SSZ` | `"2026-12-01T04:00:00Z"` | tick `at`, `since`, `updatedAt`  |
| Time of day | `HH:MM` (24-hour)      | `"17:00"`, `"24:00"`     | `between` conditions             |
| Weekday     | `mon` … `sun`          | `"fri"`                  | `days` conditions                |

Moments:

- Are always in UTC and end in a capital `Z`.
- Can include milliseconds with exactly three digits (`"2026-12-01T04:00:00.250Z"`). The relay drops them and stores `"2026-12-01T04:00:00Z"`.
- Can't use offsets. `"2026-11-30T23:00:00-05:00"` is rejected; send `"2026-12-01T04:00:00Z"` instead.

The phone decides which day a moment belongs to, using the phone's current time zone. A tick at `2026-12-01T04:00:00Z` counts for Nov 30 on a phone in Toronto.

`"24:00"` means the end of the day.

---

## Errors

Every error has the same shape:

```json
{
  "error": {
    "code": "invalid_document",
    "message": "The document has 2 problems. See \"issues\".",
    "issues": [
      { "path": "surfaces.widget.children[0].signal", "message": "Signal \"Gym\" must be 1–40 lowercase letters, digits, - or _." }
    ]
  }
}
```

`issues` appears only on 422 responses.

| Status | `code`               | Meaning                                                              |
|--------|----------------------|----------------------------------------------------------------------|
| 400    | `bad_json`           | The body is empty or isn't valid JSON.                               |
| 400    | `invalid_request`    | A bad query parameter, e.g. `since` or `limit`.                      |
| 400    | `bad_cursor`         | The `cursor` isn't one the relay gave out. Start again without it.   |
| 401    | `unauthorized`       | The key is missing, unknown, or revoked.                             |
| 403    | `forbidden`          | The key has the wrong role, or the setup code is wrong.              |
| 403    | `pairing_closed`     | A device is already paired and `PAIRING_OPEN` isn't set.             |
| 404    | `not_found`          | Unknown route, or no tick or device with that id.                    |
| 404    | `no_plan`            | `GET /v1/plan` before any plan has been stored.                      |
| 405    | `method_not_allowed` | Wrong method. The `Allow` header lists the right ones.               |
| 409    | `tick_conflict`      | A tick id is already used with a different signal or time. `ids` lists them. |
| 412    | `plan_conflict`      | `If-Match` names a plan version that's no longer current.            |
| 413    | `payload_too_large`  | The body is over 256 KB.                                             |
| 422    | `invalid_document`   | The plan failed validation. See `issues`.                            |
| 422    | `invalid_request`    | The JSON parsed but a field is wrong. See `issues` when present.     |
| 429    | `rate_limited`       | Too many requests from your address (120 a minute; pairing 5 a minute). Wait for `Retry-After` seconds. |
| 500    | `internal`           | Relay bug. Retry later.                                              |
| 503    | `setup_disabled`     | `SETUP_CODE` isn't set on the relay, or is under 32 characters.      |

---

## Lists and pagination

Every list response has the same shape: the items under a plural key, plus `nextCursor`.

```json
{ "ticks": [ … ], "nextCursor": "WyIyMDI2LTEyLTAxVDIyOjEwOjAwWiIsIjBiNmUxZDRjLThhMmYtNGMzYi05ZTdkLTVmNmE3YjhjOWQwZSJd" }
```

- `nextCursor` is `null` on the last page. Otherwise, request the same URL again with `cursor=<nextCursor>`, keeping the same `since` and `limit`.
- Cursors are opaque strings. Don't build or change them; a cursor the relay didn't give out gets `400 bad_cursor`.
- Paging is by position in the order (`at`, then `id`), not by offset. Ticks added while you page never make you skip or repeat one. A new tick shows up only if it sorts after the page you're on, so pick up anything earlier on your next sync.
- `devices.index` always returns every device at once, with `"nextCursor": null`.

To read every tick since a moment (pseudo-code):

```text
ticks = []
cursor = null
loop:
  url = "/v1/ticks?since=2026-11-01T00:00:00Z&limit=500"
  if cursor: url += "&cursor=" + cursor
  page = GET url
  ticks += page.ticks
  cursor = page.nextCursor
  if cursor is null: stop
```

For the next sync, use a `since` a little before the newest `at` you saw, e.g. a day earlier. That way you catch late uploads and deletions, which come back as tombstones.

---

## Endpoints

### devices.create — `POST /v1/devices` (no key)

Pairs a device.

```http
POST /v1/devices
Content-Type: application/json

{ "setupCode": "the-setup-code", "name": "iPhone" }
```

`name` is 1–60 characters. This only works while [pairing](#pairing) is open. Response `201`:

```json
{ "id": "k3J9xQ2mZp4a", "name": "iPhone", "role": "device", "key": "Zk1n…43 chars…" }
```

Store `key` in the Keychain. It isn't shown again.

### devices.index — `GET /v1/devices` (device)

Lists paired devices, oldest first. `current` marks the device making the request. `lastSeenAt` is updated at most once an hour, and is `null` until the key is first used.

```json
{
  "devices": [
    { "id": "k3J9xQ2mZp4a", "name": "iPhone", "createdAt": "2026-12-01T04:00:00Z", "lastSeenAt": "2026-12-02T09:00:00Z", "current": true }
  ],
  "nextCursor": null
}
```

### devices.destroy — `DELETE /v1/devices/:id` (device)

Revokes a device. Its key stops working immediately. A device can revoke itself. Revoking a device doesn't affect the Instinct key. Response `200`:

```json
{ "id": "k3J9xQ2mZp4a", "revoked": true }
```

You get `404 not_found` if there's no active device with that id.

### instinctKey.create — `POST /v1/keys/instinct` (device)

Makes a new Instinct key. No body is needed. This revokes any previous Instinct key and returns the new one. Response `201`:

```json
{ "id": "a8Lq0rT5vB1c", "role": "instinct", "key": "pQ7w…43 chars…" }
```

### plan.update — `PUT /v1/plan` (instinct, device)

Stores the document. The body is the whole [document](#the-document-format). It's validated first. If it's valid, it's stored and becomes the current plan. Response `200`:

```json
{ "version": 7, "updatedAt": "2026-12-01T04:00:00Z" }
```

`version` goes up by one on every successful `PUT`, even if the document didn't change. The response includes `ETag: "7"`.

If the document is invalid, the response is `422 invalid_document` with `issues`, and nothing is stored. The phone keeps showing the previous plan.

The phone uses this too, to save edits made in the app (a gate's name, link, schedule or allowed apps). It sends `If-Match` with the version it edited. If the plan has changed since, the response is `412 plan_conflict` and nothing is stored; the phone then drops its edit and fetches the latest plan. `If-Match` is optional: without it, the latest `PUT` wins. Read the current plan before changing it, so edits made on the phone aren't lost.

### plan.validate — `POST /v1/plan/validate` (instinct)

A dry run: same body and the same 422 response as `PUT /v1/plan`, but nothing is stored. Response `200` when valid:

```json
{ "valid": true }
```

Use this to check a draft before storing it.

### plan.show — `GET /v1/plan` (device, instinct)

Reads the current document. Response `200`. The body is the stored document exactly as it was sent, with these headers:

```
ETag: "7"
Ebb-Plan-Version: 7
Ebb-Plan-Updated-At: 2026-12-01T04:00:00Z
```

Send `If-None-Match: "7"` to get `304 Not Modified` with no body when the plan hasn't changed. The response is `404 no_plan` if nothing has been stored yet.

### ticks.create — `POST /v1/ticks` (device, instinct)

Records ticks.

```json
{
  "ticks": [
    { "id": "6f1c2b9a-3d4e-4f5a-8b6c-7d8e9f0a1b2c", "signal": "devo", "at": "2026-12-01T12:30:00Z" },
    { "id": "0b6e1d4c-8a2f-4c3b-9e7d-5f6a7b8c9d0e", "signal": "gym",  "at": "2026-12-01T22:10:00Z" }
  ]
}
```

Each request takes 1–500 ticks. Each tick needs:

- `id`: a UUID made by the sender. Ids are case-insensitive and are returned in lowercase.
- `signal`: a [signal id](#ids).
- `at`: a [moment](#time-formats).

Response `200` (`received` counts distinct ids):

```json
{ "received": 2 }
```

Sending the same tick again (same id, signal and `at`) is safe and does nothing. That includes a tick that has been deleted, so a retry can't bring back a tick you undid.

Reusing an id with a **different** signal or `at`, whether from an earlier request or within the same one, gets `409 tick_conflict`. Nothing from that request is stored:

```json
{ "error": { "code": "tick_conflict", "message": "These tick ids are already used with a different signal or time. Use a new id for a new tick.", "ids": ["6f1c2b9a-3d4e-4f5a-8b6c-7d8e9f0a1b2c"] } }
```

Bad ticks get `422 invalid_request`, with issue paths like `ticks[1].at`. If any tick is bad, none are stored.

To mark that a habit happened on a past day (a manual fix), add a tick with a new UUID and an `at` inside that day in the user's time zone. Local noon converted to UTC is safest. To undo a day, delete its ticks.

### ticks.index — `GET /v1/ticks` (device, instinct)

Lists ticks one page at a time, ordered by `at`, then `id`. See [Lists and pagination](#lists-and-pagination). All query parameters are optional:

| Parameter | Meaning |
|-----------|---------|
| `since`   | Only ticks whose `at` is at or after this [moment](#time-formats). |
| `limit`   | Page size, 1–1000. The default is 500. Anything else gets `400 invalid_request`. |
| `cursor`  | The `nextCursor` from the previous page. A malformed one gets `400 bad_cursor`. |

`GET /v1/ticks?since=2026-12-01T00:00:00Z&limit=2`, response `200`:

```json
{
  "ticks": [
    { "id": "6f1c2b9a-3d4e-4f5a-8b6c-7d8e9f0a1b2c", "signal": "devo", "at": "2026-12-01T12:30:00Z", "deleted": false },
    { "id": "0b6e1d4c-8a2f-4c3b-9e7d-5f6a7b8c9d0e", "signal": "gym",  "at": "2026-12-01T22:10:00Z", "deleted": true }
  ],
  "nextCursor": "WyIyMDI2LTEyLTAxVDIyOjEwOjAwWiIsIjBiNmUxZDRjLThhMmYtNGMzYi05ZTdkLTVmNmE3YjhjOWQwZSJd"
}
```

Deleted ticks are included with `"deleted": true` so clients can remove them too. Ignore deleted ticks when counting.

### ticks.destroy — `DELETE /v1/ticks/:id` (device, instinct)

Undoes a tick by marking it deleted; the record stays as a tombstone. Deleting it again is fine. Response `200`:

```json
{ "id": "6f1c2b9a-3d4e-4f5a-8b6c-7d8e9f0a1b2c", "signal": "devo", "at": "2026-12-01T12:30:00Z", "deleted": true }
```

You get `404 not_found` if no tick has that id.

### status.show — `GET /v1/status` (device)

A sync summary for the app:

```json
{ "planVersion": 7, "planUpdatedAt": "2026-12-01T04:00:00Z", "tickCount": 152 }
```

`tickCount` leaves out deleted ticks. `planVersion` and `planUpdatedAt` are `null` before the first plan is stored.

### spec.show — `GET /v1/openapi.json` (no key)

Returns the OpenAPI 3.1 description of this API as JSON. Agent tool importers can load it directly from `<base URL>/v1/openapi.json`.

### docs.show — `GET /v1/docs` (no key)

The same description as a page to read and try in a browser (Swagger UI). To call an endpoint from it, press **Authorize** and paste a key.

---

## The document format

A document describes **surfaces** (what's drawn where) and **habits** (how days are counted). It never contains state like what was ticked; the phone fills that in.

```json
{
  "version": 1,
  "habits": { "<habit id>": { "name": "optional display name", "countsWhen": <condition> } },
  "surfaces": { "widget": <component>, "home": <component> }
}
```

- `version`: always `1`.
- `surfaces`: include at least one of `widget` (the home-screen widget) or `home` (the top of the app's home page). If a surface is left out, the app uses its own default for it.
- `habits`: optional. It maps habit ids to habits.

Fields the relay doesn't know are ignored, the same as in the app. A misspelled optional field (e.g. `"visable"`) is not an error; it just has no effect.

### Ids

Signal ids and habit ids are 1–40 characters from lowercase letters, digits, `-` and `_`, and must start with a letter or digit, e.g. `gym`, `devo`, `read-30`, `no_phone_am`.

Component `id`s are free-form, non-empty strings, and must be unique across the whole document (all surfaces together).

### Components

Every component is an object with a `"type"`. Every component also accepts two optional fields:

- `id`: a stable name, so the phone can remember things about the component.
- `visible`: a [condition](#conditions). When it's false, the component isn't shown.

How things look is up to the app.

| `type`       | Fields (required in **bold**)                                                  | Notes |
|--------------|--------------------------------------------------------------------------------|-------|
| `Column`     | **`children`**: [component], `spacing`: `none`\|`small`\|`medium`\|`large`     | Stacks children vertically. Needs at least one child. |
| `Row`        | same as Column                                                                 | Places children side by side. |
| `Text`       | **`text`**, `style`: `eyebrow`\|`title`\|`body`\|`caption`                     | `text` can't be blank. `eyebrow` is a small uppercase label. |
| `Check`      | **`title`**, **`signal`**, `detail`, `link`: {**`label`**, **`url`**}          | Something to tick off. Ticking it records `signal` for now. |
| `Gate`       | **`children`**, `eyebrow`, `locks`: {**`except`**: [app name]}                 | The "do this first" block. Needs at least one Check somewhere inside it. Can't be inside another Gate. With `locks`, other apps (except those listed) are locked while the gate is visible and any of its checks is open. |
| `Link`       | **`label`**, **`url`**                                                         | Opens an app (`hevy://`) or a web page (`https://…`). |
| `DotTracker` | **`habit`**, `label`, `showStreak`: bool                                       | Shows this month's dots. `habit` must be a key in `habits`. |
| `AppList`    | `apps`: `"mine"` or [{**`name`**, **`url`**}]                                  | Leaving `apps` out means `"mine"` (the list the user manages in the app). A given list can't be empty. |
| `Divider`    | none                                                                           | |
| `Spacer`     | none                                                                           | |

URLs need a scheme (`hevy://`, `https://…`, `mailto:…`) and can't contain spaces. `javascript:`, `file:` and `data:` URLs aren't allowed.

Limits per surface: at most 12 levels of nesting (the root counts as level 1) and at most 200 components.

### Conditions

A condition is used in two places: `visible` (on any component) and `countsWhen` (on a habit).

| Form                                  | True when                                              |
|---------------------------------------|--------------------------------------------------------|
| `"gym"`                               | short for `{"signal": "gym"}`                          |
| `{"signal": "gym"}`                   | the signal was ticked today                            |
| `{"between": ["17:00", "21:00"]}`     | the time now is from 17:00 up to (not including) 21:00; start must be before end |
| `{"days": ["mon", "wed", "fri"]}`     | today is one of these weekdays (at least one)          |
| `{"all": [ … ]}`                      | every condition in the list is true (at least one)     |
| `{"any": [ … ]}`                      | at least one condition in the list is true (at least one) |
| `{"not": … }`                         | the inner condition is false                           |

Each condition object has exactly one key. To combine conditions, use `all` or `any`.

To span midnight, use `any`: `{"any": [{"between": ["22:00", "24:00"]}, {"between": ["00:00", "02:00"]}]}`.

### Habits

```json
"habits": {
  "devo": { "countsWhen": "devo" },
  "gym":  { "name": "gym", "countsWhen": { "any": ["gym", "rest"] } }
}
```

A habit decides, for each day, whether that day counts. Its `countsWhen` must mention at least one signal, and it can only use signals, `all`, `any` and `not`. `between` and `days` aren't allowed, because a habit is judged per day from that day's signals.

### Example

```json
{
  "version": 1,
  "habits": {
    "devo": { "countsWhen": "devo" },
    "gym": { "countsWhen": { "any": ["gym", "rest"] } }
  },
  "surfaces": {
    "widget": {
      "type": "Column",
      "children": [
        {
          "type": "Gate",
          "id": "morning",
          "visible": { "all": [{ "between": ["05:00", "24:00"] }, { "not": "devo" }] },
          "eyebrow": "MORNING ROUTINE",
          "locks": { "except": ["bible"] },
          "children": [
            { "type": "Check", "title": "devo", "signal": "devo",
              "link": { "label": "open bible", "url": "youversion://" } }
          ]
        },
        { "type": "AppList", "apps": "mine" }
      ]
    },
    "home": {
      "type": "Column",
      "spacing": "large",
      "children": [
        { "type": "Text", "style": "eyebrow", "text": "THIS MONTH" },
        { "type": "DotTracker", "habit": "devo" },
        { "type": "DotTracker", "habit": "gym", "showStreak": true }
      ]
    }
  }
}
```

---

## How to fix a 422

1. Read every entry in `error.issues`. The relay reports all problems at once, not just the first.
2. Each `path` points into your JSON. Dots go into objects and `[n]` is a zero-based list index. For example, `surfaces.widget.children[1].signal` is the `signal` of the second child of the widget's root. Habit paths use the habit id: `habits.gym.countsWhen`. A path that ends at a component or condition (no field name) means the problem is with that whole component or condition.
3. Fix each issue using its `message`. Common ones:

| Message (shortened)                                  | Fix |
|------------------------------------------------------|-----|
| `This app understands version 1, got 2.`             | Set `"version": 1`. |
| `Add at least one surface (widget or home).`         | Add `surfaces.widget` and/or `surfaces.home`. |
| `Unknown component type "Carousel". Known types: …`  | Use one of the listed types. Names are case-sensitive. |
| `Required.` / `Expected a string.`                   | Add the field, or give it the right type. |
| `Signal "Gym Day" must be 1–40 lowercase letters…`   | Use an id like `gym-day`. |
| `The id "a" is already used at …`                    | Give each component a unique `id`, or leave `id` out. |
| `A Column needs at least one child.`                 | Add a child, or remove the Column. |
| `A Gate needs at least one Check…`                   | Put a Check inside the Gate. |
| `A Gate can't be inside another Gate.`               | Move the inner Gate out. |
| `No habit called "gym" in "habits".`                 | Add the habit, or point the DotTracker at an existing one. |
| `Habit rules can only use signals, all, any and not…` | Remove `between`/`days` from `countsWhen`. Put them in `visible` instead. |
| `"between" needs the start (21:00) before the end (17:00).` | Swap the times, or split a window that crosses midnight with `any`. |
| `A condition needs exactly one of: signal, between, …` | Each condition object has one key. Wrap several in `all` / `any`. |
| `"x" isn't a URL with a scheme…`                     | Use a full URL like `hevy://` or `https://…`. |
| `"javascript:" links aren't allowed.`                | Use an app or web URL. |
| `Nested too deeply; the limit is 12 levels.`         | Flatten the tree. |
| `Too many components (…); the limit is 200.`         | Simplify the surface. |

4. Check the fixed draft with `POST /v1/plan/validate`, then `PUT /v1/plan`.
