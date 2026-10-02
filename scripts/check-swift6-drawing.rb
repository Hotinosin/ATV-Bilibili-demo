require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
files = %w[DanmakuAsyncLayer DanmakuQueuePool DanmakuCell DanmakuTextCell]
production = files.map { |name| File.read("#{root}/BilibiliLive/Vendor/DanmakuKit/#{name}.swift") }.join("\n")
swift = <<~SWIFT
  import UIKit
  public protocol DanmakuCellModel {}
  @MainActor final class DanmakuTextCellModel: DanmakuCellModel {
      var text = "Old snapshot"
      var font = UIFont.systemFont(ofSize: 30)
      var color = UIColor.white
  }
  struct DrawingSetting: Sendable { let rawValue: Double }
  @MainActor enum Settings {
      static var danmuAlpha = DrawingSetting(rawValue: 1)
      static var danmuStrokeWidth = DrawingSetting(rawValue: 2)
      static var danmuStrokeAlpha = DrawingSetting(rawValue: 0.8)
  }
  #{production}
  @main struct DrawingCheck {
      @MainActor static func main() async {
          pool = DanmakuQueuePool(name: "drawing-check", queueCount: 2, qos: .userInteractive)
          let cell = DanmakuTextCell(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
          let model = DanmakuTextCellModel()
          cell.model = model
          let snapshot = cell.makeDrawing()!
          let size = CGSize(width: 300, height: 60)
          let render: @Sendable (DanmakuDrawing, Bool) -> Data? = { drawing, cancelled in
              let format = UIGraphicsImageRendererFormat()
              format.scale = 1
              return UIGraphicsImageRenderer(size: size, format: format).image { context in
                  drawing(context.cgContext, size, { cancelled })
              }.pngData()
          }
          let before = render(snapshot, false)
          model.text = "New reused cell"
          model.color = .red
          model.font = .systemFont(ofSize: 44)
          Settings.danmuAlpha = DrawingSetting(rawValue: 0.5)
          let current = cell.makeDrawing()!
          let after = await withCheckedContinuation { continuation in
              DispatchQueue.global().async { continuation.resume(returning: render(snapshot, false)) }
          }
          assert(before != nil && before == after)
          assert(render(current, false) != before)
          assert(render(snapshot, true) == render(current, true))
          cell.displayAsync = false
          assert((cell.layer as! DanmakuAsyncLayer).displayAsync == false)
          cell.layer.display()
          assert(cell.layer.contents != nil)
          print("PASS: Swift 6 UIKit drawing, immutable reuse snapshot, background rendering, cancellation and synchronous display")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-drawing-check-') do |dir|
  binary = "#{dir}/drawing-check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-module-cache-path', '/tmp/atv-performance-check-cache']
  if ARGV.include?('--simulator')
    args += ['-o', binary, '-']
  else
    args += ['-c', '-o', "#{dir}/drawing-check.o", '-']
  end
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: production drawing sources do not compile in Swift 6' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: simulator drawing regression' unless status.success?
  else
    puts 'PASS: actual UIKit drawing sources compiled with Swift 6 and the tvOS SDK'
  end
end
