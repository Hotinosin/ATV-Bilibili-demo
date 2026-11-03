# Regression Checks

Release CI resolves dependencies, then runs all `scripts/check-*.rb` except
the seven product-dependent checks listed below. This includes JSON response
boundaries, audit regressions and `check-nio-network.rb` (the six BiliNetwork
package tests); no separate duplicate `swift test` step is needed.

CI then builds Release tvOS Simulator products once and reuses them for
`live-decoder`, `native-loading`, `native-comment`, `native-login`,
`player-artwork`, `swift6-request-encoding` and `swift6-protobuf` checks.
Only after both groups pass does the existing IPA build/upload/release flow run.
The nightly publication conditions are unchanged. A failing check stops publication.

Checks that import app dependencies use `ATV_BUILD_PRODUCTS` for the tvOS
simulator products directory. The default is
`/tmp/atv-performance-release/Build/Products/Release-appletvsimulator`.
Set it to the products from your existing simulator build; these checks do not
build the app. Dependency-free CI checks do not require this directory.

`run-native-ui.rb` passes the supplied app bundle's parent directory to its login,
comment and loading fixtures using the same variable. Native UI checks still
require a booted simulator and are not part of the release CI gate.

Host fixtures and tvOS compilation checks do not replace real-device focus,
login, playback or mobile-casting acceptance.
