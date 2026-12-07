import copy
import uuid

import pytest
from fastapi.testclient import TestClient

from db import get_conn
from main import app


@pytest.fixture
def client():
    conn = get_conn()
    conn.execute("DELETE FROM projects")
    conn.execute("DELETE FROM api_tokens")
    conn.execute("DELETE FROM login_security")
    conn.execute("DELETE FROM sync_receipts")
    conn.execute("INSERT INTO projects (id,name,color) VALUES (1,'Test','#7cff2e')")
    conn.commit()
    conn.close()
    with TestClient(app) as client:
        tokens = client.post(
            "/api/auth/login",
            json={"username": "mobile-user", "password": "mobile-password"},
        ).json()
        client.headers["Authorization"] = f"Bearer {tokens['access_token']}"
        yield client


def push(client, base, local, request_id=None):
    return client.post(
        "/api/sync",
        json={
            "request_id": request_id or str(uuid.uuid4()),
            "base": base,
            "local": local,
        },
    )


def entry(id=-1, title="Offline", project=1, tags=None):
    return {
        "id": id,
        "project_id": project,
        "title": title,
        "start_time": "2026-12-01T10:00:00Z",
        "end_time": "2026-12-01T11:00:00Z",
        "paused_at": None,
        "paused_seconds": 300.0,
        "tag_ids": tags or [],
    }


def test_offline_creates_ids_links_and_retry_without_duplicates(client):
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    local["projects"].append({"id": -1, "name": "Offline project", "color": "#ffffff"})
    local["tags"].append({"id": -2, "name": "Book", "project_id": -1, "color": None})
    local["entries"].append(entry(-3, project=-1, tags=[-2]))
    key = str(uuid.uuid4())
    response = push(client, base, local, key)
    assert response.status_code == 200, response.text
    result = response.json()
    assert result["status"] == "synced"
    new = result["snapshot"]["entries"][0]
    assert new["id"] > 0 and new["project_id"] > 0 and new["tag_ids"][0] > 0
    assert new["paused_seconds"] == 300
    assert push(client, base, local, key).json() == result
    assert len(client.get("/api/entries").json()) == 1
    local["entries"][0]["title"] = "Changed request"
    assert push(client, base, local, key).status_code == 409


def test_independent_web_changes_merge_and_same_entry_conflict_is_atomic(client):
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    local["entries"].append(entry())
    client.post("/api/projects", json={"name": "Web project"})
    result = push(client, base, local).json()
    assert result["status"] == "synced"
    assert len(result["snapshot"]["projects"]) == 2
    base = result["snapshot"]
    local = copy.deepcopy(base)
    local["entries"][0]["title"] = "Device edit"
    local["projects"][0]["name"] = "Must not partially save"
    client.put(f"/api/entries/{base['entries'][0]['id']}", json={"title": "Web edit"})
    response = push(client, base, local).json()
    assert response["status"] == "conflict"
    assert response["conflicts"][0]["local"]["title"] == "Device edit"
    assert response["conflicts"][0]["server"]["title"] == "Web edit"
    assert client.get("/api/projects").json()[0]["name"] != "Must not partially save"
    # Choosing the device version rebases only that record on the shown server version.
    base["entries"] = response["snapshot"]["entries"]
    assert push(client, base, local).json()["status"] == "synced"
    assert client.get("/api/entries").json()[0]["title"] == "Device edit"


def test_deleted_project_does_not_erase_new_server_entry(client):
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    local["projects"] = []
    client.post(
        "/api/entries",
        json={
            "title": "New web entry",
            "project_id": 1,
            "start_time": "2026-12-01T10:00:00Z",
            "end_time": "2026-12-01T11:00:00Z",
        },
    )
    response = push(client, base, local).json()
    assert response["status"] == "conflict"
    assert any(c["table"] == "projects" for c in response["conflicts"])
    assert len(client.get("/api/entries").json()) == 1


def test_two_running_timers_conflict_and_invalid_times_roll_back(client):
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    row = entry()
    row.update(end_time=None, paused_seconds=0)
    local["entries"] = [row]
    client.post("/api/timer/start", json={"title": "Web timer", "project_id": 1})
    assert push(client, base, local).json()["status"] == "conflict"
    assert len(client.get("/api/timer/running").json()) == 1
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    local["entries"].append(entry(-2))
    local["entries"][-1]["end_time"] = "invalid"
    assert push(client, base, local).status_code == 400
    assert len(client.get("/api/sync").json()["entries"]) == 1


def test_deletions_and_tag_changes_sync_without_resurrection(client):
    base = client.get("/api/sync").json()
    local = copy.deepcopy(base)
    local["tags"] = [{"id": -1, "project_id": 1, "name": "Old", "color": None}]
    local["entries"] = [entry(-2, tags=[-1])]
    base = push(client, base, local).json()["snapshot"]
    local = copy.deepcopy(base)
    local["tags"][0]["name"] = "Renamed"
    result = push(client, base, local).json()
    assert result["status"] == "synced"
    assert client.get("/api/entries").json()[0]["tags"] == ["Renamed"]
    base = result["snapshot"]
    local = copy.deepcopy(base)
    local["entries"] = []
    assert push(client, base, local).json()["snapshot"]["entries"] == []
    assert client.get("/api/entries").json() == []
