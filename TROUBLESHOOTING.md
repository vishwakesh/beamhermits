# Beam Hermit Troubleshooting

## Run diagnostics

```bash
bh doctor
bh status
bh logs
```

## Docker is unavailable

```bash
systemctl status docker
sudo systemctl enable --now docker
docker info
```

Do not run the panel without the Docker daemon.

## Port conflict

Select another panel port during advanced installation, or stop the service occupying the configured port.

```bash
sudo ss -ltnp
```

## Application is unhealthy

```bash
bh logs panel
bh logs runner
curl -v http://127.0.0.1:3001/api/health
```

## Disk or permission errors

```bash
df -h
sudo chown 1000:1000 /opt/beamhermit/storage /opt/beamhermit/storage/{db,bots,file-blobs,backups,tmp}
bh doctor
```

The installer configures the writable storage directories for the panel's unprivileged container user. Avoid recursive ownership changes on large media directories unless you have checked their existing ownership.

## Repair an installation

```bash
curl -fsSL https://github.com/vishwakesh/nodebase/releases/latest/download/install.sh | bash -s -- --repair
```
