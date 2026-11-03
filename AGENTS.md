## Project Overview

tvOS (Apple TV) client for the BiliBili video streaming platform. The main app uses Swift 6 and targets tvOS 18.6+. UIKit/AVKit remain the navigation/player foundation; suitable settings, login and selection surfaces use SwiftUI. Unsigned IPA distribution is configured through the GitHub build workflow.

## Build Commands

```bash
# Build for tvOS Simulator
fastlane build_simulator

# Build unsigned IPA for Apple TV
fastlane build_unsign_ipa
```

Regression checks are in `scripts/check-*.rb`; native UI acceptance uses `scripts/NativeUI` and `scripts/run-native-ui.rb`. `Packages/BiliNetwork` also has Swift package tests. Verify coherent implementation batches with relevant checks and Xcode builds. Simulator/build success does not replace real-device, mobile-casting or real-login acceptance. See `scripts/SWIFT6-MIGRATION.md` for evidence and `docs/FEATURES.md` for the current feature inventory.

## Architecture

The app uses a layered architecture with sidebar navigation and hosted SwiftUI presentation:

**Entry Point:** `AppDelegate.swift` checks login state and creates `MenusViewController` or Login. `MenusViewController` owns content navigation; `MainSidebarView` renders the sidebar/account and `SegmentTabsView` renders native segmented pickers. The unreachable legacy tab navigation and customization UI have been removed. Verify actual entry paths before changing navigation.

**Module Layer** (`BilibiliLive/Module/`) — Feature-specific view controllers:
- `Live/` — Live stream playback with `LiveDanMuProvider` for real-time danmaku over WebSocket + Brotli decompression
- `Personal/` — Search, follows, subscriptions, history and settings; account storage remains in `AccountManager`
- `ViewController/` — Feed, hot, favorites, rankings
- `DLNA/` — UPnP Digital Media Renderer (`BiliBiliUpnpDMR`) for casting

**Component Layer** (`BilibiliLive/Component/`) — Reusable subsystems:
- `Player/` — `CommonPlayerViewController` is the base player. `BilibiliVideoResourceLoaderDelegate` implements custom MPEG-DASH resource loading (fetches manifests, parses SIDX segments, rewrites URLs for AVPlayer)
- `Video/` — `VideoPlayerViewController` + `VideoPlayerViewModel` for regular video; `VideoDanmuProvider` + `VideoDanmuFilter` for video danmaku; `MaskProvider/` for danmaku anti-blocking
- `Feed/` — `FeedCollectionViewController` hosts `FeedGridScreen` / `FeedCardView` with observable `FeedGridState`
- `Menu/` — SwiftUI main sidebar, navigation adapter and shared `CellModel`; refresh consumers use `Component/BLTabBarContentVCProtocol.swift`
- `Player/Plugins/` — Shared playback plugins; retain AVKit integration when migrating suitable UI surfaces

**Request Layer** (`BilibiliLive/Request/`) — All API communication:
- `WebRequest.swift` — Core HTTP layer (Alamofire-based)
- `WebRequest+WbiSign.swift` — Request signing extension
- `ApiRequest.swift` — Endpoint definitions, token refresh, MD5 signing, error handling (code `-101` = token expired)
- `dm.pb.swift` / `dmView.pb.swift` — Protobuf models for danmaku
- `CookieManager.swift` — Session/cookie persistence

**Account Management:** `AccountManager.swift` handles multi-account state and session tokens.

**Vendor:** `DanmakuKit/` (danmaku rendering engine), `PocketSVG/` (SVG parsing).

## Key Dependencies (SPM)

- `Alamofire` — HTTP networking
- `SwiftyJSON` — JSON parsing
- `SwiftProtobuf` — Danmaku protocol buffers
- `Kingfisher` — Image caching
- `SnapKit` — Auto-layout
- `CocoaLumberjack` / `CocoaLumberjackSwift` — Logging
- `CocoaAsyncSocket` — TCP/UDP for DLNA
- `Gzip` — Compression
- Local `BiliNetwork` / SwiftNIO / NIOTransportServices — HTTP and NVA casting transport; replaces Swifter

## Reusable UI Components (`Component/View/`)

All interactive cells and buttons are built for tvOS focus engine — expect scale/parallax animations on focus as a baseline.

**`BLButton`** — Base `UIControl` with blur background and focus-driven parallax + shadow. Use `onPrimaryAction` callback instead of `addTarget`.
- **`BLCustomButton`** — Adds image + title label below, `isOn` toggle state, three image states (default / on / highlighted). IBDesignable.
- **`BLCustomTextButton`** — Text-only variant; changes color on focus. Carries an optional `object: Any?` for associated data.

**`BLMotionCollectionViewCell`** — Legacy/native `UICollectionViewCell` base providing parallax tilt + scale-on-focus. Current shared Feed and settings use SwiftUI rather than this layout. Override `setup()` for remaining native cells and set `scaleFactor` for zoom intensity.
- **`BLSettingLineCollectionViewCell`** — Legacy reusable collection row. The current settings page uses SwiftUI `SettingsScreen` / `SettingsRow` with native switches; do not assume this legacy cell controls its layout.
- **`BLTextOnlyCollectionViewCell`** — Dark blur card, centered multi-line label. scaleFactor = 1.15.

