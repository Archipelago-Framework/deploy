import json
import time
from typing import Any

import pytest

from conftest import PRESETS
from stack import (
    SMALL,
    api,
    compose,
    containers,
    docker,
    finish,
    get_result,
    get_run,
    is_ready,
    start_run,
    wait_for,
    wait_until_searching,
)

# Long enough to still be searching when a test cancels it or restarts something.
LONG: dict[str, Any] = {"num_islands": 4, "evaluation_budget": 100000, "target_generations": 500}


def test_every_preset_is_tested() -> None:
    assert sorted(preset["preset"] for preset in api.get("/presets").json()["presets"]) == sorted(PRESETS)


@pytest.mark.parametrize("preset", PRESETS)
def test_preset_runs_from_start_to_result(preset_runs: dict[str, str], preset: str) -> None:
    run = finish(preset_runs[preset])
    assert run["status"] == "done", run["error"]

    result = get_result(run["run_id"])
    assert result["issues"] == {"malformed_rows": 0, "warnings": []}
    assert result["run"]["islands"] == [0, 1, 2, 3]
    assert result["migration"]["deliveries"]
    unavailable = {name for name, part in result["analyses"].items() if part["status"] != "ready"}
    # A sphere has a single optimum, so there is no network of them to show.
    assert unavailable == ({"optima"} if preset == "DE_Sphere" else set())


def test_streamed_run_sends_updates_while_it_searches() -> None:
    run_id = start_run("DE_Rastrigin", {**SMALL, "evaluation_budget": 40000, "target_generations": 200}, stream=True)
    arrived: dict[str, list[float]] = {}
    name, final = "", None
    with api.stream("GET", f"/runs/{run_id}/events", timeout=120) as events:
        for line in events.iter_lines():
            if line.startswith("event: "):
                name = line.removeprefix("event: ")
                arrived.setdefault(name, []).append(time.monotonic())
            elif line.startswith("data: ") and name == "final":
                final = json.loads(line.removeprefix("data: "))

    assert "error" not in arrived
    assert len(arrived["update"]) > 1
    # Updates held back by a proxy would all arrive together at the end.
    assert arrived["final"][0] - arrived["update"][0] > 2
    assert finish(run_id)["status"] == "done"
    assert final == get_result(run_id)


def test_third_run_waits_until_one_of_two_is_cancelled() -> None:
    first, second, third = [start_run("GA_TSP_KroA100", LONG) for _ in range(3)]
    wait_until_searching(second)
    assert get_run(third)["status"] == "queued"
    assert api.post(f"/runs/{first}/cancel").status_code == 202
    wait_until_searching(third)

    for run_id in (second, third):
        api.post(f"/runs/{run_id}/cancel").raise_for_status()
    for run_id in (first, second, third):
        assert finish(run_id)["status"] == "cancelled"
        wait_for(lambda run_id=run_id: not containers(f"archipelago.run_id={run_id}"), "removing the containers", 60)


def test_run_whose_master_dies_fails_and_removes_its_containers() -> None:
    run_id = start_run("GA_TSP_KroA100", LONG)
    wait_until_searching(run_id)
    docker("kill", *containers(f"archipelago.run_id={run_id}", "component=master"))
    run = finish(run_id)
    assert run["status"] == "failed"
    assert run["error"]["phase"] == "runner"
    wait_for(lambda: not containers(f"archipelago.run_id={run_id}"), "removing the containers", 60)


def test_run_survives_a_restart_of_the_services() -> None:
    run_id = start_run("GA_TSP_KroA100", LONG, stream=True)
    wait_until_searching(run_id)
    compose("restart", "api", "worker", "runner")
    wait_for(is_ready, "a healthy stack", 90)
    run = finish(run_id)
    assert run["status"] == "done", run["error"]
    assert get_result(run_id)["issues"]["malformed_rows"] == 0


def test_run_from_before_the_update_still_opens(old_run: str | None) -> None:
    if old_run is None:
        pytest.skip("needs DEPLOYED_BACKEND and DEPLOYED_RUNNER")
    runs = api.get("/runs", params={"status": "done"}).raise_for_status().json()["runs"]
    assert old_run in [run["run_id"] for run in runs]
    assert get_result(old_run)["run"]["run_id"] == old_run
