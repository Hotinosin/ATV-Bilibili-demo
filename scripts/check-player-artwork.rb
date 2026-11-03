require 'open3'
require 'tmpdir'

source = File.read(File.expand_path('../BilibiliLive/Component/Player/AVPlayerMetaUtils.swift', __dir__))
method = source[/    nonisolated static func makeArtwork\(.*?\n    \}/m] or abort 'FAIL: nonisolated artwork boundary missing'
metadata = source[/    static func createMetadataItem.*?\n    \}/m] or abort 'FAIL: metadata helper missing'
kingfisher = ARGV.include?('--kingfisher')
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator') if kingfisher
bridge = ''
cache_check = ''
if kingfisher
  root = File.expand_path('..', __dir__)
  image_source = File.read("#{root}/BilibiliLive/Component/Video/Plugins/BVideoInfoPlugin.swift")
  token = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")[/final class RequestCancellation:.*?\n}\n/m]
  bridge = "import Kingfisher\nimport Synchronization\n#{token}\n#{image_source[image_source.index('extension KingfisherManager {')..]}"
  cache_check = <<~SWIFT
      let cache = ImageCache(name: UUID().uuidString)
      let manager = KingfisherManager(downloader: .default, cache: cache)
      let url = URL(string: "https://example.invalid/artwork-check.png")!
      let size = CGSize(width: 640, height: 360)
      let image = UIGraphicsImageRenderer(size: size).image { context in
          UIColor.red.setFill()
          context.fill(CGRect(origin: .zero, size: size))
      }
      cache.store(image, forKey: url.absoluteString,
                  processorIdentifier: DownsamplingImageProcessor(size: size).identifier, toDisk: false)
      manager.defaultOptions = [.onlyFromCache]
      for _ in 0..<100 {
          let data = try! await manager.retrievePNGData(url: url, size: size)!
          let item = Probe.createMetadataItem(for: .commonIdentifierArtwork, value: data)!
          let loaded = try! await item.load(.dataValue)
          assert(loaded == data)
          assert(UIImage(data: data)?.cgImage?.width == image.cgImage?.width)
      }
      cache.clearMemoryCache()
      print("PASS: 100 actual Kingfisher memory-cache PNG/metadata round trips, network disabled; not a buffer-leak detector")
  SWIFT
end
swift = <<~SWIFT
  import AVKit
  import UIKit
  import MediaPlayer
  #{bridge}
  enum Probe {
  #{method}
  #{metadata}
  }
  @main struct Check {
      @MainActor static func main() async {
          #{cache_check}
          for _ in 0..<100 {
              weak var releasedMetadata: AVMetadataItem?
              weak var releasedArtwork: MPMediaItemArtwork?
              var pendingMetadata: AVMetadataItem?
              var encoded: Data?
              autoreleasepool {
                  let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 360)).image { context in
                      for row in 0..<360 {
                          UIColor(red: CGFloat(row % 31) / 31, green: CGFloat(row % 47) / 47,
                                  blue: CGFloat(row % 59) / 59, alpha: 1).setFill()
                          context.fill(CGRect(x: 0, y: row, width: 640, height: 1))
                      }
                  }
                  let data = autoreleasepool { image.pngData()! }
                  let item = Probe.createMetadataItem(for: .commonIdentifierArtwork, value: data)!
                  let decoded = UIImage(data: data)!
                  assert(decoded.cgImage?.width == image.cgImage?.width)
                  assert(decoded.cgImage?.height == image.cgImage?.height)
                  let artwork = Probe.makeArtwork(image: image)
                  releasedMetadata = item
                  releasedArtwork = artwork
                  pendingMetadata = item
                  encoded = data
              }
              let loaded = try! await pendingMetadata!.load(.dataValue)
              assert(loaded == encoded)
              pendingMetadata = nil
              await Task.yield()
              assert(releasedMetadata == nil && releasedArtwork == nil)
          }
          print("PASS: 100 real PNG metadata round trips release metadata/artwork objects; not a Data-buffer leak detector")
          await Task.detached {
              let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 9)).image { _ in }
              let artwork = Probe.makeArtwork(image: image)
              let requested = artwork.image(at: CGSize(width: 16, height: 9))
              assert(requested?.size == image.size)
          }.value
          print("PASS: production artwork callback executes on a background executor under Swift 6")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-artwork-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ['-I', products, "#{products}/Kingfisher.o"] if kingfisher
  args += ARGV.include?('--simulator') ? ['-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: artwork compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: background artwork callback' unless status.success?
  end
end
puts 'PASS: player artwork boundary compiles under Swift 6'
