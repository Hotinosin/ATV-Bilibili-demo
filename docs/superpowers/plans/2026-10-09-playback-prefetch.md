# Playback Prefetch

## Implementation Batches

1. Reuse the existing PlayContextCache for stable-focus prefetch and detail-to-player handoff. Keep metadata requests deduplicated, bounded and time-limited.
2. Start asset/index warmup on detail entry, reuse list metadata, and release unused preparation on refresh, disappearance, account changes and memory pressure. Never discard a playing item's owned resources.
3. Compile and run cache/lifecycle regression checks together. Add timing diagnostics for detail readiness and playback context preparation.

## Boundary

Only warmed initialization bytes and one segment per primary video/default audio rendition use a loopback HTTP URI. Other segments retain direct CDN access. Each resource retains at most 4 MiB of segment bytes, each range is at most 2 MiB, and at most four prepared resources are retained. Unsupported/oversized/failed ranges fall back to CDN. Adaptive codec/quality selection can miss the warmed video rendition; do not promise a cache hit for every stream or a zero-wait first frame.

## Acceptance

Verify metadata reuse, cancellation generations, TTL, bounded capacity and failed-request recovery. Native playback and measured first-frame latency remain separate acceptance from compilation and source-contract checks.

## Progress (2026-10-09)

- Implemented stable-focus prefetch (750 ms), shared metadata/context requests, detail asset/SIDX warmup, and detail-to-player handoff for regular video.
- Implemented 60-second expiration, bounded entries, refresh/session/memory-pressure cleanup, late-result rejection, and fresh-context retry. Active playback retains its owned media.
- Passed simulator build, Swift 6 cache runtime checks, feed lifecycle, player loading, collection tab lifecycle and season race checks. Dedicated simulator testPlaybackNavigation passed.
- Initial batch deferred segment bytes and first-frame/memory acceptance; the follow-up below implements and exercises those paths.
- Follow-up: warmup completion now checks cancellation and generation before reusing prepared media. A runtime fixture using the production manager verifies an old completion cannot return the new generation's cached media.
- Prepare video and default audio SIDX concurrently, not every rendition. Reusable segment bytes now include initialization and the segment containing the server resume position (matching CID); SIDX firstOffset is respected by both preload and playback.
- Binary HTTP response and loopback-only binding implemented. BiliNetwork tests (including binary integrity and projection protocol regression), production range/download runtime fixtures, metadata/warmup races, detail/feed lifecycle, player loading and season/collection checks passed.
- Ordinary playback now passes the manager into BVideoPlayPlugin; favorite/follows/watch-later overrides share their browse scope. Background cleanup added; quality/audio preference changes invalidate prepared media.
- Deterministic regression verifies a cancelled detail waiter cannot remove a player's shared preparation. The same-generation preparation remains reusable; scope cancellation still rejects late completion.
- Dedicated simulator playback navigation passed and logs confirm actual cached initialization/audio segment reads. Observed first-frame readiness: 1308 ms and 1012 ms, measured from player-container construction. These are samples, not a controlled before/after benchmark.
- Three-cycle playback/return passed (`/tmp/atv-prefetch-complete-ui.log`). Across 41 RSS samples, peak was 584.0 MiB and the last post-exit sample was 261.3 MiB; memory fell after exit rather than remaining at the playback peak. RSS is simulator resident memory, not real-device footprint or a proof of indefinite leak freedom.
- Previous test's search-return stopping condition was stale, and its second run clicked before explicit focus synchronization; tests now identify the source card and explicitly focus the play action.
- Final follow-up publishes successfully completed same-generation shared preparation into the bounded cache even when one waiter is cancelled; capacity and full-scope release have runtime coverage. Local history progress now takes precedence over server progress, with resume position included in the prepared-media key. Latest build and final playback smoke test passed (`/tmp/atv-prefetch-final-build.log`, `/tmp/atv-prefetch-finish-ui.log`); cached bytes were served and first-frame readiness was 1244 ms.

## Result

Implementation and automatic acceptance are complete for the regular-video prefetch/warmup scope. The original full-resolution detail background, AVKit controls, and manual quality/CDN switch fallback remain intact. Actual Apple TV testing remains user-deferred. No controlled before/after benchmark or indefinite leak-freedom claim; adaptive rendition selection and network conditions still determine the actual startup benefit.
