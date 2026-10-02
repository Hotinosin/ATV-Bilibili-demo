require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
encoding = source[/unsignedRequest = try URLEncoding\.default\.encode\(.*?\n            \)/m]
abort 'FAIL: pre-encoded request missing' unless encoding
api = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
signing = api[/    static func sign\(.*?\n    }/m]
constants = api.scan(/    static let app(?:key|sec) = .*$/).join("\n")
abort 'FAIL: API signing source missing' unless signing
products = ENV.fetch('ATV_BUILD_PRODUCTS', '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator')
swift = <<~SWIFT
  import Foundation
  import Alamofire
  import CryptoKit
  enum ApiRequest {
      #{constants}
      #{signing}
  }
  func encode(url: String, method: HTTPMethod, parameters: Parameters, requestHeaders: HTTPHeaders) throws -> URLRequest {
      let unsignedRequest: URLRequest
      #{encoding}
      return unsignedRequest
  }
  @main struct Check {
      static func main() throws {
          let session = Session(startRequestsImmediately: false)
          let headers: HTTPHeaders = ["User-Agent": "test", "Referer": "https://example.com/"]
          let parameters: Parameters = ["text": "a & b=中文", "enabled": true, "list": [1, 2], "csrf": "token"]
          let signed = ApiRequest.sign(for: parameters)
          assert(parameters["sign"] == nil && signed["sign"] is String)
          assert(signed["appkey"] as? String == ApiRequest.appkey)
          for method in [HTTPMethod.get, .post, .delete] {
              let old = session.request("https://example.com/path?existing=1", method: method,
                                        parameters: parameters, encoding: URLEncoding.default, headers: headers)
              let expected = try old.convertible.asURLRequest()
              let actual = try encode(url: "https://example.com/path?existing=1", method: method,
                                      parameters: parameters, requestHeaders: headers)
              assert(actual.url == expected.url && actual.httpBody == expected.httpBody)
              assert(actual.httpMethod == expected.httpMethod && actual.allHTTPHeaderFields == expected.allHTTPHeaderFields)
              old.cancel()
          }
          print("PASS: actual Swift 6 request encoding matches Alamofire's original GET/POST/DELETE path; no network requests sent")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
Dir.mktmpdir('atv-request-check-') do |dir|
  binary = "#{dir}/request-check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
          '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
          '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += if ARGV.include?('--simulator')
            ["#{products}/Alamofire.o", '-o', binary, '-']
          else
            ['-c', '-o', "#{dir}/request-check.o", '-']
          end
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: request encoding Swift 6 compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: request encoding regression' unless status.success?
  else
    puts 'PASS: actual request encoding compiles in Swift 6 against the installed Alamofire'
  end
end
