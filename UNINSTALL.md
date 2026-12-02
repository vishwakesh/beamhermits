# Uninstalling Beam Hermit

```bash
bh uninstall
```

Select one:

1. Remove containers and application; preserve data.
2. Remove application and configuration; preserve data.
3. Permanently delete containers, configuration, database, backups, and user data.

Option 3 requires a second explicit `YES` confirmation.

The installation directory defaults to `/opt/beamhermit`. Storage is also there by default, but may be on a separate customized path; option 3 displays both paths and removes both only after the explicit confirmations.
