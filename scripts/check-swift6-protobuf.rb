require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
source = File.read(ENV.fetch('ATV_DM_SOURCE', "#{root}/BilibiliLive/Request/dm.pb.swift"))
view = File.read(ENV.fetch('ATV_DM_VIEW_SOURCE', "#{root}/BilibiliLive/Request/dmView.pb.swift"))
config = view[/struct DanmuWebPlayerConfig[^\n]*\{.*?\n}/m] or abort 'FAIL: player config missing'
setters = config.scan(/set \{\s*([^}]+)\}/).flatten
abort 'FAIL: protobuf storage mutation bypasses copy-on-write' unless setters.length == 23 && setters.all? { |body| body.strip.start_with?('_uniqueStorage().') }
# The version sentinel is fileprivate in each production source file.
source += view.gsub('_GeneratedWithProtocGenSwiftVersion', '_GeneratedViewWithProtocGenSwiftVersion')
swift = "import Foundation\nimport CryptoKit\n" + source + <<~SWIFT
  @main struct Check {
      static func main() throws {
          assert(DmColorfulType.allCases == [.noneType, .vipGradualColor])
          var original = DanmakuElem()
          original.id = 123
          original.content = "round trip"
          original.progress = 4000
          original.midHash = "owner"
          original.idStr = "123"
          original.animation = "effect"
          original.colorful = .vipGradualColor
          // Independent wire fixture: animation=22, colorful=24, unknown field=127.
          let fixture = Data([0xb2, 0x01, 0x01, 0x41, 0xc0, 0x01, 0xe1, 0xd4, 0x03, 0xf8, 0x07, 0x07])
          let wire = try DanmakuElem(serializedBytes: fixture)
          assert(wire.animation == "A" && wire.colorful == .vipGradualColor)
          assert(!wire.unknownFields.data.isEmpty)
          let wireCopy = try DanmakuElem(serializedBytes: wire.serializedData())
          assert(wireCopy == wire)
          let data = try original.serializedData()
          var copy = try DanmakuElem(serializedBytes: data)
          assert(copy == original)
          let json = try original.jsonString()
          let text = original.textFormatString()
          assert(json.contains("VipGradualColor") && json.contains("midHash") && json.contains("animation"))
          let jsonDecoded = try DanmakuElem(jsonString: json)
          let textDecoded = try DanmakuElem(textFormatString: text)
          assert(jsonDecoded == original && textDecoded == original)
          copy.content = "independent"
          assert(original.content == "round trip")
          var config = DanmuWebPlayerConfig()
          var configCopy = config
          configCopy.dmSwitch = true
          configCopy.aiLevelV2Map = [1: 2]
          assert(!config.dmSwitch && config.aiLevelV2Map.isEmpty)
          config.dmarea = 50
          let decoded = try DanmuWebPlayerConfig(serializedBytes: config.serializedData())
          assert(decoded == config && configCopy.dmarea == 0)
          let configJSONDecoded = try DanmuWebPlayerConfig(jsonString: configCopy.jsonString())
          assert(configJSONDecoded == configCopy)
          assert(!DanmuWebPlayerConfig().dmSwitch)
          for (index, path) in CommandLine.arguments.dropFirst().enumerated() {
              let payload = try Data(contentsOf: URL(fileURLWithPath: path))
              let json: String
              let encoded: Data
              if index == 0 {
                  let reply = try DmWebViewReply(serializedBytes: payload)
                  json = try reply.jsonString()
                  encoded = try reply.serializedData()
                  let roundTrip = try DmWebViewReply(serializedBytes: encoded)
                  assert(roundTrip == reply)
              } else {
                  let reply = try DmSegMobileReply(serializedBytes: payload)
                  assert(!reply.elems.isEmpty)
                  json = try reply.jsonString()
                  encoded = try reply.serializedData()
                  let roundTrip = try DmSegMobileReply(serializedBytes: encoded)
                  assert(roundTrip == reply)
                  print("elements=\\(reply.elems.count)")
              }
              let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
              let canonical = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
              print("fixture=\\(index) semantic=\\(SHA256.hash(data: canonical)) wire=\\(SHA256.hash(data: encoded))")
          }
          print("PASS: Swift 6 actual protobuf model, enum cases and binary round trip")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-protobuf-check-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
          '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ["#{products}/SwiftProtobuf.o", '-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: Swift 6 protobuf compilation' unless status.success?
  if ARGV.include?('--simulator')
    fixtures = ENV.fetch('ATV_PB_FIXTURES', '').split(File::PATH_SEPARATOR)
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary, *fixtures)
    puts output
    abort 'FAIL: protobuf round trip' unless status.success?
  else
    puts 'PASS: actual protobuf model compiles in Swift 6'
  end
end
