# NODEBASE Self-Hosted Video Architecture Proposal

## Status

This is Phase 0 only. It defines the implementation boundary and review criteria. No video processing, upload, database, or deployment behavior is changed yet.

## Existing architecture assessment

- Fastify 5 and TypeScript provide the control plane.
- SQLite with WAL and versioned migrations is the existing durable database.
- Authentication uses hashed, HTTP-only session cookies, CSRF double-submit protection, and role checks.
- Current resource APIs are platform-admin-only until organization ownership is completed. Video APIs must not bypass this boundary.
- Existing `/api/files/upload` is a non-resumable multipart stream and is not suitable as the video ingestion implementation.
- The private Cloud, watch rooms, bot hosting, and runner are separate concerns. Video storage must be isolated from bot workspaces and Cloud blob IDs.
- Coolify provides the production reverse proxy. The repository does not contain a Caddy configuration; Caddy/Coolify routing is deployment infrastructure outside this Compose file.
- Docker Compose mounts `/srv/nodebase/data` into the panel and runner. The same host bind is the safest integration point for media and reverse-proxy static delivery.
- FFmpeg and FFprobe are not currently installed in the panel or runner images.
- The panel image contains Node 22 and the frontend build. Video processing should not share its process lifecycle.

## Proposed topology

```text
Browser
  │ authenticated upload chunks / metadata / telemetry
  ▼
Fastify panel
  ├── SQLite state and upload reservations
  ├── chunk finalization and metadata API
  └── authorization endpoint

Host /srv/nodebase/data/videos
  ├── uploads/{upload_session_id}.part
  ├── originals/{video_id}/source
  └── processed/{video_id}/...

Video worker (Compose service)
  ├── SQLite queue consumer
  ├── FFprobe/FFmpeg
  ├── process timeout and cancellation
  └── no public HTTP port

Browser
  │ HLS URL
  ▼
Coolify/Caddy
  ├── public videos → file_server
  └── private videos → panel forward_auth, then file_server
```

The video worker is optional and disabled by default. It must have no Docker socket, no bot-runner credentials, and no public domain.

## Storage layout

All paths are rooted in `NODEBASE_VIDEO_ROOT`, defaulting to `${NODEBASE_STORAGE_ROOT}/videos`.

```text
{NODEBASE_VIDEO_ROOT}/
  uploads/{session_id}.part
  originals/{video_id}/source.{ext}
  processed/{video_id}/
    master.m3u8
    360p/index.m3u8
    360p/segment-00001.m4s
    480p/index.m3u8
    720p/index.m3u8
    1080p/index.m3u8
    thumbnails/thumbnail.jpg
    metadata.json
  temporary/{video_id}/{job_id}/
```

All identifiers are UUIDs. Filenames are metadata only and are never used in paths. Processed output is written to a UUID temporary directory and atomically renamed only after validation.

Proposed environment variables:

- `NODEBASE_VIDEO_ENABLED=false`
- `NODEBASE_VIDEO_ROOT=/srv/nodebase/data/videos`
- `NODEBASE_VIDEO_UPLOAD_ROOT=/srv/nodebase/data/videos/uploads`
- `NODEBASE_VIDEO_ORIGINAL_ROOT=/srv/nodebase/data/videos/originals`
- `NODEBASE_VIDEO_PROCESSED_ROOT=/srv/nodebase/data/videos/processed`
- `NODEBASE_VIDEO_TEMP_ROOT=/srv/nodebase/data/videos/temporary`
- `NODEBASE_MAX_VIDEO_BYTES=5368709120`
- `NODEBASE_VIDEO_USER_QUOTA_BYTES=...`
- `NODEBASE_VIDEO_GLOBAL_QUOTA_BYTES=...`
- `NODEBASE_MIN_FREE_DISK_BYTES=...`
- `NODEBASE_STORAGE_RESERVE_PERCENT=10`
- `NODEBASE_VIDEO_KEEP_ORIGINAL=true`
- `NODEBASE_VIDEO_TRANSCODE_CONCURRENCY=1`
- `NODEBASE_VIDEO_FFMPEG_NICE=10`
- `NODEBASE_VIDEO_JOB_TIMEOUT_SECONDS=21600`
- `NODEBASE_VIDEO_SEGMENT_SECONDS=4`
- `NODEBASE_VIDEO_CPU_THRESHOLD_PERCENT=85`
- `NODEBASE_VIDEO_MEMORY_THRESHOLD_PERCENT=85`
- `NODEBASE_VIDEO_ANALYTICS_RETENTION_DAYS=90`
- `NODEBASE_VIDEO_PERSONALIZATION_DISCOVERY_PERCENT=10`

