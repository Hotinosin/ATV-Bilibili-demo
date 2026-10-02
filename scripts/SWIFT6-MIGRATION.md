# Swift 6 migration

## Verification gates

- Keep the existing playback, navigation, danmaku, casting and original-resolution detail background behavior.
- Fix concurrency boundaries before changing both app configurations to Swift 6.
- Build Debug and Release for tvOS Simulator and Release for Apple TV.
- Run the existing regression scripts, plus Swift 6 checks for migrated synchronization code.
- Smoke-test playback, switching episodes, exit/cleanup and UI navigation on the simulator.
- After migration, audit the whole project for remaining concurrency/deprecation diagnostics, lifecycle regressions, unnecessary repository artifacts and performance-sensitive behavior.
- Do not suppress diagnostics globally or add unchecked conformances without a documented synchronization invariant.

## Current progress

- Concurrency implementation batch is archived in local commit ba63339. Swift 6 Debug/Release Simulator and unsigned Apple TV Release all built successfully; device log is `/tmp/atv-swift6-device-build.log`. Simulator installation/launch succeeded and the screenshot `/tmp/atv-swift6-launch.png` confirms live recommendation content is displayed. This startup check does not claim playback, remote-focus or long-duration performance acceptance. No commits have been pushed.

- Swift 6 Release and Debug tvOS Simulator Xcode builds passed (`/tmp/atv-swift6-release-build.log`, `/tmp/atv-swift6-debug-build.log`). Neither reports application-source warnings; AppIntents metadata extraction only reports the unused-framework tool notice. All `scripts/check-*.rb` passed in `/tmp/atv-swift6-phase-regression.log`. Device Release, simulator end-to-end acceptance and milestone commit remain pending.

### SwiftUI implementation inventory

- Settings: migrate the complete two-column screen through UIHostingController, reuse existing setting keys, section/item definitions and action handling. Native SwiftUI buttons/toggles own focus and accessibility; preserve the separate fixed heading and clipped scroll viewport. No new persistence layer.
- Cinema filters: migrate the horizontal filter rows, keeping existing API-derived options, cumulative filtering, unselected initial featured ordering, reset action and scrolling supplementary-header ownership. The reusable UIKit grid remains the parent.
- Seasons: share one SwiftUI horizontal selection row across detail and playback info screens. Preserve latest-first sorting, selected season and episode loading; retain AVKit controllers.
- Player information/comments: migrate presentation at full-panel boundaries, retaining existing API models, playback actions, comment-detail navigation and timestamps. Do not convert attributed-comment parsing or video playback infrastructure into view state.
- Sidebar/video grids: retain UIKit focus environments, compositional/diffable layouts and existing navigation unless measured or functional evidence justifies replacement. Existing SwiftUI banner demonstrates the hosting bridge already used in this repository.
- Each complete screen receives one consolidated build and focus/navigation acceptance batch. Native worker checks alone do not close UI acceptance gates.

- Current application-only Swift 6 code-generation probe passed with an empty diagnostic log (`/tmp/atv-swift6-resource-final.log`). Both application configurations now use Swift 6; complete Xcode configuration builds remain pending. Dependency language settings are not overridden globally.
- Resource-loader configuration is now constructor-only. Its subtitle cache and CDN diagnostic host use Mutex, while SIDX remains actor-owned. Invalid playlist indices and malformed subtitle redirects fail requests rather than trapping or leaving them pending. The native concurrent state check passes 10000 updates. The unchecked NSObject delegate invariant is documented at its declaration, not used to exempt unsynchronized runtime state.
- Login generation checks reject late QR/verification responses after disappearance; timers are replaced and stopped at their polling limit. Logger state is Mutex-owned. Current casting, callback and Protobuf batches build successfully in complete-concurrency mode; all regression scripts passed before the resource-loader follow-up.
- NVA session versions/frame construction/writes are serialized; native socket and malformed-frame checks pass. Swifter owns socket close, and sessions reject queued writes after finish. Actual casting shutdown integration remains pending, including the dependency's possible in-progress write/close overlap; standalone checks are not end-to-end acceptance.

- Pre-migration application changes are archived separately in commit c9694bd. Later commits contain migration work only.

