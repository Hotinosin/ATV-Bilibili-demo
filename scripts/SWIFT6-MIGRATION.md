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

Current UI reconciliation (2026-10-06): reasonable reachable custom UI has been
reviewed and migrated to SwiftUI; UIKit/AVKit, system input, rich-text/image
bridges and danmaku drawing remain documented native boundaries. All 66 current
regression scripts and two BiliNetwork host tests pass. Debug Simulator and
Release unsigned Apple TV IPA builds pass. Final unified UI acceptance passes:
50 tests, zero failures, 5850.803 seconds, runner exit 0 and TEST SUCCEEDED in
`/tmp/atv-rewind-final-unified-ui.log`. This includes history resume, pagination,
focus return, season selection, sustained playback and controlled component
lifecycle checks. See `docs/SWIFTUI-INVENTORY.md` for exact scope and preserved
historical failures; earlier pending entries below are chronological evidence.
No physical device has been updated. tvOS18.6 runtime, real login and mobile
casting acceptance remain external; no leak-free or percentage performance
improvement claim is inferred from simulator samples.

BuildTools / UI follow-up (2026-10-04): BuildTools manifest and own target now use
Swift 6 with macOS 13 minimum; source membership is explicit. SwiftFormat remains
exactly 0.55.5 to preserve formatting behavior and its upstream language mode.
Actual tool build/run passes in `/tmp/atv-buildtools-tool.log`; `check-buildtools.rb`
checks a Swift 6 actor input and idempotence without formatting repository files.
The active AVKit interaction card presentation now uses UIHostingConfiguration /
SwiftUI, replacing imperative icon/label constraints. Native collection focus,
scale, request state/rollback and favorite picker behavior are unchanged.
Debug build passes in `/tmp/atv-swiftui-actions-build.log`, actual hosting/state
combinations pass, and three-card remote focus plus exit passes in
`/tmp/atv-swiftui-actions-ui.log`. The test terminates the App and does not mutate
account interactions. Remaining native boundaries and reasons are in docs/FEATURES.md.
All 37 current regression scripts pass in `/tmp/atv-buildtools-actions-all-checks.log`.
Final Release archive/unsigned IPA passes in `/tmp/atv-buildtools-actions-final-ipa.log`,
zip integrity passes, and it includes the recommendation pagination repair.
Only the unused AppIntents metadata tool notice remains. Physical updates remain
deferred. This batch is not committed or pushed.

Latest reconciliation (2026-10-04): main app remains Swift 6 / tvOS 18.6.
Protobuf schemas are restored and regenerated using protoc-gen-swift 1.35.1,
matching the locked runtime; actual configuration and 935-element segment responses
produce identical old/new semantic and binary digests. See Protos/README.md.
Feed request ownership, failed-pagination recovery and the user-approved 500-record
carried-over recommendation limit are implemented and regression checked.
All current `scripts/check-*.rb` pass in `/tmp/atv-upgrade-all-checks.log`.
Final Debug Simulator and Release Apple TV archive/IPA pass in
`/tmp/atv-upgrade-final-debug.log` and `/tmp/atv-upgrade-final-ipa.log`;
zip integrity passes. Only the unused AppIntents metadata tool notice remains.
Earlier in-progress paragraphs below are historical, not current outstanding tasks.
External acceptance remains delegated to the user; physical-device updates remain
deferred. Current feature inventory is `docs/FEATURES.md`.

Latest status (2026-10-03; supersedes historical in-progress notes below):
The phase audit below is authoritative; older status paragraphs record the migration history, not outstanding work that has already been validated.

Final evidence reconciliation (2026-10-03): the production source/package/project
diff from 6a3ddc1 to a9913fb is empty; subsequent commits contain acceptance checks
and records only. The NIO Debug/Release simulator and device Release logs remain
applicable and report only the unused AppIntents extraction notice. The combined
`/tmp/atv-nio-ui.log` is **not** a fully passing run: history resume, live exit,
playback navigation and season navigation pass, while the background test fails
on a missing old fixture. Its corrected targeted rerun passes in
`/tmp/atv-nio-background-current.log`. Ten-cycle acceptance and post-run NVA/HTTP
checks are recorded below. No tracked build/profile/user-state artifacts were
found in the current audit.

Unclosed acceptance requirements: actual mobile discovery/casting/control,
physical-device sustained playback (updates currently deferred by the user),
real QR authentication/token refresh, chapter-rich real-network playback, live
decoded-frame continuity under pressure, and allocation-candidate attribution.
An anonymous three-candidate chapter lookup returned empty lists; one candidate
also returned an empty list on the application's WBI player endpoint. Those
responses do not establish authenticated chapter absence. A confirmed chapter
fixture has been requested. Deterministic checks are not substitutes for these
external requirements; the full goal is not complete.

