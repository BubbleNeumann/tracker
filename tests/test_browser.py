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
def browser_page(request):
    conn = get_conn()
    conn.execute("DELETE FROM projects")
    conn.execute("DELETE FROM login_security")
    conn.execute("INSERT INTO projects(id,name,color) VALUES(1,'Work','#7cff2e')")
    conn.commit()
    conn.close()
    with socket.socket() as sock, playwright.sync_playwright() as pw:
        sock.bind(("127.0.0.1", 0))
        url = f"http://127.0.0.1:{sock.getsockname()[1]}/"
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
            page = browser.new_context(
                viewport={"width": getattr(request, "param", 390), "height": 844}
            ).new_page()
            page.set_default_timeout(4000)
            errors = []
            page.on("pageerror", lambda e: errors.append(str(e)))
            calls = []
            page.on("request", lambda r: calls.append(r.url.split("?")[0]))
            page.goto(url)
            page.get_by_label("Username").fill("test-user")
            page.get_by_label("Password").fill("test-password")
            page.get_by_text("Log in", exact=True).click()
            page.wait_for_selector("#start:visible")
            yield page, calls
            assert not errors
            browser.close()
        finally:
            server.should_exit = True
            thread.join(timeout=5)


@pytest.mark.parametrize("browser_page", [390, 1280], indirect=True)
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


def test_edit_continue_and_delete(browser_page):
    page, _ = browser_page
    page.fill("#title", "Before")
    page.click("#start button.primary")
    page.click("#stop")
    page.click(".entry-body")
    page.locator("dialog").get_by_label("Title", exact=True).fill("After")
    page.get_by_label("New tag").fill("Study")
    page.get_by_text("Save", exact=True).click()
    page.wait_for_selector(".entry-body:has-text('After')")
    page.click("[title='Continue entry']")
    page.wait_for_selector("#badges:has-text('Study')")
    page.click("#pause")
    page.wait_for_selector("#paused:visible")
    page.on("dialog", lambda d: d.accept())
    page.click("[title='Continue entry']")
    page.wait_for_selector("#pause:has-text('Pause')")
    page.wait_for_selector(".entry:nth-child(2)")
    page.locator("[title='Delete entry']").first.click()
    playwright.expect(page.locator(".entry")).to_have_count(1)


def test_complete_days_on_scroll(browser_page):
    page, _ = browser_page
    conn = get_conn()
    conn.executemany(
        "INSERT INTO entries(title,project_id,start_time,end_time) VALUES(?,1,?,?)",
        [
            (f"Session {i}", f"2026-03-{day}T12:00:00Z", f"2026-03-{day}T12:01:00Z")
            for i in range(120)
            for day in (["02"] if i < 62 else ["01"])
        ],
    )
    conn.commit()
    conn.close()
    page.reload()
    playwright.expect(page.locator(".entry")).to_have_count(62)
    page.locator(".more").scroll_into_view_if_needed()
    playwright.expect(page.locator(".entry")).to_have_count(120)
    playwright.expect(page.locator("#history h3 small")).to_have_text(
        ["01:02:00", "00:58:00"]
    )
    assert len(set(page.locator(".entry strong").all_text_contents())) == 120


@pytest.mark.parametrize("browser_page", [390, 1280], indirect=True)
def test_projects_statistics_and_logout(browser_page):
    page, calls = browser_page
    page.click("#selector")
    page.get_by_text("+ New Project", exact=True).click()
    page.get_by_label("Name", exact=True).fill("Zoom")
    page.get_by_text("Save", exact=True).click()
    page.click("#selector")
    page.wait_for_selector(".handle")
    with page.expect_response("**/api/projects/order"):
        page.locator(".handle").first.press("ArrowDown")
    playwright.expect(page.locator(".choose")).to_have_text(["Zoom", "Work"])
    handle = page.locator(".handle").first
    rect = handle.bounding_box()
    page.mouse.move(rect["x"] + 15, rect["y"] + 20)
    page.mouse.down()
    page.mouse.move(rect["x"] + 15, rect["y"] + 64)
    with page.expect_response("**/api/projects/order"):
        page.mouse.up()
    playwright.expect(page.locator(".choose")).to_have_text(["Work", "Zoom"])
    page.locator(".choose").last.click()
    playwright.expect(page.locator("#selector strong")).to_have_text("Zoom")
    assert not any(url.endswith("/stats") for url in calls)
    page.click("#selector")
    page.click("[title='More options']")
    page.get_by_text("Add entry", exact=True).click()
    page.locator("dialog").get_by_label("Title").fill("Manual")
    page.get_by_text("Save", exact=True).click()
    page.wait_for_selector(".entry")
    page.click("#statsTab")
    playwright.expect(page.locator(".summary b").nth(1)).to_have_text("1")
    bar = page.locator(".chart button").last
    bar.press("Enter")
    playwright.expect(page.locator("output").first).to_have_text(
        bar.get_attribute("title")
    )
    page.click("[title='Previous year']")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    other = page.context.new_page()
    other.goto(page.url)
    other.wait_for_selector("#start:visible")
    page.click("#selector")
    page.click("[title='More options']")
    page.get_by_text("Log out", exact=True).click()
    page.wait_for_selector("#login:visible")
    other.wait_for_selector("#login:visible")


def test_load_benchmark(browser_page):
    import os
    from statistics import median

    if not os.getenv("TRACKER_BENCHMARK"):
        pytest.skip("Set TRACKER_BENCHMARK=1 for the throttled benchmark")
    page, _ = browser_page
    page.set_viewport_size({"width": 1280, "height": 800})
    conn = get_conn()
    conn.executemany(
        """INSERT INTO entries(project_id,title,start_time,end_time)
    VALUES(1,'Work',strftime('%Y-%m-%dT%H:%M:%S+00:00','now',?),strftime('%Y-%m-%dT%H:%M:%S+00:00','now',?))""",
        [(f"-{i + 1} minutes", f"-{i} minutes") for i in range(10000)],
    )
    conn.commit()
    conn.close()
    session = page.context.new_cdp_session(page)
    session.send("Network.enable")
    session.send(
        "Network.emulateNetworkConditions",
        dict(
            offline=False,
            latency=80,
            downloadThroughput=1250000,
            uploadThroughput=500000,
        ),
    )
    samples = {"cold": [], "warm": []}
    url = page.url
    for _ in range(5):
        session.send("Network.clearBrowserCache")
        for values in samples.values():
            page.goto(url, wait_until="commit")
            page.wait_for_selector("#start:visible")
            page.wait_for_timeout(500)
            values.append(
                round(
                    page.evaluate(
                        "performance.getEntriesByName('timer-frame')[0].startTime"
                    )
                )
            )
    for mode, values in samples.items():
        print(mode, values, "median ms", median(values))
