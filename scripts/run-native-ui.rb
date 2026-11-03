require 'json'
require 'open3'

app = ARGV[0] or abort 'Usage: ruby scripts/run-native-ui.rb /path/to/BilibiliLive.app [simulator-uuid]'
abort 'FAIL: application bundle missing' unless File.directory?(app)
device = ARGV[1]
unless device
  output, status = Open3.capture2e('xcrun', 'simctl', 'list', 'devices', 'booted', '--json')
  abort output unless status.success?
  devices = JSON.parse(output).fetch('devices').values.flatten.select { |item| item['state'] == 'Booted' }
  abort 'FAIL: boot exactly one tvOS simulator or pass its UUID' unless devices.length == 1
  device = devices.first.fetch('udid')
end
abort 'FAIL: simulator install' unless system('xcrun', 'simctl', 'install', device, File.expand_path(app))
products = File.dirname(File.expand_path(app))
abort 'FAIL: login fixture' unless system({ 'ATV_BUILD_PRODUCTS' => products },
  'ruby', File.expand_path('check-native-login.rb', __dir__), '--install', device)
abort 'FAIL: marquee fixture' unless system('ruby', File.expand_path('check-native-focused-marquee.rb', __dir__), '--install', device)
abort 'FAIL: comment fixture' unless system({ 'ATV_BUILD_PRODUCTS' => products },
  'ruby', File.expand_path('check-native-comment.rb', __dir__), '--install', device)
abort 'FAIL: loading fixture' unless system({ 'ATV_BUILD_PRODUCTS' => products },
  'ruby', File.expand_path('check-native-loading.rb', __dir__), '--install', device)
project = File.expand_path('NativeUI/Acceptance.xcodeproj', __dir__)
abort 'FAIL: native UI acceptance' unless system('xcodebuild', '-project', project, '-scheme', 'Acceptance',
  '-destination', "platform=tvOS Simulator,id=#{device}", '-derivedDataPath', '/tmp/atv-native-ui-build',
  '-parallel-testing-enabled', 'NO', '-collect-test-diagnostics', 'never',
  'CODE_SIGNING_ALLOWED=NO', 'ALWAYS_SEARCH_USER_PATHS=NO', 'test')
