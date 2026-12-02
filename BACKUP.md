# Beam Hermit Backups

## Create a backup

```bash
bh backup
```

Media storage is excluded by default.

```bash
bh backup --media
bh backup --destination /mnt/backup
```

Each backup has an adjacent SHA-256 checksum.

Backups always include configuration, the Compose file, version metadata, and a consistent SQLite database snapshot. `--media` additionally includes bot projects and File Cloud blobs. Store copies off-host for protection against VPS or disk loss.

## Restore

```bash
bh restore /path/to/beamhermit-backup.tar.gz
```

Restoration verifies the checksum and archive paths, requires explicit confirmation, and creates a pre-restore backup before replacing configuration/database data. A media backup merges its bot projects and File Cloud blobs into the currently configured storage directory.
