from contextlib import closing

from fastapi import APIRouter, HTTPException

from db import get_conn
from helpers import serialize_entries
from models import ProjectCreate, ProjectOrder, ProjectUpdate

router = APIRouter(prefix="/api/projects", tags=["projects"])


# Keep alphabetical ordering until the first drag. Unranked projects follow.
PROJECTS_SQL = (
    "SELECT id, name, color FROM projects ORDER BY sort_order IS NULL, sort_order, name"
)


@router.get("")
def list_projects(overview: bool = False, since: int | None = None):
    with closing(get_conn()) as conn:
        if overview:
            # Read the revision and the controls from one consistent snapshot.
            conn.execute("BEGIN")
            version = conn.execute(
                "SELECT version FROM tracker_revision WHERE id=1"
            ).fetchone()[0]
            if version == since:
                return {"unchanged": True}
        projects = [dict(row) for row in conn.execute(PROJECTS_SQL)]
        if not overview:
            return projects
        running = conn.execute(
            "SELECT * FROM entries WHERE end_time IS NULL ORDER BY start_time DESC"
        ).fetchall()
        return {
            "version": version,
            "projects": projects,
            "running": serialize_entries(conn, running),
        }


@router.post("")
def create_project(payload: ProjectCreate):
    name = payload.name.strip()
    if not name:
        raise HTTPException(400, "Project name required")
    conn = get_conn()
    try:
        cur = conn.execute(
            "INSERT INTO projects (name, color) VALUES (?, ?)", (name, payload.color)
        )
    except Exception:
        conn.close()
        raise HTTPException(400, "A project with that name already exists")
    conn.commit()
    row = conn.execute(
        "SELECT id, name, color FROM projects WHERE id = ?", (cur.lastrowid,)
    ).fetchone()
    conn.close()
    return dict(row)


@router.put("/order")
def reorder_projects(payload: ProjectOrder):
    with closing(get_conn()) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        current = [row["id"] for row in conn.execute(PROJECTS_SQL)]
        if current != payload.previous:
            raise HTTPException(409, "Projects changed. Reopen the menu and try again.")
        if sorted(payload.ordered) != sorted(current):
            raise HTTPException(400, "Include each project exactly once.")
        conn.executemany(
            "UPDATE projects SET sort_order = ? WHERE id = ? AND sort_order IS NOT ?",
            [
                (rank, project_id, rank)
                for rank, project_id in enumerate(payload.ordered)
            ],
        )
    return {"ok": True}


@router.put("/{project_id}")
def update_project(project_id: int, payload: ProjectUpdate):
    conn = get_conn()
    row = conn.execute("SELECT * FROM projects WHERE id = ?", (project_id,)).fetchone()
    if not row:
        conn.close()
        raise HTTPException(404, "Project not found")

    name = payload.name.strip() if payload.name is not None else row["name"]
    color = payload.color if payload.color is not None else row["color"]
    if not name:
        conn.close()
        raise HTTPException(400, "Project name required")

    try:
        conn.execute(
            "UPDATE projects SET name = ?, color = ? WHERE id = ?",
            (name, color, project_id),
        )
    except Exception:
        conn.close()
        raise HTTPException(400, "A project with that name already exists")
    conn.commit()
    updated = conn.execute(
        "SELECT id, name, color FROM projects WHERE id = ?", (project_id,)
    ).fetchone()
    conn.close()
    return dict(updated)


@router.delete("/{project_id}")
def delete_project(project_id: int):
    conn = get_conn()
    conn.execute("DELETE FROM projects WHERE id = ?", (project_id,))
    conn.commit()
    conn.close()
    return {"ok": True}
