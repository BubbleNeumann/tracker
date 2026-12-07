# Development notes

See README.md for setup and checks. The frontend is Flutter for Android and web;
there is no separate JavaScript client. Keep shared UI behavior in `mobile/lib`.

## Data safety

`data/tracker.db` is the user's real database. Never use it for tests or previews.
Set `TRACKER_DB_PATH` and `TRACKER_SECRET_KEY_PATH` before importing the server.
The pytest suite handles this automatically.

## Timers and durations

- One running entry per project; multiple projects may run simultaneously.
- Pause/resume keeps one entry. Stopping while paused ends at `paused_at`.
- Duration is `(end or paused_at or server_now) - start - paused_seconds`.
- Use `helpers.entry_duration_seconds` in Python and `Entry.durationSeconds` in Dart.
- Continuing an entry stops its project's current timer, then starts a new entry with the same title and tags.
- Preserve original timestamp strings when an edit leaves the time unchanged.
- The API's `X-Server-Time` corrects device clock drift. Web polls every ten seconds.
  Android reads local storage, syncs every five minutes while open and on resume,
  and retries offline connections every thirty seconds.

## Persistence and API

Tags are unique per project; entry tags are stored in `entry_tags`.
Schema changes must cover both new databases and existing installations.
Keep the legacy migration/foreign-key repair code in `db.py`: old user databases
still require it. API credentials are stored as hashes; refresh credentials rotate.

Android offline state uses atomic private-file replacement, with an immutable
pending sync batch persisted before upload. `/api/sync` does a transactional
three-way merge against the last acknowledged snapshot; sync receipts prevent
duplicate creates after a lost response. Preserve original comparison baselines
for edits during an in-flight sync. Never silently choose a conflicting version.

## Verification

Run `python -m pytest -q`, then `flutter analyze` and `flutter test` inside `mobile`.
Build both web and Android after shared-client changes. Use a separate database
for browser checks. Inspect narrow layouts as well as desktop layouts.
