import hashlib
import hmac
import os
import secrets
import time
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path

from db import get_conn

MAX_FAILED_ATTEMPTS = 2
API_ACCESS_TOKEN_MAX_AGE = 60 * 60  # one hour
API_REFRESH_TOKEN_MAX_AGE = 30 * 24 * 60 * 60  # 30 days

SECRET_KEY_PATH = Path(
    os.environ.get(
        "TRACKER_SECRET_KEY_PATH", Path(__file__).parent / "data" / "secret.key"
    )
)


def _load_secret_key() -> bytes:
    env_key = os.environ.get("TRACKER_SECRET_KEY")
    if env_key:
        return env_key.encode("utf-8")

    SECRET_KEY_PATH.parent.mkdir(parents=True, exist_ok=True)
    if SECRET_KEY_PATH.exists():
        return SECRET_KEY_PATH.read_bytes()

    key = os.urandom(32)
    SECRET_KEY_PATH.write_bytes(key)
    return key


SECRET_KEY = _load_secret_key()


def _api_token_hash(token: str) -> str:
    """Hash opaque API credentials before they are persisted.

    API credentials are high-entropy random values, but HMAC additionally
    prevents a database copy from being used to test candidate token values.
    """
    return hmac.new(SECRET_KEY, token.encode("utf-8"), hashlib.sha256).hexdigest()


def issue_api_tokens(username: str) -> dict:
    """Create a short-lived access token and a one-time refresh token."""
    now = int(time.time())
    access_token = secrets.token_urlsafe(32)
    refresh_token = secrets.token_urlsafe(48)
    access_expires_at = now + API_ACCESS_TOKEN_MAX_AGE
    refresh_expires_at = now + API_REFRESH_TOKEN_MAX_AGE

    conn = get_conn()
    conn.execute(
        """
        INSERT INTO api_tokens (
            username, access_token_hash, refresh_token_hash,
            access_expires_at, refresh_expires_at
        ) VALUES (?, ?, ?, ?, ?)
        """,
        (
            username,
            _api_token_hash(access_token),
            _api_token_hash(refresh_token),
            access_expires_at,
            refresh_expires_at,
        ),
    )
    conn.commit()
    conn.close()
    return {
        "access_token": access_token,
        "refresh_token": refresh_token,
        "token_type": "bearer",
        "expires_in": API_ACCESS_TOKEN_MAX_AGE,
        "access_expires_at": access_expires_at,
    }


def verify_api_access_token(token: str) -> str | None:
    with closing(get_conn()) as conn:
        return access_token_owner(conn, token)


def access_token_owner(conn, token):
    row = conn.execute(
        """
        SELECT username FROM api_tokens
        WHERE access_token_hash = ? AND revoked_at IS NULL AND access_expires_at > ?
        """,
        (_api_token_hash(token), int(time.time())),
    ).fetchone()
    return row["username"] if row else None


def refresh_api_tokens(refresh_token: str) -> dict | None:
    """Rotate a refresh token. Reuse of an old refresh token is rejected."""
    conn = get_conn()
    row = conn.execute(
        """
        SELECT id, username FROM api_tokens
        WHERE refresh_token_hash = ? AND revoked_at IS NULL AND refresh_expires_at > ?
        """,
        (_api_token_hash(refresh_token), int(time.time())),
    ).fetchone()
    if not row:
        conn.close()
        return None
    revoked = conn.execute(
        "UPDATE api_tokens SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL",
        (datetime.now(timezone.utc).isoformat(timespec="seconds"), row["id"]),
    )
    if revoked.rowcount != 1:
        conn.close()
        return None
    conn.commit()
    conn.close()
    return issue_api_tokens(row["username"])


def revoke_api_access_token(token: str) -> None:
    conn = get_conn()
    conn.execute(
        "UPDATE api_tokens SET revoked_at = ? WHERE access_token_hash = ? AND revoked_at IS NULL",
        (
            datetime.now(timezone.utc).isoformat(timespec="seconds"),
            _api_token_hash(token),
        ),
    )
    conn.commit()
    conn.close()


def compute_fingerprint(user_agent: str, accept_language: str) -> str:
    """A lightweight, header-based stand-in for a device identity. Not
    cryptographically robust (headers can be spoofed), but cheap to check
    and enough to catch the common case of a banned client just switching
    IP address without changing browser/device."""
    raw = f"{user_agent}|{accept_language}"
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def is_banned(conn, ip: str, fingerprint: str) -> bool:
    row = conn.execute(
        """
        SELECT 1 FROM login_security
        WHERE banned = 1 AND (ip = ? OR device_fingerprint = ?)
        LIMIT 1
        """,
        (ip, fingerprint),
    ).fetchone()
    return row is not None


def record_failed_attempt(ip: str, fingerprint: str) -> bool:
    """Increments the failed-attempt counter for `ip`. Returns True if this
    attempt caused the IP to become banned."""
    conn = get_conn()
    conn.execute(
        """
        INSERT INTO login_security (ip, failed_attempts, banned, device_fingerprint)
        VALUES (?, 1, 0, ?)
        ON CONFLICT(ip) DO UPDATE SET
            failed_attempts = failed_attempts + 1,
            device_fingerprint = excluded.device_fingerprint
        """,
        (ip, fingerprint),
    )
    row = conn.execute(
        "SELECT failed_attempts FROM login_security WHERE ip = ?", (ip,)
    ).fetchone()
    just_banned = False
    if row and row["failed_attempts"] >= MAX_FAILED_ATTEMPTS:
        conn.execute(
            "UPDATE login_security SET banned = 1, banned_at = ? WHERE ip = ?",
            (datetime.now(timezone.utc).isoformat(timespec="seconds"), ip),
        )
        just_banned = True
    conn.commit()
    conn.close()
    return just_banned


def reset_attempts(ip: str) -> None:
    conn = get_conn()
    conn.execute(
        """
        INSERT INTO login_security (ip, failed_attempts, banned)
        VALUES (?, 0, 0)
        ON CONFLICT(ip) DO UPDATE SET failed_attempts = 0, banned = 0, banned_at = NULL
        """,
        (ip,),
    )
    conn.commit()
    conn.close()