- Baseline: Swift 5 language mode, Swift 6.4 compiler; complete concurrency audit built successfully with 620 unique warning locations.
- RequestCancellation now uses Synchronization.Mutex and checked Sendable. Its extracted production implementation compiles in Swift 6 and passes 1000 install/cancel races and completion cases.
- CommonPlayerPlugin explicitly belongs to MainActor. URL and danmaku UI plugins and the live UI view model use the same boundary.
- CommonPlayerViewController uses isolated deinit; its UI delegate conformance and PiP registry are main-actor isolated.
- Main-queue playback notifications and periodic callbacks explicitly enter their guaranteed actor. Synchronous AVPlayerViewController.player KVO checks its UI property's actor.
- Casting handleEvent already routes through DispatchQueue.main; its annotation now records that boundary.
- Complete-check Release build passed after the main player changes. All five existing regression scripts passed.
- Shared persisted settings now use one Mutex with unchanged keys/defaults; search-history read/modify/write is atomic. Combine visibility publications belong to MainActor.
- Navigation customization, its UI factory, and the danmaku filter cache are main-actor isolated. Filter response values explicitly conform to Sendable.
- Settings snapshot section identifiers are immutable Sendable values; mutable cell callbacks belong to MainActor, with nonisolated hashing based only on immutable titles.
- Stage 3 Release complete-check build passed. The Swift 6 settings check covers defaults, persistence, 100 concurrent history updates and snapshot model Sendable/hash behavior.
- DanmakuTrack's UIKit operations and animation delegate conformances are main-actor isolated; stage 4 complete-check Release build passed with its former track diagnostics absent.
- Feed supplementary-view configuration is main-actor isolated; its main-queue notification explicitly enters MainActor.
- Async drawing cancellation generations now use a Mutex rather than unsynchronized Int32 reads/writes. A Swift 6 check validates 10000 concurrent increments without lost updates.
- Async text drawing now captures immutable text/font/color/style inputs on MainActor. Workers no longer read UIView cell/model state; weak completion callbacks return layer updates to MainActor.
- The legacy CALayer display callback uses a Sendable main-actor bridge installed by its owning cell. No unchecked Sendable exemption was added.
- The actual layer, queue, cell and text drawing sources compile under Swift 6 with the tvOS SDK. Their standalone rendering harness passed on the booted tvOS 27 simulator, including background snapshot rendering after model reuse, cancellation and synchronous display.
- Stage 5 complete-check Release build passed with no diagnostics in the modified drawing/track files. The CALayer subclass itself is not declared Sendable; only the actor-bound bridge and immutable worker closure cross the legacy callback boundary.

- Stage 6 chapter boundary: ViewPoint is a Sendable value; child tasks return indexed image data, and only the parent task updates its private chapter copies. The scheduling regression checks all 20 results remain in order with at most three active downloads.
- Image metadata downloads return PNG Data, not the non-Sendable Kingfisher result. Download handles stay on MainActor; cancellation routes there through a Sendable actor-bound holder. The Release complete-check build passed with no diagnostics in the image metadata files. The extracted production bridge passes Swift 6 compilation and success/failure/cancellation checks with a deterministic downloader stub; this is not a real-network integration test. Original-resolution detail backgrounds are unchanged.

- Stage 7 clip ownership: ClipInfo is an immutable Sendable value. Skip history belongs to each main-actor player plugin, not the cached API response. Main-queue boundary callbacks explicitly enter MainActor; repeated start hooks remove old observers before registering replacements. Release complete-check build passed without clip-plugin diagnostics. The actual model/plugin compile in Swift 6 with deterministic AVPlayer stubs, checking independent player skip histories, manual skip and observer cleanup; real playback integration remains a final gate.
- Playback response models, all their stored nested values, PlayInfo and PlayContextSnapshot now have checked Sendable conformances. Release complete-check build passed without PlayContextCache diagnostics. The actual model graph compiles in Swift 6; regression checks cover decoding, history time conversion and independent chapter/play-info copies.