## Queue and worker

Use SQLite as the persistent queue. Redis and Elasticsearch are not justified for the initial implementation.

The queue is a small table of durable jobs. The worker claims the oldest runnable row in a SQLite transaction, increments attempts, sets `running`, and creates a process record. A restart reclaims stale `running` jobs after a configurable lease expires.

Default concurrency is 1. Admission pauses when:

- disk free bytes breach the configured reserve;
- memory pressure exceeds the threshold;
- sustained CPU pressure exceeds the threshold;
- SQLite or source files are unavailable;
- the worker process is shutting down.

Docker limits and `nice` are applied to the video-worker container/job. The implementation must detect `/sys/fs/cgroup`, `os.availableParallelism()`, and available process controls. `cpulimit` is not assumed.

FFprobe and FFmpeg run in the worker image only. The panel never spawns transcoding processes.

Job states:

`queued`, `uploading`, `uploaded`, `validating`, `processing`, `ready`, `failed`, `cancelled`, `deleting`.

## Upload protocol

Use an authenticated, TUS-like HTTP session rather than adding a resumable-upload dependency:

1. `POST /api/v1/videos/upload/session` creates an upload session and reserves capacity.
2. The response includes a UUID session ID and opaque upload token.
3. The browser sends `PATCH /api/v1/videos/upload/session/:id` with `Upload-Offset`, `Upload-Length`, `Content-Length`, and a chunk body.
4. The server rejects offset mismatch, validates the token hash, writes only to the session file, and returns the committed offset.
5. `POST /api/v1/videos/upload/session/:id/complete` verifies final size and closes the reservation.
6. Cancellation and expiry remove partial storage and release reservations.

MIME validation uses both the declared MIME and magic-byte/FFprobe validation. No source becomes a video row or processing job until the final size is complete and FFprobe reports a recognizable video stream.

Storage admission checks all of the following before a session is created:

- max source size;
- available disk;
- safety reserve (`max(10% of filesystem total, configured absolute reserve)`);
- global quota;
- user quota;
- active upload/session reservations;
- concurrent upload/session limit;

The reserve is enforced against free disk after planned output plus upload reservation. Reservation accounting is stored with the session and reconciled atomically at completion, cancellation, expiry, and failure.

## Database migration

Additive migration only.

Main tables:

- `videos`: owner, organization, title, description, filename, MIME, source size and path, duration, dimensions, codec, status, visibility, processed path, thumbnail path, storage size, original retention, timestamps.
- `video_upload_sessions`: UUID, owner/organization, video UUID, upload token hash, expected and uploaded sizes, reserved bytes, temporary path, expiry, status.
- `video_processing_jobs`: video, job type, status, priority, progress, stage, attempts, process lease, error, timestamps.
- `video_watch_events`: video, user, event type, watch duration, completion percentage, opaque session UUID, timestamp.
- `video_watch_aggregates`: video, user or public aggregate, watched seconds, view count, completion count, period, updated timestamp.
- `video_user_preferences`: user, category scores JSON or preference vector metadata, personalization opt-in, update timestamp.
- `video_saved_items`: user, video, created timestamp.
- `video_feedback`: user, video, feedback, updated timestamp.
- `video_recommendation_cache`: user, feed JSON, generation timestamp, expiry.
- `video_tags`: normalized tags and video associations.

SQLite foreign keys and indexes are required on owner, organization, status, creation time, category, and cache expiry. Raw IP address and device fingerprints are not stored.

## FFmpeg pipeline

1. Validate session and source signature.
2. FFprobe duration, width, height, rotation, codec, frame rate, and audio presence.
3. Create UUID temporary output.
4. Generate a JPEG thumbnail at a safe timestamp.
5. Select 360p, 480p, 720p, or 1080p profiles no larger than source height.
6. Never upscale.
7. Use H.264 (`libx264`) with AAC audio and a compatible MP4 fragment/HLS profile.
8. Generate 4-second HLS `.m3u8` and fragmented `.m4s` segments.
9. Generate `master.m3u8`.
10. Validate each expected playlist and segment.
11. Atomic rename from temporary to processed.
12. Update ready state only after validation.
13. Delete the upload temp file.
14. Delete the original only if retention policy requests it and processing is verified.

No source arguments or filter strings come from users. The worker builds a fixed allowlisted command.

