import mimetypes
import os
import re
import time
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.middleware.gzip import GZipMiddleware

import auth
import web_ui
from db import init_db
from routers import entries, mobile_auth, projects, stats, sync, tags, timer

mimetypes.add_type("application/javascript", ".js")
mimetypes.add_type("application/wasm", ".wasm")
app = FastAPI(title="Tracker")
init_db()


def authentication_required():
    return bool(os.environ.get("TRACKER_USER") and os.environ.get("TRACKER_PASSWORD"))


@app.middleware("http")
async def api_access(request: Request, call_next):
    response = None
    if request.url.path.startswith("/api/") and authentication_required():
        ip = request.client.host if request.client else "unknown"
        fingerprint = auth.compute_fingerprint(
            request.headers.get("user-agent", ""),
            request.headers.get("accept-language", ""),
        )
        if auth.is_banned(ip, fingerprint):
            response = JSONResponse(status_code=403, content={"detail": "Forbidden"})
        elif request.url.path not in {
            "/api/auth/status",
            "/api/auth/login",
            "/api/auth/refresh",
        }:
            scheme, _, token = request.headers.get("authorization", "").partition(" ")
            if request.headers.get("x-tracker") == "web" and not scheme:
                scheme, token = "Bearer", request.cookies.get("tracker_access")
            if (
                scheme.lower() != "bearer"
                or not token
                or not auth.verify_api_access_token(token)
            ):
                response = JSONResponse(
                    status_code=401, content={"detail": "Authentication required"}
                )
    if response is None:
        response = await call_next(request)
    response.headers["X-Server-Time"] = str(int(time.time() * 1000))
    if request.url.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Tracker-Auth"] = (
            "required" if authentication_required() else "public"
        )
    return response


@app.get("/api/auth/status")
def auth_status():
    return {"required": authentication_required()}


for router in (projects, tags, entries, timer, stats, mobile_auth, sync):
    app.include_router(router.router)


web_ui.install(app)


class FlutterFiles(StaticFiles):
    async def get_response(self, path, scope):
        response = await super().get_response(path, scope)
        immutable = re.fullmatch(r"main\.[a-f0-9]{64}\.js", path)
        response.headers["Cache-Control"] = (
            "public, max-age=31536000, immutable" if immutable else "no-cache"
        )
        return response


# Build once with `cd mobile && flutter build web`. API routes must precede
# this mount so the Flutter shell can load before a user has logged in.
WEB_DIR = Path(
    os.environ.get(
        "TRACKER_WEB_DIR", Path(__file__).parent / "mobile" / "build" / "web"
    )
)
if (WEB_DIR / "index.html").is_file():
    app.mount(
        "/",
        GZipMiddleware(
            FlutterFiles(directory=WEB_DIR, html=True),
            minimum_size=2048,
            compresslevel=4,
        ),
        name="flutter",
    )
else:

    @app.get("/")
    def frontend_not_built():
        return JSONResponse(
            status_code=503,
            content={
                "detail": "Build the frontend with: cd mobile && flutter build web"
            },
        )