- Stage 8 signing cache boundary: WBI key pairs and timestamps are read/written atomically through a Mutex; web IDs use synchronized storage. Both cache implementations have checked Sendable conformance. The Release complete-check build passed. Their actual source passes Swift 6 compilation and 10000 concurrent updates/clears, checking coherent snapshots. Signing callbacks and request boundaries still require migration.
- Sponsor segment responses are checked Sendable values. The main-actor plugin records/cancels its load task on teardown, checks cancellation before installing results, isolates main-queue callbacks and replaces old boundary observers. Release complete-check build passed without sponsor request/plugin diagnostics. The actual plugin passes Swift 6 checks with deterministic player/network stubs for auto/manual skip, cancel-skip and teardown cancellation. All 12 regression scripts passed.

- Stage 9 debug timer: the main-run-loop callback explicitly enters MainActor; timer teardown uses isolated deinit and repeated start is guarded. Release complete-check build passed without DebugPlugin diagnostics. A Swift 6 check executes the actual callback with a native Timer and verifies UI update, duplicate-start guard, stop and teardown.
- Shared animation/blur functions now record MainActor ownership; UI handoff callbacks are explicitly Sendable and MainActor-bound. Release complete-check build passed without diagnostics in Utils or MainActor+Safe. Actual UI dispatch sources pass a Swift 6 runtime check for immediate main-thread execution and background/delayed handoffs.

- Stage 10 transport handoff: signing callbacks and their local helpers are explicitly Sendable; request parameters are encoded into URLRequest before the signing callback. Immutable session/header/request values cross the callback instead of a captured Parameters dictionary. Release complete-check build passed with no WBI signing diagnostics. A Swift 6 harness linked against the installed Alamofire passed on tvOS Simulator, verifying identical URLs, bodies, methods and headers for GET/POST/DELETE without sending network requests. JSON/generic/CID completion callbacks now expose their remaining Sendable boundaries and are not yet migrated.
- JSON and decoded-object completion callbacks now record their MainActor/Sendable boundary; raw Data is delivered to MainActor before JSON construction, including signing-error paths. Protobuf callbacks are explicitly Sendable. Today's coin count returns its integer to MainActor. Release complete-check build passed; the actual JSON callback source passes Swift 6 runtime checks with deterministic transport/JSON stubs for background success, business-error and network-error responses. Higher-level callback wrappers and async generic results still require migration.

- Stage 11 business wrappers: history, related videos, like/coin/favorite status, comments, blocking, logout and login-info callbacks preserve the underlying MainActor/Sendable contract. Release complete-check build passed. The actual like/coin/favorite wrapper sources compile in Swift 6 and return expected values on MainActor in the deterministic JSON transport check. AccountManager's forwarding callback and async generic continuation boundaries remain.
- Account profile registration/refresh and the profile forwarding callback now record MainActor ownership. Redundant main-queue dispatch inside the already-isolated JSON callback was removed, so JSON results no longer cross that extra queue boundary. Release complete-check build and all 16 existing checks passed. AccountManager's shared mutable account/session state is still pending; these checks do not establish full account isolation.

- Stage 12 account state: AccountManager belongs to MainActor; account/profile/token/stored-cookie values have checked Sendable conformances. MainActor updates an atomic token snapshot on initial storage load and active-state persistence. Network token reads use that snapshot after AppDelegate's existing bootstrap, rather than accessing the mutable account array. Cookie batch mutation/backup belongs to MainActor. API response handling enters MainActor before authentication-failure/account updates. Release complete-check build passed without AccountManager/CookieManager diagnostics. Actual account source passes Swift 6 runtime checks with isolated test preferences and profile/cookie stubs for registration, switching, removal, persistence writes and concurrent token reads. Real login/token-refresh integration remains a final gate.
- QR/login responses are checked Sendable values; QR and polling callbacks are explicitly MainActor/Sendable. Cancellable request completion closures are explicitly Sendable. Release complete-check build passed. The account regression also compiles the actual login response graph in Swift 6 and verifies snake-case decoding. Generic result transfer and generic metatype constraints are still pending.

- Stage 13 continuation boundary: cancellableRequest now requires a checked Sendable result. Async JSON/model requests transfer raw Data through the continuation and decode after receipt, with sending results and SendableMetatype constraints rather than unchecked model conformances. Callback and async paths share business-error parsing. Release complete-check build and all 18 regression scripts passed. Extracted production Swift 6 checks cover background responses, async JSON/non-Sendable model ownership, ignored async results and status/network/decode failures using deterministic transport/JSON stubs. This does not establish full request-layer readiness or real-network integration; API and protobuf paths remain.

