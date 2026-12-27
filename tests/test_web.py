import re

from fastapi.testclient import TestClient

from main import app


def test_public_shell_and_versioned_assets():
    with TestClient(app) as client:
        page = client.get("/", follow_redirects=False)
        assert page.status_code == 200
        assert page.headers["cache-control"] == "no-cache"
        scripts = re.findall(r'<script[^>]+src="([^"]+)"', page.text)
        assert len(scripts) == page.text.count("<script") == 1
        assert re.fullmatch(r"/assets/[0-9a-f]{20}/main.js", scripts[0])
        asset = client.get(scripts[0])
        assert asset.status_code == 200
        assert "immutable" in asset.headers["cache-control"]
        assert client.get("/api/projects").status_code == 401


def test_web_session_requires_custom_header_and_rotates_cookies():
    with TestClient(app, base_url="https://testserver") as client:
        headers = {"x-tracker": "web"}
        login = client.post(
            "/api/auth/login",
            headers=headers,
            json={"username": "mobile-user", "password": "mobile-password"},
        )
        assert login.status_code == 204
        assert all(
            "HttpOnly" in h and "Secure" in h
            for h in login.headers.get_list("set-cookie")
        )
        assert client.get("/api/projects/current").status_code == 401
        result = client.get("/api/projects/current", headers=headers)
        assert result.headers["cache-control"] == "no-store"
        assert set(result.json()) == {"version", "project", "tags", "running"}
        old = client.cookies["tracker_refresh"]
        client.cookies.delete("tracker_access")
        assert client.post("/api/auth/refresh", headers=headers).status_code == 204
        assert old != client.cookies["tracker_refresh"]
        assert client.post("/api/auth/logout", headers=headers).status_code == 204
        assert client.get("/api/projects/current", headers=headers).status_code == 401


def test_previous_release_and_rollback(tmp_path, monkeypatch):
    from zipfile import ZipFile

    from fastapi import FastAPI

    import web_ui

    previous = tmp_path / "old.zip"
    monkeypatch.setattr(web_ui, "PREVIOUS", previous)
    old = {name: (web_ui.ROOT / name).read_bytes() for name in web_ui.FILES}
    old["projects.js"] = b"// prior version"
    with ZipFile(previous, "w") as archive:
        for name, data in old.items():
            archive.writestr(name, data)
    server = FastAPI()
    web_ui.install(server)
    with TestClient(server) as client:
        url = f"/assets/{web_ui.fingerprint(old)}/projects.js"
        assert client.get(url).content == old["projects.js"]
        assert web_ui.fingerprint(old) not in client.get("/").text
    for name, data in old.items():
        path = tmp_path / name
        path.parent.mkdir(exist_ok=True)
        path.write_bytes(data)
    monkeypatch.setattr(web_ui, "ROOT", tmp_path)
    rollback = FastAPI()
    web_ui.install(rollback)
    with TestClient(rollback) as client:
        assert web_ui.fingerprint(old) in client.get("/").text
        assert client.get(url).content == old["projects.js"]
