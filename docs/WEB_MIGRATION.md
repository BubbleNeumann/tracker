# Web cutover

Before deploying, sync pending changes from every Android device against the
old server. The new server has no offline sync endpoint. Existing SQLite data
stays in place. Sign in again in the browser.

Deployments retain one previous asset version for open tabs. For a full
rollback restore the previous server commit and its matching web assets
(Flutter build for `02ea504`). Preserve the database and signing key.

Run `TRACKER_BENCHMARK=1 python -m pytest -qs tests/test_browser.py -k benchmark`.
The signed-in Chromium benchmark measures navigation to the first confirmed
timer frame with 10,000 entries at 10 Mbps and 80 ms latency. Local medians
over five runs were 284 ms cold and 180 ms warm, previously 3,429 and 694 ms.
