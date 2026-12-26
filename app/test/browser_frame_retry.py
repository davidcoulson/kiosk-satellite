"""Runs the frame retry script against real frames (browser_frame_retry_test.dart)."""

import json
import os

from playwright.sync_api import sync_playwright

PAGE = """<!doctype html><home-assistant></home-assistant><script>
  const root = document.querySelector('home-assistant').attachShadow({mode: 'open'});
  root.innerHTML = '<div id="card"></div><img src="http://frame.test/picture.png">';
  root.querySelector('#card').attachShadow({mode: 'open'}).innerHTML =
    '<iframe name="failed" src="http://frame.test"></iframe>' +
    '<iframe name="hash" src="http://frame.test/hash#view"></iframe>' +
    '<iframe name="healthy" src="http://healthy.test/"></iframe>';
</script>"""

loads = {"page": 0, "healthy": 0}
down = True


def serve(route):
    url = route.request.url
    if "page.test" in url:
        loads["page"] += 1
        route.fulfill(content_type="text/html", body=PAGE)
    elif "healthy.test" in url:
        loads["healthy"] += 1
        route.fulfill(content_type="text/html", body="healthy")
    elif down:
        route.abort("connectionreset")
    else:
        route.fulfill(content_type="text/html", body="loaded")


with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page()
    page.route("**/*", serve)
    page.goto("http://page.test/")
    page.wait_for_timeout(500)
    down = False
    reloaded = page.evaluate(os.environ["KS_FRAME_SCRIPT"])
    page.wait_for_timeout(1000)

    def text(name):
        frame = page.frame(name=name)
        return frame.evaluate("document.body.innerText") if frame else None

    print(
        json.dumps(
            {
                "reloaded": reloaded,
                "failed": text("failed"),
                "hash": text("hash"),
                "healthyLoads": loads["healthy"],
                "pageLoads": loads["page"],
            }
        )
    )
    browser.close()
