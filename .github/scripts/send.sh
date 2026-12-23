#!/usr/bin/env bash
# Sends the versions and the built dashboard to the VM, where the SSH key can only run deploy/deploy.sh.
set -euo pipefail
umask 077
cd "$RUNNER_TEMP"

printf '%s\n' "DASHBOARD=$DASHBOARD" "BACKEND=$BACKEND" "RUNNER=$RUNNER" >release/versions.env
printf '%s\n' "$SSH_KEY" >key
printf '%s %s\n' "$VM_ADDRESS" "$SSH_HOST_KEY" >known_hosts
trap 'rm -f key' EXIT

tar -cz -C release versions.env dashboard |
    ssh -T -i key -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=known_hosts \
        -o ConnectTimeout=20 -o ServerAliveInterval=15 "deploy@$VM_ADDRESS"
