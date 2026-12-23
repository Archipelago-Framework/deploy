# shellcheck shell=bash disable=SC2154
# Port 22 is open to the internet for GitHub, so passwords must be off. Stops first if that would lock the admin out.
# sshd needs /run/sshd even to print its settings, and Ubuntu only creates it once someone connects.
install -d -m 755 /run/sshd
ssh_settings=$(sshd -T)
if grep -qE '^(password|kbdinteractive)authentication yes' <<<"$ssh_settings"; then
    admin_home=$(getent passwd "${SUDO_USER:-root}" | cut -d : -f 6)
    [[ -s $admin_home/.ssh/authorized_keys ]] || fail "SSH still allows passwords. Add your own SSH key to this VM, then run this again."
    write_config /etc/ssh/sshd_config.d/00-archipelago.conf 644 root <<CONF
PasswordAuthentication no
KbdInteractiveAuthentication no
CONF
    sshd -t
    systemctl try-reload-or-restart ssh
fi

# The GitHub key can run one command as root, deploy.sh with no arguments, and nothing else.
id deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/bash deploy
write_config /etc/sudoers.d/archipelago 440 root <<SUDO
deploy ALL=(root) NOPASSWD: $app/deploy.sh ""
SUDO
visudo -cf /etc/sudoers.d/archipelago >/dev/null
if [[ -n $deploy_key ]]; then
    ssh-keygen -lf - <<<"$deploy_key" >/dev/null || fail "The second argument isn't an SSH public key."
    install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
    write_config /home/deploy/.ssh/authorized_keys 600 deploy <<KEY
restrict,command="sudo $app/deploy.sh" $deploy_key
KEY
    chown deploy /home/deploy/.ssh/authorized_keys
fi
[[ -s /home/deploy/.ssh/authorized_keys ]] || fail "Usage: sudo setup/setup.sh VM_ADDRESS 'SSH PUBLIC KEY'"

password_hash=$(saved SITE_PASSWORD_HASH site.env)
if [[ -z $password_hash ]]; then
    site_password=$(openssl rand -hex 16)
    password_hash=$(caddy hash-password --plaintext "$site_password")
    echo "Site login, shown only once: archipelago / $site_password"
fi
write_config "$app/site.env" 600 root <<SITE
VM_ADDRESS=$address
SITE_PASSWORD_HASH=$password_hash
SITE
site_changed=$changed
write_config /etc/systemd/system/caddy.service.d/archipelago.conf 644 root <<UNIT
[Service]
EnvironmentFile=$app/site.env
UNIT
if [[ $changed == true ]]; then site_changed=true; fi
write_config /etc/caddy/Caddyfile 644 root <Caddyfile
if [[ $changed == true || $site_changed == true ]]; then
    systemctl daemon-reload
    systemctl restart caddy
fi
