# ## [2026-12-30]
# - Compile the live decoder with production history entries and test message metadata.
require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/Live/LiveDanMuProvider.swift")
decoder = source[/private struct LiveDanmuMessage: Sendable.*?(?=\nextension LiveDanMuProvider)/m]
header = source[/private struct LiveWSHeader \{.*?\n\}/m]
operator = source[/private enum OperatorType: UInt32 \{.*?\n\}/m]
history = File.read("#{root}/BilibiliLive/Module/Live/LiveDanmuHistory.swift")[/struct LiveDanmuHistoryEntry:.*?(?=@MainActor final class)/m]
brotli = File.read("#{root}/BilibiliLive/Module/Live/BrotliDecompressor.swift")
abort 'FAIL: decoder sources missing' unless decoder && header && operator
swift = <<~SWIFT
  import Foundation
  import SwiftyJSON
  #{brotli}
  #{history}
  #{decoder}
  #{header}
  #{operator}
  @main struct Check {
      static func main() async throws {
          let decoder = LiveDanmuDecoder()
          func packet(_ text: String) -> Data {
              var data = LiveWSHeader.encode(operatorType: .normal, data: Data(text.utf8))
              data[6] = 0; data[7] = 0
              return data
          }
          let normal = packet(#"{"cmd":"DANMU_MSG","info":[[0,0,0,0,10000],"hello",[1,"Tester"]]}"#)
          let paid = packet(#"{"cmd":"SUPER_CHAT_MESSAGE","data":{"message":"paid"}}"#)
          let messages = await decoder.decode(normal + paid)
          assert(messages.map { $0.text } == ["hello", "paid"])
          assert(!messages[0].superChat && messages[1].superChat)
          assert(messages[0].historyEntry?.sender == "Tester" && messages[0].historyEntry?.time == 10)
          assert(messages[1].historyEntry?.highlighted == true)
          let many = await decoder.decode((0..<40).reduce(Data()) { data, _ in data + normal })
          assert(many.count == 40)
          let truncated = await decoder.decode(Data(normal.prefix(8)))
          assert(truncated.isEmpty)
          print("PASS: actual live actor decodes ordered adjacent packets and rejects truncation")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
Dir.mktmpdir('atv-live-decoder-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
    '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
    '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ["#{products}/SwiftyJSON.o", '-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: live decoder Swift 6 compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: live decoder runtime' unless status.success?
  end
end
puts 'PASS: actual live decoder compiles under Swift 6'
