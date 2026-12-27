import pytest
from fastapi.testclient import TestClient

import auth
from db import get_conn
from helpers import entry_duration_seconds
from main import app


@pytest.fixture(autouse=True)
def reset_database():
    conn = get_conn()
    conn.execute("DELETE FROM api_tokens")
    conn.execute("DELETE FROM login_security")
    conn.execute("DELETE FROM projects")
    conn.execute(
        "INSERT INTO projects (id, name, color) VALUES (1, 'Test Project', '#7cff2e')"
    )
    conn.commit()
    conn.close()


@pytest.fixture
def client():
    with TestClient(app) as test_client:
        yield test_client


def mobile_login(client):
    response = client.post(
        "/api/auth/login",
        json={"username": "mobile-user", "password": "mobile-password"},
    )
    assert response.status_code == 200
    tokens = response.json()
    assert tokens["token_type"] == "bearer"
    assert tokens["expires_in"] == auth.API_ACCESS_TOKEN_MAX_AGE
    return tokens


def bearer(tokens):
    return {"Authorization": f"Bearer {tokens['access_token']}"}


def test_mobile_client_can_log_in_and_use_protected_api(client):
    assert client.get("/api/projects").status_code == 401

    tokens = mobile_login(client)
    response = client.get("/api/projects", headers=bearer(tokens))

    assert response.status_code == 200
    assert response.json() == [{"id": 1, "name": "Test Project", "color": "#7cff2e"}]


def test_refresh_rotates_credentials_and_logout_revokes_them(client):
    original = mobile_login(client)
    refreshed = client.post(
        "/api/auth/refresh", json={"refresh_token": original["refresh_token"]}
    )
    assert refreshed.status_code == 200
    replacement = refreshed.json()
    assert replacement["access_token"] != original["access_token"]

    # A rotated access token and a reused refresh credential are both invalid.
    assert client.get("/api/projects", headers=bearer(original)).status_code == 401
    assert (
        client.post(
            "/api/auth/refresh", json={"refresh_token": original["refresh_token"]}
        ).status_code
        == 401
    )

    assert (
        client.post("/api/auth/logout", headers=bearer(replacement)).status_code == 204
    )
    assert client.get("/api/projects", headers=bearer(replacement)).status_code == 401


def test_public_auth_status_and_web_shell(client):
    assert client.get("/api/auth/status").json() == {"required": True}
    response = client.get("/", follow_redirects=False)
    # A fresh checkout reports the missing build; a built deployment serves Flutter.
    assert response.status_code in (200, 503)


def test_auth_disabled_allows_the_same_client_without_tokens(client, monkeypatch):
    monkeypatch.delenv("TRACKER_PASSWORD")
    assert client.get("/api/auth/status").json() == {"required": False}
    assert client.get("/api/projects").status_code == 200
    assert (
        client.post(
            "/api/auth/login", json={"username": "", "password": ""}
        ).status_code
        == 409
    )


def test_timer_rules_and_paused_duration_remain_server_authoritative(client):
    tokens = mobile_login(client)
    headers = bearer(tokens)

    started = client.post(
        "/api/timer/start",
        json={"title": "Focus", "project_id": 1, "tags": ["flutter"]},
        headers=headers,
    )
    assert started.status_code == 200
    assert (
        client.post(
            "/api/timer/start",
            json={"title": "Duplicate", "project_id": 1},
            headers=headers,
        ).status_code
        == 400
    )

    paused = client.post("/api/timer/pause?project_id=1", headers=headers)
    assert paused.status_code == 200
    assert paused.json()["paused_at"] is not None
    stopped = client.post("/api/timer/stop?project_id=1", headers=headers)
    assert stopped.status_code == 200
    assert stopped.json()["end_time"] == paused.json()["paused_at"]
    assert stopped.json()["paused_at"] is None

    conn = get_conn()
    conn.execute(
        """
        INSERT INTO entries (title, start_time, end_time, project_id, paused_seconds)
        VALUES ('Paused', '2026-11-24T10:00:00+03:00', '2026-11-24T11:00:00+03:00', 1, 900)
        """
    )
    entry_id = conn.execute("SELECT last_insert_rowid() AS id").fetchone()["id"]
    row = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    conn.commit()
    conn.close()
    assert entry_duration_seconds(row) == 2700

    # Editing it down to a span no longer than its recorded pause is rejected.
    response = client.put(
        f"/api/entries/{entry_id}",
        json={"end_time": "2026-11-24T10:15:00+03:00"},
        headers=headers,
    )
    assert response.status_code == 400


