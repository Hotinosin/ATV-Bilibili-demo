require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
sources = %w[Published+..swift UICollectionView+..swift AVInfoPanelCollectionViewThumbnailCell+Hook.swift].map { |name| File.read("#{root}/BilibiliLive/Extensions/#{name}") }.join("\n")
tabs = File.read("#{root}/BilibiliLive/Component/Video/Plugins/VideoPlayerInfoTabsPlugin.swift")
sort = tabs[/@MainActor func sortedVideoInfoControllers.*?\n\}/m]
abort 'FAIL: tab ordering source missing' unless sort
swift = <<~SWIFT
  #{sources}
  #{sort}
  @MainActor final class Model {
      @Published(key: "Swift6.UIHelperCheck") var enabled = false
  }
  @main struct Check {
      @MainActor static func main() {
          let key = "Swift6.UIHelperCheck"
          UserDefaults.standard.removeObject(forKey: key)
          defer { UserDefaults.standard.removeObject(forKey: key) }
          let model = Model()
          assert(!model.enabled)
          model.enabled = true
          assert(UserDefaults.standard.bool(forKey: key))
          assert(Model().enabled)
          let controllers = ["简介", "互动", "评论", "视频选集", "合集"].map { title in
              let controller = UIViewController()
              controller.title = title
              return controller
          }
          assert(sortedVideoInfoControllers(controllers).map { $0.title! } == ["合集", "评论", "简介", "互动", "视频选集"])
          print("PASS: actual UI helpers preserve settings persistence and tab order")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-ui-helpers-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
    '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: UI helper Swift 6 compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: UI helper runtime' unless status.success?
  end
end
puts 'PASS: actual UI helpers compile under Swift 6'
