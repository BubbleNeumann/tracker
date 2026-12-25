# Tracker

A self-hosted time tracker with one Flutter frontend for Android and the browser,
backed by FastAPI and the existing SQLite database. The dark theme, lime and pink
accents, project colors, and decorative artwork are shared across both platforms.

## Features

- One timer per project, with several projects running simultaneously
- Pause/resume within a single entry; paused time excluded from durations and statistics
- Continue any past entry with the same title and tags, stopping that project's current timer first
- Create, rename, recolor, and delete projects and project-scoped tags
- Drag the handle beside a project in the dropdown to reorder it. The order syncs across devices.
- Edit entry titles, projects, tags, and timestamps; add manual entries and confirm deletions
- Entries grouped by local day, with daily totals
- Project-filtered or combined statistics, tag totals, 30-day activity chart, and calendar heatmap
- Optional login, failed-attempt banning, secure token storage, refresh, and logout
- Server-clock correction; web refreshes every ten seconds
- Android works offline after its first sign-in and data download, including timers,
  projects, tags, edits, deletions, and statistics
- Automatic Android sync every five minutes while open, with manual sync and
  explicit device/server conflict choices

Closing either client does not stop timers. Android saves changes immediately in
its private application storage and syncs them with the server. It can reopen
offline, including with a paused or running timer. The web app remains online-only.

Deploy the updated backend before installing the offline APK: Android needs
`/api/sync` for its initial download. Tap the **Synced / Not synced** indicator next
to the project selector to sync now, see the last sync time, or resolve conflicts.
Sync also runs on opening/resuming; a failed connection retries every 30 seconds
while open. No background service runs while the app is closed.

Conflicting device and server versions are retained until you choose. Independent
changes merge automatically. Deleting a project includes its entries and tags;
conflicting deletion choices say so. If two devices start timers in the same
project, stop one or choose a version before syncing. Unsynced changes prevent
logout so they cannot be accidentally abandoned. If login expires, you can keep
working offline and sign in from the sync dialog. Uninstalling the app or clearing
its Android storage removes its unsynced data.

## Run the browser app

Install Python 3.12+ and Flutter (validated with 3.50.0), then:

```sh
pip install -r requirements.txt
cd mobile
flutter pub get
flutter build web --no-web-resources-cdn
cd ..
python -m uvicorn main:app --host 127.0.0.1 --port 8000
```

Open http://localhost:8000. FastAPI serves `mobile/build/web` and the JSON API
from the same origin; no separate web server or CORS configuration is needed.
Rebuild after frontend changes. Login persists on both HTTP and HTTPS; HTTPS
protects transport and enables encrypted browser credential storage. The old HTML/JavaScript client and cookie
login are replaced by Flutter; existing browser users log in once again.

## Run on Android

Install the Android SDK and use an emulator or connected device:

```sh
cd mobile
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

`10.0.2.2` reaches the host computer from the Android emulator. A physical phone
needs the reachable HTTPS address of your server:

```sh
flutter build apk --release --dart-define=API_BASE_URL=https://your-tracker.example
```

The APK is written to `mobile/build/app/outputs/flutter-apk/app-release.apk`.
The included release configuration uses the local debug key for personal test
installs. Configure your own Android signing key before distributing a release.
HTTP is permitted only in debug builds. No background service is needed: timers
are stored on the server and restored when the app returns to the foreground.

## Configuration and data

| Variable | Purpose |
| --- | --- |
| `TRACKER_USER`, `TRACKER_PASSWORD` | Enable login when both are set; otherwise the API is public. |
| `TRACKER_SECRET_KEY` | Key used to hash API credentials; generated in `data/secret.key` when unset. |
| `TRACKER_DB_PATH` | Optional database path; defaults to `data/tracker.db`. |
| `TRACKER_SECRET_KEY_PATH` | Optional generated-key path. |
| `TRACKER_WEB_DIR` | Optional compiled Flutter Web directory. |

`API_BASE_URL` is a Flutter build-time define. Web defaults to its own origin;
Android defaults to the development emulator address. Production web builds
should use the default same-origin API.

Existing database migrations run at startup. Existing projects, tags, entries,
and paused timers are preserved. Tests use a temporary database and never touch
`data/tracker.db`. The API contract is in [docs/API.md](docs/API.md).

## Checks and deployment

```sh
pip install -r requirements-dev.txt
python -m ruff check .
python -m ruff format --check .
python -m pytest -q
cd mobile
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build web --no-web-resources-cdn
flutter build apk --debug
```

The GitHub workflow tests Python and Flutter, builds the browser frontend, and
on pushes to `master` uploads it to the existing server before restarting Tracker.
It uses the existing `SERVER_HOST`, `SERVER_USER`, and `SSH_PRIVATE_KEY` secrets.
No deployment happens until changes are pushed.

Deployments are serialized and use the exact commit tested by that workflow,
including after a force-push. Before updating, the server saves its previous commit
under `deploy-backup/<run-id>-<attempt>`. Local edits to tracked files stop deployment;
untracked runtime data, credentials, and the virtual environment are preserved.

Use `python -m ruff format .` and `dart format lib test` (inside `mobile`)
to apply the formatting used by CI. Local SDKs, caches, credentials, signing
keys, and build outputs are ignored; keep `mobile/pubspec.lock` tracked.

## Layout

- `main.py`, `auth.py`, `db.py`, `models.py`, `helpers.py`: server and persistence
- `routers/`: authentication, projects, tags, entries, timer, and statistics API
- `mobile/lib/`: shared Flutter app, API client, editors, and statistics
- `mobile/assets/`: original artwork
- `mobile/android/`, `mobile/web/`: platform configuration
- `tests/`, `mobile/test/`: API and Flutter regression tests
