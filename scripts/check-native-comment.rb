require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
read = ->(path) { File.read(File.join(root, path)) }
request = read.call('BilibiliLive/Request/WebRequest.swift')
models = request[/struct Replys:.*?(?=struct BangumiSeasonInfo:)/m] or abort 'FAIL: production Replys missing'
detail = read.call('BilibiliLive/Component/Video/ReplyDetailViewController.swift')
images = detail[/struct CachedRemoteImage:.*?(?=enum ReplyUrlBVParser)/m] or abort 'FAIL: production image bridge missing'
layout = read.call('BilibiliLive/Extensions/UIView+Layout.swift')
constants = %w[prominentFocusScale normailSornerRadius].map { |name| layout[/^let #{name} = .*$/] or abort "FAIL: #{name} missing" }.join("\n")
source = ["import Foundation\nimport SwiftUI\nimport UIKit\nimport Kingfisher", models, constants,
          read.call('BilibiliLive/Extensions/DateFormatter.swift'), images,
          read.call('BilibiliLive/Component/Video/Replys+AttritubedString.swift'),
          read.call('BilibiliLive/Component/View/CommentListView.swift'),
          read.call('scripts/Fixtures/CommentProbe.swift')].join("\n")
abort 'FAIL: renderer must not be stubbed' unless source.include?('KF.url(url)') && source.include?('.set(to: textAttachment, attributedView: displayView)')
unless ARGV.include?('--compile') || ARGV.include?('--install')
  puts 'PASS: source assembly uses production models, cards, attachment renderer and image bridge; not compiled or visually tested'
  exit
end

index = ARGV.index('--install')
device = index && ARGV[index + 1]
abort 'Usage: --install requires an explicit simulator UUID' if index && !(device && device.match?(/\A[0-9A-Fa-f-]{36}\z/))
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
abort "FAIL: real Kingfisher products missing: #{products}" unless File.exist?("#{products}/Kingfisher.o") && File.directory?("#{products}/Kingfisher.swiftmodule")
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-comment-probe-') do |dir|
  app = "#{dir}/CommentProbe.app"
  Dir.mkdir(app)
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
          '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += device ? ["#{products}/Kingfisher.o", '-o', "#{app}/CommentProbe", '-'] : ['-typecheck', '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: source)
  puts output unless output.empty?
  abort 'FAIL: production comment fixture compilation' unless status.success?
  if device
    File.write("#{app}/Info.plist", <<~PLIST)
      <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
      <key>CFBundleIdentifier</key><string>com.popsand.Bili.CommentProbe</string>
      <key>CFBundleExecutable</key><string>CommentProbe</string>
      <key>CFBundleName</key><string>CommentProbe</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleVersion</key><string>1</string>
      <key>CFBundleSupportedPlatforms</key><array><string>AppleTVSimulator</string></array>
      <key>UIDeviceFamily</key><array><integer>3</integer></array>
      <key>MinimumOSVersion</key><string>18.6</string>
      <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
      <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
      </dict></plist>
    PLIST
    abort 'FAIL: comment fixture install' unless system('xcrun', 'simctl', 'install', device, app)
  end
end
puts 'PASS: production comment fixture compilation; actual visual/transport tests remain separate'
