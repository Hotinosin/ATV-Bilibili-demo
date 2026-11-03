require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
sessions = source[/enum NoCookieSession.*?(?=final class RequestCancellation)/m]
abort 'FAIL: session configuration missing' unless sessions
abort 'FAIL: post-construction configuration mutation' if source.include?('session.sessionConfiguration.')
logout = source[/    static func logout\(.*?(?=    static func requestLoginInfo)/m]
abort 'FAIL: logout touches active cookie jar' unless logout&.include?('NoCookieSession.session.request') && !logout.include?('removeCookie()') && !logout.include?('CookieHandler.shared.csrf()')
api = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
abort 'FAIL: refresh accepts cookies into shared jar' unless api.include?('decoder: decoder, session: NoCookieSession.session)')
verify = api[/    static func verifyLoginQR.*?(?=    static func refreshToken)/m]
abort 'FAIL: stale QR response can alter shared cookies' unless verify.include?('session: NoCookieSession.session') && !verify.include?('saveCookie(')
abort 'FAIL: profile lookup lost captured cookie isolation' unless source.include?('headers: headers, noCookie: cookies != nil, complete: complete)')
swift = <<~SWIFT
  import Foundation
  final class Session: @unchecked Sendable {
      let configuration: URLSessionConfiguration
      init(configuration: URLSessionConfiguration) { self.configuration = configuration.copy() as! URLSessionConfiguration }
  }
  #{sessions}
  for session in [WebSession.session, NoCookieSession.session] {
      assert(session.configuration.timeoutIntervalForRequest == 10)
      assert(session.configuration.timeoutIntervalForResource == 10)
  }
  assert(!NoCookieSession.session.configuration.httpShouldSetCookies)
  assert(NoCookieSession.session.configuration.httpCookieStorage == nil)
  assert(WebSession.session.configuration.httpCookieStorage != nil)
  print("PASS: pre-construction timeout/cookie policies; logout and refresh isolated from shared cookies")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: request session policy' unless status.success?
