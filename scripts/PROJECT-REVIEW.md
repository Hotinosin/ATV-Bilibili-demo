# Project progress and optimization review

## Current status (2026-10-04)

Recommendation pagination follow-up: short filtered web batches no longer trigger
the generic short-page end heuristic. Refresh releases its reloading guard before
applying records so synchronous short-first-page auto-pagination can start.
Production-method regressions cover both cases; Debug Simulator build passes in
`/tmp/atv-recommend-pagination-direct.log`. The previous IPA predates this fix.

The feed failure recovery, task ownership, and user-approved 500-record carried-over
recommendation limit are implemented and checked. Protobuf restoration/generation
and actual configuration/935-element response comparisons pass. All current
regression scripts pass in `/tmp/atv-upgrade-all-checks.log`. Main app remains
Swift 6 / tvOS 18.6; project defaults now match the existing app target.
Current features and external acceptance are documented in `docs/FEATURES.md`.
Final Debug simulator build and unsigned Release archive/IPA pass in
`/tmp/atv-upgrade-final-debug.log` and `/tmp/atv-upgrade-final-ipa.log`.
IPA zip integrity passes; only the unused AppIntents metadata tool notice remains.

The P1/P2 findings below are the original audit rationale, not unresolved defects:
pagination recovery and request ownership are complete, retention is confirmed and
implemented. Incremental snapshot rewriting remains deliberately deferred for
lack of measured tvOS evidence. External acceptance is delegated to the user;
physical App updates remain deferred. No dependency blanket upgrade is justified
by the current passing compiler/regression evidence.

## Historical progress snapshot (2026-10-03)

- Swift 6 production migration and suitable SwiftUI surfaces are implemented and
  archived in separate milestones. Debug/Release simulator and device Release
  builds passed; device compilation is not physical-device acceptance.
- Settings, login presentation, filters, both season selectors and player comments
  have targeted acceptance evidence. Native AVKit description, sidebar and grids
  remain intentionally native. See SWIFT6-MIGRATION.md for logs and scope.
- Ordinary-video before/after ten-minute comparisons did not reproduce the
  reported migration memory regression. Ten current same-process playback/exit
  cycles passed; matched exit footprint windows were
  180/186/191/179/179/180/181/180/181/186 MB. No universal leak-free or performance
  improvement claim is made.
- Still unverified: physical playback/pressure, real mobile casting and QR/token
  refresh, chapter-rich real-network playback, live decoded-frame continuity under
  pressure, and attribution of the raw-buffer allocation candidate. Physical App
  updates are deferred at the user's request. A chapter fixture was requested.
- The migration goal remains blocked, not complete. Working tree was clean before
  this review; no production changes or new benchmark runs were made for it.

## Ranked optimization work

### Completed feed batch (2026-10-03)

Pagination failures now reset loading without changing page/finished state.
Refresh and pagination tasks have handles; refresh cancels obsolete pagination
and coalesces cancelled refreshes, and true dismissal cancels both. Temporary
detail presentation preserves work. Cancelled/stale results do not update the
list or show alerts. Successful refresh alone updates lastReloadDate. The delayed
setup callback uses a weak controller capture.

Validation: `check-feed-lifecycle.rb` extracts production reload/pagination/exit
methods and checks failure/retry, duplicate pagination, refresh cancellation,
stale page rejection, successful timestamp preservation and disposal versus
temporary disappearance with deterministic requests. Existing feed snapshot
checks pass. Debug simulator build passes in `/tmp/atv-feed-recovery-build.log`
(only the unused AppIntents extraction notice). Installed independent-simulator
playback navigation passes in `/tmp/atv-feed-recovery-ui.log` (one test, zero
failures). These are not physical-device or measured performance-gain claims.
At that milestone retention caps remained deferred. This is superseded by the
2026-10-04 approved 500-record refresh retention policy; incremental snapshots
remain deferred.

### P1: Recover pagination after request failure