- Stage 14 API boundary: async generic requests resume with serialized Data and decode on receipt, returning sending values with SendableMetatype constraints. Existing callback authentication/error handling remains unchanged. Signing uses Alamofire's checked Sendable Parameters type; dynamic-feed, season-filter, history and playback URL parameter dictionaries use the same native type without changing their contents. Release complete-check build passed with no ApiRequest diagnostics and all 18 regression scripts passed. Actual API generic methods pass Swift 6 checks for success/status/network/decode errors with deterministic transport stubs; the actual signing function compiles in Swift 6 and runs on tvOS Simulator alongside the installed-Alamofire request encoding check. No new request encoding layer was retained.

- Stage 15 protobuf shared state: enum cases are immutable. The config's shared default follows the installed SwiftProtobuf generator's documented nonisolated(unsafe) rule: the singleton is never mutated, because every setter and decoder calls _uniqueStorage before writing. This is a narrowly scoped generated-code invariant, not an unchecked Sendable declaration for mutable storage. Release complete-check build and all 19 checks passed. Both actual protobuf source files compile in Swift 6; native tvOS Simulator checks verify enum cases, binary round trips and independent config copies. The checker also verifies all 23 config setters use the CoW gate. Deprecated legacy name maps still require updated generation; protobuf migration is not complete.

- Stage 16 feed/UI boundaries: DisplayData requires checked Sendable, so AnyDispplayData can conform without an unchecked wrapper. Existing internal value models satisfy the constraint; no stored UI reference was hidden by an exemption. The extracted production protocol/defaults, wrapper, append and snapshot logic compile/run in Swift 6 with synthetic display items, preserving duplicate/empty page behavior, refresh, pagination and old-recommendation sections. BLTabBarContentVCProtocol explicitly belongs to MainActor; the menu notification's guaranteed main-queue callback enters that actor. Release complete-check build passed with related diagnostics absent, and all 19 checks passed. Remaining UI registrations and provider/socket boundaries still need work.

- Stage 17 playback logging timer: its native main-run-loop callback explicitly enters MainActor before reading player diagnostics. The extracted production start/stop implementation passes Swift 6 runtime checks for main-thread ticks, duplicate-start guard and no ticks after stop. Release complete-check build passed; mask-worker ownership remains pending and was not declared thread-safe merely to suppress diagnostics.

- Stage 18 mask UI boundary: getMask and its Sendable completion explicitly belong to MainActor in the protocol and both providers. The plugin's guaranteed main-queue periodic observer enters MainActor, and isolated deinit calls the existing cleanup path to remove its observer/output and stop the provider. Release complete-check build and all 20 checks passed. The actual plugin/common protocol compile under Swift 6 with native tvOS frameworks and a test settings publisher; a native tvOS Simulator AVPlayer harness verifies player replacement, provider stop and mask removal on release. Provider internals, including Vision worker captures and network mask tasks, still have diagnostics and are not yet migrated.

## Updated execution goal

Complete the Swift 6 concurrency migration, then migrate suitable UI surfaces to native SwiftUI in verified batches. Preserve existing functionality, tvOS remote focus/navigation, persistent settings, playback history and original-resolution detail backgrounds. SwiftUI adoption is not itself evidence of improved performance; retain native UIKit/AVKit rendering where replacement would regress behavior or measured performance.

### Phase 1: Playback worker ownership

Status: in progress. Vision UI state and serial inference are being separated into MainActor provider / worker actor, with stop cancellation and discarded late results. This batch has not passed its validation gate and is not committed; network-mask and danmaku workers still need migration before the planned combined test round.

Implementation progress: network-mask parsing now runs in a decoder actor and sends immutable frame paths to MainActor per segment; malformed input checks replace forced decoding. Video danmaku state belongs to MainActor, tracked segment tasks are cancelled on stop/seeks, and generation checks reject stale responses even when the CID is reused. The plugin explicitly stops its provider on final player cleanup. Live socket callbacks and deterministic cancellation/lifecycle checks remain before the Phase 1 validation round.

