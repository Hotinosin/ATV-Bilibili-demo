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

Isolated artwork/metadata check now uses real UIKit PNG encoding at 640x360
points, extracts production createMetadataItem/makeArtwork, reads metadata with
load(.dataValue), verifies encoded-byte equality and decoded pixel dimensions,
then checks weak metadata/artwork references after release. All 100 iterations
and the existing background artwork callback pass with
`ruby scripts/check-player-artwork.rb --simulator`, without deprecation warnings.
Initial probe failures compared UIImage point sizes despite PNG losing display
scale; corrected checks compare pixels and those attempts are not accepted.
This does not invoke actual Kingfisher cache retrieval or detect raw Data-buffer
leaks, so the 512 KiB candidate remains unattributed. No production image quality,
cache limit, original detail background or conversion path was changed.

Allocation-stack follow-up passes the same three-cycle test in
`/tmp/atv-repeat-stacks-ui.log`. Only its independent diagnostic entry enables
MallocStackLogging; ordinary lifecycle/performance tests leave it disabled.
Same-process no-content graphs were captured before playback and after all exits
(`/tmp/atv-stacks-{initial,final}.memgraph`). Unlike the earlier graph, these
contain symbolized allocation stacks. Offline final analysis reports 12588
candidate leaks / 4041088 bytes; the diff's unique entries are in
`/tmp/atv-stacks-leak-diff.log` (the process total is not claimed as a net delta).
One 512 KiB candidate stack passes through retrievePNGData and Foundation's
Data bridging copy. Its trace finds zero reference roots
(`/tmp/atv-stacks-png-trace.log`); this is not a proven application ownership
cycle. Both callers were inspected: AVKit artwork metadata and chapter artwork.
The heap diff again lists no named player/detail/resource-loader/mask/comment
controllers or BVideo plugin instances after exit. System-render/text/audio
candidates also occur, and candidate counts alone do not justify production
changes. Isolated PNG/metadata reproduction and longer-cycle attribution remain
pending. The instrumented 246.3 MB footprint is not a performance comparison.

Leaks diagnostic follow-up: the current same-process three-cycle UI test passes
with the analyzer attached (`/tmp/atv-repeat-leaks-ui.log`). xctrace completed
360 seconds but crashed while saving, with NSRangeException in XRSharingArchiver
for a 3,831,980,987-byte archive field (`/tmp/atv-repeat-leaks-record.log`). The
App PID 36559 remained alive; this is not an application crash. The exported
TOC has no allocation/leak data schema, so its tracks do not establish a usable
leak report. The failed 10 GB trace was removed after preserving
`/tmp/atv-repeat-leaks-toc.xml` and the logs.
Native `leaks --noContent --outputGraph` successfully captured an 8.07 MB graph
at `/tmp/atv-repeat-after.memgraph`. Offline analysis reports 3619 candidate
leaks totaling 881792 bytes (`/tmp/atv-repeat-after-leaks-analysis.log`), but
no allocation backtraces are available for attribution. `heap` identifies SVGNode
as CoreSVG, not the project's PocketSVG; names alone do not justify a vendor fix.
The heap summary (`/tmp/atv-repeat-after-heap.log`) lists no VideoPlayer,
VideoDetail, ResourceLoader, MaskProvider, ReplyDetail or BVideo plugin instances;
only the shared CommonPlayer PipRecorder and DanmuWebPlayerConfig storage match
the related names. This supports release of these named instances at this point,
not proof of no retained objects or no leaks. Instrumented footprint (188.2 MB)
is not compared with the prior uninstrumented windows. Precise candidate-leak
ownership and longer-cycle behavior remain unverified.

