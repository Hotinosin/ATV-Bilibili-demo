require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
read = ->(path) { File.read(File.join(root, path)) }
bridge = read.call('BilibiliLive/Component/Video/ReplyDetailViewController.swift')[/struct CachedRemoteImage:.*?(?=enum ReplyUrlBVParser)/m] or abort 'FAIL: production image bridge missing'
server = read.call('scripts/Fixtures/CommentProbe.swift')[/@MainActor private final class CommentImageServer:.*?(?=@MainActor private final class CommentProbeState)/m] or abort 'FAIL: loopback fixture transport missing'
# Reuse transport only. Strip the cache-busting query before choosing the image response.
abort 'FAIL: transport route changed' unless server.include?('path.hasSuffix("red.png")')
server = server.gsub('CommentImageServer', 'LoadingImageServer')
               .sub('path.hasSuffix("red.png")', '(path.split(separator: "?").first?.hasSuffix("red.png") == true)')
source = ["import Network\nimport AVKit\nimport SwiftUI\nimport UIKit\nimport Kingfisher\nlet lessBigSornerRadius: CGFloat = 20",
          bridge, read.call('BilibiliLive/Component/Video/PlayerLoadingView.swift'), server,
          read.call('scripts/Fixtures/LoadingProbe.swift')].join("\n")
unless ARGV.include?('--compile') || ARGV.include?('--install')
  puts 'PASS: assembled real loading host/image bridge and loopback transport; not compiled or visually tested'
  exit
end
index = ARGV.index('--install')
device = index && ARGV[index + 1]
abort 'Usage: --install requires an explicit simulator UUID' if index && !(device && device.match?(/\A[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\z/))
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
abort "FAIL: real Kingfisher products missing: #{products}" unless File.exist?("#{products}/Kingfisher.o") && File.directory?("#{products}/Kingfisher.swiftmodule")
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
sdk = sdk.strip
Dir.mktmpdir('atv-loading-probe-') do |dir|
  app = "#{dir}/LoadingProbe.app"
  Dir.mkdir(app)
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk,
          '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
          '-module-cache-path', "#{dir}/module-cache", "#{products}/Kingfisher.o",
          '-o', "#{app}/LoadingProbe", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk }, *args, stdin_data: source)
  puts output unless output.empty?
  abort 'FAIL: production loading fixture compilation/link' unless status.success?
  test_args = ['xcrun', 'swiftc', '-swift-version', '6', '-typecheck', '-sdk', sdk,
               '-target', 'arm64-apple-tvos18.6-simulator',
               '-F', File.expand_path('../../Library/Frameworks', sdk),
               '-I', File.expand_path('../../usr/lib', sdk),
               '-module-cache-path', "#{dir}/module-cache",
               File.join(root, 'scripts/NativeUI/LoadingProbeAcceptance.swift')]
  output, status = Open3.capture2e({ 'SDKROOT' => sdk }, *test_args)
  puts output unless output.empty?
  abort 'FAIL: loading tests typecheck' unless status.success?
  if device
    File.write("#{app}/Info.plist", <<~PLIST)
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>com.popsand.Bili.LoadingProbe</string>
      <key>CFBundleExecutable</key><string>LoadingProbe</string>
      <key>CFBundleName</key><string>LoadingProbe</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>1</string>
      <key>CFBundleSupportedPlatforms</key><array><string>AppleTVSimulator</string></array>
      <key>UIDeviceFamily</key><array><integer>3</integer></array>
      <key>MinimumOSVersion</key><string>18.6</string>
      <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
      <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
      </dict></plist>
    PLIST
    abort 'FAIL: loading fixture install' unless system('xcrun', 'simctl', 'install', device, app)
  end
end
puts 'PASS: production loading fixture compile/link and test typecheck; actual UI acceptance remains separate'
