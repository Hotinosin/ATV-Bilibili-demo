require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
fixture = File.read("#{root}/scripts/Fixtures/NativeSegmentPressProbe.swift")
abort 'FAIL: standalone native probe missing' unless fixture.include?('class ProbeSegmentedControl: UISegmentedControl') && fixture.include?('struct NativeSegmentProbe: UIViewRepresentable')
%w[Began Ended Cancelled].each do |phase|
  method = fixture[/    override func presses#{phase}\b.*?(?=\n    (?:override|private)|\n\})/m]
  abort "FAIL: native #{phase} must record before/super/after" unless method && method.match?(/"before".*?super\.presses#{phase}.*?"after"/m)
end
abort 'FAIL: probe must use public focused title without selected/geometry inference' unless fixture.include?('view.isFocused, let label = view.accessibilityLabel') && !fixture.match?(/valueForKey|NSClassFromString|convert\(|isHighlighted|selectedSegmentIndex ==/)
abort 'FAIL: default SDK appearance must be retained' if fixture.match?(/setTitleTextAttributes|setBackgroundImage|selectedSegmentTintColor|tintColor\s*=/)
abort 'FAIL: probe must use the nondeprecated focus-system lookup' unless fixture.scan('UIFocusSystem.focusSystem(for: self)').length == 2 && !fixture.include?('UIFocusSystem(for:')
abort 'FAIL: parent forwarding must remain observable without swallowing events' unless fixture.include?('source: "parent", phase: "began", moment: "received"') && fixture.include?('source: "parent", phase: "ended", moment: "received"') && fixture.include?('"focusIsWholeControl"')
if ARGV.empty?
  puts 'PASS: standalone diagnostic trace, public focus titles, parent event recording and default appearance (static only; no suite registration required)'
  puts 'NOTE: not compiled, installed or run; no claim about SDK event ordering or boundary classification'
  exit
end
device = ARGV[1] if ARGV[0] == '--install'
abort 'Usage: --compile OR --install EXPLICIT-SIMULATOR-UUID' unless ARGV == ['--compile'] || (ARGV.length == 2 && device&.match?(/\A[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\z/))
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-native-segment-') do |dir|
  app = "#{dir}/NativeSegmentProbe.app"
  Dir.mkdir(app)
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', "#{dir}/cache"]
  args += device ? ['-o', "#{app}/NativeSegmentProbe", '-'] : ['-typecheck', '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: fixture)
  puts output unless output.empty?
  abort 'FAIL: native segment probe compilation' unless status.success?
  if device
    File.write("#{app}/Info.plist", <<~PLIST)
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>com.popsand.Bili.NativeSegmentProbe</string>
      <key>CFBundleExecutable</key><string>NativeSegmentProbe</string>
      <key>CFBundleName</key><string>NativeSegmentProbe</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>1</string>
      <key>CFBundleSupportedPlatforms</key><array><string>AppleTVSimulator</string></array>
      <key>UIDeviceFamily</key><array><integer>3</integer></array>
      <key>MinimumOSVersion</key><string>18.6</string>
      <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
      </dict></plist>
    PLIST
    abort 'FAIL: probe installation' unless system('xcrun', 'simctl', 'install', device, app)
  end
end
puts 'PASS: native segment probe compiled; event ordering/boundary distinction requires separate NativeUI execution'
