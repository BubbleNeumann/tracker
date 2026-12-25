# Tracker API

The Flutter client talks to the existing FastAPI server over JSON. All timestamps
are ISO 8601 strings with a UTC offset. All API responses include
`X-Server-Time` (Unix milliseconds), which clients should use to correct live
timer displays for device-clock drift.

When `TRACKER_USER` and `TRACKER_PASSWORD` are configured, every endpoint
except `GET /api/auth/status`, `POST /api/auth/login`, and `POST /api/auth/refresh`
requires `Authorization: Bearer <access_token>`. API
authentication failures return JSON `401`, never an HTML redirect. If auth is
not configured, the application is public and mobile auth endpoints return
`409`.

Errors have the shape `{"detail": "human-readable message"}`. Apart from the
errors called out below, malformed request JSON or fields return FastAPI's
`422` validation response, and database-backed resources can return `404`.

## Android offline sync

`GET /api/sync` returns a consistent snapshot with `projects`, `tags`, and
`entries` arrays. Unlike the UI entry representation, entries contain sorted
`tag_ids`; tags include `project_id`. Running and completed entries are included.

`POST /api/sync` accepts `request_id`, `base` (the last acknowledged snapshot),
and `local` (the edited snapshot). New device records use negative integer IDs.
It compares records with current server data in one transaction. Non-overlapping
changes merge; competing edits, dependent deletions, duplicate names, or two
running timers in one project return `status: conflict`, `snapshot`, and
`conflicts` without applying any writes. Each record conflict includes `table`, `id`,
`reason`, `base`, `local`, and `server` versions.

Project snapshots include nullable `sort_order`. Concurrent reorders return a
single `project_order` conflict (ID 0). Compare the device and server project
lists and resolve the complete order independently of names and colors.

Success returns `status: synced`, the resulting `snapshot`, and `id_map` keyed
by table and temporary ID. Persist the complete request before sending and reuse
its ID and payload after a lost response. Reusing an ID with different data is
rejected. Receipts store the ID mapping; a delayed retry returns the latest server
snapshot without reapplying the original changes. Never generate a fresh ID for
an uncertain upload. Record times are supplied by the device, preserving the
actual offline start/stop and pause durations.

To resolve a conflict, keep the chosen local value (or adopt the server value),
set only that record's baseline to the shown server version, and send a new
request. New server edits still conflict. Project deletion choices also reconcile
the corresponding children. Changes made while a request is in flight must retain
their pre-request baseline, so downloading a newer server version cannot silently
overwrite either side.

## Authentication endpoints

### `GET /api/auth/status`

Returns `{"required": true}` when login is configured, otherwise
`{"required": false}`. Online clients use this before restoring a session;
initialized Android clients can restore locally without a connection.
The Flutter Web shell is public; data endpoints enforce authentication.

### `POST /api/auth/login`

Request:

```json
{"username":"dana","password":"correct horse battery staple"}
```

Success (`200`):

```json
{"access_token":"…","refresh_token":"…","token_type":"bearer","expires_in":3600,"access_expires_at":1795532400}
```

Store both opaque tokens in Android secure storage or encrypted browser storage
(HTTPS/localhost required). Send the access token
on normal calls. Invalid credentials return `401`; a banned client returns
`403`.

### `POST /api/auth/refresh`

Request: `{"refresh_token":"…"}`. It returns the same payload as login.
Refresh tokens are single-use: a successful refresh revokes the old access and
refresh credentials. An invalid, expired, or reused refresh token returns
`401`.

### `POST /api/auth/logout`

Send the current access token in `Authorization: Bearer …`. Returns `204` and
revokes it (and its paired refresh token). The client must also delete its local
tokens. Missing/malformed bearer credentials return `401`.

## Projects