| Phase | Current evidence | Result |
| --- | --- | --- |
| 1: mask/video/live workers | Swift 6 builds, production worker/lifecycle checks, ordinary-danmaku and disabled-danmaku ten-minute playback, live entry/exit and ten-minute foreground/clock observation | Covered simulator gates passed; decoded live-frame continuity under pressure and physical-device coverage remain unverified |
| 2: infrastructure | Account/login cancellation, protobuf wire/name checks; production SwiftNIO HTTP/NVA native tests and installed-app GetVolume integration | Swifter replaced with SwiftNIO/NIOTS; real mobile-sender casting remains unverified |
| 3: Swift 6 | Both app configurations use Swift 6; Debug/Release Simulator and Apple TV Release build logs; baseline 959c5d3 | Build gates passed; no global diagnostic suppression |
| 4: settings | Native remote focus, fixed heading/scroll limit, icon layout, value selector cancellation | Passed; milestone 10a3c5a |
| 5: suitable SwiftUI surfaces | Login, filters, both season rows, player comments; latest combined UI run plus two-test entry-wait rerun | Covered surfaces passed; native AVKit description/sidebar/grids retained for documented integration/focus reasons |
| 6: whole-app acceptance | Current regression scripts, native UI runs, sustained RSS/CPU observations; NIO follow-up evidence below | Dependency repair implemented; real casting/authentication/device and chapter-rich network coverage gaps remain explicitly recorded |

Repository audit: tracked files contain no DerivedData, SourcePackages, user-state, IPA, archive, test result, crash log or Instruments trace artifacts. Detail `coverImageOptions` contains only the accessibility-aware fade transition, and both initial/final background loads use it without an image processor; thumbnail/portrait downsampling remains separate. This verifies source paths, not a claim about the upstream image server's original resolution.

- Ordinary-video memory follow-up: pre-migration c9694bd and current Release each pass the same fixed-start ten-minute playback/exit test on an independent authenticated simulator clone, with ordinary danmaku and masking disabled. In the common test-elapsed 180-480s window, 20 physical-footprint samples per version measured before 267-321 MB (mean 298.5 MB), current 224-235 MB (mean 229.8 MB); current footprint fell to about 166 MB after exit. Logs are `/tmp/atv-memory-{before,after}-fixed.log` and `/tmp/atv-memory-{before,after}-footprint.log`. This fixture does not reproduce the reported migration regression, and RSS must not be compared directly with the user's prior Xcode Memory reading. Ordinary-danmaku-on before/after and comment-panel allocation increments remain pending. No production performance change is justified by this single fixture.
- Live observation follow-up passes in `/tmp/atv-nio-live-clock-soak.log`: ten minutes foreground without an alert, live AVKit clock 842 -> 852 minutes, then return to the list. The initial run failed because the harness treated live HH:mm as VOD elapsed seconds; that failed run is not relabeled. Clock advancement is not decoded-frame or real-device pressure evidence.
- Ordinary-danmaku-on memory A/B is now complete for the same fixed-start video, with masking disabled in both versions: `/tmp/atv-memory-{before,after}-danmu-fixed.log` both pass ten-minute playback/exit. The common 180-480s window has 20 footprint samples each: before mean 237.2 MB (229-243), current mean 232.0 MB (226-240); after exit about 167/164 MB respectively. The small difference is not a general gain claim. This supersedes the pending ordinary-danmaku-on comparison above; comment-panel allocation increments, longer/hardware pressure and other documented external gates remain unverified.
- Comment follow-up passes in `/tmp/atv-comment-memory-history-ui.log`: fixed long-video start, 90-second playback/list/detail/return observations, active remote focus on the list, actual detail existence, then return to history without backgrounding. Mean footprint by stage is 237.2/244.4/256.9/243.4 MB, and exit about 174 MB with 0.6-0.8% sampled CPU. Logs are `/tmp/atv-comment-memory-history-{footprint.log,resources.csv}`. Three earlier failed preparation/navigation attempts are not counted as passes. This establishes current navigation and process-level release observations, not isolated comment allocation attribution, repeated-cycle leak exclusion or before/after UI performance gains.

