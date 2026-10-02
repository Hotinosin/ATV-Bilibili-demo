require 'open3'

source = File.read(File.expand_path('../BilibiliLive/Module/DLNA/NVASocket.swift', __dir__))
sequence = source[/    private func nextVersion\(\) -> UInt32 \{.*?\n    \}/m]
write = source[/    private func writeData\(prefix: Data.*?\n    \}/m]
abort 'FAIL: queued writer missing' unless sequence && write
swift = <<~SWIFT
  import Foundation
  import Synchronization
  enum Logger { static func warn(_ text: String) {} }
  extension UInt32 {
      var toUInt8s: [UInt8] { withUnsafeBytes(of: bigEndian) { Array($0) } }
  }
  final class Socket: Sendable {
      let writes = Mutex<[Data]>([])
      func writeData(_ data: Data) throws { writes.withLock { $0.append(data) } }
  }
  final class Probe: Sendable {
      let socket = Socket()
      let currentVersion = Mutex<UInt32>(1)
      let socketQueue = DispatchQueue(label: "check.writer")
      let active = Mutex(true)
      var isActive: Bool { active.withLock { $0 } }
      func finish() { active.withLock { $0 = false } }
      #{sequence}
      #{write.sub('private func', 'func')}
      func drain() { socketQueue.sync {} }
  }
  let probe = Probe()
  DispatchQueue.concurrentPerform(iterations: 1000) { _ in
      probe.writeData(prefix: Data([0xc0, 0]), suffix: Data([42]))
  }
  probe.drain()
  probe.socket.writes.withLock { writes in
      assert(writes.count == 1000)
      for (index, data) in writes.enumerated() {
          assert(data.count == 7 && data[0] == 0xc0 && data[6] == 42)
          let number = data.subdata(in: 2..<6).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
          assert(number == UInt32(index + 2))
      }
  }
  probe.finish()
  probe.writeData(prefix: Data([0xc0, 0]))
  probe.drain()
  probe.socket.writes.withLock { assert($0.count == 1000) }
  print("PASS: actual queued writer emits 1000 concurrent messages in sequence order")
SWIFT
output, status = Open3.capture2e('swift', '-swift-version', '6', '-module-cache-path', '/tmp/atv-performance-check-cache', '-', stdin_data: swift)
puts output
abort 'FAIL: NVA write order regression' unless status.success?
