# Performance optimization checklist

## Implemented

- P1: Propagate Swift task cancellation to shared HTTP and image requests.
- P1: Limit chapter image tasks to three; reuse existing chapter artwork.
- P1: Replace per-item linear feed deduplication with a stable-order Set pass.
- P1: Admit one background preload per context/media manager; skip excess work
  without queuing or cancelling shared foreground requests. Foreground acquisition
  bypasses this admission limit. This is not a cap on all foreground in-flight tasks.
- P1: Skip snapshot reconstruction for empty or duplicate-only pagination pages.
- P1: Replace standard-feed refresh content in one snapshot instead of clearing
  and refilling in two snapshots. Preserve pagination completion and old-feed sections.
- P2: Release the temporary loading cover once playback starts.
- P2: Load uploader videos when their info tab first appears.
- P2: Keep 5-second playback health checks; throttle routine Release logs to
  once per 60 seconds. Log stalls/waiting/dropped-frame anomalies immediately.
  Debug diagnostics remain at the existing rate.

Detail-page original backgrounds, playback quality and tab ordering are unchanged.

## Verification

Run `ruby scripts/check-performance.rb`, `ruby scripts/check-preloading.rb` and
`ruby scripts/check-danmu-cache.rb`. Run `ruby scripts/check-feed-snapshot.rb` for
feed update checks and synthetic snapshot construction timings.
Run `ruby scripts/check-playback-logging.rb` for Release/Debug logging policies.
The former executes extracted production deduplication and cancellation-token code,
including 1000 cancellation races and chapter concurrency scheduling. It does not
replace network integration tests.
Verify a Release simulator build and then playback on Apple TV hardware.

2026-10-02: Release simulator build passed. Installed and verified home, detail,
playback, concurrent-viewer overlay and return to detail. Captured 20-second startup
and 60-second playback Allocations traces in `/tmp/atv-performance-startup.trace`
and `/tmp/atv-performance-playback.trace`. These are smoke-test captures, not a
controlled before/after performance comparison; profiler overhead affects readings.

Feed check: executes extracted production append/storage code using native macOS
diffable snapshots and a counting data-source stub. Tests 1k/5k/10k retained items,
duplicate pages, empty pages, replacement, old-feed sections and auto-pagination.
A sample host run measured roughly 0.9/3.7/7.1 ms for deduplication + construction.
These are synthetic, interpreted macOS timings, not tvOS rendering/apply timings.
No list-length limit or new long-lived identifier cache was introduced.

## Pending measurement / optimization

2026-10-03 post-NIO idle sample: the installed Release simulator app was left on
the recommendation page for 180.6 seconds. `/tmp/atv-nio-idle-resources.csv`
records 138.27 MB initial RSS and 140.52 MB final RSS; after 20 seconds the range
was 139.70-140.52 MB and sampled CPU 0.4-1.6%. This small increase is recorded,
not classified as a leak or a performance improvement. It is an unprofiled
simulator process sample, not physical-device footprint or long-duration idle
coverage. Physical-device installation and phone casting acceptance still require
an approved deployment and sender participation.

2026-10-03 Swift 6 acceptance: fixed long-video playback advanced at least 550
seconds during a ten-minute simulator run (`/tmp/atv-long-profile-ui.log`).
Instrumented process samples (`/tmp/atv-long-profile-resources.csv`) fell from
about 553 MB RSS after warmup to about 306 MB late in playback. After leaving
playback, CPU was 0.4–0.8% and RSS 223–300 MB. The nine-minute Allocations
attachment is `/tmp/atv-long-allocations.trace`; CLI export exposes no allocation
summary, so this is not an allocation-retention or leak-attribution conclusion.
The fixture is an authenticated account's long podcast in History, not a portable
fixture for arbitrary accounts. Hardware playback/casting remain unverified.

Ordinary danmaku with masking disabled also passes ten-minute playback-time and
foreground checks (`/tmp/atv-long-ordinary-danmu.log`). Its process samples stayed
mostly around 570–582 MB after warmup, fell to about 511 MB later, and reached
439–440 MB / 0.4–0.8% CPU after leaving playback. Both preferences were restored
and independently checked. The completed Allocations trace is
`/tmp/atv-long-ordinary-danmu.trace`. No monotonic RSS growth was reproduced in
these two runs; chapter-rich content, live playback and physical-device comparison
are not covered by this result. No before/after improvement percentage is claimed.

- P0: Record a 10-minute single-video Allocations/VM baseline with masks disabled.
  Compare allocations after warmup, while playing, after stopping and after exit.
  Repeat with ordinary danmaku off/on and chapter-free/chapter-rich videos.
- P1: Measure actual tvOS snapshot apply cost and long-list memory residency before
  imposing list limits. Synthetic construction and no-op update checks are complete.
- Deferred: Release invisible-page images only if measurements justify the added
  reload/decode work. Do not evict pages or truncate lists speculatively.
- P2: Audit actor isolation and CPU hotspots before adopting concurrency changes.
- P3: Consider Span/InlineArray only for measured binary-parsing hotspots and
  only after checking deployment compatibility.

No memory-growth root cause or percentage improvement has been established yet.
Only pursue necessary changes with evidence of useful performance benefit; language
feature migrations and low-impact micro-optimizations are not goals by themselves.
