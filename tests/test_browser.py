"""Chromium tests run on a disposable SQLite server. See tests/conftest.py."""

import socket
import threading
import time

import pytest
import uvicorn

from db import get_conn
from main import app

playwright = pytest.importorskip("playwright.sync_api")


@pytest.fixture
def browser_page():
    conn = get_conn()
    conn.execute("DELETE FROM projects")
    conn.execute("DELETE FROM login_security")
    conn.execute("INSERT INTO projects(id,name,color) VALUES(1,'Work','#7cff2e')")
    conn.commit()
    conn.close()
    with socket.socket() as sock, playwright.sync_playwright() as pw:
        sock.bind(("127.0.0.1", 0))
        url = f"http://127.0.0.1:{sock.getsockname()[1]}/preview"
        server = uvicorn.Server(uvicorn.Config(app, log_level="error"))
        thread = threading.Thread(
            target=server.run, kwargs={"sockets": [sock]}, daemon=True
        )
        thread.start()
        try:
            for _ in range(100):
                if server.started:
                    break
                time.sleep(0.05)
            assert server.started
            browser = pw.chromium.launch()
            page = browser.new_page(viewport={"width": 390, "height": 844})
            page.set_default_timeout(4000)
            errors = []
            page.on("pageerror", lambda e: errors.append(str(e)))
            calls = []
            page.on("request", lambda r: calls.append(r.url.split("?")[0]))
            page.goto(url)
            page.get_by_label("Username").fill("mobile-user")
            page.get_by_label("Password").fill("mobile-password")
            page.get_by_text("Log in", exact=True).click()
            page.wait_for_selector("#start:visible")
            yield page, calls
            assert not errors
            browser.close()
        finally:
            server.should_exit = True
            thread.join(timeout=5)


def test_timer(browser_page):
    page, calls = browser_page
    assert not any(
        url.endswith(("/projects", "/stats", "projects.js", "stats.js", "editors.js"))
        for url in calls
    )
    page.fill("#title", "Focus <img onerror=alert()>")
    page.click("#start button.primary")
    page.wait_for_selector("#active:visible")
    assert page.inner_text("#runningTitle") == "Focus <img onerror=alert()>"
    page.click("#pause")
    page.wait_for_selector("#paused:visible")
    page.reload()
    page.wait_for_selector("#paused:visible")
    page.get_by_text("Resume", exact=True).click()
    page.get_by_text("Pause", exact=True).click()
    page.click("#stop")
    page.wait_for_selector("#start:visible")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")


def test_session_rotation(browser_page):
    page, _ = browser_page
    page.context.clear_cookies(name="tracker_access")
    page.reload()
    page.wait_for_selector("#start:visible")
    page.context.clear_cookies()
    page.reload()
    page.wait_for_selector("#login:visible")
    assert not page.is_visible("main")
