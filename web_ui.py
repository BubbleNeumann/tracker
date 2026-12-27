"""Serve one content-addressed module tree, with no build-time dependencies."""

from hashlib import sha256
from pathlib import Path

from fastapi import HTTPException
from fastapi.responses import HTMLResponse
from fastapi.staticfiles import StaticFiles
from starlette.middleware.gzip import GZipMiddleware

ROOT = Path(__file__).parent / "web"
digest = sha256()
for path in sorted(ROOT.rglob("*")):
    if path.is_file():
        digest.update(path.relative_to(ROOT).as_posix().encode())
        digest.update(sha256(path.read_bytes()).digest())
VERSION = digest.hexdigest()[:20]
HTML = (ROOT / "index.html").read_text().replace("/VERSION/", f"/{VERSION}/")


class Assets(StaticFiles):
    async def get_response(self, path, scope):
        if path not in {
            "main.js",
            "style.css",
            "history.js",
            "editors.js",
            "projects.js",
            "stats.js",
            "assets/bush_left.webp",
            "assets/bush_right.webp",
            "assets/favicon.png",
        }:
            raise HTTPException(404)
        response = await super().get_response(path, scope)
        response.headers["Cache-Control"] = "public, max-age=31536000, immutable"
        response.headers["X-Content-Type-Options"] = "nosniff"
        return response


def install(app):
    @app.get("/preview", include_in_schema=False)
    def home():
        return HTMLResponse(
            HTML,
            headers={
                "Cache-Control": "no-cache",
                "Content-Security-Policy": "default-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'",
            },
        )

    app.mount(
        f"/assets/{VERSION}",
        GZipMiddleware(Assets(directory=ROOT), minimum_size=500, compresslevel=6),
    )
