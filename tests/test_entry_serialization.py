import sqlite3

from helpers import serialize_entries


def test_entry_tags_are_batched_sorted_and_keep_entry_order():
    with sqlite3.connect(":memory:") as conn:
        conn.row_factory = sqlite3.Row
        conn.executescript("""
            CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT);
            CREATE TABLE entry_tags (entry_id INTEGER, tag_id INTEGER);
            INSERT INTO tags VALUES (1, 'Zulu'), (2, 'Anki');
            INSERT INTO entry_tags VALUES (1, 1), (1, 2), (1001, 2);
        """)
        rows = [
            dict(
                id=i,
                title=str(i),
                start_time="2026-01-01T10:00:00Z",
                end_time="2026-01-01T11:00:00Z",
                project_id=1,
                paused_at=None,
                paused_seconds=None,
            )
            for i in range(1001, 0, -1)
        ]
        queries = []
        conn.set_trace_callback(queries.append)
        result = serialize_entries(conn, rows)
        assert len(queries) == 3
        assert [entry["id"] for entry in result] == list(range(1001, 0, -1))
        assert result[0]["tags"] == ["Anki"]
        assert result[-1]["tags"] == ["Anki", "Zulu"]
        assert result[1]["tags"] == []
        assert result[1]["paused_seconds"] == 0
        queries.clear()
        assert serialize_entries(conn, []) == []
        assert not queries
