require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/View/FocusedMarquee.swift")
fixture = File.read("#{root}/scripts/Fixtures/FocusedMarqueeProbe.swift")
tests = File.read("#{root}/scripts/NativeUI/FocusedMarqueeAcceptance.swift")
abort 'FAIL: fixture must use production component' unless fixture.scan('FocusedMarquee(text:').length == 2
abort 'FAIL: fixture must not override readonly production accessibility environment' if fixture.include?('.environment(\\.accessibilityReduceMotion')
abort 'FAIL: reduced-motion test must require the real setting and report unsupported coverage' unless tests.include?('UIAccessibility.isReduceMotionEnabled') && tests.include?('XCTSkip')
abort 'FAIL: local pixel assertions missing' unless tests.include?('cropping(to:') && tests.include?('changedFraction')
unless ARGV.include?('--install') || ARGV.include?('--compile')
  puts 'PASS: fixture wiring uses production component and local pixel assertions (not compiled or run)'
  exit
end

device_index = ARGV.index('--install')
device = device_index && ARGV[device_index + 1]
abort 'Usage: --install requires an explicit simulator UUID' if device_index && !(device && device.match?(/\A[0-9A-Fa-f-]{36}\z/))
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-marquee-') do |dir|
  app = "#{dir}/MarqueeProbe.app"
  Dir.mkdir(app)
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += device ? ['-o', "#{app}/MarqueeProbe", '-'] : ['-typecheck', '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: "#{source}\n#{fixture}")
  puts output unless output.empty?
  abort 'FAIL: production marquee fixture compilation' unless status.success?
  if device
    File.write("#{app}/Info.plist", <<~PLIST)
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>com.popsand.Bili.MarqueeProbe</string>
      <key>CFBundleExecutable</key><string>MarqueeProbe</string>
      <key>CFBundleName</key><string>MarqueeProbe</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>1</string>
      <key>CFBundleSupportedPlatforms</key><array><string>AppleTVSimulator</string></array>
      <key>UIDeviceFamily</key><array><integer>3</integer></array>
      <key>MinimumOSVersion</key><string>18.6</string>
      <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
      </dict></plist>
    PLIST
    abort 'FAIL: fixture installation' unless system('xcrun', 'simctl', 'install', device, app)
  end
end
puts 'PASS: production marquee fixture compiled; visual acceptance remains a separate NativeUI run'
