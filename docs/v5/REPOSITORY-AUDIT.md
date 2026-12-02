# NODEBASE V5 Repository Audit

## Existing features

- React 18/Vite 6/TypeScript frontend with a shared shell, account/authentication, bots, File Cloud, nodes, backups, activity, settings and Watch.
- Fastify/SQLite backend with setup, login, sessions, CSRF, organizations, bot lifecycle, encrypted bot environment variables, private file blobs, nodes and Watch rooms.
- Docker runner for Node.js/Python bot lifecycle, status, logs, resource statistics and restricted console commands.
- Watch alpha with MP4/WebM Cloud selection, private and discoverable-private rooms, invitations, guest sessions, HTTP playback polling, range media delivery, chat and a host-controlled queue.

## Existing UI and API map

- Shared theme tokens and light/dark modes exist in `frontend/src/design-system/tokens.css`.
- The application is monolithic in `frontend/src/main.tsx`, with Watch isolated in `frontend/src/features/watch/WatchPage.tsx`.
- Existing API services cover auth, bots, files, backups, nodes, activity, settings and Watch through the shared typed `API` function.
- Resource monitoring reads `/api/dashboard` and node telemetry. Bot, file, backup and Watch operations use real control-plane endpoints.

## Incomplete or missing surfaces

- Hosting templates, deployment history and dedicated resource monitoring needed stronger route-level presentation.
- The desktop shell did not expose a complete product-area hierarchy or mobile bottom navigation.
- Remote bot scheduling is not implemented; nodes report connectivity and telemetry only.
- Watch discovery has no full join-request admission workflow.
- HLS, resumable uploads, WebSockets, processing analytics and queue reorder/advance are not implemented.
- Regular organization members are intentionally blocked from V3 resource APIs until tenant ownership is complete.

## Risks

- `better-sqlite3` must be rebuilt with the repository's supported Node 22 runtime.
- HTTP Watch polling remains coarse and is not a WebSocket synchronization transport.
- Multi-node scheduling cannot be implied from heartbeat status.
- Template cards must never imply bundled executable source where no template archive exists.

## Implementation sequence used

1. Restore workspace type safety and native test runtime compatibility.
2. Extend the shared shell with the Hosting, Watch, Cloud and Infrastructure hierarchy.
3. Add dedicated template, deployment and monitoring states.
4. Preserve Cloud and Watch API integration and security boundaries.
5. Verify the frontend build, workspace typechecks and API tests.

## Latest implementation increment

- Added a seven-step bot creation/import wizard with runtime, source, startup, environment, resource and review states.
- Added dedicated Hosting Templates, Deployments and Resource Monitoring routes.
- Added persisted Watch room settings updates for title, description, category, visibility, participant limit, approval, chat and viewer playback control.
- Added an honest Watch analytics not-yet-implemented state and retained the existing progressive media boundary.
- Preserved disabled states for Git-based source linking and remote scheduling, where no API implementation exists.