Repeated playback acceptance passes in `/tmp/atv-repeat-lifecycle-ui.log`:
three cycles use the same long video, reset to start, verify at least 40 seconds
of playback advancement, return to history and stay foreground for 30 seconds.
The app is launched once and PID 34886 remains the sampled process. During
each exit's 15-30s window, three footprint samples measured 172, 177 and 183 MB
respectively. This small stepwise retention is an observation requiring follow-up,
not a proven leak or a resolved issue. The initial recommendation sample was
88 MB but represents a different, unwarmed page and is not a release target.
Baseline cycle comparison, more cycles and allocation attribution remain pending.
Artifacts: `/tmp/atv-repeat-lifecycle-{footprint.log,resources.csv}`.
The pre-migration same-process three-cycle run also passes in
`/tmp/atv-repeat-before-ui.log`, with ordinary danmaku on and masking off verified
in the clone's actual preferences. Its matched exit windows measured
169/176/181 MB (three samples each), compared with current 172/177/183 MB.
The similar small stepwise retention is not evidence of a migration-introduced
regression; three cycles cannot prove a plateau or exclude longer-term leaks.
Logs are `/tmp/atv-repeat-before-{footprint.log,resources.csv}`. Initial-page
footprint was not captured in the baseline and is not fabricated for comparison.

Comment-panel observation passes in `/tmp/atv-comment-memory-history-ui.log`:
the fixed long history video is reset through NVA, then playback, comment list,
detail and return each remain foreground for 90 seconds. Remote down/up keeps
AVKit's list visible; detail existence and return to the actual history tab are
asserted. Footprint samples after the first 15 seconds of each stage measured
playback mean 237.2 MB (17 samples), list 244.4 MB (16), detail 256.9 MB (15),
return 243.4 MB (16), and exit 174 MB (3). Exit CPU samples were 0.6-0.8%.
Logs are `/tmp/atv-comment-memory-history-{footprint.log,resources.csv}`.
These are whole-process sequential observations, not allocation attribution or
an isolated UI before/after benchmark; video buffers/cache activity can change.
Repeated-cycle retention and detailed allocation attribution remain unverified.
Earlier attempts are not counted: idle AVKit hid the panel, a random short video
ended, and a fixed-video attempt incorrectly expected the recommendation tab
instead of history and over-pressed Menu into the background. The accepted test
uses the fixed long fixture, keeps the list active and stops at the history tab.
No production cache/quality change was made to manufacture lower measurements.
The original fast navigation mode also passes after helper extraction in
`/tmp/atv-comment-memory-fast-navigation.log`. The fixed-entry helper is reused
by the existing soak test; its earlier ten-minute results are not presented as
a new run after this test-only extraction.

Current ordinary-danmaku-on follow-up passes the fixed-start ten-minute
playback/exit test in `/tmp/atv-memory-after-danmu-fixed.log`. The clone's actual
preferences were checked as danmuStatus=true and danmuMask=false. During test
elapsed 180-480s, 20 footprint samples measured 226-240 MB (mean 232.0 MB);
after exit footprint was about 164 MB. Logs are
`/tmp/atv-memory-after-danmu-footprint.log` and
`/tmp/atv-memory-after-danmu-resources.csv`. The menu's "Show Danmu" label is
constant in production and is not used as an on/off assertion. The first
preparation attempt used a stale container path and was interrupted, not counted
as acceptance. The migration-baseline ordinary-danmaku-on run also passed in
`/tmp/atv-memory-before-danmu-fixed.log`. Its identical 180-480s window measured
229-243 MB (20 samples, mean 237.2 MB); after exit footprint was about 167 MB.
The current mean 232.0 MB is close to the baseline, not evidence of a general
performance gain. Neither ten-minute fixed-video pair reproduces a migration
memory increase; other videos, longer playback and hardware remain unverified.

