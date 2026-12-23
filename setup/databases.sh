# shellcheck shell=bash disable=SC2154
postgres_password=$(saved POSTGRES_PASSWORD secrets.env)
redis_password=$(saved REDIS_PASSWORD secrets.env)
host_ip=$(saved HOST_IP secrets.env)

# At boot both must wait for Docker, because the address they listen on doesn't exist before it.
for unit in postgresql@ redis-server; do
    write_config "/etc/systemd/system/$unit.service.d/archipelago.conf" 644 root <<UNIT
[Unit]
After=docker.service
Wants=docker.service
UNIT
done
systemctl daemon-reload

write_config /etc/postgresql/18/main/conf.d/archipelago.conf 644 postgres <<CONF
listen_addresses = 'localhost,$host_ip'
CONF
hba=/etc/postgresql/18/main/pg_hba.conf
# Covers the subnets in compose.yaml (172.28.0.x) and admin.yaml (172.28.1.x).
rule="host archipelago archipelago 172.28.0.0/23 scram-sha-256"
if ! grep -qxF "$rule" "$hba"; then
    echo "$rule" >>"$hba"
    changed=true
fi
if [[ $changed == true ]]; then systemctl restart postgresql@18-main; fi

runuser -u postgres -- psql -Xq -v ON_ERROR_STOP=1 <<SQL
SELECT 'CREATE ROLE archipelago LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'archipelago') \gexec
ALTER ROLE archipelago PASSWORD '$postgres_password';
SELECT 'CREATE DATABASE archipelago OWNER archipelago' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'archipelago') \gexec
SQL

# noeviction because Redis holds the job queue and live run logs, which must never be dropped to free memory.
write_config /etc/redis/archipelago.conf 640 redis <<CONF
bind 127.0.0.1 $host_ip
requirepass $redis_password
appendonly yes
maxmemory 2gb
maxmemory-policy noeviction
CONF
if ! grep -qxF "include /etc/redis/archipelago.conf" /etc/redis/redis.conf; then
    echo "include /etc/redis/archipelago.conf" >>/etc/redis/redis.conf
    changed=true
fi
if [[ $changed == true ]]; then systemctl restart redis-server; fi
