import json
from contextlib import closing
from datetime import datetime
from hashlib import blake2s
from itertools import groupby
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import APIRouter, Body, HTTPException, Query

from db import get_conn
from helpers import get_or_create_tag, now_iso, serialize_entries, serialize_entry
from models import EntryCreate, EntryUpdate


def _validate_time_order(start_time: str, end_time: str, paused_seconds: float = 0):
    try:
        start = datetime.fromisoformat(start_time)
        end = datetime.fromisoformat(end_time)
    except ValueError:
        raise HTTPException(400, "Invalid start_time or end_time")
    if end <= start:
        raise HTTPException(400, "end_time must be after start_time")
    if (end - start).total_seconds() <= paused_seconds:
        raise HTTPException(
            400, "The entry would be shorter than the time it was paused"
        )


router = APIRouter(prefix="/api/entries", tags=["entries"])


@router.get("")
def list_entries(
    project_id: int | None = None,
    limit: int | None = Query(None, ge=1, le=101),
    before: str | None = Query(None, max_length=64),
    before_id: int | None = Query(None, ge=1, le=9223372036854775807),
):
    # Existing clients still get their complete history. Paged clients use a
    # stable chronological cursor even when records have different UTC offsets.
    if (before is None) != (before_id is None):
        raise HTTPException(422, "Both cursor fields are required")
    sql = "SELECT * FROM entries WHERE end_time IS NOT NULL"
    args = []
    if project_id is not None:
        sql += " AND project_id = ?"
        args.append(project_id)
    if before is not None:
        sql += " AND (julianday(start_time), id) < (julianday(?), ?)"
        args.extend([before, before_id])
    sql += " ORDER BY julianday(start_time) DESC, id DESC"
    if limit is not None:
        sql += " LIMIT ?"
        args.append(limit)
    with closing(get_conn()) as conn:
        rows = serialize_entries(conn, conn.execute(sql, args).fetchall())
        return {"entries": rows} if limit is not None else rows


@router.post("/history")
def history_days(
    timezone: str,
    project_id: int | None = None,
    until: str | None = None,
    oldest: str | None = None,
    known: dict[str, str] | None = Body(None),
):
    """Page by complete local days, or validate the days already on screen."""
    try:
        zone = ZoneInfo(timezone)
    except (ValueError, ZoneInfoNotFoundError):
        raise HTTPException(422, "Unknown time zone")

    def local_day(row):
        start = datetime.fromisoformat(row["start_time"])
        if start.tzinfo is None:
            start = start.replace(tzinfo=zone)
        return start.astimezone(zone).date()

    sql = "SELECT * FROM entries WHERE end_time IS NOT NULL"
    args = []
    if project_id is not None:
        sql += " AND project_id=?"
        args.append(project_id)
    if until:
        sql += " AND julianday(start_time)<julianday(?)"
        args.append(until)
    if oldest:
        sql += " AND julianday(start_time)>=julianday(?)"
        args.append(oldest)
    sql += " ORDER BY julianday(start_time) DESC, id DESC"

    days = {}
    seen = set()
    count = 0
    next_page = None
    with closing(get_conn()) as conn:
        conn.execute("BEGIN")
        for day, group in groupby(conn.execute(sql, args), local_day):
            if next_page:
                oldest = next_page
                break
            entries = serialize_entries(conn, list(group))
            key = day.isoformat()
            digest = blake2s(json.dumps(entries).encode(), digest_size=16).hexdigest()
            if known is None or known.get(key) != digest:
                days[key] = {"digest": digest, "entries": entries}
            seen.add(key)
            count += len(entries)
            if known is None and count >= 50:
                next_page = datetime.combine(day, datetime.min.time(), zone).isoformat()
    return {
        "days": days,
        "removed": sorted((known or {}).keys() - seen),
        "oldest": oldest,
    }


