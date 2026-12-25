"""Atomic three-way sync. Existing web writes participate without new metadata.

Compare actual records with the device's last acknowledged snapshot, rather than
trusting device clocks. Receipts make retries after a lost response idempotent.
"""

import hashlib
import json
import sqlite3
from datetime import datetime

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from db import get_conn

router = APIRouter(prefix="/api/sync", tags=["sync"])
TABLES = ("projects", "tags", "entries")


class Record(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: int


class ProjectRecord(Record):
    name: str = Field(min_length=1)
    color: str
    sort_order: int | None = Field(default=None, ge=0, le=2147483647)


class TagRecord(Record):
    project_id: int
    name: str = Field(min_length=1)
    color: str | None = None


class EntryRecord(Record):
    project_id: int
    title: str
    start_time: str
    end_time: str | None
    paused_at: str | None
    paused_seconds: float = Field(ge=0, allow_inf_nan=False)
    tag_ids: list[int] = Field(default_factory=list)


class Snapshot(BaseModel):
    projects: list[ProjectRecord]
    tags: list[TagRecord]
    entries: list[EntryRecord]


class SyncRequest(BaseModel):
    request_id: str = Field(min_length=16, max_length=100)
    base: Snapshot
    local: Snapshot


def snapshot(conn):
    result = {
        table: [dict(r) for r in conn.execute(f"SELECT * FROM {table} ORDER BY id")]
        for table in TABLES
    }
    links = {}
    for row in conn.execute("SELECT entry_id, tag_id FROM entry_tags ORDER BY tag_id"):
        links.setdefault(row["entry_id"], []).append(row["tag_id"])
    for entry in result["entries"]:
        entry["tag_ids"] = links.get(entry["id"], [])
    return result


def indexed(data):
    result = {}
    for table in TABLES:
        result[table] = {r["id"]: r for r in data[table]}
        if len(result[table]) != len(data[table]):
            raise HTTPException(400, "Duplicate record IDs")
        for row in result[table].values():
            if table == "entries":
                row["tag_ids"] = sorted(set(row["tag_ids"]))
    return result


def _project_ranks(snapshot):
    return {key: row.get("sort_order") for key, row in snapshot["projects"].items()}


def merge(base, local, remote):
    # A drag changes a sequence, not independent positions. Deleting a project
    # or adding an unranked one does not constitute a reorder.
    original, device, server = map(_project_ranks, (base, local, remote))

    def reordered(ranks):
        return any(original.get(key) != rank for key, rank in ranks.items())

    ranks = server
    if reordered(device):
        if reordered(server) and device != server:
            return None, [
                {
                    "table": "project_order",
                    "id": 0,
                    "reason": "Project order changed on both devices",
                }
            ]
        ranks = device

    # Compare project metadata separately so a rename can merge with a drag.
    for snapshot in (base, local, remote):
        snapshot["projects"] = {
            key: {**row, "sort_order": ranks.get(key)}
            for key, row in snapshot["projects"].items()
        }

    merged = {table: dict(remote[table]) for table in TABLES}
    conflicts = {}

    def conflict(table, key, reason):
        conflicts[(table, key)] = {
            "table": table,
            "id": key,
            "reason": reason,
            "base": base[table].get(key),
            "local": local[table].get(key),
            "server": remote[table].get(key),
        }

    for table in TABLES:
        for key in base[table].keys() | local[table].keys():
            before, after, current = (
                base[table].get(key),
                local[table].get(key),
                remote[table].get(key),
            )
            if before == after:
                continue
            if current != before and current != after:
                conflict(table, key, "Changed on both devices")
            elif after is None:
                merged[table].pop(key, None)
            else:
                merged[table][key] = after

    # Deleting a project/tag must not silently erase newly added server data.
    for table in ("tags", "entries"):
        for row in merged[table].values():
            pid = row["project_id"]
            if pid not in merged["projects"]:
                conflict("projects", pid, "Project deleted while its contents changed")
    for entry in merged["entries"].values():
        for tag_id in entry["tag_ids"]:
            tag = merged["tags"].get(tag_id)
            if tag is None:
                conflict("tags", tag_id, "Tag deleted while its entries changed")
            elif tag["project_id"] != entry["project_id"]:
                conflict(
                    "entries", entry["id"], "Entry and tag moved to different projects"
                )

    # Independent offline starts can produce two running timers for one project.
    running = {}
    for entry in merged["entries"].values():
        if entry["end_time"] is None:
            pid = entry["project_id"]
            if pid in running:
                for item in (entry, running[pid]):
                    conflict(
                        "entries",
                        item["id"],
                        "Two timers are running in this project; stop one before syncing",
                    )
            running[pid] = entry
    for table in ("projects", "tags"):
        names = {}
        for row in merged[table].values():
            name = (row.get("project_id"), row["name"])
            if name in names:
                for item in (row, names[name]):
                    conflict(
                        table,
                        item["id"],
                        "This name is also used by another record; rename one before syncing",
                    )
            names[name] = row
    return merged, list(conflicts.values())


def validate_entries(rows):
    for row in rows:
        try:
            start = datetime.fromisoformat(row["start_time"])
            end = datetime.fromisoformat(row["end_time"]) if row["end_time"] else None
            paused = (
                datetime.fromisoformat(row["paused_at"]) if row["paused_at"] else None
            )
            if end and paused:
                raise ValueError()
            endpoint = end or paused
            if endpoint and (endpoint - start).total_seconds() < row["paused_seconds"]:
                raise ValueError()
        except (ValueError, TypeError):
            raise HTTPException(400, "Invalid entry timestamps or pause duration")


def apply_snapshot(conn, merged):
    maps = {table: {} for table in TABLES}
    # Allocate permanent IDs in the same transaction as the data and receipt.
    for table in TABLES:
        next_id = (
            max(
                conn.execute(f"SELECT COALESCE(MAX(id), 0) FROM {table}").fetchone()[0],
                conn.execute(
                    "SELECT COALESCE(MAX(seq), 0) FROM sqlite_sequence WHERE name = ?",
                    (table,),
                ).fetchone()[0],
            )
            + 1
        )
        for key in merged[table]:
            if key < 0:
                maps[table][str(key)] = next_id
                next_id += 1

    def mapped(table, key):
        return maps[table].get(str(key), key)

    final = {table: [] for table in TABLES}
    for table in TABLES:
        for value in merged[table].values():
            row = dict(value)
            row["id"] = mapped(table, row["id"])
            if table != "projects":
                row["project_id"] = mapped("projects", row["project_id"])
            if table == "entries":
                row["tag_ids"] = sorted(mapped("tags", x) for x in row["tag_ids"])
            final[table].append(row)
    validate_entries(final["entries"])
    # Transactional replacement applies the merged state, including web changes.
    # Foreign keys and unique names are checked before anything is committed.
    conn.execute("DELETE FROM entry_tags")
    conn.execute("DELETE FROM entries")
    conn.execute("DELETE FROM tags")
    conn.execute("DELETE FROM projects")
    for table in TABLES:
        for value in final[table]:
            row = {k: v for k, v in value.items() if k != "tag_ids"}
            columns = ", ".join(row)
            placeholders = ", ".join("?" for _ in row)
            conn.execute(
                f"INSERT INTO {table} ({columns}) VALUES ({placeholders})",
                tuple(row.values()),
            )
    for entry in final["entries"]:
        conn.executemany(
            "INSERT INTO entry_tags (entry_id, tag_id) VALUES (?, ?)",
            [(entry["id"], tag) for tag in entry["tag_ids"]],
        )
    return maps


@router.get("")
def get_snapshot():
    conn = get_conn()
    try:
        conn.execute("BEGIN")
        return snapshot(conn)
    finally:
        conn.close()


@router.post("")
def synchronize(payload: SyncRequest):
    # Preserve the digest of pending batches from before project ordering.
    body = payload.model_dump()
    for side in ("base", "local"):
        for project in body[side]["projects"]:
            if project["sort_order"] is None:
                del project["sort_order"]
    digest = hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()
    conn = get_conn()
    try:
        conn.execute("BEGIN IMMEDIATE")
        receipt = conn.execute(
            "SELECT * FROM sync_receipts WHERE request_id = ?", (payload.request_id,)
        ).fetchone()
        if receipt:
            if receipt["payload_hash"] != digest:
                raise HTTPException(
                    409, "Sync request ID reused with different changes"
                )
            result = json.loads(receipt["response"])
            # Keep receipts small, and return newer web edits on a delayed retry.
            result["snapshot"] = snapshot(conn)
            return result
        remote = snapshot(conn)
        merged, conflicts = merge(
            indexed(payload.base.model_dump()),
            indexed(payload.local.model_dump()),
            indexed(remote),
        )
        if conflicts:
            return {"status": "conflict", "snapshot": remote, "conflicts": conflicts}
        id_map = apply_snapshot(conn, merged)
        result = {"status": "synced", "snapshot": snapshot(conn), "id_map": id_map}
        conn.execute(
            "INSERT INTO sync_receipts VALUES (?, ?, ?)",
            (
                payload.request_id,
                digest,
                json.dumps({"status": "synced", "id_map": id_map}),
            ),
        )
        conn.commit()
        return result
    except sqlite3.IntegrityError:
        raise HTTPException(
            409, "Sync contains invalid relationships or duplicate names"
        )
    finally:
        conn.close()
