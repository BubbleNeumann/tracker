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