## HLS delivery

Uploads and application bytes remain authorized by Fastify. Media bytes are not read by Fastify.

Public and discoverable media:

- Caddy/Coolify maps `/media/{video_id}/` to `${NODEBASE_VIDEO_PROCESSED_ROOT}/{video_id}/`.
- Caddy `file_server` handles `.m3u8`, `.m4s`, and thumbnails.

Private media:

- Caddy maps `/media/{video_id}/` to a short Caddy route.
- `forward_auth` calls Fastify `GET /api/v1/videos/:id/authorize-media`.
- The Fastify session checks video ownership/sharing and returns `204` with `Cache-Control: no-store` only after authorization.
- Caddy then serves the host bind-mounted processed directory through `file_server`.
- The panel rejects requests outside `/media/` and no raw original or temporary path is exposed.

The exact Caddy shape, placed in Coolify/custom Caddy configuration, is:

```caddy
@nodebase_video route /media/*

handle /media/public/* {
  uri strip_prefix /media/public
  root * /srv/nodebase/data/videos/processed-public
  file_server
  header /media/public/* Cache-Control "public, max-age=3600"
}

handle /media/private/* {
  uri strip_prefix /media/private
  root * /srv/nodebase/data/videos/processed
  forward_auth 127.0.0.1:3001 {
    uri /api/v1/videos/authorize-media
  }
  file_server
  header /media/private/* Cache-Control "private, no-store"
}
```

This illustrative route is not an assumed complete Coolify snippet: Coolify's external Caddy must receive the host bind, and private authorization must preserve the video UUID and requested path from Caddy to Fastify. Final configuration is verified in the deployment layer before rollout.

## API proposal

The existing `/api/v1` convention and existing CSRF/auth hooks are retained.

- `POST /api/v1/videos/upload/session`
- `PATCH /api/v1/videos/upload/session/:id`
- `POST /api/v1/videos/upload/session/:id/complete`
- `DELETE /api/v1/videos/upload/session/:id`
- `GET /api/v1/videos`
- `GET /api/v1/videos/:id`
- `PATCH /api/v1/videos/:id`
- `DELETE /api/v1/videos/:id`
- `GET /api/v1/videos/:id/processing`
- `POST /api/v1/videos/:id/reprocess`
- `POST /api/v1/videos/:id/cancel`
- `GET /api/v1/videos/:id/stream`
- `GET /api/v1/videos/:id/manifest`
- `POST /api/v1/videos/:id/thumbnail`
- `GET /api/v1/video/jobs`
- `GET /api/v1/video/jobs/:id`
- `POST /api/v1/video/jobs/:id/retry`
- `POST /api/v1/video/jobs/:id/cancel`
- `POST /api/v1/video/telemetry`
- `GET /api/v1/videos/recommendations`
- `POST /api/v1/videos/preferences/personalization`

All mutation routes use CSRF and the existing session guard. Video rows and upload sessions are organization-scoped before exposing ordinary-member access.

## Analytics and recommendations

Telemetry is batched by the frontend. Raw events are validated and rate-limited. Aggregates are persisted in `video_watch_aggregates`; detailed events expire according to retention configuration.

Ranking starts with:

- category and tag relevance;
- title/description lexical similarity using SQLite `LIKE`/FTS where practical;
- user watch/completion/feedback signals;
- saved-item signals;
- recent upload date;
- aggregate popularity with anti-viral smoothing;
- configurable discovery rate;
- diversity deduplication.

The initial feed is database-backed cache, not Redis. Cache entries expire and are invalidated on upload, preference, feedback, and history changes. A new-exposure rule reserves approximately 10% of feed candidates for low-view-count or recent videos.

Personalization can be disabled and watch history/telemetry deleted from one account action.

## Resource and rollback design

Add one optional Compose service:

- no public port;
- read-write shared video bind mount;
- 1 CPU and 512 MB-1 GB memory defaults, adjusted in Compose;
- no Docker socket;
- read-only root filesystem where practical;
- `stop_grace_period`;
- SQLite queue lease recovery.

Rollout is disabled until migration, worker image, storage mount, and reverse proxy routes are verified.

Rollback:

- set `NODEBASE_VIDEO_ENABLED=false`;
- stop the worker service;
- preserve database migrations and source files;
- remove only new reverse-proxy routes;
- keep existing Cloud/Watch/bot behavior unchanged;
- restore prior Compose image and environment values;
- delete only temporary/processed video data through the video deletion service, never broad recursive paths.
