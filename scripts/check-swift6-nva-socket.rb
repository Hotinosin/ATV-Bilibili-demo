require 'open3'
require 'tmpdir'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Module/DLNA/NVASocket.swift")
close_audit = ARGV.include?('--audit-close') ? <<~SWIFT : ''
  var oldPair = [Int32](repeating: -1, count: 2)
  guard socketpair(AF_UNIX, SOCK_STREAM, 0, &oldPair) == 0 else { fatalError("old socketpair") }
  let stale = Socket(socketFileDescriptor: oldPair[0])
  stale.close()
  Darwin.close(oldPair[1])
  var newPair = [Int32](repeating: -1, count: 2)
  guard socketpair(AF_UNIX, SOCK_STREAM, 0, &newPair) == 0 else { fatalError("new socketpair") }
  defer { Darwin.close(newPair[0]); Darwin.close(newPair[1]) }
  guard newPair[1] != oldPair[0] else { fatalError("unexpected peer descriptor reuse") }
  if newPair[0] != oldPair[0] {
      guard dup2(newPair[0], oldPair[0]) == oldPair[0] else { fatalError("dup2") }
  }
  defer { if newPair[0] != oldPair[0] { Darwin.close(oldPair[0]) } }
  do { try stale.writeData(Data([0x42])) } catch { }
  var byte: UInt8 = 0
  let received = recv(newPair[1], &byte, 1, MSG_DONTWAIT)
  guard received <= 0 else {
      print("FAIL: closed Swifter Socket wrote into a reused descriptor")
      exit(1)
  }
  print("PASS: closed Swifter Socket rejects writes after descriptor reuse")
SWIFT
swift = <<~SWIFT
  import Darwin
  enum Logger {
      static func warn(_ message: String) {}
      static func debug(_ message: String) {}
  }
  extension UInt32 {
      var toUInt8s: [UInt8] { withUnsafeBytes(of: bigEndian) { Array($0) } }
  }
  #{source}
  @main struct Check {
      static func main() throws {
          #{close_audit}
          var descriptors = [Int32](repeating: -1, count: 2)
          guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { fatalError("socketpair") }
          Socket.setNoSigPipe(descriptors[0])
          Socket.setNoSigPipe(descriptors[1])
          let socket = Socket(socketFileDescriptor: descriptors[0])
          let peer = Socket(socketFileDescriptor: descriptors[1])
          defer { socket.close(); peer.close() }
          let session = NVASession(socket)
          let packet: [UInt8] = [0xe0, 3, 0, 0, 0, 1, 1, 3, 100, 109, 67, 4, 80, 108, 97, 121, 0, 0, 0, 2, 123, 125]
          try peer.writeData(Data(packet))
          let frame = try session.readFrame()
          assert(frame.command == "Cmd" && frame.action == "Play" && frame.body == "{}")
          session.sendReply(content: ["volume": 30])
          let header = try peer.read(length: 6)
          assert(header == [0xc0, 1, 0, 0, 0, 2])
          let length = try peer.read(length: 4)
          let count = Data(length).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
          let reply = try peer.read(length: Int(count))
          let replyJSON = try JSON(data: Data(reply))
          assert(replyJSON["volume"].intValue == 30)
          session.sendEmpty()
          let empty = try peer.read(length: 6)
          assert(empty == [0xc0, 0, 0, 0, 0, 3])
          session.finish()
          assert(!session.isActive)
          print("PASS: actual NVA session reads and replies over native sockets")
      }
  }
SWIFT
sdk, status = Open3.capture2e('xcrun', '--sdk', 'appletvsimulator', '--show-sdk-path')
abort sdk unless status.success?
products = '/tmp/atv-performance-release/Build/Products/Release-appletvsimulator'
Dir.mktmpdir('atv-nva-socket-') do |dir|
  binary = "#{dir}/check"
  args = ['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', '-sdk', sdk.strip,
    '-target', 'arm64-apple-tvos18.6-simulator', '-I', products,
    '-module-cache-path', '/tmp/atv-performance-check-cache']
  args += ARGV.include?('--simulator') ? ["#{products}/Swifter.o", "#{products}/SwiftyJSON.o", '-o', binary, '-'] : ['-c', '-o', "#{dir}/check.o", '-']
  output, status = Open3.capture2e({ 'SDKROOT' => sdk.strip }, *args, stdin_data: swift)
  puts output unless output.empty?
  abort 'FAIL: NVA session Swift 6 compilation' unless status.success?
  if ARGV.include?('--simulator')
    output, status = Open3.capture2e('xcrun', 'simctl', 'spawn', 'booted', binary)
    puts output
    abort 'FAIL: NVA native socket regression' unless status.success?
  end
end
puts 'PASS: actual NVA session compiles under Swift 6 with installed Swifter'
