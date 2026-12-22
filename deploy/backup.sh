#!/usr/bin/env bash
# Runs weekly from cron and before every deploy that restarts the backend.
set -euo pipefail
umask 077
cd /opt/archipelago/backups

name=$(date -u +%Y-%m-%dT%H%M%SZ).dump
trap 'rm -f "$name.partial"' EXIT
runuser -u postgres -- pg_dump -Fc archipelago >"$name.partial"
mv "$name.partial" "$name"
find . -name '*.dump' -mtime +13 -delete
echo "Database backed up to /opt/archipelago/backups/$name"
