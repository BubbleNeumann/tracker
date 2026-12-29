from datetime import datetime, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import HTTPException


def parse_timezone(name: str) -> ZoneInfo:
    try:
        return ZoneInfo(name)
    except (ValueError, ZoneInfoNotFoundError):
        raise HTTPException(422, "Unknown time zone")


def entry_day(entry, zone):
    start = datetime.fromisoformat(entry["start_time"])
    if zone and start.tzinfo:
        start = start.astimezone(zone)
    return start.date()


def now_iso() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def entry_duration_seconds(entry_row) -> float:
    """Tracked time of an entry: its start-to-end span minus time spent paused.
    A running entry is measured up to now, or up to the moment it was paused."""
    start = datetime.fromisoformat(entry_row["start_time"])
    end_iso = entry_row["end_time"] or entry_row["paused_at"] or now_iso()
    end = datetime.fromisoformat(end_iso)
    return max(0.0, (end - start).total_seconds() - (entry_row["paused_seconds"] or 0))


def running_entry(conn, project_id: int, *, exclude_id: int | None = None):
    # The project/start index includes completed history. This partial index
    # visits only live timers, even when the project has no active timer.
    return conn.execute(
        """
        SELECT * FROM entries INDEXED BY idx_running
        WHERE end_time IS NULL AND project_id = ? AND id IS NOT ?
        ORDER BY start_time DESC LIMIT 1
        """,
        (project_id, exclude_id),
    ).fetchone()


def get_or_create_tag(conn, name: str, project_id: int) -> int:
    name = name.strip()
    row = conn.execute(
        "SELECT id FROM tags WHERE name = ? AND project_id = ?", (name, project_id)
    ).fetchone()
    if row:
        return row["id"]
    cur = conn.execute(
        "INSERT INTO tags (name, project_id) VALUES (?, ?)", (name, project_id)
    )
    return cur.lastrowid


def serialize_entry(conn, entry_row) -> dict:
    return serialize_entries(conn, [entry_row])[0]


def serialize_entries(conn, rows, *, include_tag_colors=False) -> list[dict]:
    """Fetch tags in batches rather than issuing one query for each entry."""
    entries = {row["id"]: _entry_data(row, []) for row in rows}
    ids = list(entries)
    color_column = ", t.color" if include_tag_colors else ""
    # Stay below SQLite's parameter limit, including on older installations.
    for offset in range(0, len(ids), 500):
        batch = ids[offset : offset + 500]
        placeholders = ",".join("?" for _ in batch)
        tags = conn.execute(
            f"""
            SELECT et.entry_id, t.name{color_column} FROM tags t
            JOIN entry_tags et ON et.tag_id = t.id
            WHERE et.entry_id IN ({placeholders})
            ORDER BY t.name
            """,
            batch,
        )
        for tag in tags:
            entry = entries[tag["entry_id"]]
            entry["tags"].append(tag["name"])
            if include_tag_colors and tag["color"]:
                entry.setdefault("tag_colors", {})[tag["name"]] = tag["color"]
    return list(entries.values())


def _entry_data(entry_row, tags: list[str]) -> dict:
    return {
        "id": entry_row["id"],
        "title": entry_row["title"],
        "start_time": entry_row["start_time"],
        "end_time": entry_row["end_time"],
        "project_id": entry_row["project_id"],
        "paused_at": entry_row["paused_at"],
        "paused_seconds": entry_row["paused_seconds"] or 0,
        "tags": tags,
    }
