"""Run Flutter's sync integration test against a private, disposable backend."""

import asyncio
import os
import socket
import tempfile
from pathlib import Path

import uvicorn


async def run(directory):
    # Configure the application before Uvicorn imports main and initializes SQLite.
    os.environ.pop("TRACKER_SECRET_KEY", None)
    os.environ.update(
        TRACKER_DB_PATH=str(directory / "test.db"),
        TRACKER_SECRET_KEY_PATH=str(directory / "secret.key"),
        TRACKER_USER="offline-test-user",
        TRACKER_PASSWORD="offline-test-password",
    )
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        url = f"http://127.0.0.1:{sock.getsockname()[1]}"
        server = uvicorn.Server(uvicorn.Config("main:app", log_level="warning"))
        task = asyncio.create_task(server.serve(sockets=[sock]))
        try:
            while not server.started:
                if task.done():
                    await task
                    raise RuntimeError("Test server exited during startup")
                await asyncio.sleep(0.05)
            test = await asyncio.create_subprocess_exec(
                "flutter",
                "test",
                "--no-pub",
                "test/offline_server_test.dart",
                "--dart-define=OFFLINE_TEST_SERVER=true",
                f"--dart-define=API_BASE_URL={url}",
                cwd="mobile",
            )
            return await test.wait()
        finally:
            server.should_exit = True
            await task


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="tracker-offline-") as tmp:
        raise SystemExit(asyncio.run(run(Path(tmp))))