- Login presentation is now a complete SwiftUI two-column screen hosted by the existing LoginViewController. QR generation, request callbacks, polling generation/expiry and account registration are unchanged. Old UIKit labels/image/button/stack layout was removed; native SwiftUI Button owns focus. `check-login-lifecycle.rb` passes. `/tmp/atv-native-login-regenerate.log` passes actual remote initial focus, 540x540 QR centered at x=480 and changed QR pixels after Select. The separate temporary probe uses the production controller and deterministic authentication responses, leaving the existing account untouched; real mobile scan/authentication is not claimed. Exported screenshot was visually reviewed at `/tmp/atv-login-attachments/211503DB-26DE-4985-B75D-619150C1FC37.png`. Debug/Release Simulator and Apple TV Release pass in `/tmp/atv-swiftui-login-{debug,release,device}.log`.
- Native chapter pipeline acceptance passes with `ruby scripts/check-native-chapters.rb --simulator`: production methods write 20 ordered AVKit markers, reuse the preloaded image, keep at most three downloads active and reject results after cancellation/item replacement. The downloader is deterministic; this is not a real-network chapter-rich ten-minute playback comparison.
- Historical casting audit reproduced Swifter close/descriptor-reuse violations. The approved alternative replaces Swifter with the local Swift 6 `Packages/BiliNetwork` package using SwiftNIO 2.103.0 and NIOTransportServices 1.28.0; UDP SSDP and casting business actions are unchanged. NVA sessions now use checked Sendable state, event-loop-owned writes and nonblocking channel close, with a 1 MiB pending-output limit and 64/256 KiB watermarks. Ordinary HTTP uses NIO's parser; bounded NVA SETUP handling is separate because the HTTP parser rejects that method. Subtitle query parameters use URLComponents and decode exactly once. No disposable SourcePackages patch or new unchecked conformance is used.
- NIO acceptance: `ruby scripts/check-nio-network.rb` passes macOS production tests, and `/tmp/atv-nio-package-tvos-complete.log` executes both production tests on tvOS Simulator with zero failures. Checks cover fragmented/coalesced SETUP and command frames, HTTP/query decoding, 1000 concurrent ordered sends, stop closing idle/active children, stale-session rejection, restart, malformed/oversized input and slow-peer output bounds. The first tvOS run exposed a Data slice-index error in the test peer, not production code; corrected tests were rerun successfully. The temporary NIO prototype and superseded Swifter stub checks were removed.
- Final NIO builds pass in `/tmp/atv-nio-final-{debug,release,device}.log`; only the unused AppIntents metadata tool notice remains. All current regression scripts pass in `/tmp/atv-nio-all-checks.log`. The installed simulator app serves `/description.xml` and passes `ruby scripts/check-nio-network.rb --app` (SETUP plus MainActor GetVolume reply). These are actual app integration checks, not a claim of mobile-sender discovery/control or physical Apple TV playback acceptance. Account data was preserved, and no existing physical-device installation was replaced.
- NIO UI follow-up: history resume, live exit, playback/comment navigation and season selection pass in `/tmp/atv-nio-ui.log`. Its background test failed before playback because a fixed old history fixture was absent from the first page; the harness now reuses the existing current-video entry helper. `/tmp/atv-nio-background-current.log` passes three background/foreground transitions with AVKit playback present, and the installed-app GetVolume check passes again afterward. All 34 current regression scripts pass; repository checks show no tracked build/test artifacts. Real phone-to-TV discovery, Play/Seek/status interaction and physical-device long-duration pressure remain external acceptance gaps, not inferred from these checks.
- Three actual playback background/foreground transitions pass in `/tmp/atv-native-background-return-wait.log`, using native application-state waits rather than fixed sleeps. Live load/retry tasks now have explicit ownership/cancellation and the controller stops them on dismissal/deinit; callbacks already on MainActor no longer queue redundant UI work. `check-live-lifecycle.rb` executes the actual stop method and checks cancellation/disconnection/callback removal. Debug/Release Simulator and Apple TV Release pass in `/tmp/atv-live-lifecycle-final-debug.log`, `/tmp/atv-live-lifecycle-release.log`, `/tmp/atv-live-lifecycle-device.log`. Actual followed live-room entry, AVKit controls and return to the live list pass in `/tmp/atv-native-live-exit-selected.log`. This is a live smoke test, not long-duration live-danmaku pressure or real-device casting acceptance.
- Ordinary danmaku with anti-blocking disabled passes a ten-minute playback-time/foreground/exit test in `/tmp/atv-long-ordinary-danmu.log`; initial and restored preferences were independently checked (danmaku off, mask enabled after test). `/tmp/atv-long-ordinary-danmu-resources.csv` stays mostly around 570–582 MB after warmup, falls to about 511 MB later, then 439–440 MB with 0.4–0.8% CPU after leaving playback. `/tmp/atv-long-ordinary-danmu.trace` is a completed Allocations attachment. This fixture does not reproduce monotonic RSS growth; neither this nor the disabled-danmaku run proves absence of leaks across other content/hardware. Live playback, background/foreground transitions, chapter-rich comparison and real-sender casting are still separate uncompleted acceptance gates.
- Final source builds pass: `/tmp/atv-final-debug.log`, `/tmp/atv-final-release.log`, `/tmp/atv-final-device.log`. The only warning is the unused AppIntents metadata tool notice. All regression scripts pass in `/tmp/atv-final-all-checks.log`; tracked build/profile/log artifacts are absent.
- Fixed long-video acceptance passes both unprofiled (`/tmp/atv-native-long-video.log`) and profiled (`/tmp/atv-long-profile-ui.log`), checking at least 550 seconds of playback-time advancement. `/tmp/atv-long-profile-resources.csv` records RSS falling from about 553 MB after warmup to about 306 MB late in playback; after leaving playback, sampled CPU is 0.4–0.8% and RSS 223–300 MB. These are instrumented simulator process samples, not physical-device footprint or before/after gains. `/tmp/atv-long-allocations.trace` is a completed nine-minute Allocations attachment during this ten-minute run; its CLI table-of-contents export does not expose allocation summaries, so allocation retention/leak attribution is not claimed.
- Phase 1/2 concurrency source changes are archived in ba63339; native worker/transport regression checks pass. Real-sender casting and long-duration lifecycle acceptance remain separate runtime gates.
- Phase 3 Swift 6 Debug/Release Simulator and Apple TV Release builds pass; baseline is 959c5d3. Runtime artwork isolation fix is 90aa1b9.
- Phase 4 settings migration and remote focus/fixed-heading/exact-icon-layout acceptance pass; milestone is 10a3c5a.
- Phase 5 player comments/focus/detail-date navigation pass; milestone is e16896a. Cinema filters pass. Detail season selection passes; playback season acceptance and shared ordering follow-up are underway.
- Season follow-up acceptance passed in `/tmp/atv-native-player-seasons.log`: the actual three-season series is latest-first in both detail and playback episode panel, selecting its latest season preserves selection and loads playback episodes. The shared selector sorts descending season_id (the current API model has no publication-date field); this is ordering by season registration, not a claim about publication chronology for arbitrary reissues.
- Phase 6 full regression checks pass; sustained playback/exit resource samples and final audit are pending. No performance gain or leak resolution is inferred from build success. No commits have been pushed.
- Release UI follow-up passes in `/tmp/atv-native-final-targeted.log`: account logout defaults to Cancel and cancelling preserves the account, settings quality actions open/cancel without changing preferences, and the same video resumes at 01:16 after leaving at 01:05. The harness waits for AVKit return transitions rather than issuing rapid Menu presses; no speculative player-dismissal source change was retained.
- Short Debug playback samples in `/tmp/atv-playback-soak-resources.csv` were stable/decreasing (592 to 568 MB RSS while playing, about 427 MB after exit, CPU about 1% after exit). These are simulator process RSS samples, not Xcode footprint or before/after performance gains. A random short video invalidated an attempted ten-minute run; that run was stopped and is not counted as sustained playback acceptance. The repeated long-video fixture is now being checked.

