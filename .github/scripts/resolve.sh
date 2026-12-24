#!/usr/bin/env bash
# Turns the form's entries into commits that passed CI on main and writes the summary shown before approval.
set -euo pipefail
org=Archipelago-Framework

fail() {
    echo "::error::$1" >&2
    exit 1
}

resolve() {
    local repo=$1 entry=${2,,} deployed=$3
    if [[ $entry == current ]]; then
        [[ -n $deployed ]] || fail "$repo has no deployed version yet. Enter main or a commit SHA."
        echo "$deployed"
    elif [[ $entry == main || $entry =~ ^[0-9a-f]{7,40}$ ]]; then
        gh api "repos/$org/$repo/commits/$entry" --jq .sha
    else
        fail "$repo: enter main, current or a commit SHA."
    fi
}

require_ci() {
    local repo=$1 sha=$2 result
    result=$(gh api "repos/$org/$repo/actions/workflows/ci.yml/runs?branch=main&event=push&head_sha=$sha&per_page=1" \
        --jq '.workflow_runs[0] | .conclusion // .status // "missing"')
    [[ $result == success ]] || fail "$repo ${sha:0:7}: CI on main is '$result'. Pick a commit that passed."
}

summary_row() {
    local name=$1 repo=$2 old=$3 new=$4 change
    local url=https://github.com/$org/$repo
    if [[ -z $old ]]; then
        change="initial deployment"
    elif [[ $old == "$new" ]]; then
        change="unchanged"
    else
        change=$(gh api "repos/$org/$repo/compare/$old...$new" \
            --jq '[(select(.ahead_by > 0) | "\(.ahead_by) added"), (select(.behind_by > 0) | "\(.behind_by) removed")] | join(", ")')
        change="[$change]($url/compare/$old...$new)"
    fi
    echo "| $name | ${old:0:7} | [${new:0:7}]($url/commit/$new) | $change |"
}

deployed=$(gh api -H 'Accept: application/vnd.github.raw' "repos/$GITHUB_REPOSITORY/contents/versions.env?ref=production" 2>/dev/null) || deployed=
deployed_dashboard=$(sed -n 's/^DASHBOARD=//p' <<<"$deployed")
deployed_backend=$(sed -n 's/^BACKEND=//p' <<<"$deployed")
deployed_runner=$(sed -n 's/^RUNNER=//p' <<<"$deployed")

dashboard=$(resolve archipelago-dashboard "${DASHBOARD:?}" "$deployed_dashboard")
backend=$(resolve archipelago-backend "${BACKEND:?}" "$deployed_backend")
runner=$(resolve dEA-runner "${RUNNER:?}" "$deployed_runner")

require_ci archipelago-dashboard "$dashboard"
require_ci archipelago-backend "$backend"
require_ci dEA-runner "$runner"

printf '%s\n' "dashboard=$dashboard" "backend=$backend" "runner=$runner" \
    "deployed_backend=$deployed_backend" "deployed_runner=$deployed_runner" >>"$GITHUB_OUTPUT"
{
    echo "| | Deployed | New | Commits |"
    echo "|---|---|---|---|"
    summary_row Dashboard archipelago-dashboard "$deployed_dashboard" "$dashboard"
    summary_row Backend archipelago-backend "$deployed_backend" "$backend"
    summary_row Runner dEA-runner "$deployed_runner" "$runner"
} >>"$GITHUB_STEP_SUMMARY"
