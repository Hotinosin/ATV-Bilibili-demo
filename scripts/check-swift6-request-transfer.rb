require 'open3'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Request/WebRequest.swift")
token = source[/final class RequestCancellation:.*?\n}/m]
method = source[/    private static func cancellableRequest<T: Sendable>\(.*?\n    }/m]
abort 'FAIL: cancellable request source missing' unless token && method
swift = <<~SWIFT
  import Foundation
  import Synchronization
  #{token}
  enum RequestError: Error { case networkFail }
  struct Payload: Sendable { var value = 7 }
  enum WebRequest {
      #{method}
      static func load() async throws -> Payload {
          try await cancellableRequest { _, completion in
              DispatchQueue.global().async { completion(.success(Payload())) }
          }
      }
      static func fail() async throws -> Payload {
          try await cancellableRequest { _, completion in completion(.failure(.networkFail)) }
      }
  }
  var payload = try await WebRequest.load()
  assert(payload.value == 7)
  payload.value = 8
  do { _ = try await WebRequest.fail(); assertionFailure() }
  catch RequestError.networkFail {} catch { assertionFailure() }
  print("PASS: Swift 6 request ownership transfer and failure without unchecked Sendable")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: request transfer regression' unless status.success?
