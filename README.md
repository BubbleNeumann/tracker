# Tracker

Self-hosted time tracking with FastAPI, SQLite and a responsive JavaScript client.
Timers keep running when the browser closes. Changes require a connection.

## Run locally

Use Python 3.12+ in a virtual environment. No frontend build is needed.

```sh
python -m pip install -r requirements.txt
python -m uvicorn main:app --host 127.0.0.1 --port 8000
```

Open http://127.0.0.1:8000. Restart after changing web assets.
Set both login variables and use HTTPS before exposing the app.

## Configuration and data

| Variable | Purpose |
| --- | --- |
| `TRACKER_USER`, `TRACKER_PASSWORD` | Enable login when both are set; otherwise the API is public. |
| `TRACKER_SECRET_KEY` | Key used to hash API credentials; generated in `data/secret.key` when unset. |
| `TRACKER_DB_PATH` | Optional database path; defaults to `data/tracker.db`. |
| `TRACKER_SECRET_KEY_PATH` | Optional generated-key path. |

Existing database migrations run at startup. Existing projects, tags, entries,
and paused timers are preserved. Tests use a temporary database and never touch
`data/tracker.db`. The API contract is in [docs/API.md](docs/API.md).

## Checks and deployment

```sh
python -m pip install -r requirements-dev.txt
python -m playwright install chromium --only-shell
python -m ruff check .
python -m ruff format --check .
python -m pytest -q
python tools/check_web.py
```

Pushing to master deploys after CI passes. See [cutover notes](docs/WEB_MIGRATION.md)
before the first deployment.
