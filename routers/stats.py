from contextlib import closing
from threading import Lock

from fastapi import APIRouter

from db import get_conn
from helpers import entry_day, entry_duration_seconds, parse_timezone

router = APIRouter(prefix="/api/stats", tags=["stats"])


_cache = {}
_cache_lock = Lock()


@router.get("")
def stats(project_id: str = "all", details: bool = False, timezone: str | None = None):
    zone = parse_timezone(timezone) if timezone else None
    with closing(get_conn()) as conn:
        conn.execute("BEGIN")
        version = conn.execute(
            "SELECT version FROM tracker_revision WHERE id=1"
        ).fetchone()[0]
        key = (version, project_id, details, timezone)
        with _cache_lock:
            if key in _cache:
                return _cache[key]
        result = _calculate_stats(conn, project_id, details, zone)
    with _cache_lock:
        _cache[key] = result
        if len(_cache) > 32:
            del _cache[next(iter(_cache))]
    return result


def _stats_rows(conn, project_id):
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
    return conn.execute(query, args)


def _calculate_stats(conn, project_id, details, zone):
    total = longest = 0.0
    sessions = 0
    label = last_id = None
    daily = {}
    tags = {}
    for row in _stats_rows(conn, project_id):
        if last_id != row["id"]:
            last_id = row["id"]
            duration = entry_duration_seconds(row)
            total += duration
            sessions += 1
            if duration > longest:
                longest = duration
                label = row["tag"] or row["title"]
            if details:
                day = entry_day(row, zone).isoformat()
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