@router.post("")
def create_entry(payload: EntryCreate):
    _validate_time_order(payload.start_time, payload.end_time)
    conn = get_conn()
    cur = conn.execute(
        "INSERT INTO entries (title, start_time, end_time, project_id) VALUES (?, ?, ?, ?)",
        (
            payload.title.strip() or "Untitled",
            payload.start_time,
            payload.end_time,
            payload.project_id,
        ),
    )
    entry_id = cur.lastrowid
    for tag_name in payload.tags:
        tag_id = get_or_create_tag(conn, tag_name, payload.project_id)
        conn.execute(
            "INSERT OR IGNORE INTO entry_tags (entry_id, tag_id) VALUES (?, ?)",
            (entry_id, tag_id),
        )
    conn.commit()
    row = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    result = serialize_entry(conn, row)
    conn.close()
    return result


@router.put("/{entry_id}")
def update_entry(entry_id: int, payload: EntryUpdate):
    with closing(get_conn()) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        return _update_entry(conn, entry_id, payload)


def _update_entry(conn, entry_id, payload):
    row = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    if not row:
        raise HTTPException(404, "Entry not found")

    title = payload.title if payload.title is not None else row["title"]
    start_time = (
        payload.start_time if payload.start_time is not None else row["start_time"]
    )
    end_time = payload.end_time if payload.end_time is not None else row["end_time"]
    project_id = (
        payload.project_id if payload.project_id is not None else row["project_id"]
    )

    if not conn.execute("SELECT id FROM projects WHERE id=?", (project_id,)).fetchone():
        raise HTTPException(404, "Project not found")
    if (
        end_time is None
        and conn.execute(
            "SELECT id FROM entries WHERE project_id=? AND end_time IS NULL AND id<>?",
            (project_id, entry_id),
        ).fetchone()
    ):
        raise HTTPException(409, "That project already has a running timer")
    # An immediate stop can leave a valid zero-second timer. A title-only
    # edit must preserve those timestamps without revalidating its duration.
    if end_time is not None and (
        payload.start_time is not None or payload.end_time is not None
    ):
        _validate_time_order(start_time, end_time, row["paused_seconds"] or 0)

    conn.execute(
        "UPDATE entries SET title = ?, start_time = ?, end_time = ?, project_id = ? WHERE id = ?",
        (title, start_time, end_time, project_id, entry_id),
    )

    if payload.tags is not None:
        conn.execute("DELETE FROM entry_tags WHERE entry_id = ?", (entry_id,))
        for tag_name in payload.tags:
            tag_id = get_or_create_tag(conn, tag_name, project_id)
            conn.execute(
                "INSERT OR IGNORE INTO entry_tags (entry_id, tag_id) VALUES (?, ?)",
                (entry_id, tag_id),
            )

    updated = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    result = serialize_entry(conn, updated)
    return result


@router.delete("/{entry_id}")
def delete_entry(entry_id: int):
    conn = get_conn()
    conn.execute("DELETE FROM entries WHERE id = ?", (entry_id,))
    conn.commit()
    conn.close()
    return {"ok": True}


@router.post("/{entry_id}/continue")
def continue_entry(
    entry_id: int, project_id: int = Body(...), running_id: int | None = Body(None)
):
    """Replace only the timer the user saw when confirming Continue."""
    with closing(get_conn()) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        source = conn.execute(
            "SELECT * FROM entries WHERE id=? AND end_time IS NOT NULL", (entry_id,)
        ).fetchone()
        if not source:
            raise HTTPException(404, "Completed entry not found")
        if source["project_id"] != project_id:
            raise HTTPException(
                409, "The entry moved to another project. Refresh and retry."
            )
        active = conn.execute(
            "SELECT id FROM entries WHERE project_id=? AND end_time IS NULL",
            (source["project_id"],),
        ).fetchone()
        if (active["id"] if active else None) != running_id:
            raise HTTPException(409, "The active timer changed. Please try again.")
        now = now_iso()
        if active:
            conn.execute(
                "UPDATE entries SET end_time=COALESCE(paused_at,?), paused_at=NULL WHERE id=?",
                (now, running_id),
            )
        new_id = conn.execute(
            "INSERT INTO entries(title,project_id,start_time) VALUES(?,?,?)",
            (source["title"], source["project_id"], now),
        ).lastrowid
        conn.execute(
            "INSERT INTO entry_tags SELECT ?,tag_id FROM entry_tags WHERE entry_id=?",
            (new_id, entry_id),
        )
        return serialize_entry(
            conn, conn.execute("SELECT * FROM entries WHERE id=?", (new_id,)).fetchone()
        )