- Concurrency implementation batch is archived in local commit ba63339. Swift 6 Debug/Release Simulator and unsigned Apple TV Release all built successfully; device log is `/tmp/atv-swift6-device-build.log`. Simulator installation/launch succeeded and the screenshot `/tmp/atv-swift6-launch.png` confirms live recommendation content is displayed. This startup check does not claim playback, remote-focus or long-duration performance acceptance. No commits have been pushed.

- Swift 6 Release and Debug tvOS Simulator Xcode builds passed (`/tmp/atv-swift6-release-build.log`, `/tmp/atv-swift6-debug-build.log`). Neither reports application-source warnings; AppIntents metadata extraction only reports the unused-framework tool notice. All `scripts/check-*.rb` passed in `/tmp/atv-swift6-phase-regression.log`. Device Release, simulator end-to-end acceptance and milestone commit remain pending.

### SwiftUI implementation inventory

Settings implementation batch: SettingsScreen/SettingsRow now host the complete two-column interface through the existing UIKit navigation shell. tvOS 18's native SwitchToggleStyle replaces the hand-drawn switch (the app deployment target is 18.6). Existing sections, setting keys and action sheets/text entry remain shared; fixed 64pt heading, separate clipped scroll area, 80pt rows, 16pt spacing and 1.02 focus scale are preserved. Obsolete collection view, custom switch cell and header rendering were deleted. `/tmp/atv-swiftui-settings-build.log` records Debug BUILD SUCCEEDED; settings persistence checks and `check-swiftui-settings.rb --simulator` pass. The latter verifies actual native hosting/layout and model actions, not full remote navigation. Final light-mode/value-font follow-up and visual/focus acceptance are pending; this page batch is not committed yet.

Native UI follow-up supersedes the SwitchToggleStyle presentation claim above: actual tvOS rendering uses whole-row open/closed state text, not the requested right-hand thumb capsule. Settings now retains Toggle semantics/binding but provides only its capsule presentation through a ToggleStyle. A ButtonStyle reads the real native focus environment instead of relying on wrapper focus state. Explicit hosting safeAreaRegions = [] prevents duplicated tvOS safe margins where UIKit already controls positioning. Actual XCTest remote navigation reached Settings and exposed these issues; the first test's initial query incorrectly expected a StaticText instead of a segmented-control Button. The corrected title/scroll-boundary test is running; do not claim it passed yet.

Settings native acceptance passed in `/tmp/atv-native-ui-settings-final.log` (TEST SUCCEEDED): selecting Settings transfers focus to its first Switch, fifteen remote Down presses scroll/remove the first lazy row while the heading stays fixed, and the scroll viewport remains below it. `/tmp/atv-swiftui-settings-final.png` visually confirms the thumb capsule, white focused row/black text and fixed title. `scripts/NativeUI` and `scripts/run-native-ui.rb` now preserve this native XCTest harness, using the installed authenticated simulator app without login/logout or changing preferences. Restoring the exact pre-migration icon center and right-column leading coordinate is included in the next UI acceptance batch. SwiftUI Simulator Release and Apple TV Release builds passed (`/tmp/atv-swiftui-release-build.log`, `/tmp/atv-swiftui-device-build.log`); no application-source warnings. Selection/comment full UI acceptance remains pending.

SwiftUI selection/comment implementation batch: cinema filter rows and both detail/playback season rows now share HorizontalChoiceRow with stable host instances and observed selection. Existing cumulative API filters, nil initial sort and passed latest-first season order remain unchanged. Player comments use a SwiftUI lazy list and reuse CompactReplyCell via UIViewRepresentable for rich text, emoji, glass and Kingfisher images; focus-only updates do not reconfigure content. Native selection/layout checks and the 100-focus-update render reuse check pass. `/tmp/atv-swiftui-focus-build.log` records Debug BUILD SUCCEEDED; all regression scripts pass in `/tmp/atv-swiftui-regression.log`. Final full-screen playback/focus acceptance, Release builds and page milestone commits remain pending. AVKit's metadata-driven native description panel remains native rather than duplicated in SwiftUI.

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