| Method and path | Request body | Success | Important errors |
| --- | --- | --- | --- |
| `GET /api/projects` | — | `200` `[ {"id":1,"name":"Client","color":"#7cff2e"} ]` | — |
| `POST /api/projects` | `{"name":"Client","color":"#7cff2e"}` | `200` project object | `400` blank/duplicate name |
| `PUT /api/projects/order` | `{"previous":[1,2],"ordered":[2,1]}` | `200` `{"ok":true}` | `400` invalid permutation, `409` stale order |
| `PUT /api/projects/{project_id}` | `{"name":"Renamed","color":"#112233"}`; either field is optional | `200` project object | `400` blank/duplicate name; `404` missing project |
| `DELETE /api/projects/{project_id}` | — | `200` `{"ok":true}` | — |

Deleting a project cascades to its entries and tags.

## Tags

| Method and path | Request body / query | Success | Important errors |
| --- | --- | --- | --- |
| `GET /api/tags?project_id=1` | required query parameter | `200` `[ {"id":2,"name":"meeting","color":null} ]` | — |
| `POST /api/tags` | `{"name":"meeting","project_id":1}` | `200` tag object | `400` blank name |
| `PUT /api/tags/{tag_id}` | `{"name":"review","color":"#ffaa00"}`; set color to `""` to clear it | `200` tag object | `400` blank/duplicate name; `404` missing tag |
| `DELETE /api/tags/{tag_id}` | — | `200` `{"ok":true}` | — |

Tag names are unique inside a project, not globally.

## Entries

An entry object has this shape:

```json
{"id":7,"title":"Plan migration","start_time":"2026-11-24T10:00:00+03:00","end_time":"2026-11-24T11:00:00+03:00","project_id":1,"paused_at":null,"paused_seconds":0,"tags":["planning"]}
```

| Method and path | Request body / query | Success | Important errors |
| --- | --- | --- | --- |
| `GET /api/entries` | optional `project_id` query | `200` completed entry array, newest first | — |
| `POST /api/entries` | `{"title":"Plan migration","project_id":1,"start_time":"2026-11-24T10:00:00+03:00","end_time":"2026-11-24T11:00:00+03:00","tags":["planning"]}` | `200` entry object | `400` invalid ordering/time |
| `PUT /api/entries/{entry_id}` | any of `title`, `project_id`, `start_time`, `end_time`, `tags` | `200` entry object | `400` invalid time or span no longer than paused time; `404` missing entry |
| `DELETE /api/entries/{entry_id}` | — | `200` `{"ok":true}` | — |

`tags` is an array of names. Missing tags are created for the entry's project.
A blank title is stored as `Untitled` when creating manual entries. An entry's
tracked duration is always `(end − start) − paused_seconds`.

## Timers

Timer calls return the entry object above. A running timer has `end_time: null`;
a paused one additionally has a non-null `paused_at`.

| Method and path | Request body / query | Success | Important errors |
| --- | --- | --- | --- |
| `GET /api/timer/current?project_id=1` | required query | `200` running entry or `null` | — |
| `GET /api/timer/running` | — | `200` running-entry array | — |
| `POST /api/timer/start` | `{"title":"Implementation","project_id":1,"tags":["flutter"]}` | `200` running entry | `400` another timer is already running for project |
| `POST /api/timer/pause?project_id=1` | required query | `200` paused entry | `400` no timer / already paused |
| `POST /api/timer/resume?project_id=1` | required query | `200` running entry | `400` no timer / not paused |
| `POST /api/timer/stop?project_id=1` | required query | `200` completed entry | `400` no running timer |

There may be one running timer per project, but multiple projects may run at
once. Pausing does not create a new entry. Stopping a paused timer sets its end
time to `paused_at`, so its trailing pause is excluded.

## Statistics

All statistics endpoints accept `project_id=all` (the default) or a numeric
project id and only include completed entries.

| Method and path | Success example |
| --- | --- |
| `GET /api/stats?project_id=all` | `{"total_seconds":5400,"total_hours":1.5,"sessions":2,"longest_seconds":3600,"longest_label":"Plan migration"}` |
| `GET /api/stats/daily?project_id=1` | `[ {"date":"2026-11-24","seconds":5400} ]` |
| `GET /api/stats/by-tag?project_id=1` | `[ {"tag":"planning","project_id":1,"project_name":"Client","project_color":"#7cff2e","seconds":3600} ]` |

All totals use the same paused-time exclusion as entries and timers.
