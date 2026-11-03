require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
web = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
api = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
parser = web[/    private static func parseJSONResponse\(.*?\n    }/m]&.sub('private static', 'static')
abort 'FAIL: missing production parser' unless parser
transport = web[/    static func requestData\(.*?\n    }/m]
abort 'FAIL: both web transport branches must validate status' unless transport.scan('.validate(statusCode: 200..<300)').size == 2
abort 'FAIL: API transport must validate status' unless api.include?('.validate(statusCode: 200..<300).responseData')
abort 'FAIL: raw transport must not parse JSON' if transport.include?('JSON(')
guard_code = api[/                guard json\["code"\].type == .number,.*?\n                }/m]
abort 'FAIL: API business code validation missing' unless guard_code
guard_code = guard_code.sub(/                    complete\?\(.*\)\n                    return/, '                    throw RequestError.decodeFail(message: "invalid")')
json_source = Dir["/tmp/atv-audit-sourcepackages/checkouts/SwiftyJSON/Source/SwiftyJSON/SwiftyJSON.swift",
                  "#{Dir.home}/Library/Developer/Xcode/DerivedData/*/SourcePackages/checkouts/SwiftyJSON/Source/SwiftyJSON/SwiftyJSON.swift"].first
abort 'FAIL: resolve project SwiftyJSON dependency first' unless json_source
swift = <<~SWIFT
  import Foundation
  enum RequestError: Error { case statusFail(code: Int, message: String), decodeFail(message: String) }
  enum Logger { static func warn(_ message: String) {} }
  struct WbiKeysCache { static let shared = WbiKeysCache(); func clear() {} }
  enum WebRequest { #{parser} }
  func apiCode(_ json: JSON) throws -> Int {
  #{guard_code}
      return errorCode
  }
  @main struct Check {
      static func main() throws {
          for raw in ["<html>503</html>", "{}", #"{"message":"upstream unavailable"}"#,
                      #"{"code":"0"}"#, #"{"code":false}"#, #"{"code":null}"#,
                      #"{"code":0.5}"#, #"{"code":[]}"#] {
              do {
                  _ = try WebRequest.parseJSONResponse(Data(raw.utf8), dataObj: "data", requestDescription: "test")
                  assertionFailure("invalid web response accepted: " + raw)
              } catch RequestError.decodeFail {} catch { assertionFailure("wrong error") }
              do { _ = try apiCode(JSON(Data(raw.utf8))); assertionFailure("invalid API response accepted") }
              catch RequestError.decodeFail {} catch { assertionFailure("wrong API error") }
          }
          let null = try WebRequest.parseJSONResponse(Data(#"{"code":0,"data":null}"#.utf8), dataObj: "data", requestDescription: "test")
          assert(null.type == .null)
          let validCode = try apiCode(JSON(Data(#"{"code":0}"#.utf8)))
          assert(validCode == 0)
          do {
              _ = try WebRequest.parseJSONResponse(Data(#"{"code":-101,"message":"expired"}"#.utf8), dataObj: "data", requestDescription: "test")
              assertionFailure("business error accepted")
          } catch RequestError.statusFail(let code, _) { assert(code == -101) }
          print("PASS: real SwiftyJSON production response boundaries and transport status validation")
      }
  }
SWIFT
# The project imports SwiftyJSON built as a dependency; compile its source in Swift 5 mode here.
Dir.mktmpdir('atv-json-boundary-') do |dir|
  File.write("#{dir}/check.swift", swift)
  output, status = Open3.capture2e('swiftc', '-swift-version', '5', '-parse-as-library', '-module-cache-path', '/tmp/atv-performance-check-cache', json_source, "#{dir}/check.swift", '-o', "#{dir}/check")
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: JSON response boundary' unless status.success?
end
