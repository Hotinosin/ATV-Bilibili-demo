require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest+WbiSign.swift")
helpers = source[/    static func validWbiKey.*?(?=    \/\/ MARK: - WbiKeys Cache)/m]
abort 'FAIL: WBI helpers missing' unless helpers
abort 'FAIL: nav response not validated' unless source.include?('.validate(statusCode: 200..<300)') && source.include?('json["code"].int == 0, validWbiKey(imgKey), validWbiKey(subKey)')
swift = <<~SWIFT
  import Foundation
  import CryptoKit
  enum WebRequest {
  #{helpers}
  }
  let img = "7cd084941338484aae1ad9425b84077c"
  let sub = "4932caff0ff746eab6f01bf08b70ac45"
  for key in ["", "a", String(repeating: "a", count: 31), "<html>bad gateway</html>", String(repeating: "é", count: 32)] {
      assert(WebRequest.signedWbiQuery(params: [:], imgKey: key, subKey: sub) == nil)
  }
  let query = WebRequest.signedWbiQuery(params: ["foo": "114", "bar": "514", "baz": "1919810"], imgKey: img, subKey: sub, timestamp: 1702204169)!
  assert(query == "bar=514&baz=1919810&foo=114&wts=1702204169&w_rid=6149fdadf571698ca7e6a567265cd0ee")
  for value in ["中文 空格", "a&b", "a=b", "a#b", "%25", "+", "a/b?"] {
      let signed = WebRequest.signedWbiQuery(params: ["keyword": value], imgKey: img, subKey: sub, timestamp: 1)!
      var components = URLComponents(string: "https://example.com/path?existing=1")!
      components.percentEncodedQuery = signed
      assert(components.fragment == nil)
      assert(components.queryItems!.first { $0.name == "keyword" }!.value == value)
      assert(components.queryItems!.count == 3)
  }
  print("PASS: production WBI short/invalid keys, reference digest and special-character round trips")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: WBI boundaries' unless status.success?
