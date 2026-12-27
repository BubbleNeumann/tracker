from contextlib import closing
from datetime import datetime
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import APIRouter, HTTPException

from db import get_conn
from helpers import entry_duration_seconds

router = APIRouter(prefix="/api/stats", tags=["stats"])


@router.get("")
def stats(project_id: str = "all", details: bool = False, timezone: str | None = None):
    try:
        zone = ZoneInfo(timezone) if timezone else None
    except (ZoneInfoNotFoundError, ValueError):
        raise HTTPException(422, "Unknown time zone")
    # Ordering by entry then tag allows streaming a single joined result.
    # A multi-tag session contributes once to totals and once per tag.
    query = """
        SELECT e.id, e.title, e.start_time, e.end_time, e.paused_at, e.paused_seconds,
               t.name AS tag, p.id AS project_id, p.name AS project_name, p.color
        FROM entries e
        LEFT JOIN projects p ON p.id = e.project_id
        LEFT JOIN entry_tags et ON et.entry_id = e.id
        LEFT JOIN tags t ON t.id = et.tag_id
        WHERE e.end_time IS NOT NULL
    """
    args = []
    if project_id != "all":
        query += " AND e.project_id = ?"
        args.append(int(project_id))
    query += " ORDER BY e.id, t.name"
    total = longest = 0.0
    sessions = 0
    label = last_id = None
    daily = {}
    tags = {}
    with closing(get_conn()) as conn:
        for row in conn.execute(query, args):
            if last_id != row["id"]:
                last_id = row["id"]
                duration = entry_duration_seconds(row)
                total += duration
                sessions += 1
                if duration > longest:
                    longest = duration
                    label = row["tag"] or row["title"]
                if details:
                    start = datetime.fromisoformat(row["start_time"])
                    if zone and start.tzinfo:
                        start = start.astimezone(zone)
                    day = start.date().isoformat()
                    daily[day] = daily.get(day, 0.0) + duration
            if details and row["tag"] is not None and row["project_id"] is not None:
                key = (row["project_id"], row["tag"])
                if key not in tags:
                    tags[key] = {
                        "tag": row["tag"],
                        "project_id": row["project_id"],
                        "project_name": row["project_name"],
                        "project_color": row["color"],
                        "seconds": 0.0,
                    }
                tags[key]["seconds"] += duration
    result = {
        "total_seconds": total,
        "total_hours": round(total / 3600, 2),
        "sessions": sessions,
        "longest_seconds": longest,
        "longest_label": label,
    }
    if details:
        result["daily"] = [{"date": d, "seconds": s} for d, s in sorted(daily.items())]
        result["by_tag"] = sorted(tags.values(), key=lambda tag: -tag["seconds"])
    return result


@router.get("/daily")
def stats_daily(project_id: str = "all"):
    return stats(project_id, details=True)["daily"]


@router.get("/by-tag")
def stats_by_tag(project_id: str = "all"):
    return stats(project_id, details=True)["by_tag"]
