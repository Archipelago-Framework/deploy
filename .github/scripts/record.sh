#!/usr/bin/env bash
# Commits the deployed versions to the production branch with the deployment history.
set -euo pipefail

if git rev-parse --verify -q origin/production >/dev/null; then
    git switch production
else
    git switch --orphan production
fi
cp "$RUNNER_TEMP/release/versions.env" versions.env
git add versions.env
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit --allow-empty -m "chore: deploy dashboard ${DASHBOARD:0:7}, backend ${BACKEND:0:7} & runner ${RUNNER:0:7}"
gh auth setup-git
git push origin production
