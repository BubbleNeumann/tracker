"""Snapshot public assets at startup so a checkout cannot change immutable URLs."""

from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile

from fastapi import FastAPI, HTTPException, Response
from fastapi.responses import HTMLResponse
from starlette.middleware.gzip import GZipMiddleware

ROOT = Path(__file__).parent / "web"
PREVIOUS = ROOT.parent / ".previous-web.zip"
TYPES = {
    ".js": "application/javascript",
    ".css": "text/css",
    ".png": "image/png",
    ".webp": "image/webp",
}
FILES = {
    "index.html",
    "main.js",
    "style.css",
    "history.js",
    "editors.js",
    "projects.js",
    "stats.js",
    "assets/bush_left.webp",
    "assets/bush_right.webp",
    "assets/favicon.png",
}


def fingerprint(files):
    digest = sha256()
    for name in sorted(files):
        digest.update(name.encode())
        digest.update(sha256(files[name]).digest())
    return digest.hexdigest()[:20]


def install(app):
    current = {name: (ROOT / name).read_bytes() for name in FILES}
    version = fingerprint(current)
    releases = {version: current}
    if PREVIOUS.exists():
        with ZipFile(PREVIOUS) as archive:
            previous = {
                name: archive.read(name) for name in FILES if name in archive.namelist()
            }
        releases[fingerprint(previous)] = previous
    html = current["index.html"].decode().replace("/VERSION/", f"/{version}/")

    @app.get("/", include_in_schema=False)
    def home():
        return HTMLResponse(
            html,
            headers={
                "Cache-Control": "no-cache",
                "Content-Security-Policy": "default-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'",
            },
        )

    assets = FastAPI(openapi_url=None)

    @assets.get("/{release}/{name:path}")
    def asset(release: str, name: str):
        data = releases.get(release, {}).get(name)
        media = TYPES.get(Path(name).suffix)
        if data is None or not media:
            raise HTTPException(404)
        return Response(
            data,
            media_type=media,
            headers={
                "Cache-Control": "public, max-age=31536000, immutable",
                "X-Content-Type-Options": "nosniff",
            },
        )

    app.mount("/assets", GZipMiddleware(assets, minimum_size=500, compresslevel=6))
