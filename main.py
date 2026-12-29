import os
import time
from contextlib import closing

from fastapi import FastAPI, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse

import auth
import web_ui
from db import get_conn, init_db
from routers import authentication, entries, projects, stats, tags, timer

app = FastAPI(title="Tracker")
init_db()


def authentication_required():
    return bool(os.environ.get("TRACKER_USER") and os.environ.get("TRACKER_PASSWORD"))


def check_api_access(request):
    with closing(get_conn()) as conn:
        ip = request.client.host if request.client else "unknown"
        fingerprint = auth.compute_fingerprint(
            request.headers.get("user-agent", ""),
            request.headers.get("accept-language", ""),
        )
        if auth.is_banned(conn, ip, fingerprint):
            return JSONResponse(status_code=403, content={"detail": "Forbidden"})
        if request.url.path in {
            "/api/auth/status",
            "/api/auth/login",
            "/api/auth/refresh",
        }:
            return None
        scheme, _, token = request.headers.get("authorization", "").partition(" ")
        if request.headers.get("x-tracker") == "web" and not scheme:
            scheme, token = "Bearer", request.cookies.get("tracker_access")
        if (
            scheme.lower() != "bearer"
            or not token
            or not auth.access_token_owner(conn, token)
        ):
            return JSONResponse(
                status_code=401, content={"detail": "Authentication required"}
            )


@app.middleware("http")
async def api_access(request: Request, call_next):
    is_api = request.url.path.startswith("/api/")
    required = is_api and authentication_required()
    response = None
    if required:
        response = await run_in_threadpool(check_api_access, request)
    if response is None:
        response = await call_next(request)
    response.headers["X-Server-Time"] = str(int(time.time() * 1000))
    if is_api:
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Tracker-Auth"] = "required" if required else "public"
    return response


@app.get("/api/auth/status")
def auth_status():
    return {"required": authentication_required()}


for router in (projects, tags, entries, timer, stats, authentication):
    app.include_router(router.router)


web_ui.install(app)
