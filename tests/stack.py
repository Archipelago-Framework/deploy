import os
import subprocess
import time
from collections.abc import Callable
from pathlib import Path
from typing import Any

import httpx

SITE = "https://localhost:18443"
LOGIN = ("archipelago", "test")

SMALL: dict[str, Any] = {
    "num_islands": 4,
    "evaluation_budget": 4000,
    "target_generations": 20,
    "migration.interval": 5,
    "termination.stagnation_generations": 0,
}

api = httpx.Client(base_url=f"{SITE}/api", auth=LOGIN, verify=False, timeout=30)

HERE = Path(__file__).parent
ENV = {
    **os.environ,
    "POSTGRES_PASSWORD": "test",
    "REDIS_PASSWORD": "test",
    "HOST_IP": "databases",
    "SITE_PASSWORD_HASH": "$2a$14$LB10jwbsIiR7QbpulxJMVOQFfuYNPgnAqIzVhQvRL8TVtK9wTtMJa",
    "DASHBOARD": os.environ.get("DASHBOARD", str(HERE / "dashboard")),
    "BACKEND": os.environ.get("BACKEND", "local"),
    "RUNNER": os.environ.get("RUNNER", "local"),
}


def docker(*args: str, env: dict[str, str] | None = None) -> str:
    done = subprocess.run(["docker", *args], env=env, capture_output=True, text=True, check=False)
    assert done.returncode == 0, f"docker {' '.join(args)}\n{done.stderr}"
    return done.stdout


def compose(*args: str, **versions: str) -> str:
    files = ["-f", str(HERE.parent / "compose.yaml"), "-f", str(HERE / "compose.yaml")]
    return docker("compose", "-p", "archipelago-tests", *files, *args, env={**ENV, **versions})


def wait_for[T](check: Callable[[], T], what: str, seconds: float) -> T:
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if value := check():
            return value
        time.sleep(0.5)
    raise AssertionError(f"{what} did not happen within {seconds:.0f} s")


def is_ready() -> bool:
    try:
        return api.get("/health").json()["ready"]
    except (httpx.HTTPError, ValueError, KeyError):
        return False


def start(**versions: str) -> None:
    island = f"ghcr.io/archipelago-framework/archipelago-island:{versions.get('RUNNER', ENV['RUNNER'])}"
    if not docker("images", "-q", island):
        docker("pull", "--quiet", island)
    compose("up", "-d", "--wait", "databases", "redis", **versions)
    compose("up", "-d", **versions)
    wait_for(is_ready, "a healthy stack", 90)


def start_run(preset: str, settings: dict[str, Any], stream: bool = False) -> str:
    body = {
        "run_name": f"test {preset}",
        "preset": preset,
        "run_settings": settings,
        "stream": stream,
        "clustering": {"lsh": True, "birch": True, "denstream": True},
    }
    response = api.post("/runs", json=body)
    assert response.status_code == 202, response.text
    return response.json()["run_id"]


def get_run(run_id: str) -> dict[str, Any]:
    return api.get(f"/runs/{run_id}").raise_for_status().json()


def get_result(run_id: str) -> dict[str, Any]:
    return api.get(f"/runs/{run_id}/result").raise_for_status().json()


def finish(run_id: str) -> dict[str, Any]:
    def finished() -> dict[str, Any] | None:
        run = get_run(run_id)
        return run if run["status"] in {"done", "failed", "cancelled"} else None

    return wait_for(finished, f"{run_id} finishing", 600)


def containers(*labels: str) -> list[str]:
    filters = [part for label in ("app=archipelago", *labels) for part in ("--filter", f"label={label}")]
    return docker("ps", "-q", *filters).split()


def wait_until_searching(run_id: str) -> None:
    wait_for(
        lambda: len(containers(f"archipelago.run_id={run_id}", "component=island")) == 4, "all islands starting", 600
    )
