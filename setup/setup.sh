#!/usr/bin/env bash
set -euo pipefail
umask 022
cd "$(dirname "$0")/.."
app=/opt/archipelago

fail() {
    echo "$1" >&2
    exit 1
}

# Installs stdin as a file and sets $changed, so services restart only when they need to.
write_config() {
    local path=$1 mode=$2 group=$3 new
    new=$(mktemp)
    cat >"$new"
    changed=false
    if ! cmp -s "$new" "$path"; then
        install -D -m "$mode" -g "$group" "$new" "$path"
        changed=true
    fi
    rm "$new"
}

saved() {
    if [[ -f $app/$2 ]]; then sed -n "s/^$1=//p" "$app/$2"; fi
}

[[ $EUID == 0 ]] || fail "Run this with sudo."
[[ $(. /etc/os-release && echo "$ID $VERSION_ID") == "ubuntu 26.04" && $(uname -m) == x86_64 ]] || fail "This needs Ubuntu 26.04 on x86-64."

address=${1:-$(saved VM_ADDRESS site.env)}
[[ $address =~ ^[a-z0-9.-]+$ ]] || fail "Usage: sudo setup/setup.sh VM_ADDRESS 'SSH PUBLIC KEY'"
deploy_key=${2:-}

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -yq docker.io docker-compose-v2 postgresql redis-server cron curl jq gpg openssl unattended-upgrades
if [[ ! -f /etc/apt/sources.list.d/caddy-stable.list ]]; then
    curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt -o /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -q
fi
apt-get install -yq caddy

install -d -m 755 "$app" "$app/dashboards"
install -d -m 700 "$app/backups"
install -m 755 deploy/deploy.sh deploy/backup.sh "$app/"
install -m 644 compose.yaml admin.yaml "$app/"

# Containers reach Postgres and Redis at the VM's address on Docker's own network, which the internet can't route to.
if [[ ! -f $app/secrets.env ]]; then
    write_config "$app/secrets.env" 600 root <<SECRETS
POSTGRES_PASSWORD=$(openssl rand -hex 32)
REDIS_PASSWORD=$(openssl rand -hex 32)
ADMIN_PASSWORD=$(openssl rand -hex 16)
HOST_IP=$(docker network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')
SECRETS
fi

source setup/databases.sh
source setup/access.sh
docker compose --env-file "$app/secrets.env" -f "$app/admin.yaml" up -d --pull always --quiet-pull

# Sundays at 20:17 UTC on a VM left in its default time zone.
write_config /etc/cron.d/archipelago-backup 644 root <<CRON
17 20 * * 0 root $app/backup.sh 2>&1 | logger -t archipelago-backup
CRON

echo
echo "The VM is ready. Set these in the production environment on GitHub:"
echo "  VM_ADDRESS    $address"
echo "  SSH_HOST_KEY  $(cut -d ' ' -f 1,2 /etc/ssh/ssh_host_ed25519_key.pub)"
echo
echo "Drizzle is at https://$address:4983, with ADMIN_PASSWORD from $app/secrets.env."