Partial validation: `/tmp/atv-phase1-build.log` records a successful complete-concurrency Release simulator build. It exposed a non-Sendable CGPath diagnostic; MaskFrame now owns an immutable copy with a narrowly documented unchecked conformance, pending rebuild validation. Actual live and network-mask header checks pass under Swift 6; live headers reject truncated/invalid-length packets and use unaligned-safe reads. Live connection generations reject callbacks after stop, timers explicitly enter their guaranteed main-run-loop actor, and stop clears all connection/timer references. Live decompression still runs on MainActor and must move to a serial worker before Phase 1 is complete. Simulator lifecycle acceptance and the full regression result remain pending; this batch is not committed.

- Finish Vision/network mask workers and video/live danmaku provider ownership together: immutable worker inputs/results, cancellation, bounded caches and no late UI updates after stop or player replacement.
- Gate: one complete-concurrency Release build, relevant worker/lifecycle regression checks and simulator playback/danmaku on-off/exit smoke checks. Commit the verified batch.

Phase 1 follow-up: live decompression/JSON parsing now belongs to a serial actor; a single cancellable consumer preserves packet order and transfers only Sendable text values to MainActor. Its input stream retains at most 32 recent packets, intentionally dropping oldest pending packets under overload. Nested decompression is limited to 16 levels; adjacent packets are traversed iteratively. `/tmp/atv-phase1-worker-build.log` records BUILD SUCCEEDED without diagnostics in live/Vision/network-mask providers. The final adjacent-packet loop refinement has passed the actual header check but awaits build/lifecycle verification. The preceding full regression run passed. No Phase 1 acceptance commit yet.

Further evidence: `/tmp/atv-phase1-final-build.log` records BUILD SUCCEEDED after the iterative packet traversal change. `ruby scripts/check-live-decoder.rb --simulator` compiles the actual decoder, Brotli helper and header in Swift 6 against installed SwiftyJSON, then runs on tvOS Simulator: ordinary/super-chat values, 40 adjacent packets in order and truncated packet rejection pass. This deterministic test is not a real live-network or end-to-end playback acceptance test.

Lifecycle follow-up: network mask delivery now also checks its load generation, and Vision resets cached layout/path contents on output replacement and rebuilds padding when the destination frame changes. `/tmp/atv-phase1-lifecycle-build.log` records BUILD SUCCEEDED; danmaku cache checks pass. The native mask plugin simulator harness passed player replacement and isolated teardown. Simulator UI control is not exposed by the current computer-use inventory, so full remote-navigation/playback acceptance remains pending, not inferred from harness results.

### Phase 2: Remaining infrastructure

Status: implementation started while Phase 1 end-to-end acceptance remains pending. MainActor now owns the settings Published subscription registry/initializer, collection cell-provider closure, playback info-controller sorting and AVInfoPanel hook entry. `ruby scripts/check-swift6-ui-helpers.rb --simulator` compiles the actual helpers in Swift 6 with native tvOS frameworks and verifies persisted defaults/updates and info-tab ordering on Simulator. These changes are not a completed Phase 2 gate or a committed batch; casting/protobuf and remaining callbacks still need migration.

Casting inspection found NVA protocol versions shared between network reads and UI sends. The sequence now uses Mutex<UInt32> with an atomic wrapping increment, the write queue is immutable, unused timer code is removed, and scalar/string frames conform to Sendable. Socket ownership and ordered packet construction/writes remain unresolved; NVASession has not been declared Sendable merely to silence its capture warning. The actual sequence check covers 10000 concurrent increments and UInt32 overflow.

NVA trust-boundary follow-up: actual frame parsing rejects invalid parameter counts, short integer fields, invalid UTF-8 and control JSON over 1 MiB before allocation. Sending replies/commands no longer forces JSON or peer-facing action encoding. `ruby scripts/check-nva-frame.rb` compiles/runs the production parser under Swift 6 with a deterministic byte-source stub; valid commands and malformed/truncated/oversized input checks pass. This does not test real sockets or establish casting acceptance.

Outgoing NVA versions are now assigned inside the serial write queue, together with packet construction and writing, rather than before enqueue. `ruby scripts/check-nva-write-order.rb` executes the actual queued writer with a Sendable in-memory socket stub and checks 1000 concurrent sends arrive with contiguous ordered versions and unchanged framing. Real Swifter Socket ownership remains unresolved; this harness does not claim NVASession itself is Swift 6 ready. Write failures are logged rather than silently swallowed.

