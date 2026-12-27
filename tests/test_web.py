import re

from fastapi.testclient import TestClient

from main import app


def test_public_shell_and_versioned_assets():
    with TestClient(app) as client:
        page = client.get("/preview", follow_redirects=False)
        assert page.status_code == 200
        assert page.headers["cache-control"] == "no-cache"
        scripts = re.findall(r'<script[^>]+src="([^"]+)"', page.text)
        assert len(scripts) == page.text.count("<script") == 1
        assert re.fullmatch(r"/assets/[0-9a-f]{20}/main.js", scripts[0])
        asset = client.get(scripts[0])
        assert asset.status_code == 200
        assert "immutable" in asset.headers["cache-control"]
        assert client.get("/api/projects").status_code == 401
