# Beam Hermit

Beam Hermit is a self-hosted infrastructure and private media workspace for Discord bot hosting, File Cloud, watch rooms, nodes, backups, and application activity.

## One-command install

No existing domain is assumed. The installer uses the latest GitHub release when available, or downloads the `main` branch from this repository if no release is published:

```bash
curl -fsSL https://raw.githubusercontent.com/vishwakesh/beamhermits/main/install.sh | bash
```

Ubuntu 22.04+, Ubuntu 24.04, Debian 12+, amd64, and arm64 are supported targets.

### Android with Termux

Install Termux from F-Droid or GitHub, open it, then run this single command:

```bash
curl -fsSL https://raw.githubusercontent.com/vishwakesh/beamhermits/main/termux-install.sh | bash
```

This installs and starts the panel natively in Termux; open `http://127.0.0.1:3001` in the Android browser. The installer prints the one-time setup key. Manage it with `beamhermit start`, `stop`, `status`, `logs`, or `update`. Android may stop background processes when Termux is restricted by battery optimization.

Termux mode does not run Docker or bot containers. Bot execution requires a Docker runner on a separate Linux host. The VPS installer below remains the supported option for the full service stack.

## Management

```bash
beamhermit install
beamhermit setup
beamhermit start
beamhermit stop
beamhermit restart
beamhermit status
beamhermit logs
beamhermit update
beamhermit backup
beamhermit restore <backup>
beamhermit doctor
beamhermit version
beamhermit uninstall

# Short alias
bh status
```

Default installation: `/opt/beamhermit`.

## Architecture

- Fastify and TypeScript control plane
- React 18 and Vite frontend
- SQLite with migrations
- Separate Docker runner
- Private disk-backed File Cloud
- Docker Compose deployment
- Optional HTTPS through Caddy

The current Watch player streams uploaded MP4/WebM files progressively. HLS transcoding and a dedicated media-processing worker are not part of this release; the advanced-wizard media concurrency value is reserved and does not start or limit a processing service.

Production secrets are generated locally and stored in `/opt/beamhermit/config/beamhermit.env` with restrictive permissions.

## Local development

Use Node.js 22 and npm. From the repository root:

```bash
npm ci
cp .env.example .env
```

Edit `.env` before starting the application: replace both setup-key values with the same random value, replace both encryption-key values with the same base64-encoded 32-byte key, set `FRONTEND_ORIGIN=http://localhost:5173`, and point the storage paths to a writable local directory. Generate values with:

```bash
openssl rand -hex 32
openssl rand -base64 32
```

Start the API and Vite frontend together with `npm run dev`, then open `http://localhost:5173`. The Vite development server proxies `/api` requests to the backend on port 3001. Bot execution additionally requires Docker and the runner: start it in another terminal with `RUNNER_TOKEN` set to the same random token as the backend and `WORKSPACE_ROOT` set to the configured bot storage directory.

Run the workspace checks with:

```bash
npm run typecheck
npm test
npm run build
```

## Documentation

- [INSTALL.md](INSTALL.md)
- [QUICKSTART.md](QUICKSTART.md)
- [UPGRADE.md](UPGRADE.md)
- [BACKUP.md](BACKUP.md)
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md)
- [UNINSTALL.md](UNINSTALL.md)
