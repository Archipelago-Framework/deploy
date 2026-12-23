#!/usr/bin/env bash
set -euo pipefail
umask 022
cd /opt/archipelago

exec 9>deploy.lock
flock -n 9 || { echo "Another deploy is still running." >&2; exit 1; }

fail() {
    echo "$1" >&2
    exit 1
}

version() {
    sed -n "s/^$1=//p" "$2"
}

stack() {
    docker compose --env-file secrets.env --env-file "$1" "${@:2}"
}

api_ready() {
    curl -fsS --max-time 5 http://127.0.0.1:8000/health 2>/dev/null | jq -e .ready >/dev/null
}

site_ready() {
    local address
    address=$(version VM_ADDRESS site.env)
    curl -fsS --max-time 5 --connect-to "$address:443:127.0.0.1:443" "https://$address/api/health" 2>/dev/null | jq -e .ready >/dev/null
}

# Nothing in /health covers the workers, but a container that crashed has been restarted at least once.
no_crashes() {
    local restarts
    sleep 5
    restarts=$(stack "$1" ps -aq | xargs docker inspect -f '{{.RestartCount}}') && ! grep -qv '^0$' <<<"$restarts"
}

wait_for() {
    for _ in {1..40}; do
        if "$1"; then return 0; fi
        sleep 3
    done
    echo "$1 did not succeed within 2 minutes." >&2
    return 1
}

require_idle() {
    local unfinished
    unfinished=$(runuser -u postgres -- psql -XAt archipelago -c "SELECT count(*) FROM runs WHERE status NOT IN ('done', 'failed', 'cancelled')")
    [[ $unfinished == 0 ]] || fail "Unfinished runs: $unfinished. Use 'Re-run failed jobs' once the runs end."
}

# Closes the site before the second check, so no run can start in between.
close_site() {
    if api_ready; then
        require_idle
        systemctl stop caddy
        sleep 1
        require_idle
    else
        [[ -z $(docker ps -q --filter label=app=archipelago) ]] || fail "The API is down but experiments are still running. Use 'Re-run failed jobs' once they end."
        echo "The API is already down and no experiments are running."
        systemctl stop caddy
    fi
}

# Runs inside an if, where set -e is off, so every step is chained.
activate() {
    if [[ $restart == true ]]; then
        stack "$1" --progress quiet up -d --force-recreate --remove-orphans && wait_for api_ready && no_crashes "$1" || return 1
    fi
    ln -sfn "dashboards/$(version DASHBOARD "$1")" dashboard && systemctl start caddy && wait_for site_ready
}

# Certificate errors, then container logs. GitHub shows this output publicly, so the passwords are masked.
show_logs() {
    journalctl -u caddy -n 200 -o cat | grep '"level":"error","ts":[0-9.]*,"logger":"tls' | tail -3 || true
    stack "$1" logs --tail 40 2>&1 | sed -e "s/$(version POSTGRES_PASSWORD secrets.env)/***/g" -e "s/$(version REDIS_PASSWORD secrets.env)/***/g"
}

remove_old_versions() {
    find dashboards -mindepth 1 -maxdepth 1 ! -name "$(version DASHBOARD deployed.env)" -exec rm -rf {} +
    docker images --filter 'reference=ghcr.io/archipelago-framework/*' --format '{{.Repository}}:{{.Tag}}' |
        grep -vE ":($(version BACKEND deployed.env)|$(version RUNNER deployed.env))$" | xargs -r docker rmi >/dev/null || true
}

main() {
    incoming=$(mktemp -d -p .)
    trap 'rm -rf "$incoming"; systemctl start caddy' EXIT
    tar -xz --no-same-owner --no-same-permissions -C "$incoming" versions.env dashboard
    [[ -z $(find "$incoming" ! -type f ! -type d) && -s $incoming/dashboard/index.html ]] || fail "The upload isn't a built dashboard."

    for name in DASHBOARD BACKEND RUNNER; do
        sha=$(version "$name" "$incoming/versions.env")
        [[ $sha =~ ^[0-9a-f]{40}$ ]] || fail "$name isn't a commit SHA."
        echo "$name=$sha"
    done >next.env
    dashboard=dashboards/$(version DASHBOARD next.env)
    [[ -d $dashboard ]] || mv "$incoming/dashboard" "$dashboard"
    chmod -R u=rwX,go=rX "$dashboard"

    # The hash covers the images and compose.yaml, so a dashboard-only deploy leaves healthy containers alone.
    stack next.env config --hash '*' >next.hash
    restart=false
    if ! cmp -s next.hash deployed.hash || ! api_ready; then
        restart=true
        stack next.env pull --quiet --policy missing
        island=ghcr.io/archipelago-framework/archipelago-island:$(version RUNNER next.env)
        docker image inspect "$island" >/dev/null 2>&1 || docker pull --quiet "$island"
        close_site
        ./backup.sh
    fi

    if ! activate next.env; then
        show_logs next.env
        if [[ -f deployed.env ]]; then
            echo "The new version failed. Restoring the previous deployment."
            if activate deployed.env; then echo "The previous version is deployed again."; else echo "The previous version failed too."; fi
        fi
        exit 1
    fi
    mv next.env deployed.env
    mv next.hash deployed.hash
    remove_old_versions
    echo "Deployed:"
    cat deployed.env
}

# tee -p keeps going if the SSH connection drops, so a deploy never stops halfway.
main 2>&1 | tee -p deploy.log
