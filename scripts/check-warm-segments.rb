require 'open3'
require 'tmpdir'
require 'socket'

root = File.expand_path('..', __dir__)
source = File.read("#{root}/BilibiliLive/Component/Player/BilibiliVideoResourceLoaderDelegate.swift")
abort 'FAIL: playback proxy startup silently discards errors' if source.include?('try? httpServer.start')
abort 'FAIL: playback proxy failure must stop the server, reset the port and log the error' unless
  source.match?(/catch \{\s*httpServer\.stop\(\)\s*httpPort = 0\s*startupError = [^\n]+\s*Logger\.warn\("\[playback-proxy\] startup failed:/)
def method_source(source, signature)
  start = source.index(signature) or abort "Missing #{signature}"
  brace = source.index('{', start)
  depth = 1
  cursor = brace + 1
  while depth > 0
    depth += 1 if source[cursor] == '{'
    depth -= 1 if source[cursor] == '}'
    cursor += 1
  end
  source[start...cursor]
end

server = TCPServer.new('127.0.0.1', 0)
port = server.addr[1]
requests = []
worker = Thread.new do
  loop do
    socket = server.accept
    header = ''
    header << socket.read(1) until header.end_with?("\r\n\r\n")
    path = header.lines.first.split[1]
    range = header[/Range: bytes=(\d+-\d+)/i, 1]
    requests << [path, range]
    data = path == '/short' ? [0, 255] : [0, 255, 128, 1]
    status = path == '/ignored' ? '200 OK' : '206 Partial Content'
    socket.write("HTTP/1.1 #{status}\r\nContent-Length: #{data.length}\r\nContent-Range: bytes #{range}/100\r\nConnection: close\r\n\r\n")
    socket.write(data.pack('C*'))
    socket.close
  end
rescue IOError, Errno::EBADF
end

fixture = <<~SWIFT
  import Foundation
  import Synchronization
  enum Keys {
      static let userAgent = "fixture"
      static func referer(for aid: Int) -> String { "https://www.bilibili.com/" }
  }
  enum Logger { static func debug(_ value: String) {} }
  enum SidxParseUtil {
      struct Sidx {
          let timescale: Int
          let firstOffset: Int
          let earliestPresentationTime: Int
          let segments: [Segment]
          struct Segment { let type: Int; let size: Int; let duration: Int }
      }
  }
  final class Probe: Sendable {
      let aid = 1
      let warmSegments = Mutex<[String: Data]>([:])
      #{method_source(source, 'static func warmupRanges(')}
      #{method_source(source, 'private func warmSegment(').sub('private func', 'func')}
  }
  @main struct Check {
      static func main() async {
          let index = SidxParseUtil.Sidx(timescale: 1000, firstOffset: 20, earliestPresentationTime: 0,
              segments: [.init(type: 0, size: 100, duration: 2000), .init(type: 0, size: 200, duration: 3000)])
          assert(Probe.warmupRanges(index: index, indexEnd: 99, initialization: "0-19", seconds: 0) == ["0-19", "120-219"])
          assert(Probe.warmupRanges(index: index, indexEnd: 99, initialization: "0-19", seconds: 2) == ["0-19", "220-419"])
          assert(Probe.warmupRanges(index: index, indexEnd: 99, initialization: "0-19", seconds: 100) == ["0-19"])
          let probe = Probe()
          let base = "http://127.0.0.1:#{port}"
          await probe.warmSegment(url: base + "/good", range: "10-13")
          await probe.warmSegment(url: base + "/good", range: "10-13")
          assert(probe.warmSegments.withLock { $0[base + "/good|10-13"] == Data([0, 255, 128, 1]) })
          await probe.warmSegment(url: base + "/ignored", range: "10-13")
          await probe.warmSegment(url: base + "/short", range: "10-13")
          await probe.warmSegment(url: base + "/too-large", range: "0-2097152")
          assert(probe.warmSegments.withLock { $0.count == 1 })
          probe.warmSegments.withLock { $0["full"] = Data(repeating: 0, count: 4194300) }
          await probe.warmSegment(url: base + "/over-capacity", range: "10-13")
          assert(probe.warmSegments.withLock { $0.values.reduce(0) { $0 + $1.count } == 4194304 })
          print("PASS: production range selection, binary download/reuse, ignored Range, truncation and memory limits")
      }
  }
SWIFT
begin
  Dir.mktmpdir('atv-warm-segments-') do |dir|
    output, status = Open3.capture2e('swiftc', '-swift-version', '6', '-parse-as-library', '-module-cache-path', "#{dir}/cache", '-o', "#{dir}/check", '-', stdin_data: fixture)
    abort output unless status.success?
    output, status = Open3.capture2e("#{dir}/check")
    puts output
    abort 'FAIL: segment runtime checks' unless status.success?
  end
  abort "FAIL: unexpected requests #{requests.inspect}" unless requests == [['/good', '10-13'], ['/ignored', '10-13'], ['/short', '10-13']]
ensure
  server.close
  worker.join
end
