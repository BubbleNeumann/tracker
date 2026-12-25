# Flutter client

This directory contains the shared Android and browser frontend. Setup, builds,
configuration, and deployment are documented in the [root README](../README.md).

- `main.dart`: theme, startup, and login
- `tracker_page.dart`: project selection, timers, entries, polling, and lifecycle refresh
- `entry_card.dart`: entry presentation, with edit/continue/delete callbacks
- `editors.dart`: project, tag, and entry forms
- `statistics_view.dart`: totals, activity chart, and calendar
- `api_client.dart`: typed API calls, server time, errors, and token refresh
- `app_session.dart`, `token_store.dart`, `session_lock*.dart`: authentication and cross-tab refresh coordination
- `models.dart`, `widgets.dart`: data models and shared display helpers
- `offline_client.dart`, `offline_data.dart`: Android local operations, statistics,
  persisted upload batches, conflict choices, and sync scheduling
- `offline_storage*.dart`: atomic private-file storage on Android
- `sync_status.dart`: compact sync status and conflict/sign-in dialog

Android downloads its initial snapshot after sign-in, then works from disk. Every
edit is flushed before success is reported. Temporary IDs are remapped after sync;
an interrupted upload retains the same request ID on restart. Edits made during
network requests stay local and keep their original comparison baseline. Cached
access remains available offline if server credentials expire; reauthentication
only gates sync. The web client continues using the existing online API.

CI runs `test/offline_server_test.dart` against a disposable server. To run it
locally, install the backend development dependencies, run `flutter pub get`
in `mobile`, then run `python -m tools.run_offline_test` from the repository root.

To run the test manually, start
a **disposable** backend on `127.0.0.1:8878` with `TRACKER_DB_PATH` and
`TRACKER_SECRET_KEY_PATH` pointing at test-only files, `TRACKER_USER=offline-test-user`,
and `TRACKER_PASSWORD=offline-test-password`. Then run:

```sh
flutter test test/offline_server_test.dart --dart-define=OFFLINE_TEST_SERVER=true --dart-define=API_BASE_URL=http://127.0.0.1:8878
```

Never point this test at the real Tracker database. It creates and deletes data.

Credentials use Android secure storage and encrypted browser storage on HTTPS
or localhost. Those browser tabs share a saved session and serialize token
rotation through the Web Locks API. Remote HTTP uses local storage so login also
survives reopening the site there. This stores session tokens, never the password;
HTTP cannot provide encrypted browser storage or encrypted transport. Use HTTPS
for those protections. Only browsers that block storage entirely use a temporary
session. Logout removes the saved session.

The interface follows the original dark web design. Bundled Selawik provides a
portable approximation of its Windows Segoe UI body text; Cousine supplies the
monospaced durations. Both fonts include their SIL Open Font License in
`assets/fonts/`. Project management, manual entries, refresh, and logout are in
the project-name menu. Tap an entry to edit it.
