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

## Remaining

- Other mutable state in filtering/network workers.
- Protobuf models and remaining network response boundaries.
- Live websocket/provider and casting socket/server ownership.
- Feed diffable identifiers, headers and UI callback annotations.
- Remaining danmaku model/provider ownership, timers and mask workers.
- Switch app configurations to Swift 6 after diagnostic cleanup; run all verification gates above.

Strict-concurrency diagnostics are compile-time evidence, not proof of a measured performance gain or a resolved playback memory leak.