**`BLOverlayView`** — Gradient overlay for feed cards. Call `configure(_ overlay: DisplayOverlay)` with left/right `DisplayOverlayItem` arrays (SF Symbol icon + text) and an optional colored badge. Used inside `FeedCollectionViewCell`.

## Feed System (`Component/Feed/`)

**`FeedCollectionViewController`** — Generic paginated feed adapter hosting SwiftUI `LazyVGrid`, backed by `FeedGridState`.

Key points for subclassing / use:
- Items conform to **`DisplayData`** protocol: `title`, `ownerName`, `pic` (required); `avatar`, `date`, `overlay: DisplayOverlay?` (optional).
- Use **`AnyDispplayData`** (type-erased wrapper) to mix heterogeneous `DisplayData` types in one feed.
- Set `displayDatas` to replace content (auto-deduplicates); call `appendData(displayData:)` for pagination.
- Auto-triggers `loadMore` callback when <12 items remain.
- Attach a `customHeaderConfig: FeedHeaderConfig` for section headers.
- Override `FeedDisplayStyle` per instance: `.large`, `.normal`, `.sideBar`; read its current column/spacing settings rather than hardcoding grid dimensions.

**`StandardVideoCollectionViewController`** — Preferred base class for any video list screen. Generic over `PlayableData` (= `DisplayData` + `aid`/`cid`). Override `request(page:) async` to supply data; the base class handles pagination, 60-minute auto-reload, and navigation to `VideoDetailViewController` on selection. Adjust `reloadInterval` if needed.

**`FeedCardView`** — Current 16:9 SwiftUI image card with metadata/overlays, optional avatar and focused marquee; cached image bridge performs thumbnail downsampling. `FeedCollectionViewCell` remains legacy code and does not control the current grid layout. Detail backgrounds must retain original image resolution.

## Player Plugin Architecture (`Component/Player/`)

**`CommonPlayerViewController`** wraps `AVPlayerViewController` and owns a list of `CommonPlayerPlugin` objects.

```swift
playerVC.addPlugin(plugin: MyPlugin())
playerVC.updateMenus()   // rebuilds AVPlayerViewController info panel menus from all plugins
```

**`CommonPlayerPlugin`** protocol — all methods have empty default implementations, so adopt only what you need:

| Method | When called |
|---|---|
| `playerDidLoad(playerVC:)` | Player container appeared |
| `playerDidChange(player:)` | AVPlayer instance swapped |
| `playerItemDidChange(playerItem:)` | New AVPlayerItem loaded |
| `playerWillStart` / `playerDidStart` | Playback begins |
| `playerDidPause` / `playerDidEnd` / `playerDidFail` | State transitions |
| `playerDidCleanUp` | Player teardown |
| `addViewToPlayerOverlay(container:)` | Add UI on top of video |
| `addMenuItems(current:)` | Contribute items to info panel menu |

**Existing plugins** (all in `Component/Player/`):

| Plugin | Purpose |
|---|---|
| `URLPlayPlugin` | Sets up AVPlayer from URL with custom HTTP headers; `isLive` flag disables stall recovery |
| `DanmuViewPlugin` | Renders danmaku via `DanmakuKit`; requires a `DanmuProviderProtocol`; adds menu items for visibility, duration (4/6/8s), AI filter level |
| `SpeedChangerPlugin` | Playback speed (0.5×–2×) with pitch correction; persists to `Settings.mediaPlayerSpeed` |
| `SponsorSkipPlugin` | Fetches SponsorBlock segments; two modes: auto-jump (5s preview) or manual tip button |
| `MaskViewPlugin` | Delivers pixel buffers for danmaku anti-blocking masks via `MaskProvider` |
| `DebugPlugin` | Overlay with bitrate, stall count, dropped frames; toggled via info panel menu |

**Settings** (`Settings.swift`) — Global user preferences accessed via `@UserDefault` / `@UserDefaultCodable` property wrappers. Observable values (e.g. `Defaults.shared.$showDanmu`) integrate with Combine for reactive UI.

## Important Patterns

- **DASH Playback:** `BilibiliVideoResourceLoaderDelegate` intercepts `bilibili://` scheme URLs registered with AVPlayer, fetches real DASH manifests from Bilibili API, and serves segments. This is the core of video playback quality selection.
- **Danmaku:** Video danmaku uses Protobuf (`dm.pb.swift`); live danmaku uses a custom WebSocket protocol with Brotli-compressed payloads parsed in `LiveDanMuProvider`.
- **Request Signing:** API calls require both MD5 signing (`ApiRequest`) and WBI signing (`WebRequest+WbiSign`). Unsigned requests will fail with auth errors.
- **Navigation:** Active menu order comes from `MenusViewController.setupData()`. Old tab-placement defaults are not consumed; cleanup preserves existing stored user data rather than deleting defaults.
