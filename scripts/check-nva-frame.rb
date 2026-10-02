require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Module/DLNA/NVASocket.swift', __dir__))
parser = source[/    public struct NVAFrame: Sendable.*?(?=    private func writeData)/m]
abort 'FAIL: NVA parser missing' unless parser
swift = <<~SWIFT
  import Foundation
  import Synchronization
  enum Logger { static func debug(_ value: String) {} }
  final class Socket {
      var bytes: [UInt8]
      init(_ bytes: [UInt8]) { self.bytes = bytes }
      func read() throws -> UInt8 { try read(length: 1)[0] }
      func read(length: Int) throws -> [UInt8] {
          guard length <= bytes.count else { throw NSError(domain: "EOF", code: 1) }
          defer { bytes.removeFirst(length) }
          return Array(bytes.prefix(length))
      }
  }
  final class Probe {
      let currentVersion = Mutex<UInt32>(1)
      let socket: Socket
      init(_ bytes: [UInt8]) { socket = Socket(bytes) }
      #{parser}
  }
  let prefix: [UInt8] = [0xe0, 3, 0, 0, 0, 1, 1, 3, 100, 109, 67, 4, 80, 108, 97, 121]
  let valid = prefix + [0, 0, 0, 2, 123, 125]
  let frame = try Probe(valid).readFrame()
  assert(frame.command == "Cmd" && frame.action == "Play" && frame.body == "{}")
  for bytes in [Array(valid.prefix(4)), prefix + [0, 16, 0, 1], prefix + [0, 0, 0, 1, 255], [0xe0, 4]] {
      do { _ = try Probe(bytes).readFrame(); fatalError("Malformed frame accepted") }
      catch { }
  }
  print("PASS: actual NVA parser accepts commands and rejects truncation, oversized bodies and invalid UTF-8")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: NVA parser regression' unless status.success?