def test_failed_login_ban_and_server_clock(client):
    body = {"username": "mobile-user", "password": "wrong"}
    first = client.post("/api/auth/login", json=body)
    assert first.status_code == 401
    assert first.json()["detail"] == "Invalid username or password"
    assert int(first.headers["x-server-time"]) > 0
    assert first.headers["cache-control"] == "no-store"
    assert client.post("/api/auth/login", json=body).status_code == 403
    assert client.get("/api/projects").status_code == 403


def test_project_tag_entry_and_statistics_lifecycle(client):
    headers = bearer(mobile_login(client))
    project = client.post(
        "/api/projects", headers=headers, json={"name": "Second", "color": "#4a9eff"}
    ).json()
    pid = project["id"]
    assert (
        client.put(
            f"/api/projects/{pid}",
            headers=headers,
            json={"name": "Renamed", "color": "#ff2e6d"},
        ).json()["name"]
        == "Renamed"
    )
    tag = client.post(
        "/api/tags", headers=headers, json={"name": "Planning", "project_id": pid}
    ).json()
    assert (
        client.put(
            f"/api/tags/{tag['id']}", headers=headers, json={"color": "#4a9eff"}
        ).json()["color"]
        == "#4a9eff"
    )
    entry = client.post(
        "/api/entries",
        headers=headers,
        json={
            "title": "Work",
            "project_id": pid,
            "tags": ["Planning"],
            "start_time": "2026-11-24T10:00:37+03:00",
            "end_time": "2026-11-24T11:00:37+03:00",
        },
    ).json()
    eid = entry["id"]
    edited = client.put(
        f"/api/entries/{eid}", headers=headers, json={"title": "Edited"}
    ).json()
    assert edited["start_time"] == entry["start_time"]
    assert edited["end_time"] == entry["end_time"]
    assert (
        client.get(f"/api/stats?project_id={pid}", headers=headers).json()[
            "total_seconds"
        ]
        == 3600
    )
    assert client.get(f"/api/stats/daily?project_id={pid}", headers=headers).json() == [
        {"date": "2026-11-24", "seconds": 3600}
    ]
    assert (
        client.get(f"/api/stats/by-tag?project_id={pid}", headers=headers).json()[0][
            "tag"
        ]
        == "Planning"
    )
    client.put(
        f"/api/tags/{tag['id']}", headers=headers, json={"name": "Review", "color": ""}
    )
    assert client.get(f"/api/entries?project_id={pid}", headers=headers).json()[0][
        "tags"
    ] == ["Review"]
    # Moving an entry recreates its selected tags within the destination project.
    moved = client.put(
        f"/api/entries/{eid}",
        headers=headers,
        json={"project_id": 1, "tags": ["Review"]},
    ).json()
    assert moved["project_id"] == 1 and moved["tags"] == ["Review"]
    assert client.delete(f"/api/tags/{tag['id']}", headers=headers).status_code == 200
    assert client.delete(f"/api/projects/{pid}", headers=headers).status_code == 200
    assert len(client.get("/api/entries?project_id=1", headers=headers).json()) == 1
    assert client.delete(f"/api/entries/{eid}", headers=headers).status_code == 200
    assert client.get("/api/stats", headers=headers).json()["sessions"] == 0


def test_simultaneous_timers_resume_and_continue(client):
    headers = bearer(mobile_login(client))
    pid = client.post("/api/projects", headers=headers, json={"name": "Other"}).json()[
        "id"
    ]
    first = client.post(
        "/api/timer/start",
        headers=headers,
        json={"title": "One", "project_id": 1, "tags": ["Focus"]},
    ).json()
    client.post(
        "/api/timer/start", headers=headers, json={"title": "Two", "project_id": pid}
    )
    assert len(client.get("/api/timer/running", headers=headers).json()) == 2
    client.post("/api/timer/pause?project_id=1", headers=headers)
    # Deterministic pause duration, independent of how fast the test executes.
    conn = get_conn()
    conn.execute(
        "UPDATE entries SET start_time = '2026-11-24T10:00:00+00:00', paused_at = '2026-11-24T10:05:00+00:00' WHERE id = ?",
        (first["id"],),
    )
    conn.commit()
    conn.close()
    resumed = client.post("/api/timer/resume?project_id=1", headers=headers).json()
    assert resumed["id"] == first["id"] and resumed["paused_at"] is None
    assert resumed["paused_seconds"] > 0
    stopped = client.post("/api/timer/stop?project_id=1", headers=headers).json()
    continued = client.post(
        "/api/timer/start",
        headers=headers,
        json={"title": stopped["title"], "project_id": 1, "tags": stopped["tags"]},
    ).json()
    assert continued["id"] != stopped["id"] and continued["tags"] == ["Focus"]
    assert len(client.get("/api/timer/running", headers=headers).json()) == 2


