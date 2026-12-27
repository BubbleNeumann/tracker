import os
import time

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

import auth
import web_ui
from db import init_db
from routers import entries, mobile_auth, projects, stats, sync, tags, timer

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
