# Installing Beam Hermit

## Supported VPS platforms

- Ubuntu 22.04 or 24.04
- Debian 12 or newer
- amd64 or arm64
- Root or sudo access
- At least 2 GB RAM recommended
- At least 10 GB available disk

For Android devices, use the native Termux installer described in [README.md](README.md#android-with-termux). Termux mode runs the panel without Docker; bot execution requires a separate Linux runner.

## GitHub installation

The installer uses the latest published release, or pulls the `main` branch source archive if no release is available.

```bash
curl -fsSL https://raw.githubusercontent.com/vishwakesh/beamhermits/main/install.sh | bash
```

The installer displays:

1. Quick installation
2. Advanced installation
3. Existing installation repair
4. Exit

## Advanced installation

```bash
curl -fsSL https://raw.githubusercontent.com/vishwakesh/beamhermits/main/install.sh | bash -s -- --advanced
```

You can customize:

- Installation and storage directories
- Web panel port
- Domain and HTTPS
- Docker CPU and memory limits
- A media-concurrency setting reserved for a future processing worker

## Manual Docker installation

```bash
git clone https://github.com/vishwakesh/beamhermits.git beamhermit
cd beamhermit
cp .env.example config/beamhermit.env
# Replace every placeholder in config/beamhermit.env
docker compose --env-file config/beamhermit.env up -d --build
docker compose ps
curl -fsS http://127.0.0.1:3001/api/health
```

Do not expose runner port `3099` publicly.

The application uses SQLite, so there is no separate database container or external database credential to configure. The current Watch upload/player flow serves MP4/WebM progressively; a transcoding worker and HLS are not yet included.
