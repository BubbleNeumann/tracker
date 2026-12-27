# Development notes

See README.md for setup and checks. FastAPI serves vanilla JS, HTML and CSS from
`web/`. Restart after frontend edits because assets are fingerprinted in memory.
Register new public assets in `web_ui.FILES`. Keep the initial timer module
self-contained. Load project management, statistics and editors on demand.
Use textContent for user data. Browser API calls require `X-Tracker: web`.

## Data safety

`data/tracker.db` is the user's real database. Never use it for tests or previews.
Set `TRACKER_DB_PATH` and `TRACKER_SECRET_KEY_PATH` before importing the server.
The pytest suite handles this automatically.

## Timers and durations

- One running entry per project; multiple projects may run simultaneously.
- Pause/resume keeps one entry. Stopping while paused ends at `paused_at`.
- Duration is `(end or paused_at or server_now) - start - paused_seconds`.
- Use `helpers.entry_duration_seconds` in Python.
- Continuing an entry stops its project's current timer, then starts a new entry with the same title and tags.
- Preserve original timestamp strings when an edit leaves the time unchanged.
- The API's `X-Server-Time` corrects device clock drift. Web polls every ten seconds.

## Loading and refresh

- Show timer controls before history finishes. Fetch statistics only while visible.
- Keep web history pages grouped by complete local days. Discard responses from superseded requests.
- SQLite triggers advance the overview version on tracking changes. Preserve them in migrations.
  Only adopt a version after its data loads successfully. See [API details](docs/API.md).

## Persistence and API

Tags are unique per project; entry tags are stored in `entry_tags`.
Schema changes must cover both new databases and existing installations.
Keep the legacy migration/foreign-key repair code in `db.py`: old user databases
still require it. API credentials are stored as hashes; refresh credentials rotate.

## Verification

Run the README checks, including Chromium at phone and desktop widths.
Keep initial JS within 12 KB gzip and all scripts under 30 KB gzip.
