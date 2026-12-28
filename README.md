# Runners API

Phase 1 Phoenix JSON API for a local on-demand errand platform. Requesters post tasks. Nearby runners accept them and move the task through a fixed status lifecycle. Live location uses Phoenix Channels.

Payments, wallets, and mobile-money APIs are intentionally out of scope.

The Flutter client lives in the sibling folder `../runners_app`. This repository is the backend only, so Gigalixir can build it from `main`.

## Backend

Requirements:

- Elixir 1.20 / Erlang OTP 29 (already pinned in `.tool-versions`)
- PostgreSQL
- Redis or Valkey on `localhost:6379`

The API connects as `postgres` / `postgres` on `localhost:5432`. Locations are stored as latitude and longitude, so a plain PostgreSQL database is enough.

```bash
mix setup
mix phx.server
```

The API listens on `http://localhost:4000`. `mix setup` migrates `runners_dev` and seeds three users.

If you would rather use the bundled PostgreSQL container, start it and point the app at port 5433:

```bash
docker compose up -d
PGPORT=5433 mix setup
mix phx.server
```

`mix setup` creates `runners_dev`, runs migrations, and seeds three users:

| Phone | Password | Role | Name |
| --- | --- | --- | --- |
| 971000001 | password123 | requester | Amina Banda |
| 971000002 | password123 | runner | Joseph Phiri |
| 971000003 | password123 | admin | Platform Admin |

The API stores those numbers as `+260971000001`, `+260971000002`, and `+260971000003`.

### Authentication

Register and log in with a phone number and password. Enter the local number, such as `971234567` or `0971234567`. The API prefixes `+260` and stores the E.164 form. Passwords are hashed with bcrypt.

```bash
curl -s -X POST http://localhost:4000/api/auth/login \
  -H 'content-type: application/json' \
  -d '{"phone_number":"971000001","password":"password123"}'
```

Send the token as `Authorization: Bearer <token>`.

### HTTP API

| Method | Path | Purpose |
| --- | --- | --- |
| POST | `/api/auth/register` | Register a requester or runner |
| POST | `/api/auth/login` | Exchange a phone number and password for a JWT |
| GET | `/api/auth/me` | Current user |
| PATCH | `/api/runners/me/status` | `{"is_online": true}` |
| POST | `/api/runners/me/location` | `{"lat": -15.3875, "lng": 28.3228}` every 10 seconds |
| POST | `/api/runners/me/locations` | `{"pings": [{"lat", "lng", "recorded_at", "task_id"}]}` queued offline, up to 500 |
| GET | `/api/runners/nearby?lat=&lng=&radius_in_meters=` | Online runners inside the radius |
| GET, POST | `/api/tasks` | List or create tasks |
| GET, PATCH, DELETE | `/api/tasks/:id` | Read, edit, or delete a posted task |
| POST | `/api/tasks/:id/accept` | First runner to accept locks the task |
| POST | `/api/tasks/:id/status` | `assigned → runner_arrived → in_progress → completed` |
| POST | `/api/tasks/:id/cancel` | Cancel from any non-terminal status |
| GET | `/api/tasks/:id/media/:kind` | `dropoff_photo` or `voice_note`, for participants and admins |
| GET | `/api/tasks/:id/contact` | The other participant with a masked phone number |
| GET, POST | `/api/tasks/:id/messages` | Private chat between requester and runner |
| POST | `/api/tasks/:id/proofs/:kind` | Runner photo proof: `proof_pickup`, `proof_receipt`, `proof_dropoff` |
| GET | `/api/tasks/:id/handover` | The requester's 4-digit handover code |
| POST | `/api/tasks/:id/handover/reset` | Issue a new handover code |
| POST, DELETE | `/api/tasks/:id/share` | Create or revoke a live tracking link |
| GET | `/track/:token`, `/api/share/:token` | Public live tracking page and its data |
| GET, PATCH | `/api/tasks/:id/recipient` | The requester's SMS or WhatsApp recipient and update history |
| GET, POST | `/api/runners/me/verification` | Runner verification status and submission |
| POST | `/api/runners/me/sos` | Raise an SOS alert |
| GET | `/api/admin/verifications` | Verification queue |
| GET | `/api/admin/verifications/:id` | Verification details with the NRC number |
| GET | `/api/admin/verifications/:id/documents/:kind` | `nrc_front`, `nrc_back`, or `selfie` |
| POST | `/api/admin/verifications/:id/review` | `{"status": "approved"}` or `rejected` with a `reason` |
| GET | `/api/admin/sos` | SOS alerts |
| POST | `/api/admin/sos/:id/resolve` | Resolve an SOS alert |

Errors use one envelope:

```json
{"error": {"code": "NOT_FOUND", "message": "Task does not exist"}}
```

Validation errors add a `details` object keyed by field.