- Continuous SwiftUI scope now follows `docs/SWIFTUI-INVENTORY.md`; older statements below describing sidebar/grids/comment detail as retained were milestone decisions, not final exclusions. Comment detail, discovery and interaction panels, following-user grid and search results now use SwiftUI layout/state. Necessary AVKit controller entry points, selectable UITextView and rich-comment/image rendering bridges remain narrowly scoped.
- Search batch passes the production-state cancellation/stale-publication/empty-query/retry check (`check-search-state.rb`), Debug simulator build (`/tmp/atv-swiftui-search-verified-build.log`) and two native UI tests (`/tmp/atv-swiftui-search-final-ui.log`, 0 failures). Real system search input, result-card focus, detail open/return, search dismissal and following-user navigation were exercised. Old unreferenced UpCell and search diffable/compositional layout were removed. The existing Release IPA predates these continuous batches and will be rebuilt only after final unified acceptance.

- `check-native-chapters.rb --simulator` now also executes the production online-count task and cleanup/deinit methods: duplicate start makes one request, cleanup cancels it, restart works, and deinit cancels/relinquishes the plugin. The request is a cancellable stub and the unrelated SnapKit overlay layout is omitted. Existing native chapter checks still pass; no production defect or performance improvement is inferred.
- Post-ten-cycle installed-app network checks pass: `check-nio-network.rb --app` completes NVA SETUP/GetVolume on the same simulator process, and HTTP `/description.xml` returns the device/service description successfully. The 1200-second footprint sampler also terminates normally. This covers service availability after repeated ordinary playback, not actual mobile discovery/casting.
- Extended same-process ordinary-video lifecycle acceptance passes ten cycles in `/tmp/atv-extended-lifecycle-ui.log` (1123 seconds, zero failures). Each cycle verifies at least 40 seconds of playback advancement and returns to history, then waits 30 seconds. Matching 15-30-second exit footprint windows, three samples each, are 180/186/191/179/179/180/181/180/181/186 MB in `/tmp/atv-extended-lifecycle-footprint.log`. The earlier small rise does not continue monotonically in this fixture; this is not a whole-App no-leak claim or an old/new performance comparison. Physical playback and chapter-rich/network-specific retention remain unverified.
- Actual Kingfisher memory-cache PNG/metadata round trips now pass 100 iterations in `check-player-artwork.rb --simulator --kingfisher`, linking current built Kingfisher products and extracting the production bridge/cancellation token. Network retrieval is disabled and the cache is isolated from the App. The original native check also passes. This supersedes the retrieval-coverage gap below, not the unexplained raw-buffer candidate. Physical-device updates are deferred at the user's request; automatic acceptance continues without replacing the installed App.
- Native isolated PNG/metadata gate passes 100 real UIKit encoding/asynchronous metadata round trips and weak metadata/artwork release checks in `check-player-artwork.rb --simulator`, plus the existing background callback. The check extracts production metadata/artwork helpers and uses load(.dataValue), not deprecated synchronous value reads. Initial point-size assertions were corrected to pixel dimensions because PNG does not preserve UIImage display scale. This does not execute real Kingfisher retrieval or exclude raw Data-buffer leaks; the identified 512 KiB candidate remains unattributed. No production performance patch is justified by this result alone.
- Allocation-stack diagnostic entry now passes the same three-cycle lifecycle test (`/tmp/atv-repeat-stacks-ui.log`) with MallocStackLogging enabled only for that entry. Same-process initial/final no-content graphs yield symbolized candidate stacks. The final report lists 12588 candidates / 4041088 bytes, not asserted as a net delta; a unique 512 KiB Foundation Data bridge candidate passes through retrievePNGData, with zero graph reference roots. Both metadata/chapter callers have been inspected, but this is not a proven application ownership cycle. The instrumented heap diff again lists no named player/detail/resource-loader/mask/comment controllers or BVideo plugin instances. Isolated PNG/metadata attribution and longer-cycle evidence remain pending; no speculative production fix or gain claim is made.
- Instrumented three-cycle playback still passes in `/tmp/atv-repeat-leaks-ui.log`; xctrace itself crashes on saving a >3.8 GB archive field, while the App remains alive. The TOC lacks exportable allocation/leak tables. A separate native no-content memgraph succeeds: offline leaks reports 3619 candidates / 881792 bytes without attribution backtraces; the heap summary lists no named video player/detail/resource-loader/mask-provider/comment-detail/plugin instances after exit. Shared PiP recorder/config storage remains. This is limited release evidence, not a no-leaks claim or a production-fix justification. The unusable 10 GB trace was cleaned up after preserving logs/TOC and the small graph outside the repository.
- The matching pre-migration three-cycle run passes in `/tmp/atv-repeat-before-ui.log`; ordinary danmaku on/masking off preferences were verified. Matched idle footprint windows measured 169/176/181 MB versus current 172/177/183 MB, three samples per window. This similar small increasing trend does not attribute retention to the migration. Longer-cycle plateau and allocation attribution remain unverified; the initial baseline idle sample was not captured and is not compared.
- Current Release passes three same-process fixed-video playback/exit cycles in `/tmp/atv-repeat-lifecycle-ui.log`. Each advances at least 40 seconds and returns to history without backgrounding. Exit footprint samples in the matched 15-30s idle windows are 172/177/183 MB (three samples each), a small increasing trend requiring baseline/more-cycle/allocation follow-up. This is not classified as a leak or dismissed as normal cache behavior without attribution. No performance gain is claimed.
- Source/configuration migration, settings, login presentation, cinema filters, detail/player season rows and player comments have verified milestone commits. Native AVKit description, sidebar focus environments and compositional video grids are deliberately retained, as documented in the inventory; no duplicate permanent implementation was introduced.
- The current-source combined native suite completed in `/tmp/atv-current-full-native-ui.log`: 10 of 11 tests passed, including both ten-minute playback runs and season navigation. Playback navigation failed because input arrived before the recommendation grid loaded, leaving focus on the top tab. The shared test entry now waits for loaded cells and confirms video-card focus; playback navigation and history resume both pass in the targeted rerun `/tmp/atv-native-entry-wait.log` (2 tests, zero failures). The original full run is not relabeled as successful. All current `check-*.rb` regression checks pass in `/tmp/atv-current-full-regression.log`.
- Swifter's reproduced collection/close and descriptor-reuse violations are superseded by the approved SwiftNIO/NIOTS replacement in 6a3ddc1. The old dependency and its stub/audit scripts are removed; production HTTP/NVA tests now exercise real channels, stale-session rejection, close/reconnect and bounded output on macOS and tvOS Simulator. No dependency-copy approval remains pending. This resolves the implementation blocker, not the external real-sender casting coverage gap.
- Real sender/device casting and physical Apple TV playback remain unverified. On 2026-10-03, `devicectl` now reports a connected, paired physical Apple TV 4K (2nd generation), tvOS 27.0, with Developer Mode enabled. Its installed app uses `com.popsand.Bili.6CSRT2S9UL`, while the current Release device artifact is unsigned; the installed build has not been attributed to this migration. Two development signing identities exist locally, but deployment/profile compatibility and authentication for an independent current-build fixture are not established. The existing installation/account was not overwritten. Simulator smoke tests and unsigned device compilation do not replace these checks.
- Native chapter metadata ordering/cancellation passes, but real-network chapter-rich long-duration comparison and detailed allocation-retention attribution remain unverified. The publicly queried candidate had zero chapter entries and was not misclassified as a chapter-rich fixture.
- Existing account state was preserved. Login presentation uses deterministic authentication replies in a separate probe; real mobile scanning/token refresh was not performed.

