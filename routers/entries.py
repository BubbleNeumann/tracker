from contextlib import closing
from datetime import datetime

from fastapi import APIRouter, HTTPException, Query

from db import get_conn
from helpers import get_or_create_tag, serialize_entries, serialize_entry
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
    conn = get_conn()
    row = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(404, "Entry not found")

    title = payload.title if payload.title is not None else row["title"]
    start_time = (
        payload.start_time if payload.start_time is not None else row["start_time"]
    )
    end_time = payload.end_time if payload.end_time is not None else row["end_time"]
    project_id = (
        payload.project_id if payload.project_id is not None else row["project_id"]
    )

    if end_time is not None:
        try:
            _validate_time_order(start_time, end_time, row["paused_seconds"] or 0)
        except HTTPException:
            conn.close()
            raise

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

    conn.commit()
    updated = conn.execute("SELECT * FROM entries WHERE id = ?", (entry_id,)).fetchone()
    result = serialize_entry(conn, updated)
    conn.close()
    return result


@router.delete("/{entry_id}")
def delete_entry(entry_id: int):
    conn = get_conn()
    conn.execute("DELETE FROM entries WHERE id = ?", (entry_id,))
    conn.commit()
    conn.close()
    return {"ok": True}