Metric correction for the ordinary-video comparison: pre-migration fixed-start
ten-minute playback/exit passes in `/tmp/atv-memory-before-fixed.log`. During that
run RSS around 684 MB coincided with phys_footprint around 313 MB; later RSS was
about 509 MB while footprint was about 267 MB. The system footprint samples
(`/tmp/atv-memory-before-footprint.log`) range 264-321 MB during their captured
playback window. These distinct metrics must not be compared interchangeably
with the user's prior Xcode Memory reading. After exit RSS was about 386 MB with
0.4-0.8% CPU. The RSS sampler was deliberately ended by terminating the app for
the version swap; its subsequent process-exited message is not a crash.
Current Release passed the same ten-minute playback/exit test in the same clone,
with the same video, 00:04 start and 1:00:45 remaining. Logs are
`/tmp/atv-memory-after-fixed.log`, `/tmp/atv-memory-after-fixed-resources.csv`
and `/tmp/atv-memory-after-footprint.log`. In the common test-elapsed 180-480s
window, 20 footprint samples per version measured before 267-321 MB (mean
298.5 MB), after 224-235 MB (mean 229.8 MB). Current footprint fell to about
166 MB after exit. This single fixture with both danmaku and masking disabled
does not reproduce a migration memory regression; it is not a general performance
gain claim. Ordinary-danmaku-on results and current comment-panel observation
are recorded above; isolated allocation attribution remains pending.
Footprint collection started at different offsets, so initial samples alone
must not be used for comparison.

Ordinary-video memory A/B preparation: pre-migration c9694bd Release builds
successfully with the same Xcode 27 SDK in `/tmp/atv-pre-migration-memory-build`.
An independent clone (19B2319A-041B-42CB-BC02-188568214EF6) preserves the original
simulator installation. Its actual app preferences verify danmuMask=false and
danmuStatus=false. The initial history-resume attempt had only 3:40 remaining
and was interrupted; it is not accepted. The shared soak test now seeks through
existing NVA control, verifies an initial position <=15 seconds and requires at
least 650 seconds remaining. `/tmp/atv-memory-before-fixed.log` verifies 00:04
with 1:00:45 remaining; its ten-minute run passed and RSS samples are in
`/tmp/atv-memory-before-fixed-resources.csv`. The matched current run also passed;
ordinary-danmaku-on comparison remains required. Simulator RSS is not
directly interchangeable with the user's earlier approximately 280 MB Xcode
Memory reading, and no migration regression conclusion is established yet.

Live follow-up: `/tmp/atv-nio-live-soak.log` observed a ten-minute foreground
window, then returned to the live list. The test failed because it treated AVKit's
live wall-clock label (13:49 -> 13:59) as VOD seconds and expected a 550-second
delta. The live-only assertion now uses clock minutes with midnight wrapping;
`/tmp/atv-nio-live-clock-soak.log` is the passing targeted rerun (842 -> 852
clock minutes, then exit). This is separate from ordinary-video memory acceptance.
`/tmp/atv-nio-live-resources.csv` records roughly 508 MB initially, 436-439 MB
late in playback, and about 219 MB / 0.6% CPU after exit. These are simulator
process observations, not proof of decoded-frame continuity or physical-device
performance. The failed original run is not relabeled as a passing test.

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
Ten same-process ordinary-video playback/exit cycles passed on the independent
Release simulator fixture in 1123 seconds (`/tmp/atv-extended-lifecycle-ui.log`).
Each verified at least 40 seconds of playback advancement and return to history.
Matched 15-30-second exit footprint windows (three samples each) measured
180/186/191/179/179/180/181/180/181/186 MB. This fixture shows a fall after the
initial rise, not persistent monotonic growth. It does not establish a universal
plateau, rule out raw-buffer leaks, or measure a migration performance gain.
On 2026-10-03, the user deferred physical-device App updates; continue automatic
checks without installing on the Apple TV. Physical/mobile acceptance remains open.
The artwork check now supports `--simulator --kingfisher` with
`ATV_KINGFISHER_PRODUCTS` pointing to built simulator products. It links the actual
Kingfisher module/object and extracts the production PNG bridge and cancellation
token. An isolated cache, with network retrieval disabled, passed 100 cache-hit
PNG/AVMetadataItem round trips. The original native artwork check also passed.
This is functional/ownership-boundary coverage, not a raw Data-buffer leak test;
the earlier allocation-stack candidate has not been explained or fixed.
Only pursue necessary changes with evidence of useful performance benefit; language
feature migrations and low-impact micro-optimizations are not goals by themselves.
