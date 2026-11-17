# Running the movx team server

You don't need this to use movx. On its own the app runs on one phone with its own database, no sign-in
and nothing uploaded. Run a team server when several coaches should each have an account and their
deliveries should come together in one review queue.

The team server keeps accounts, each coach's squad and sessions, and the deliveries coaches choose to
upload. It is a FastAPI app (`backend/`) on PostgreSQL, behind Caddy, which gets and renews the HTTPS
certificate by itself.

The analysis still runs on the phone. Nothing leaves the phone until the coach uploads a delivery (the
button on the result, or the "Upload deliveries after analysis" switch in the account sheet). An upload
carries the result, the pose keypoints and the ~150 frames around the delivery, a few MB, never the
full video. Bowlers without recorded consent can't be uploaded.

## Where to run it

Phones only talk to an `https://` address, so the server needs a certificate. Three ways that work:

1. **A small VPS with a domain name** (any 2 GB Linux VPS). Follow the steps below as they are.
   This is the setup for real use.
2. **Your own laptop, for a demo.** Run the same stack with `MOVX_DOMAIN=:80` in `.env`, then give it an
   HTTPS address with Cloudflare Tunnel: `cloudflared tunnel --url http://localhost:80` prints an
   `https://<words>.trycloudflare.com` address to put in the app. That address changes every run unless
   you set up a named tunnel, and the laptop has to stay on.
3. **A managed host**, e.g. a Render web service built from `backend/Dockerfile` plus a Neon PostgreSQL
   database. Set the `MOVX_*` variables listed at the end, and attach a persistent disk at `/data/media`
   for the frames.

## First start on a VPS

You need Docker with the compose plugin, and ports 80 and 443 open.

1. Point a DNS record (e.g. `api.yourdomain.org`) at the server.
2. Get the code and fill in the settings:

   ```
   git clone https://github.com/talhashafi-04/movx-app.git && cd movx-app/deploy
   cp .env.example .env
   openssl rand -base64 48   # run twice: one value for POSTGRES_PASSWORD, one for MOVX_JWT_SECRET
   nano .env                 # MOVX_DOMAIN, POSTGRES_PASSWORD, MOVX_JWT_SECRET
   ```

3. Start it. Database migrations run on every start.

   ```
   docker compose up -d --build
   curl https://api.yourdomain.org/healthz     # {"status":"ok",...}
   ```

4. Make the first admin account (it asks for a password):

   ```
   docker compose exec api python -m movx_api.cli create-admin --email you@example.org --name "Your Name"
   ```

5. In the app, open the account menu, tap **Connect to a team server**, then **Change** next to the server
   address and enter `https://api.yourdomain.org`. A coach who already used movx on the phone keeps their
   squad and sessions; they move to the coach's account. To skip that step on every phone, build the APK
   with the address baked in (the app then opens on the sign-in screen):
   `flutter build apk --release --target-platform android-arm64 --dart-define=MOVX_API=https://api.yourdomain.org`

## Accounts

- A coach taps **New coach? Ask for an account** in the app. An admin approves the request on the
  **Accounts** tab. Until then the coach can't sign in.
- An admin can also **Add** a coach or another admin there. The app shows a temporary password once;
  the new user picks their own at first sign-in.
- Forgotten password: **Accounts → ⋮ → Reset password** gives a new temporary password.
- Someone leaves: **Disable access**. They are signed out on every phone at once; their data stays.

## Backups

`backup.sh` writes a database dump and a tarball of the frames, and keeps two weeks of them. Run it
nightly from cron and copy the folder off the machine:

```
0 3 * * * cd /path/to/movx-app/deploy && ./backup.sh /var/backups/movx
```

To restore into a running stack:

```
docker compose exec -T db pg_restore -U movx -d movx --clean --if-exists < movx-db-<stamp>.dump
docker compose exec -T api tar -C /data -xzf - < movx-media-<stamp>.tar.gz
```

## Updating

```
git pull && docker compose up -d --build
```

## What the server does for security

- HTTPS only, with HSTS. The API container isn't reachable except through Caddy.
- Passwords are hashed with Argon2. Access tokens last 15 minutes. Refresh tokens last 30 days, change on
  every use, and are stored hashed; reusing an old one signs that account out everywhere.
- Sign-in is limited to 10 tries a minute per account (and 30 per address).
- Every request checks the account is still active, so disabling or resetting takes effect at once.
- Coaches only ever see their own bowlers, sessions and deliveries. Admins can read everything; only
  the coach who recorded a delivery can change it.
- Uploads, reviews, account changes and settings changes go into an audit log (Overview → Recent
  activity in the app, or `GET /api/v1/admin/audit`).
- The interactive API docs are off in production. Set `MOVX_ENVIRONMENT=development` to see them at `/docs`.

## Running the API without Docker

For development, with SQLite by default:

```
cd backend
python -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
alembic upgrade head
MOVX_ADMIN_PASSWORD=some-password python -m movx_api.cli create-admin --email you@example.org --name You
uvicorn movx_api.main:app --reload
pytest        # MOVX_TEST_DATABASE_URL=postgresql+psycopg://... runs the tests on PostgreSQL
```

Settings, all from the environment (or `backend/.env`):

| Variable | Default | |
|---|---|---|
| `MOVX_DATABASE_URL` | `sqlite:///./movx.db` | e.g. `postgresql+psycopg://user:pass@host:5432/movx` |
| `MOVX_JWT_SECRET` | dev value | required in production, 16+ characters |
| `MOVX_ENVIRONMENT` | `development` | `production` hides `/docs` and refuses the dev secret |
| `MOVX_MEDIA_DIR` | `./media` | where delivery frames are stored |
| `MOVX_ACCESS_TOKEN_MINUTES` | 15 | |
| `MOVX_REFRESH_TOKEN_DAYS` | 30 | |
| `MOVX_MAX_FRAMES_UPLOAD_MB` | 80 | largest frames upload |
| `MOVX_LOGIN_ATTEMPTS_PER_MINUTE` | 10 | |
| `MOVX_CORS_ORIGINS` | `[]` | JSON list, only for a web build on another origin |

The rate limiter lives in memory, so run one API process (the Docker image does).
