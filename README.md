# deploy

**Archipelago** is an explainability platform for distributed (island-model) evolutionary algorithms.

This repo deploys all of Archipelago to an Ubuntu VM. It has the VM setup scripts, the service configuration and the GitHub Actions workflow that builds and deploys each version.

## VM Setup

1. Create an Ubuntu 26.04 x86-64 VM (any provider works) with a static IP, and point the domain's A record to it. Open ports 22, 80 and 443 to everyone, and restrict 4983 to your IP.

2. Create a deploy key:

   ```bash
   ssh-keygen -t ed25519 -N '' -C archipelago-gh-deploy -f deploy.pem
   ```

3. SSH into the VM and run the setup:

   ```bash
   git clone https://github.com/Archipelago-Framework/deploy
   cd deploy
   sudo setup/setup.sh DOMAIN 'CONTENTS OF deploy.pem.pub'
   ```

> **Note:** Save `deploy.pem` and the values the setup prints in the `production` environment on GitHub.

If any changes outside `.github/` are made, run `git pull` and `sudo setup/setup.sh` again on the VM.

## Deploy

To initiate a deployment, run **Actions → Deploy → Run workflow** with `main`, a commit SHA or `current` (keeps the deployed version) for each part, then check the changes and approve.

## View the Database (Drizzle Gateway)

1. Open `https://DOMAIN:4983` and log in with `ADMIN_PASSWORD` from `/opt/archipelago/secrets.env` on the VM.
2. Connect to `postgresql://archipelago:POSTGRES_PASSWORD@HOST_IP:5432/archipelago`, with the values from the same file.

## LICENSE

The project is licensed under the [MIT License](LICENSE).
