# Audit Remediation Progress

Current task: verified original human authorization in source chat
`01a1583b-d83d-7531-84b6-bb3569a1e422` to implement all 12 findings.
The historical IPA-only request is complete and is not the current objective.
Read this file and AUDIT-2026-10-20.md after context compaction.

Current constraint (verified human message in source chat, 2026-10-20): do not
package another IPA or run a device archive. The read-only review findings in
AUDIT-2026-10-20-REVIEW.md have now been addressed as one related batch;
necessary simulator builds and batched checks remain allowed. Do not resume
historical IPA requests. Checkmarks below mean implemented, not real-device acceptance.

Baseline: 165 pre-existing modified/deleted/untracked status entries. Preserve all
existing work. No reset, push, release or merge. IPA built before remediation is
not evidence that the audit fixes are complete.

## Checklist

- [x] 1. Authentication failure matches original token; refresh matches original
  MID/token and only updates active cookies when that account is still active.
  Profile refresh ignores results after an account switch. Refresh transport is
  isolated from the shared cookie jar.
- [x] 2. Validate nav HTTP/business status and both 32-byte hexadecimal WBI keys;
  signing refuses malformed keys before indexing; invalid responses do not cache.
- [x] 3. `/debug/log` route is DEBUG-only and absent from Release.
- [x] 4. Logout sends captured cookies/CSRF through an isolated session; local
  logout completes without waiting for network and the response cannot clear
  account B. Secure persistence failure rolls back local removal and shows retry.
- [x] 5. Account records move to platform Keychain; Defaults retains profiles only.
  Legacy sensitive copy is removed only after secure write succeeds. Failed
  reads/migration preserve existing storage. Full ApiRequest JSON print removed.
  Credential writes are transactional: failure restores the last durable account
  state; login/logout return errors and retry works without process restart.
- [x] 6. WBI query decodes once, normalizes, sorts and percent-encodes once; the
  exact canonical query is both hashed and sent, including URLs with old queries.
- [x] 7. Both Web sessions receive 10-second request/resource timeout before
  construction; no-cookie session disables cookie storage and response cookies.
- [x] 8. CDN probe streams bounded bytes, cancels on exit, rejects bad status and
  malformed/overflowing ranges; valid resources smaller than sample still work.
- [x] 9. Coin/favorite/follow APIs return results; detail/player/UP-space callers
  commit on success, expose errors, release retry guards and protect local state
  from stale status loads. Picker cancellation releases pending actions.
- [x] 10. Casting limits: 16 simultaneous connections, 120-second traffic idle,
  global 64 queued commands/4 MiB; overload closes offending session and queued
  work checks active state. Existing frame/output bounds retained.
- [x] 11. Eight stale checks repaired without restoring codec fallback;
  ATV_BUILD_PRODUCTS is the shared artifact setting. Stable checks, new boundary
  checks and network package tests gate CI before packaging/publication.
- [x] 12. Four dead cell class bodies removed, live FeedDisplayStyle extension
  retained; MarqueeLabel and SwiftyXMLParser direct dependencies removed.

## Verification Plan

Related batches: account/credentials; signing/network; interactions/casting/checks.
One final integration Xcode build after merging all changes. Security and network
boundaries retain behavior tests; trivial cleanup does not need isolated builds.
Baseline build /tmp/atv-audit-derived, packages /tmp/atv-audit-sourcepackages.
Real login/logout, Apple TV, mobile casting and long playback remain separate
acceptance requirements and cannot be inferred from simulator build success.

## Verification Evidence

### Final Follow-Up, 2026-10-21

- Shared WebRequest transport validates HTTP 2xx in both signed/unsigned branches;
  ApiRequest validates HTTP 2xx too. Both JSON boundaries require an explicit
  numeric integral business code, rejecting HTML, missing/null/string/bool/fractional
  codes. `code: 0, data: null` remains successful; binary requests stay binary.
- Detail like success records a local commit; the actual status callback checks
  that commit so a late GET cannot undo like/unlike. Failed likes still roll back.
- Updated Session/session: test stubs without removing concurrency, cancellation
  or error assertions. Added real SwiftyJSON production-parser boundary tests and
  actual captured callback-order tests for successful/failed likes and unlike.