Strict-concurrency diagnostics are compile-time evidence, not proof of a measured performance gain or a resolved playback memory leak.

### 2026-10-04 Playback episode/collection UI batch

- Removed the UIKit episode/collection collection views in favor of a shared SwiftUI horizontal panel, retaining AVKit custom info controller integration and original playback sequence indices. Season selection remains above episodes.
- Production state extraction passes a 10000-item sequence, duplicate current identity and invalid-index checks in `check-episode-selection.rb`. Following state and SwiftUI selection/action checks also pass.
- `/tmp/atv-episode-presenter-build.log` builds successfully. `/tmp/atv-episode-presenter-ui.log` passes all three selected native tests (collection switching, season navigation, following users), zero failures. Initial collection failure was traced through actual callbacks to presenting details from a player already presenting the AVKit info panel; presentation now uses the current public controller chain.
- Temporary tracing was removed. This batch does not prove detail-page migration, whole-App performance gains or physical-device acceptance. Existing IPA is not refreshed yet; the full migration goal remains incomplete.

### 2026-10-04 Detail related/collection UI batch

- Replaced the two storyboard collection views with plain hosting containers and SwiftUI horizontal card rows. Removed their UIKit data-source, selection and compositional layout implementations, while retaining original-cover loading and existing detail/player request routes.
- `check-detail-related-state.rb` passes production 10000-item order/index/replacement checks. A missing new collection now clears the old collection array. Artwork, performance and comment-render-reuse checks also pass; no measured CPU/memory improvement is asserted.
- `/tmp/atv-detail-related-final-build.log` builds successfully. `/tmp/atv-detail-related-ui.log` passes all three native tests: detail collection/related focus and navigation, playback/comment return, season navigation (zero failures). Only the independent simulator was updated.
- Detail synopsis/actions, episode/range and popular-comment presentation still require migration; final unified regression and unsigned Release IPA remain pending.

### 2026-10-04 Detail popular-comment batch

- Replaced the detail comment collection view with the shared SwiftUI CommentListView and retained only the rich-text/emoji CommentCard bridge. Preview cards remain 80pt with 8pt spacing; the detail viewport is bounded at 620pt and resets for new replies.
- Production state checks cover pinned order, valid-ID deduplication, unidentified replies, 10000 replies and clearing. Reply-detail pagination, comment render reuse, related state, selection and performance checks pass.
- The first native run (`/tmp/atv-detail-comments-ui.log`) exposed 3.36pt clipping on each side of focused cards in the 1920pt viewport. The shared horizontal inset now accounts for 8% focus scale. `/tmp/atv-detail-comments-inset-build.log` builds successfully; `/tmp/atv-detail-comments-inset-ui.log` passes all three tests (detail comments, detail related groups, playback navigation), zero failures. Return restores the selected comment focus, and scrolling/focused bounds are verified.
- No physical device was updated and no new IPA was generated. Detail episode/range, synopsis/actions and remaining navigation inventory are still pending; this is not whole-goal completion.

### 2026-10-04 Detail episode/range batch

