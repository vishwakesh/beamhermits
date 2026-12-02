# Beam Hermit Quickstart

## Install

```bash
curl -fsSL https://github.com/vishwakesh/nodebase/releases/latest/download/install.sh | bash
```

Choose Quick installation. The default directory is `/opt/beamhermit`.

## Verify

```bash
bh status
bh doctor
```

Open `http://SERVER_IP:3001` unless HTTPS was enabled during advanced installation.

Complete first-run administrator setup using the setup key from `<installation>/config/beamhermit.env` (default: `/opt/beamhermit/config/beamhermit.env`).

## Manage

```bash
bh logs
bh restart
bh backup
bh update
```
