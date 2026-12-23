import re
from collections.abc import Iterator

import pytest
from playwright.sync_api import Browser, Page, expect, sync_playwright

from conftest import PRESETS
from stack import LOGIN, SITE, api, finish


@pytest.fixture(scope="module")
def browser() -> Iterator[Browser]:
    with sync_playwright() as playwright:
        # Software WebGL, as test machines have no graphics card.
        browser = playwright.chromium.launch(channel="chrome", args=["--enable-unsafe-swiftshader"])
        yield browser
        browser.close()


# Chrome drops its connections whenever an experiment adds or removes a Docker network, so all of them end first.
@pytest.fixture(scope="module")
def finished_runs(preset_runs: dict[str, str]) -> dict[str, str]:
    for run_id in preset_runs.values():
        finish(run_id)
    return preset_runs


# Every test also fails on a crash, a logged error or a refused request.
@pytest.fixture
def page(browser: Browser) -> Iterator[Page]:
    page = browser.new_page(
        base_url=SITE,
        ignore_https_errors=True,
        http_credentials={"username": LOGIN[0], "password": LOGIN[1]},
        viewport={"width": 1600, "height": 1000},
    )
    problems: list[str] = []
    page.on("pageerror", lambda error: problems.append(str(error)))
    page.on(
        "console",
        lambda message: (
            problems.append(message.text)
            if message.type == "error" and "ERR_NETWORK_CHANGED" not in message.text
            else None
        ),
    )
    page.on("response", lambda reply: problems.append(f"{reply.status} {reply.url}") if reply.status >= 400 else None)
    yield page
    page.close()
    assert not problems


# The dashboard and backend are deployed separately, so this catches one being ahead of the other.
@pytest.mark.parametrize("preset", PRESETS)
def test_every_tab_of_a_run_opens(page: Page, finished_runs: dict[str, str], preset: str) -> None:
    page.goto(f"/runs/{finished_runs[preset]}")
    tabs = page.get_by_role("navigation", name="Run views").get_by_role("link")
    expect(tabs).to_have_count(10)
    for tab in tabs.all():
        tab.click()
        expect(tab).to_have_attribute("aria-current", "page")
        expect(page.locator(".page-spinner")).to_have_count(0)
        expect(page.locator(".run-page")).not_to_be_empty()
        expect(page.locator("main")).not_to_contain_text("Unavailable")


def test_a_run_started_from_the_form_is_accepted(page: Page, finished_runs: dict[str, str]) -> None:
    page.goto("/runs/new")
    page.get_by_role("button", name="Start Run").click()
    page.wait_for_url(re.compile(r"/runs/run-"))
    run_id = page.url.split("/runs/")[1].split("/")[0]
    api.post(f"/runs/{run_id}/cancel").raise_for_status()
    assert finish(run_id)["status"] == "cancelled"