- Removed the final detail UICollectionView presentation and legacy range/card layout classes. Shared SwiftUI rows preserve original sequence indices, 20-episode ranges and current identity by sequenceKey rather than aid alone.
- Production state checks cover 10000 entries/500 ranges, truncated final ranges, invalid scroll requests and same-aid episode identity. Episode, detail comments, artwork and selection checks pass.
- `/tmp/atv-detail-episodes-ui.log` passes three native tests (detail comments, related groups, season/detail episode playback). Strengthened the range gate to assert the actual original focused index after selecting 21–40; `/tmp/atv-detail-episodes-index-ui.log` passes the season test, zero failures, including exact detail-selected versus player-current title. `/tmp/atv-detail-episodes-index-build.log` builds successfully.
- Detail synopsis/actions and remaining navigation inventory are not complete. No physical-device update or new IPA; full regression and Release packaging remain pending.

### 2026-10-04 Detail title/synopsis batch

- Replaced the synopsis UIControl and title UILabel presentation with SwiftUI, retaining the original two-line 40pt title and full-text UITextView reading boundary. Removed the unused DetailLabel class after a source/storyboard reference audit.
- `/tmp/atv-detail-title-build.log` builds successfully. `/tmp/atv-detail-title-ui.log` passes two native tests (related groups and synopsis navigation), zero failures, including full-text entry, scrolling and return focus.
- The initial synopsis fixture had an empty API description; it was replaced with a nonempty recommendation sample rather than changing production empty-description behavior. The earlier diagnostic failures remain documented in the inventory.
- Cover/actions and remaining inventory still require migration and acceptance. No physical-device update, commit or new IPA in this batch.

### 2026-10-04 Detail statistics batch

- Replaced the storyboard statistics row with SwiftUI (play count, danmaku count, upload date and BV ID). Removed four UILabels, two UIImageViews and the label-based separator. Data requests and interaction focus remain unchanged; optional date/BV values still render empty.
- `/tmp/atv-detail-statistics-final-build.log` builds successfully. `/tmp/atv-detail-statistics-ui.log` passes two native tests, zero failures, including date/BV content and bounds assertions, full-text return focus and related collection navigation.
- Detail-related state, detail-comment state, player artwork and performance checks pass. Author/action/cover migration and final full regression/IPA remain pending; physical devices were not updated.

### 2026-10-04 Detail author batch

- Migrated the complete author/follow/follower/duration row to SwiftUI, retaining the existing author-space route and follow request. Avatar rendering reuses CachedRemoteImage with 80x80 downsampling and a 44pt circle; full-size cover requests remain unchanged.
- Removed the old storyboard row controls and duration-label focus guide. Initial detail focus remains the play button. `/tmp/atv-detail-author-build.log` builds successfully.
- `/tmp/atv-detail-author-ui.log` passes two native tests, zero failures, including follow focus without a mutation, author-space entry and restored author focus on return, synopsis/statistics and collection navigation. Artwork, related state, following state and SwiftUI action checks pass.
- Playback interaction buttons, cover, navigation inventory and final regression/Release IPA remain pending. No physical-device update or account mutation was performed by acceptance.

### 2026-10-04 Detail playback interaction batch (final appearance acceptance running)

- Replaced the five storyboard BLCustomButtons and empty focus guide with SwiftUI buttons and observable state. Kept AVKit playback, history context and system coin/favorite dialogs. Like failures now restore counts as well as state; production checks cover coalescing, stale results, coin limits and overlapping coin/like actions.
- `/tmp/atv-detail-actions-final-ui.log` passes all three native tests, zero failures. Initial play focus, all action focus/bounds, coin sheet cancellation and restored focus, synopsis/author return, collection navigation and actual playback/comment return are covered. An earlier title query failed because the SDK adds punctuation to the StaticText; the actual Sheet was present and the query was corrected.
- Restored clear native glass (tvOS26) and dark material fallback (tvOS18.6) before finalizing appearance. `/tmp/atv-detail-actions-glass-build.log` builds successfully; `/tmp/atv-detail-actions-glass-ui.log` final three-test acceptance is running, not yet certified. No physical-device update or interaction mutation by the tests.
- Cover/navigation migration and full regression/Release IPA remain pending. Keep the complete goal active.

### 2026-10-04 Final interaction evidence and foreground cover batch

- Final glass run passed collection and playback. The synopsis failure was an empty-description recommendation fixture, not a button/render failure; bounded nonempty fixture selection and `/tmp/atv-detail-actions-glass-synopsis-ui.log` pass (one test, zero failures) complete that gate for the same installed product.
- Foreground cover rendering now uses SwiftUI geometry and gradient masking with the existing cached image bridge. No downsample size is provided; full-size background requests and the player image handoff remain untouched. Optional 0.35s fade respects Reduce Motion and defaults off for other callers.
- `/tmp/atv-detail-cover-build.log` builds successfully; comment bridge reuse and artwork checks pass. `/tmp/atv-detail-cover-ui.log` three-test acceptance is running, not yet certified. Background/loading and root scroll/container migration remain pending along with the navigation inventory and final Release IPA.

- Final foreground-cover gate: `/tmp/atv-detail-cover-ui.log` passes all three tests, zero failures. Detail initial focus, action/cancel return, synopsis/author return, related groups and actual playback/comment return are exercised. Detail actions, comment reuse, artwork and performance checks pass; diff whitespace checks are clean. All native tests terminate the app. Background/loading and root/navigation inventory remain incomplete; no physical-device update, commit or IPA.

### 2026-10-04 Detail background/loading batch

