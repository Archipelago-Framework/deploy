import os
from collections.abc import Iterator
from pathlib import Path

import pytest

from stack import ENV, SMALL, compose, containers, finish, start, start_run

PRESETS = [
    "DE_Rastrigin",
    "DE_Sphere",
    "ES_Schwefel",
    "GA_Knapsack",
    "GA_TSP_Berlin52",
    "GA_TSP_KroA100",
    "GP_Nguyen7",
    "GP_Yacht",
    "PSO_Ackley",
]


# With DEPLOYED_BACKEND and DEPLOYED_RUNNER set, the database is first used by the deployed versions, then updated.
@pytest.fixture(scope="session", autouse=True)
def old_run(request: pytest.FixtureRequest) -> Iterator[str | None]:
    assert Path(ENV["DASHBOARD"], "index.html").exists(), f"No dashboard build in {ENV['DASHBOARD']}."
    # The runner adopts every experiment container it finds, so it must not meet those of another stack.
    assert not containers(), "Experiments are running on this machine. Wait for them to end."
    old = None
    try:
        if os.environ.get("DEPLOYED_BACKEND"):
            start(BACKEND=os.environ["DEPLOYED_BACKEND"], RUNNER=os.environ["DEPLOYED_RUNNER"])
            old = start_run("DE_Sphere", SMALL)
            assert finish(old)["status"] == "done"
        start()
        yield old
    finally:
        if request.session.testsfailed:
            print(compose("logs", "--tail", "80", "api", "worker", "runner"))
        compose("down", "-v", "--timeout", "5")


@pytest.fixture(scope="session")
def preset_runs(old_run: str | None) -> dict[str, str]:
    return {preset: start_run(preset, SMALL) for preset in PRESETS}