Runners list their assigned tasks by default. `GET /api/tasks?status=posted` is the open board. Creating a task broadcasts `task_posted` to online runners within 5 km of the pickup point (or the dropoff point when pickup coordinates are absent).

Tasks accept optional `pickup_landmark` and `dropoff_landmark` notes. `dropoff_photo` and `voice_note` take `{"data": "<base64>"}` (plus `duration_seconds` for voice notes), up to 2 MB each; `null` removes one. A voice note can replace the typed `description`.

Location pings are written to Redis immediately (`runner:location:<user_id>`, 120 second TTL). Latitude and longitude are updated on the first ping and then every 30 seconds, so nearby search stays current without a database write on every GPS tick.

### Trust and safety

- Starting an errand needs `proof_pickup`, plus `proof_receipt` for `store_pickup`. Completing it needs `proof_dropoff` and the requester's `handover_pin`. Five wrong codes lock the code until the requester resets it.
- Runners need an approved verification before going online or accepting errands. NRC numbers and images are encrypted with AES-256-GCM. Set `IDENTITY_ENCRYPTION_KEY` before the first submission; without it the key is derived from `SECRET_KEY_BASE`. Changing the key makes stored documents unreadable.
- Shared tracking links last up to 12 hours and end with the errand.

### Weak connections

- Tasks accept optional `recipient_name`, `recipient_phone` (a Zambian number), and `recipient_channel` (`sms` or `whatsapp`). The recipient gets a message at each status change with a `/track/:token` link. The `in_progress` message includes the handover code. The link keeps working for an hour after the errand ends, without the runner's location.
- SMS goes through Africa's Talking when `AT_USERNAME` and `AT_API_KEY` are set (`AT_SENDER_ID` is optional), otherwise through Twilio with `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, and `TWILIO_SMS_FROM`. WhatsApp uses the same Twilio account with `TWILIO_WHATSAPP_FROM`. Twilio may require an approved WhatsApp template for messages the business starts.
- Without a provider, updates are recorded as `manual` and the requester sends them from their own phone.
- `PUBLIC_URL` overrides the base of links in messages.
- `POST /api/tasks/:id/status` with `"replay": true` succeeds when that change was already applied, so a queued change can be retried safely. Re-sending the same proof photo is also safe.
- Queued GPS pings up to 24 hours old are stored as the errand's trail. The newest one updates the runner's live position.

### Channels

Connect to `ws://localhost:4000/socket/websocket?token=<jwt>`.

- `task_dispatch:<user_id>` — that user only. Events: `task_posted`, `task_updated`, `chat_message`, `incoming_call`, `call_ended`.
- `task_contact:<task_id>` — the requester and the assigned runner. Carries `chat_message` and WebRTC call signaling. Set `TURN_URL`, `TURN_USERNAME`, and `TURN_CREDENTIAL` to relay calls on restrictive networks.
- `task_tracking:<task_id>` — the requester, the assigned runner, or an admin. While the task is `in_progress`, the runner pushes `location` with `lat` and `lng`. Everyone else on the topic receives `runner_location`.

## Flutter app

The client lives in `../runners_app` and was created with Very Good CLI. It targets Android and iOS. Development talks to the local API at `http://Abdur-rahmaan.local:4000` on Android and `http://127.0.0.1:4000` otherwise. An Android emulator needs `--dart-define=API_BASE_URL=http://10.0.2.2:4000`.

Sign in with a seeded phone number and `password123`. A requester posts an errand; a runner goes online, accepts it, and advances `assigned → runner arrived → in progress → completed`. Live tracking uses the Phoenix channel `task_tracking:<task_id>`.

The map draws streets from OpenStreetMap. The phone needs a normal internet connection for the tiles. Pickup is teal, dropoff is copper, and a live runner is rose.

```bash
cd ../runners_app
flutter run --flavor development --target lib/main_development.dart
```

## Browser clients and CORS

Another web app can call the API from the browser. The API answers preflight `OPTIONS` requests and allows the `Authorization` and `Content-Type` headers.

By default every browser origin is allowed, which suits a bearer-token API. To limit that, set `CORS_ORIGINS` to a comma-separated list, for example `https://app.example.com,https://admin.example.com`. The same list is used for the live socket origin check.

## Gigalixir

Push this repository's `main` branch. Gigalixir builds the Elixir release from the repo root.

```bash
git push gigalixir main
```

Gigalixir keeps its own deploy history. Do not pull that remote into `main`. If the remote rejects the push because the histories differ, replace the remote branch:

```bash
git push --force-with-lease gigalixir main
```

The app needs `SECRET_KEY_BASE`, `GUARDIAN_SECRET_KEY`, `PHX_HOST`, and `DATABASE_URL`. `REDIS_URL` is optional. Nearby search uses latitude and longitude, so the free Gigalixir database can run these migrations.

## Tests

```bash
mix test
```