- Background and loading presentation now use SwiftUI original-image rendering, regularMaterial, 48% black loading shade and ProgressView. Removed the UIKit spinner/loading blur/shade and converted the outer effect container to a plain host.
- Shared image bridge has an optional loaded-image callback. Production background state preserves original image identity for player handoff, clears its old handoff reference on URL replacement and rejects stale URL results. The new state check uses an NSObject identity substitute; it is not a decoded-size or process-memory test.
- `/tmp/atv-detail-background-final-build.log` builds successfully without the new ownership warning. `/tmp/atv-detail-background-ui.log` passes all three native tests, zero failures, including absence of Loading on loaded details, initial focus, action/modal returns, collection and actual playback/comment return.
- Background/action state, comment reuse, artwork, related state and performance checks pass. Root scroll/stack migration and a long-title width review remain pending, as do the rest of the navigation inventory and final regression/IPA. No physical-device update or interaction write was performed.
# Detail title width regression (2026-10-04)

## Native SwiftUI segmented tabs (2026-10-05)

SegmentTabsView uses the SDK segmented Picker and observable selection instead of
direct UISegmentedControl construction. Child containment/focus guides still need
container review. Build and cinema/feed native gates passed:
`/tmp/atv-segment-picker-build.log`, `/tmp/atv-segment-picker-ui.log` (2/0).
Subscribed secondary tabs require a separate gate. No device update or IPA.

## Favorite drawer acceptance (2026-10-05)

The new native test reproduced failed rightward navigation from the asynchronously
loaded favorites folder to its lower video row. A focus guide bridges the vertical
gap only while the drawer is focused; leaving it always enabled blocked return,
which the ranking/favorite tests caught and the final implementation corrected.
Build: `/tmp/atv-category-guide-final-build.log`.
Native acceptance: `/tmp/atv-category-guide-final-ui.log`, two tests, zero failures.
Checks: feed-grid-state and whitespace. Segment/main-sidebar migration remains open.

## SwiftUI category drawer (2026-10-05)

CategoryDrawer replaces the legacy category collection rows. Observable titles and
selection, auto-switch preferences, drawer focus/collapse and child-controller
containment are preserved. Ranking navigation passed: vertical category focus,
selection, rightward feed focus and leftward drawer restoration.
Evidence: `/tmp/atv-category-drawer-build.log`, `/tmp/atv-category-drawer-ui.log`.
Feed state and whitespace checks passed. Favorites and the segment/root container
still need their own gates; this does not complete the inventory. No device or IPA.

## Detail root and feed bounds (2026-10-05)

DetailScreen replaces the detail storyboard scene and root UIKit scroll/stack.
The initial scroll-disabled toggle lost focus on the first downward move; removing
that toggle and releasing the top scroll position fixed the reproduced path.
Native long-title/initial-focus, comments and collection checks passed in
`/tmp/atv-detail-screen-scroll-ui.log`. Playback and seasons passed in
`/tmp/atv-content-bounds-ui.log`.
Shared feed bounds now reserve at least 60pt on each side, with card width adjusted
accordingly. Pagination passed but upward routing initially failed; the explicit
first-row top-tab route then passed in `/tmp/atv-content-bounds-feed-final-ui.log`.
Build evidence: `/tmp/atv-content-bounds-final-build.log`.
State/lifecycle/snapshot/artwork checks passed (lifecycle needed cache-write access).
No device update, commit or IPA; full inventory and unified acceptance remain open.

## Detail section headings

Four storyboard labels now use shared SwiftUI headings with observable collection
text, 34pt medium typography, single-line truncation and accessibility header traits.
The previously empty episode heading now reads 视频选集. Existing section visibility,
season ordering and scroll behavior remain unchanged. The heading contract failed
on the old product before implementation. Build, related/comments navigation and
season/episode playback acceptance passed in the independent simulator.
Evidence: `/tmp/atv-detail-headings-red.log`, `/tmp/atv-detail-headings-build.log`,
`/tmp/atv-detail-headings-ui.log`, `/tmp/atv-detail-headings-season-ui.log`.
Episode, detail row/comment, rich-text reuse and SwiftUI selection checks passed.
Outer scrolling/group containers remain pending; no physical device or IPA update.

## Detail information card container

One SwiftUI VStack/glass background now replaces five hosting controllers and
the storyboard information stack/blur view. Existing state and action callbacks
are reused, with fixed content widths and tvOS18.6 material fallback retained.
The card acceptance first failed on the old product. Build and four native tests
(long title, related groups, synopsis navigation, actual playback) then passed.
Evidence: `/tmp/atv-detail-card-red.log`, `/tmp/atv-detail-card-build.log`,
`/tmp/atv-detail-card-ui.log`. Relevant state/artwork/performance checks passed.
The outer detail scroll/group layout remains pending; no device update or IPA.

NativeUI reproduced the long title at 2036pt, extending past the 1920pt screen.
The title hosting container now has an explicit width tied to action contentWidth
(834pt for ordinary videos, 718pt for episodic content). The new regression and
existing synopsis/related navigation tests all passed in the independent simulator.
Evidence: `/tmp/atv-detail-width-red.log`, `/tmp/atv-detail-width-build.log`,
`/tmp/atv-detail-width-ui.log`. State/artwork checks passed; no device update or IPA.
The detail root/stack migration remains pending, so this is not whole-goal completion.
