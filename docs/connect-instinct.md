# Connecting Instinct to ebb

This guide is a one-time setup. You'll deploy the relay, pair your phone, then give Instinct its key.

## 1. Deploy the relay

You need a Cloudflare account. Run these from `relay/`:

```sh
npm install
npx wrangler login
npx wrangler d1 create ebb-relay        # copy the printed database_id into wrangler.toml
npx wrangler d1 migrations apply ebb-relay --remote
npx wrangler deploy                     # prints the URL, e.g. https://ebb-relay.<you>.workers.dev
```

## 2. Put the relay URL in the app

The app doesn't ask for the relay URL; it's built in. Open `dumbphone/Info.plist` and set the `EbbRelayURL` key to the workers.dev URL from step 1, e.g. `https://ebb-relay.<you>.workers.dev`. Then rebuild and install the app. You only need to do this once.

## 3. Set the setup code

The setup code is what the phone uses to pair. It must be at least 32 characters.

```sh
openssl rand -base64 32                 # make a code; keep it somewhere safe for step 4
npx wrangler secret put SETUP_CODE      # paste the code when asked
```

## 4. Pair your phone

In ebb, open the **pair** screen and enter the setup code.

Only the first device can pair. After that, the code alone stops working.

- **To pair another device:** set `PAIRING_OPEN=true` on the Worker (Cloudflare dashboard → the Worker → Settings → Variables), pair the device, then remove the variable.
- **If you lose your phone:** revoke it from another paired device. Once no devices are left, pairing opens again. You can also set `PAIRING_OPEN=true`.

## 5. Make Instinct's key

In ebb's **settings**, tap **generate Instinct key** and copy it. The key is shown only once. Generating a new key turns off the old one, so you can also use this to reset Instinct's access.

## 6. Give Instinct what it needs

Paste these into Instinct:

1. **Base URL:** your Worker URL, e.g. `https://ebb-relay.<you>.workers.dev`
2. **Key:** the Instinct key from step 5. Instinct sends it as `Authorization: Bearer <key>`.
3. **API docs:** `docs/api.md` (the full guide). If Instinct can import tools from an OpenAPI spec, point it at `<base URL>/v1/openapi.json`. That URL needs no key and always matches the deployed relay.
4. **Instructions:** the block below.

### Suggested instructions for Instinct

```text
You manage my phone setup in ebb, a calm "dumbphone" app. You talk to the ebb relay at
<BASE URL> with the header "Authorization: Bearer <KEY>". The API and the document format
are described in docs/api.md (machine-readable: <BASE URL>/v1/openapi.json); follow it exactly.

Your job:
1. Design my plan: an ebb document (JSON) that says what my home-screen widget and the
   app's home page show, and which habits are tracked. Use only the components and
   conditions in docs/api.md.
2. Before storing a plan, always check it with POST /v1/plan/validate. If you get a 422,
   fix every entry in error.issues (see "How to fix a 422") and validate again. Only then
   store it with PUT /v1/plan.
3. To understand what I actually did, read my ticks with GET /v1/ticks?since=<UTC time>,
   following "nextCursor" until it is null. Ticks are UTC moments; work out days in my
   time zone. Ignore ticks with "deleted": true.
4. When I ask you to log something for me ("I went to the gym yesterday"), add a tick with
   POST /v1/ticks: a new random UUID, the signal id, and a UTC time inside that day in my
   time zone (local noon is safest). To undo one, DELETE /v1/ticks/<id>. Never reuse a
   tick id for a different signal or time.
5. Keep the widget calm: at most one or two Gates, few checks, short plain text, no
   clutter. Show things only when they matter (use "visible" with times and days). When
   in doubt, leave it out.

Tell me in one or two sentences what you changed and why, and what version the relay
returned.
```

## Checking it works

- In ebb, the sync status line shows the plan version and tick count.
- Ask Instinct to validate and store a small plan. The widget should update on its next refresh.
