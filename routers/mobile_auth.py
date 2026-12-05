import os
import secrets

from fastapi import APIRouter, Header, HTTPException, Request, Response

import auth
from models import ApiLogin, ApiRefresh

router = APIRouter(prefix="/api/auth", tags=["mobile authentication"])


def _configured_credentials() -> tuple[str, str]:
    username = os.environ.get("TRACKER_USER")
    password = os.environ.get("TRACKER_PASSWORD")
    if not username or not password:
        raise HTTPException(409, "Authentication is disabled; the API is public")
    return username, password


def _bearer_token(authorization: str | None) -> str:
    if not authorization:
        raise HTTPException(401, "Bearer token required")
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(401, "Bearer token required")
    return token


@router.post("/login")
def login(
    payload: ApiLogin,
    request: Request,
    user_agent: str = Header(default=""),
    accept_language: str = Header(default=""),
):
    username, password = _configured_credentials()
    fingerprint = auth.compute_fingerprint(user_agent, accept_language)
    # The middleware performs the ban lookup before this handler is reached.
    if not (
        secrets.compare_digest(payload.username, username)
        and secrets.compare_digest(payload.password, password)
    ):
        ip = request.client.host if request.client else "unknown"
        if auth.record_failed_attempt(ip, fingerprint):
            raise HTTPException(403, "Forbidden")
        raise HTTPException(401, "Invalid username or password")
    ip = request.client.host if request.client else "unknown"
    auth.reset_attempts(ip)
    return auth.issue_api_tokens(username)


@router.post("/refresh")
def refresh(payload: ApiRefresh):
    _configured_credentials()
    tokens = auth.refresh_api_tokens(payload.refresh_token)
    if not tokens:
        raise HTTPException(401, "Invalid, expired, or previously used refresh token")
    return tokens


@router.post("/logout", status_code=204)
def logout(authorization: str | None = Header(default=None)):
    _configured_credentials()
    auth.revoke_api_access_token(_bearer_token(authorization))
    return Response(status_code=204)