- Final full batch **85/85 passed**, including account persistence rollback,
  login lifecycle/native login, JSON callback and new boundary tests. Summary:
  `/tmp/atv-review-final-checks.json`; logs `/tmp/atv-review-final-check-*.rb.log`.
- Network package **6 tests, 0 failures**, included in that batch; log
  `/tmp/atv-review-final-check-nio-network.rb.log`.
- Final Release generic tvOS Simulator build **passed** after all three review
  fixes and the earlier Menus closure correction. Log:
  `/tmp/atv-review-final-build.log`. Only AppIntents metadata extraction-skip warning.
- No IPA/device archive, commit, push or publication in this follow-up. Historical
  failed build/check evidence below is retained rather than relabeled as passing.

### Historical Evidence, 2026-10-20

- Earlier Release generic tvOS Simulator integration builds passed. The latest
  simulator rerun after final account/login changes FAILED on malformed logout
  closure syntax in MenusViewController. Log:
  `/tmp/atv-audit-remediation-build.log`. This log is not a passing final build.
- Latest full script batch after account/login persistence rollback changes:
  **83/84 passed**, artifact path
  `/tmp/atv-audit-derived/Build/Products/Release-appletvsimulator`.
  Summary `/tmp/atv-remediation-checks.json`; per-script logs
  `/tmp/atv-remediation-check-*.rb.log`.
- The failure is `check-swift6-json-callback.rb`: its extracted ApiRequest mock
  lacks the new `session:` argument. This fixture remains unresolved; no claim
  that all checks pass. Account, login lifecycle, native login, API cancellation
  and request-session-policy checks passed in this batch.
- After the subsequent Menus logout closure syntax correction, only the Release
  tvOS archive/IPA lane and ZIP integrity check were rerun and passed, at 16:43
  on 2026-10-20 (`/tmp/atv-ipa-build.log`). Simulator build and regression scripts
  were NOT rerun after that syntax correction.
- Network package: **6 tests, 0 failures**, including connection cap/recovery,
  shared pending budget, closed-session dispatch and traffic-idle reset.
- Account fixture executes production manager with isolated Defaults and injected
  secure-store failures, verifying successful legacy migration, restart, old
  token rejection and no destructive write on unavailable secure storage. This
  is not an on-device Keychain entitlement/accessibility acceptance test.
- WBI fixture covers malformed/short/HTML/non-ASCII keys, independent fixed
  digest, Chinese/spaces/ampersand/equal/hash/percent/plus/slash query round trips.
- CDN loopback fixture covers normal 206, shorter complete resource, HTTP503,
  ignored Range, invalid totals, truncation and excess streamed data.
- `git diff --check` passed. No commits, push, release or merge performed.

## Acceptance Limits

Real account login/logout, physical Apple TV Keychain migration, tvOS 18.6
runtime, real CDN speed ranking, mobile casting and long-playback memory remain
unverified. DEBUG still exposes the diagnostic route intentionally; Release does
not. A casting connection with no traffic for two minutes now disconnects.
An IPA WAS rebuilt after the remediation and logout syntax correction at 16:43
on 2026-10-20: `build/ipa/BilibiliAtv.ipa` (about 15 MiB). The earlier statement
that no IPA was rebuilt was stale. No release/publication occurred. Further IPA
packaging is now paused under the latest verified human instruction.

## Independent Review Follow-Up

Read-only reviewer found initial secure-store failure incorrectly disabled writes
for the process, later failed removals could reappear after restart, and stale QR
callbacks installed cookies before lifecycle validation. All three were addressed:
retry secure reads, transactional write rollback with observable login/logout
failure, isolated QR response transport, and a lifecycle predicate checked again
after asynchronous profile lookup. Profile lookup uses captured cookies rather
than temporarily replacing the active jar. Added behavior tests for recovery,
failed write rollback, durable logout retry and cancelled registration.
The initial follow-up read-only reviewer found no additional important scoped
regression on static inspection. Source-chat review subsequently found two
reproducible gaps and the stale fixture; all three are addressed and covered by
the 2026-10-21 final batch above. The earlier simulator failure and 83/84 result
are historical, not the current final verification. Real-device acceptance limits
still apply; implementation checkmarks do not mean those checks were performed.