def test_migration_preserves_existing_entries_and_tags(client):
    from db import init_db

    headers = bearer(mobile_login(client))
    started = client.post(
        "/api/timer/start",
        headers=headers,
        json={"title": "Preserved", "project_id": 1, "tags": ["Existing"]},
    )
    assert started.status_code == 200
    paused = client.post("/api/timer/pause?project_id=1", headers=headers)
    assert paused.status_code == 200
    assert paused.json()["paused_at"] is not None
    conn = get_conn()
    fixture = conn.execute(
        "SELECT e.paused_at, t.name FROM entries e "
        "JOIN entry_tags et ON et.entry_id = e.id "
        "JOIN tags t ON t.id = et.tag_id WHERE e.id = ?",
        (started.json()["id"],),
    ).fetchall()
    assert [tuple(row) for row in fixture] == [(paused.json()["paused_at"], "Existing")]
    before = {
        table: [tuple(row) for row in conn.execute(f"SELECT * FROM {table}")]
        for table in ("projects", "entries", "tags", "entry_tags")
    }
    # Model the pre-Flutter schema: its tracking tables exist, token storage does not.
    conn.execute("DROP TABLE api_tokens")
    conn.commit()
    conn.close()
    init_db()
    init_db()
    conn = get_conn()
    after = {
        table: [tuple(row) for row in conn.execute(f"SELECT * FROM {table}")]
        for table in before
    }
    assert after == before
    assert conn.execute("SELECT COUNT(*) FROM api_tokens").fetchone()[0] == 0
    conn.close()


def test_history_cursor_handles_ties_offsets_and_auth(client):
    assert client.get("/api/entries?limit=2").status_code == 401
    headers = bearer(mobile_login(client))
    conn = get_conn()
    conn.executemany(
        "INSERT INTO entries(id, title, start_time, end_time, project_id) "
        "VALUES (?, 'Test', ?, '2026-03-03T10:00:00Z', 1)",
        [
            (1, "2026-03-01T10:00:00Z"),
            (2, "2026-03-01T10:00:00Z"),
            (3, "2026-03-01T11:00:00+03:00"),
        ],
    )
    conn.commit()
    conn.close()
    params = {"project_id": 1, "limit": 1}
    for expected in [2, 1, 3]:
        page = client.get("/api/entries", params=params, headers=headers).json()[
            "entries"
        ]
        assert [row["id"] for row in page] == [expected]
        params.update(before=page[0]["start_time"], before_id=expected)
    assert (
        client.get("/api/entries", params=params, headers=headers).json()["entries"]
        == []
    )
    assert client.get("/api/entries?limit=102", headers=headers).status_code == 422


def test_versioned_web_bundle(tmp_path):
    from main import FlutterFiles, GZipMiddleware
    from tools.version_web import version_web

    script = tmp_path / "main.dart.js"
    script.write_text("test" * 1000)
    bootstrap = tmp_path / "flutter_bootstrap.js"
    bootstrap.write_text('"main.dart.js"')
    version_web(tmp_path)
    from fastapi import FastAPI

    site = FastAPI()
    site.mount("/", GZipMiddleware(FlutterFiles(directory=tmp_path)))
    with TestClient(site) as web:
        assert web.get("/flutter_bootstrap.js").headers["cache-control"] == "no-cache"
        asset = web.get("/" + bootstrap.read_text().strip('"'))
        assert "immutable" in asset.headers["cache-control"]
        assert asset.headers["content-encoding"] == "gzip"
        assert asset.text == "test" * 1000


def test_overview_revisions_and_combined_statistics(client):
    url = "/api/projects?overview=true"
    assert client.get(url).status_code == 401
    headers = bearer(mobile_login(client))
    initial = client.get(url, headers=headers).json()
    assert initial["running"] == []
    poll = f"{url}&since={initial['version']}"
    assert client.get(poll, headers=headers).json() == {"unchanged": True}
    conn = get_conn()
    conn.execute("UPDATE projects SET name='Rolled back'")
    conn.rollback()
    conn.close()
    assert client.get(poll, headers=headers).json() == {"unchanged": True}
    response = client.post(
        "/api/entries",
        headers=headers,
        json={
            "title": "Test",
            "project_id": 1,
            "tags": ["B", "A"],
            "start_time": "2026-03-01T10:00:00Z",
            "end_time": "2026-03-01T11:00:00Z",
        },
    )
    assert response.status_code == 200
    updated = client.get(poll, headers=headers).json()
    assert updated["version"] > initial["version"]
    stats = client.get("/api/stats?details=true", headers=headers).json()
    assert stats["sessions"] == 1
    assert stats["total_seconds"] == 3600
    assert stats["longest_label"] == "A"
    assert stats["daily"] == [{"date": "2026-03-01", "seconds": 3600}]
    assert [row["seconds"] for row in stats["by_tag"]] == [3600, 3600]