FeedCollectionViewController.swift sets isLoading before invoking loadMore and
resets it only when data is appended. StandardVideoCollectionViewController.swift
loadMore uses try? and does nothing on failure, leaving isLoading true. Subsequent
willDisplay checks reject further loading. This is a source-confirmed recovery
defect, not a measured CPU issue.

Use one shared completion/error path to release the loading state without marking
the feed finished. Validate failure followed by successful retry, refresh during
pagination, and unchanged page numbering. Do not add automatic infinite retries.

### P1: Bound retained recommendation history

MobileRecommendViewController.applyReloadedData prepends new records to all prior
records; neither it nor FeedCollectionViewController caps the retained model list.
This preserves the requested new/old split but grows work with continued refreshes
and scrolling. This is a potential long-session cost, not a demonstrated leak.

Measure retained item count, footprint and append/refresh time over repeated
refreshes. If material, cap old recommendation batches while preserving focused
items and the old-recommendation separator. Agree on the retention policy before
removing user-visible history; do not truncate every list indiscriminately.

### P2: Own feed request lifetimes

StandardVideoCollectionViewController starts refresh/pagination tasks without
handles; those tasks retain the controller across network suspension. Its delayed
five-second setup also captures self strongly. reloadVersion prevents some stale
pagination writes but does not cancel obsolete network work.

Reuse the existing request-cancellation patterns. Track refresh/pagination tasks
and cancel on supersession or actual disposal, not every temporary disappearance
when opening a detail page. Validate slow-response dismissal, rapid refresh,
tab reuse and foreground reload; preserving pagination correctness takes priority.

### P2: Reduce full-list snapshot work only after measuring

Measurement follow-up (2026-10-04): `check-feed-snapshot.rb` now measures 30
production-method appends of 20 synthetic items at each retained size. macOS
median/p95 milliseconds: 100 items 0.07/0.07; 1000 items 0.50/0.52;
5000 items 2.50/2.62; 10000 items 5.02/5.27. Existing semantic checks pass.
These include deduplication and snapshot construction but exclude UIKit rendering,
network, images and actual App footprint; they cannot establish tvOS jank or a
memory regression. No incremental-snapshot rewrite is justified yet. The user was
asked to choose an old-recommendation retention limit. The user confirmed 500:
MobileRecommendViewController now retains the first 500 prior records on refresh,
with new unique records prepended. Pagination within the current refresh remains
unchanged; this bounds carried-over history, not every possible current-session
list size. Regression checks cover the limit, order, duplicates and separator.

Every _displayData mutation maps the whole list into a new diffable snapshot;
appendData also constructs a Set of prior items. Repeated small appends therefore
have cost proportional to retained list size. UIKit cell reuse does not eliminate
the model/snapshot work.

Measure MainActor append time at realistic list sizes. If significant, increment
the existing snapshot for append-only updates; keep a full rebuild for refresh or
section-boundary changes. This depends on the retention decision above and must
preserve stable IDs, deduplication, focus and separator sections.

## Keep / defer

- Preserve original-resolution detail covers. Thumbnail downsampling is separate.
- Video danmaku already keeps nearby segments and cancels obsolete loads; SIDX is
  session-scoped and bounded to 16 entries. Do not introduce another cache layer.
- Do not lower image cache limits, clear caches each exit or reduce playback buffers
  without measured pressure evidence. Those changes can trade memory for stalls.
- No further blanket SwiftUI rewrite, dependency replacement or unchecked Sendable
  cleanup solely for style. Compiler-owned protobuf conformances and documented
  native delegate invariants are not automatically concurrency bugs.
- init(coder:) traps in programmatic-only views are not proven runtime crashes.
  Constant-regex try! and bundled XML reads are lower-priority robustness work,
  not demonstrated performance bottlenecks.

## Validation cadence

Implement pagination recovery and task ownership as one coherent feed batch, then
run its deterministic failure/cancellation checks and one simulator navigation
round. Separately measure retention/snapshot cost before changing the history
policy. Run full builds/regression tests at a shared-core milestone, not after
every small edit. No production optimization is approved by this review alone.
