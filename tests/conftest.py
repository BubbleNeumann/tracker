import os
import shutil
import tempfile
from pathlib import Path

# These values must be set before importing the application: main.py creates
# its database at import time and auth.py loads the signing key then as well.
TEST_DATA_DIR = Path(tempfile.mkdtemp(prefix="tracker-tests-"))
os.environ["TRACKER_DB_PATH"] = str(TEST_DATA_DIR / "tracker.db")
os.environ.pop("TRACKER_SECRET_KEY", None)
os.environ["TRACKER_SECRET_KEY_PATH"] = str(TEST_DATA_DIR / "secret.key")
os.environ["TRACKER_USER"] = "test-user"
os.environ["TRACKER_PASSWORD"] = "test-password"


def pytest_sessionfinish(session, exitstatus):
    shutil.rmtree(TEST_DATA_DIR, ignore_errors=True)
