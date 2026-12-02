# Upgrading Beam Hermit

```bash
bh update
```

The update command:

1. Creates a backup.
2. Downloads the latest GitHub Release.
3. Rebuilds and replaces containers.
4. Runs existing SQLite migrations.
5. Restarts services.
6. Verifies application health.

To install a specific release:

```bash
bh update --tag vX.Y.Z
```

User configuration and persistent storage are preserved. The previous application source is restored automatically if the new deployment fails its health check. A backup is also created before updating; its directory is `<installation>/backups`, including when the installation directory was customized.

The application currently uses its bundled SQLite database; there is no external database service to configure. SQLite migrations run when the updated panel starts.