Protobuf name maps: all 14 legacy dictionary initializers in dm.pb.swift/dmView.pb.swift now use the installed generator's bytecode format (format 0, same-name instructions and field-number deltas). Existing names/numbers, message storage and wire decoders are unchanged; this is a runtime-support update, not claimed whole-schema regeneration because original .proto files are absent. `ruby scripts/check-swift6-protobuf.rb --simulator` compiles the actual models in Swift 6 without deprecated name-map diagnostics and passes binary/JSON/text round trips, the noncontiguous animation/colorful fields, enum value 60001 and config copy isolation. Whole-project Phase 2 gate remains pending.

- Finish casting socket/server boundaries, remaining UI callbacks, login lifecycle, shared state and obsolete generated protobuf code. Preserve request signing and account behavior.
- Gate: one complete-concurrency Release build, relevant transport/account/UI checks and simulator navigation/login/casting checks where available. Record unavailable real-device checks explicitly; commit the verified batch.

### Phase 3: Full Swift 6 switch

- Change both app configurations to Swift 6, resolve full-project errors without global diagnostic suppression, and audit local packages/dependencies against the app's actual compiler and deployment target.
- Gate: Debug and Release simulator builds, Apple TV Release build, all regression checks and a single end-to-end simulator smoke run. Archive a verified Swift 6 baseline before SwiftUI changes.

### Phase 4: SwiftUI inventory and first screen

- Inventory existing SwiftUI/UIKit screens, reusable state, custom focus behavior and deployment constraints. Mark each surface migrate/bridge/retain with a concrete reason.
- Migrate the settings screen first, including its existing two-column layout, app icon, sections, switches and value selectors. Reuse current preference storage; keep navigation/account actions compatible through a minimal hosting boundary.
- Gate: one build and settings-specific tests for persistence, initial focus, directional navigation, scrolling limits, return navigation and matching visual appearance on tvOS Simulator. Commit the screen as one batch.

### Phase 5: Remaining suitable UI

- Migrate simple account/login presentation, filter/season selectors and textual information/comment surfaces in screen-sized batches after the inventory confirms suitability. Preserve loading/error states, selection, focus and pagination.
- Evaluate sidebar/top tabs and video grids separately: migrate when the prototype preserves remote focus, scrolling, image loading and performance; otherwise retain the native component behind a minimal SwiftUI bridge and document why. Do not add parallel permanent implementations without a specific need.
- Keep AVPlayerViewController, resource loading, danmaku/Vision drawing and performance-sensitive native layers unless a replacement is independently proven necessary and equivalent.
- Gate per screen-sized batch: one build, relevant regression checks and simulator visual/focus checks. Run the entire suite only for a shared-core change or milestone, not every UI edit.

### Phase 6: Final whole-project acceptance

- Audit concurrency/deprecations, unused old UI code, task/observer cleanup, repository artifacts and original-resolution cover paths. Remove superseded code only after its replacement is validated.
- Gate: Debug/Release simulator and Apple TV Release builds, all regression checks, end-to-end navigation/playback/history/episode-season/settings smoke checks and reproducible idle/playback memory/CPU observations. Report runtime/device/network coverage gaps and any justified UIKit retention. Do not claim performance gains without measurements.

### Testing cadence

- Implement one cohesive phase or screen-sized batch before its planned validation round. Do not run a full build or full suite after every individual edit.
- During implementation, use targeted compilation/checks only to resolve a concrete uncertain boundary or failure. Following a failed gate, rerun the failed check; repeat broader checks only when the repair touches their shared dependencies.
- Record each batch's scope, test results and remaining risks. Commit only verified batches, keeping pre-migration and milestone baselines separate. Swift 6 conversion remains ahead of SwiftUI screen migration.

## Remaining

- Other mutable state in filtering/network workers.
- Protobuf models and remaining network response boundaries.
- Live websocket/provider and casting socket/server ownership.
- Feed diffable identifiers, headers and UI callback annotations.
- Remaining danmaku model/provider ownership, timers and mask workers.
- Switch app configurations to Swift 6 after diagnostic cleanup; run all verification gates above.

Strict-concurrency diagnostics are compile-time evidence, not proof of a measured performance gain or a resolved playback memory leak.