def test_overview_invalidates_on_tag_rename_and_timer_pause(client):
    headers = bearer(mobile_login(client))

    def overview(since=None):
        params = {"overview": True}
        if since is not None:
            params["since"] = since
        response = client.get("/api/projects", params=params, headers=headers)
        assert response.status_code == 200
        return response.json()

    started = client.post(
        "/api/timer/start",
        headers=headers,
        json={"project_id": 1, "title": "Work", "tags": ["Original"]},
    )
    assert started.status_code == 200
    initial = overview()
    assert initial["running"] == [started.json()]
    assert initial["running"][0]["paused_at"] is None
    assert overview(initial["version"]) == {"unchanged": True}

    tag = client.get("/api/tags?project_id=1", headers=headers).json()[0]
    renamed = client.put(
        f"/api/tags/{tag['id']}", headers=headers, json={"name": "Renamed"}
    )
    assert renamed.status_code == 200
    updated = overview(initial["version"])
    assert updated["version"] > initial["version"]
    assert updated["running"] == [{**started.json(), "tags": ["Renamed"]}]
    assert overview(updated["version"]) == {"unchanged": True}

    paused = client.post("/api/timer/pause?project_id=1", headers=headers)
    assert paused.status_code == 200
    assert paused.json()["paused_at"] is not None
    latest = overview(updated["version"])
    assert latest["version"] > updated["version"]
    assert latest["running"] == [paused.json()]
    assert overview(latest["version"]) == {"unchanged": True}


def test_project_order_is_atomic_and_invalidates_overview(client):
    url = "/api/projects/order"
    assert client.put(url, json={}).status_code == 401
    headers = bearer(mobile_login(client))
    created = client.post(
        "/api/projects", headers=headers, json={"name": "Alpha"}
    ).json()
    before = client.get("/api/projects?overview=true", headers=headers).json()
    ids = [row["id"] for row in before["projects"]]
    assert ids == [created["id"], 1]
    poll = f"/api/projects?overview=true&since={before['version']}"
    for invalid in [[1], [1, 1], [1, -2]]:
        response = client.put(
            url, headers=headers, json={"previous": ids, "ordered": invalid}
        )
        assert response.status_code == 400
        assert client.get(poll, headers=headers).json() == {"unchanged": True}
    payload = {"previous": ids, "ordered": ids[::-1]}
    assert client.put(url, headers=headers, json=payload).status_code == 200
    assert (
        client.get(poll, headers=headers).json()["projects"] == before["projects"][::-1]
    )
    assert client.put(url, headers=headers, json=payload).status_code == 409
    client.post("/api/projects", headers=headers, json={"name": "AAA"})
    client.put("/api/projects/1", headers=headers, json={"name": "Zulu"})
    assert [p["name"] for p in client.get("/api/projects", headers=headers).json()] == [
        "Zulu",
        "Alpha",
        "AAA",
    ]


def test_concurrent_starts_create_one_timer(client):
    from concurrent.futures import ThreadPoolExecutor

    headers = bearer(mobile_login(client))

    def start(_):
        return client.post(
            "/api/timer/start",
            headers=headers,
            json={"project_id": 1, "title": "Focus"},
        ).status_code

    with ThreadPoolExecutor(max_workers=4) as pool:
        assert sorted(pool.map(start, range(4))) == [200, 400, 400, 400]
    assert len(client.get("/api/timer/running", headers=headers).json()) == 1


def test_continue_checks_source_and_expected_timer(client):
    headers = bearer(mobile_login(client))
    saved = client.post(
        "/api/entries",
        headers=headers,
        json={
            "project_id": 1,
            "title": "Source",
            "start_time": "2026-03-01T10:00:00Z",
            "end_time": "2026-03-01T11:00:00Z",
        },
    ).json()
    path = f"/api/entries/{saved['id']}/continue"
    assert client.post(path, headers=headers, json={"project_id": 2}).status_code == 409
    active = client.post(path, headers=headers, json={"project_id": 1}).json()
    assert client.post(path, headers=headers, json={"project_id": 1}).status_code == 409
    assert client.get("/api/timer/running", headers=headers).json() == [active]


def test_local_statistics_day(client):
    headers = bearer(mobile_login(client))
    client.post(
        "/api/entries",
        headers=headers,
        json={
            "project_id": 1,
            "title": "Late",
            "start_time": "2026-03-01T23:30:00Z",
            "end_time": "2026-03-02T00:30:00Z",
        },
    )
    path = "/api/stats?details=true&timezone="
    assert client.get(path + "Europe/Moscow", headers=headers).json()["daily"] == [
        {"date": "2026-03-02", "seconds": 3600}
    ]
    assert client.get(path + "America/New_York", headers=headers).json()["daily"] == [
        {"date": "2026-03-01", "seconds": 3600}
    ]
    assert client.get(path + "invalid", headers=headers).status_code == 422
