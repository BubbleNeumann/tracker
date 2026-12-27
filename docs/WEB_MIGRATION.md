# Tracker web migration

Replace Flutter web with vanilla JavaScript, HTML and CSS served by FastAPI.
Preserve the current design, SQLite data and timer semantics.

## Success criteria

- Target **12 KB gzip** of JavaScript at startup and **under 30 KB gzip** across
  all modules. Count each shipped script separately, including inline code and
  dependencies. Report CSS, fonts, images and API traffic separately.
- Measure navigation to the first usable, server-confirmed timer. The previous
  signed-in Chromium benchmark at 10 Mbps and 80 ms latency with 10,000 entries
  took 3.43 s cold and 694 ms warm. Aim for 343 ms cold. Report warm results
  independently since a fresh server round trip alone exceeds the 69 ms goal.
- Use isolated databases and signing keys. Review each stage for performance,
  security and layout on narrow phones and desktops before committing.

## Stages

1. **Baseline and rollback.** Capture reference screens and browser tests for the
   current workflows. Add a repeatable cold and warm benchmark and CI size check.
   Serve a separate preview during development with one active client per page.
2. **Fast timer.** Deliver essential styles, authentication and timer controls.
   Add a compact authenticated read for the selected project, falling back to
   the first ordered project, plus its current timer and revision. Avoid fetching
   the project list, full history or statistics at startup. Preserve clock
   correction, pause/resume, multiple running projects and cross-tab token
   rotation. Test reload, expired sessions and duplicate submissions.
3. **History and editing.** Load recent entries after controls are usable.
   Page by complete local days. Keep ten-second revision checks and reject stale
   responses. Load editors on demand. Verify manual entries, unchanged timestamps,
   continue, deletion, tags and project switches during pending requests.
4. **Projects and statistics.** Fetch the full list and import project management
   when the dropdown opens. Preserve drag order, editing and all-project views.
   Import charts and fetch combined statistics only on opening Statistics.
   Test network requests, totals, calendar boundaries and keyboard/touch controls.
5. **Cutover.** Compare release builds under identical conditions. Test login,
   logout, multiple tabs, offline failures and safe rendering of user text.
   Switch the default route and deployment to fingerprinted static assets once
   parity passes. Keep private responses out of caches. Verify rollback using
   the previous release before removing Flutter web artifacts.
6. **Cleanup.** Remove Flutter web packaging, bootstrap, renderer, browser-only
   Dart code and obsolete CI steps. Update setup, API and contributor docs.
   Retire Android and its sync endpoints after a final device sync. Keep shared
   authentication, migrations, data, artwork and licenses. Roll back to 02ea504
   with its matching Flutter build if necessary.
