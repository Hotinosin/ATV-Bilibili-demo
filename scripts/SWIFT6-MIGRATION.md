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

## Remaining

- Image library continuation and download handle ownership; chapter models shared with task-group workers.
- Other persisted state outside Settings (account/session and filtering/network workers).
- Network generic results, signing/account/session state and response models.
- Live websocket/provider and casting socket/server ownership.
- Feed diffable identifiers, headers and UI callback annotations.
- Danmaku async rendering, track state, timers and mask workers.
- Switch app configurations to Swift 6 after diagnostic cleanup; run all verification gates above.

Strict-concurrency diagnostics are compile-time evidence, not proof of a measured performance gain or a resolved playback memory leak.
