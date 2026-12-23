import httpx
import pytest

from stack import LOGIN, SITE

site = httpx.Client(base_url=SITE, verify=False, timeout=30)


@pytest.mark.parametrize("path", ["/", "/runs", "/api/runs", "/api/presets"])
def test_everything_but_health_needs_the_password(path: str) -> None:
    assert site.get(path).status_code == 401
    assert site.get(path, auth=LOGIN).status_code == 200


def test_health_is_open_and_reports_every_service() -> None:
    health = site.get("/api/health").json()
    assert {name: health[name] for name in ("db", "redis", "runner", "ready")} == {
        "db": True,
        "redis": True,
        "runner": True,
        "ready": True,
    }


@pytest.mark.parametrize("source, status", [("cross-site", 403), ("same-site", 403), ("same-origin", 200)])
def test_other_sites_cannot_use_a_visitors_login(source: str, status: int) -> None:
    assert site.get("/api/runs", auth=LOGIN, headers={"Sec-Fetch-Site": source}).status_code == status


def test_page_links_open_the_dashboard_but_unknown_api_paths_do_not() -> None:
    assert '<div id="root">' in site.get("/runs/some-run/lineage", auth=LOGIN).text
    missing = site.get("/api/nothing-here", auth=LOGIN)
    assert missing.status_code == 404
    assert missing.headers["content-type"] == "application/json"
