require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/ApiRequest.swift")
web = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
token = web[/final class RequestCancellation:.*?\n}/m]
method = source[/    static func request<T: Decodable & SendableMetatype>\([^\{]*async throws -> sending T\s*\{.*?\n    }/m]
callback = source[/    static func requestJSON\(.*?(?=    static func request<T:)/m]
abort 'FAIL: production sources missing' unless token && method && callback
[
  'cancellation: RequestCancellation? = nil',
  'cancellation?.finish()',
  'guard cancellation?.isCancelled != true else',
  'cancellation?.install { request.cancel() }',
  'parameters["access_key"] = requestToken?.accessToken',
  'parameters = sign(for: parameters)',
  'AccountManager.shared.handleAuthenticationFailure(for: requestToken)',
  'AppDelegate.shared.showLogin()',
  '.statusFail(code: errorCode, message: message)',
  '.networkFail'
].each { |contract| abort "FAIL: callback contract #{contract}" unless callback.include?(contract) }
abort 'FAIL: cancellation must precede auth side effects' unless callback.index('guard cancellation?') < callback.index('handleAuthenticationFailure')

swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  enum RequestError: Error { case networkFail, statusFail(code: Int, message: String), decodeFail(message: String) }
  typealias URLConvertible = String
  typealias Parameters = [String: String]
  enum HTTPMethod { case get }
  protocol ParameterEncoding: Sendable {}
  struct URLEncoding: ParameterEncoding { static let `default` = URLEncoding() }
  struct JSON: Sendable {
      let bytes: Data
      subscript(_ key: String) -> JSON { self }
      func rawData() throws -> Data { bytes }
  }
  struct Payload: Decodable, Sendable { let value: Int }
  @MainActor enum Transport {
      static var started = 0
      static var cancelled = 0
  }
  enum ApiRequest {
      #{method}
      // Substitute only callback transport; execute the production async bridge and token.
      static func requestJSON(_ url: String, method: HTTPMethod, parameters: Parameters,
                              auth: Bool, encoding: ParameterEncoding, cancellation: RequestCancellation?,
                              complete: @escaping @MainActor @Sendable (Result<JSON, RequestError>) -> Void) {
          Task { @MainActor in
              Transport.started += 1
              if url == "suspend" {
                  cancellation?.install {
                      Task { @MainActor in
                          Transport.cancelled += 1
                          cancellation?.finish()
                          complete(.failure(.networkFail))
                      }
                  }
              } else {
                  cancellation?.finish()
                  switch url {
                  case "success": complete(.success(JSON(bytes: Data(#"{"value":7}"#.utf8))))
                  case "decode": complete(.success(JSON(bytes: Data("invalid".utf8))))
                  case "status": complete(.failure(.statusFail(code: -101, message: "expired")))
                  default: complete(.failure(.networkFail))
                  }
              }
          }
      }
  }
  @main struct Check {
      @MainActor static func main() async throws {
          let value: Payload = try await ApiRequest.request("success")
          assert(value.value == 7)
          for url in ["decode", "status", "network"] {
              do {
                  let _: Payload = try await ApiRequest.request(url)
                  fatalError("failure unexpectedly succeeded")
              } catch {
                  switch (url, error) {
                  case ("decode", RequestError.decodeFail): break
                  case ("status", RequestError.statusFail(code: -101, message: "expired")): break
                  case ("network", RequestError.networkFail): break
                  default: fatalError("error contract changed: \\(error)")
                  }
              }
          }
          let before = Transport.started
          let preCancelled = Task { @MainActor in
              withUnsafeCurrentTask { $0?.cancel() }
              let _: Payload = try await ApiRequest.request("suspend")
          }
          do { try await preCancelled.value; fatalError("cancel accepted") }
          catch is CancellationError {}
          assert(Transport.started == before, "pre-cancelled request must not start transport")

          let pending = Task { let _: Payload = try await ApiRequest.request("suspend") }
          for _ in 0..<10_000 {
              if Transport.started > before { break }
              await Task.yield()
          }
          assert(Transport.started == before + 1)
          pending.cancel()
          do { try await pending.value; fatalError("cancel accepted") }
          catch is CancellationError {}
          assert(Transport.cancelled == 1, "task cancellation must reach installed transport")
          print("PASS: production Swift 6 async bridge: success, error contracts, pre-start and in-flight cancellation")
      }
  }
SWIFT
Dir.mktmpdir('atv-api-cancellation-') do |dir|
  output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: swift)
  abort output unless status.success?
  output, status = Open3.capture2e("#{dir}/check")
  puts output
  abort 'FAIL: API cancellation fixture' unless status.success?
end
puts 'NOTE: callback auth/error wiring checked statically; transport stubbed, no app build or memory measurement'
