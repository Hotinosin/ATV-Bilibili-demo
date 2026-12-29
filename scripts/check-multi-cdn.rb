require 'open3'
require 'tmpdir'
require 'socket'
require 'timeout'
require 'zlib'

root = File.expand_path('..', __dir__)
sources = %w[MediaRangeTransport.swift MediaRangeDownloader.swift].map do |file|
  "#{root}/BilibiliLive/Component/Player/#{file}"
end
swift = <<~'SWIFT'
  import Foundation
  enum Keys { static let userAgent = "range-behavior-check" }
  actor Flag {
      var value = false
      func set() { value = true }
  }
  @main struct Check {
      static func check(_ value: Bool, _ message: String) {
          precondition(value, message)
      }
      static func rejected(_ downloader: MediaRangeDownloader, _ range: MediaByteRange,
                           _ expected: MediaRangeError? = nil) async {
          do {
              _ = try await downloader.fetch(range: range)
              preconditionFailure("invalid upstream response was accepted")
          } catch {
              if let expected { check(error as? MediaRangeError == expected, "wrong error: \(error)") }
          }
      }
      static func idle(_ downloader: MediaRangeDownloader) async throws {
          for _ in 0..<200 {
              if await downloader.diagnostics().activeHosts == 0 { return }
              try await Task.sleep(for: .milliseconds(10))
          }
          preconditionFailure("cancelled downloads retained network work")
      }
      static func pipeChecks() async throws {
          let pipe = MediaBytePipe(capacityBytes: 8)
          let done = Flag()
          let input = Data((0..<32).map(UInt8.init)).dropFirst(3)
          let writer = Task {
              try await pipe.write(input)
              await done.set()
              await pipe.close()
          }
          try await Task.sleep(for: .milliseconds(40))
          check(await done.value == false, "write must suspend at the byte capacity")
          var output = Data()
          while let bytes = try await pipe.read(maxLength: 3) {
              check(bytes.count <= 3, "read maximum exceeded")
              output.append(bytes)
          }
          try await writer.value
          check(output == input, "pipe lost, duplicated or reordered bytes")
          do { _ = try await pipe.read(maxLength: 0); preconditionFailure("zero read allowed") } catch {}
          do { try await pipe.write(Data([0])); preconditionFailure("write after close allowed") } catch {}
          let empty = MediaBytePipe(capacityBytes: 1)
          let reader = Task { try await empty.read(maxLength: 1) }
          try await Task.sleep(for: .milliseconds(20))
          reader.cancel()
          do { _ = try await reader.value; preconditionFailure("read ignored cancellation") } catch is CancellationError {}
          let full = MediaBytePipe(capacityBytes: 1)
          try await full.write(Data([1]))
          let blocked = Task { try await full.write(Data([2, 3])) }
          try await Task.sleep(for: .milliseconds(20))
          blocked.cancel()
          do { try await blocked.value; preconditionFailure("write ignored cancellation") } catch is CancellationError {}
          await full.fail(MediaRangeError.mismatch)
          do { _ = try await full.read(maxLength: 1); preconditionFailure("failed pipe drained unsafe bytes") }
          catch { check(error as? MediaRangeError == .mismatch, "pipe lost original failure") }
          print("PASS: async pipe byte bound, ordering, EOF, invalid reads, failure and read/write cancellation")
      }
      static func main() async throws {
          precondition(MediaRangeParsing.parseContentRange("bytes 0-7/7") == nil,
                       "Content-Range must reject an end outside its total")
          check(MediaRangeParsing.parseContentRange("bytes 0-7/0") == nil, "zero total")
          check(MediaRangeParsing.parseContentRange("bytes 0-7/*")?.total == nil, "unknown total")
          check(MediaRangeParsing.parseNonNegativeInt64("+1") == nil, "signed decimal")
          check(MediaRangeParsing.parse(header: "bytes=17-9223372036854775807", fileLength: 32) ==
                .single(try MediaByteRange(start: 17, end: 31)), "bounded Range crossing EOF must clamp")
          check(MediaRangeParsing.parse(header: "bytes=0-9223372036854775807", fileLength: 32) ==
                .single(try MediaByteRange(start: 0, end: 31)), "clamp before bounded length overflow validation")
          check(MediaRangeParsing.parse(header: "bytes=32-40", fileLength: 32) == .unsatisfiable(total: 32), "start at EOF must remain unsatisfiable")
          try await pipeChecks()
          let port = CommandLine.arguments[1]
          func make(_ path: String, hosts: [String] = ["127.0.0.1"], mode: MediaTransportMode = .accelerated) -> MediaRangeDownloader {
              MediaRangeDownloader(candidates: hosts.map { "http://\($0):\(port)/\(path)" }, referer: "https://www.bilibili.com", mode: mode)
          }
          let small = try MediaByteRange(start: 17, end: 4112)
          func expected(_ range: MediaByteRange) -> Data {
              Data((range.start...range.end).map { UInt8($0 % 251) })
          }
          for path in ["valid", "unknown", "no-length"] {
              let result = try await make(path).fetch(range: small)
              check(result == expected(small), "valid 206 bytes changed")
          }
          for (path, error): (String, MediaRangeError) in [
              ("wrong", .mismatch), ("status200", .upstream(status: 200)),
              ("missing", .mismatch), ("truncated", .truncated),
              ("extra", .mismatch), ("encoding", .mismatch),
              ("length", .mismatch), ("total", .mismatch), ("redirect", .upstream(status: 302))
          ] { await rejected(make(path), small, error) }
          let inconsistent = make("valid")
          await inconsistent.updateKnownTotal(123456)
          await rejected(inconsistent, small, .mismatch)
          let invalid = MediaRangeDownloader(candidates: ["garbage", "file:///tmp/a", "ftp://host/a", "https://user:pass@host/a", "https://host:0/a"], referer: "")
          await rejected(invalid, small, .invalidURL)
          await rejected(make("valid"), try MediaByteRange(start: 0, end: 16 * 1024 * 1024), .resourceTooLarge)
          let edge = try MediaByteRange(start: Int64.max - 100, end: Int64.max)
          check(await make("valid").split(range: edge) == [edge], "split overflow at Int64.max")
          let edgeLarge = try MediaByteRange(start: Int64.max - 4 * 1024 * 1024 - 128 * 1024, end: Int64.max)
          let edgePieces = await make("valid").split(range: edgeLarge)
          check(edgePieces.allSatisfy { $0.length <= 1024 * 1024 } &&
                edgePieces.map(\.length).reduce(0, +) == edgeLarge.length && edgePieces.last?.end == Int64.max,
                "large split overflowed or merged beyond its subrange cap")
          print("PASS: production HTTP 206, Range/total, encoding, declared/actual length, candidate and size boundaries")

          let large = try MediaByteRange(start: 0, end: 1200 * 1024 - 1)
          for mode: MediaTransportMode in [.accelerated, .proxy] {
              let downloader = make("valid", hosts: ["127.0.0.1", "localhost"], mode: mode)
              let data = try await downloader.fetch(range: large)
              check(data == expected(large), "ordered multi-CDN/proxy assembly")
              let pieces = await downloader.split(range: large)
              check(pieces.allSatisfy { $0.length <= 1024 * 1024 }, "subrange cap exceeded")
          }
          let retry = make("retry", hosts: ["127.0.0.1", "localhost"])
          // A trusted SIDX sample allows the good fallback without trusting the failed reference.
          let anchor = try MediaByteRange(start: 0, end: 31)
          let backupPort = CommandLine.arguments[2]
          for urls in [
              ["http://127.0.0.1:\(port)/fail", "http://127.0.0.1:\(port)/valid"],
              Array(repeating: "http://127.0.0.1:\(port)/fail", count: 5) + ["http://127.0.0.1:\(port)/valid"],
              ["http://127.0.0.1:\(port)/signed?token=bad", "http://127.0.0.1:\(port)/signed?token=good"],
              ["http://127.0.0.1:\(port)/port-backup", "http://127.0.0.1:\(backupPort)/port-backup"]
          ] {
              for mode: MediaTransportMode in [.accelerated, .proxy] {
                  let fallback = MediaRangeDownloader(candidates: urls, referer: "", mode: mode)
                  await fallback.setTrustAnchor(range: anchor, bytes: expected(anchor))
                  check(try await fallback.fetch(range: small) == expected(small), "same-host path/query/port backup was discarded")
                  check(await fallback.diagnostics().retries > 0, "same-host fallback was not attempted")
              }
          }
          let sameHostConflict = MediaRangeDownloader(candidates: ["http://127.0.0.1:\(port)/valid", "http://127.0.0.1:\(port)/all-different"], referer: "")
          await sameHostConflict.setTrustAnchor(range: anchor, bytes: expected(anchor))
          check(try await sameHostConflict.fetch(range: small) == expected(small), "initial same-host source failed")
          await rejected(sameHostConflict, large, .mismatch)
          print("PASS: full-URL same-host path, signed query and port fallback; per-URL equivalence isolation")
          await retry.setTrustAnchor(range: anchor, bytes: expected(anchor))
          check(try await retry.fetch(range: small) == expected(small), "retry did not rotate host")
          check(await retry.diagnostics().retries > 0, "fallback attempt missing from retry diagnostics")
          let staleAnchor = make("all-different", hosts: ["127.0.0.1", "localhost"])
          await staleAnchor.setTrustAnchor(range: anchor, bytes: expected(anchor))
          await rejected(staleAnchor, small, .mismatch)
          await rejected(make("different", hosts: ["127.0.0.1", "localhost"]), small, .mismatch)
          await rejected(make("badref", hosts: ["127.0.0.1", "localhost"]), small)
          let proxy = make("different", hosts: ["127.0.0.1", "localhost"], mode: .proxy)
          check(try await proxy.fetch(range: large) == expected(large), "single-CDN proxy rotated across unverified hosts")
          let tinyRange = try MediaByteRange(start: 4, end: 31)
          check(try await make("tiny", hosts: ["127.0.0.1", "localhost"]).fetch(range: tinyRange) == expected(tinyRange),
                "equivalence sample exceeded a small resource")
          let hedge = make("hedge", hosts: ["127.0.0.1", "localhost"])
          check(try await hedge.fetch(range: large) == expected(large), "hedge corrupted bytes")
          check(await hedge.diagnostics().retries > 0, "slow request did not launch hedge")
          print("PASS: ordered multi-CDN assembly, bounded proxy chunks, trust anchor, retry, equivalence fail-closed and hedging")

          // Validate each pull without buffering the parent Range in the test either.
          for range in [try MediaByteRange(start: 17, end: 16 * 1024 * 1024 + 384 * 1024),
                        try MediaByteRange(start: Int64.max - 16 * 1024 * 1024 - 32, end: Int64.max)] {
              let downloader = make(range.end == Int64.max ? "edge-window" : "window")
              var received: Int64 = 0
              for try await chunk in downloader.responseBody(range: range) {
                  check(!chunk.isEmpty && chunk.count <= 256 * 1024, "window read bound")
                  let start = range.start + received
                  let part = try MediaByteRange(start: start, end: start + (Int64(chunk.count) - 1))
                  check(chunk == expected(part), "cross-window bytes repeated, skipped or reordered")
                  received += Int64(chunk.count)
              }
              check(received == range.length, "cross-window EOF was early")
              try await idle(downloader)
          }
          let windowCancel = make("window-cancel")
          let firstWindow = Flag()
          let windowTask = Task {
              var received = 0
              for try await chunk in windowCancel.responseBody(range: try MediaByteRange(start: 17, end: 18 * 1024 * 1024)) {
                  received += chunk.count
                  if received == 16 * 1024 * 1024 { await firstWindow.set() }
              }
              preconditionFailure("cross-window cancellation reached normal EOF")
          }
          while !(await firstWindow.value) { try await Task.sleep(for: .milliseconds(10)) }
          try await Task.sleep(for: .milliseconds(150))
          let cancelStart = Date()
          windowTask.cancel()
          do { try await windowTask.value; preconditionFailure("second-window cancellation ignored") } catch is CancellationError {}
          check(Date().timeIntervalSince(cancelStart) < 1, "second-window cancellation waited for upstream")
          try await idle(windowCancel)
          print("PASS: >16 MiB sequential streaming, exact cross-window ordering, Int64.max EOF and second-window cancellation")

          for path in ["slow-header", "slow-body", "verify-slow"] {
              let downloader = make(path, hosts: path == "verify-slow" ? ["127.0.0.1", "localhost"] : ["127.0.0.1"])
              let task = Task { try await downloader.fetch(range: small) }
              try await Task.sleep(for: .milliseconds(150))
              check(await downloader.diagnostics().activeSubrequests == 1, "diagnostics must count the actual single request/verification")
              let start = Date()
              task.cancel()
              do { _ = try await task.value; preconditionFailure("fetch ignored cancellation") } catch {}
              check(Date().timeIntervalSince(start) < 1, "cancellation waited for upstream")
              try await idle(downloader)
              check(await downloader.diagnostics().failures == 0, "cancellation must not penalize CDN health")
          }
          for path in ["slow-body", "verify-slow"] {
              let teardown = make(path, hosts: ["127.0.0.1", "localhost"])
              let t = Task { try await teardown.fetch(range: small) }
              try await Task.sleep(for: .milliseconds(100))
              await teardown.cancel()
              do { _ = try await t.value; preconditionFailure("session teardown ignored") } catch {}
              await rejected(teardown, small)
              try await idle(teardown)
          }
          // Discarding an unconsumed stream must release its producer, even at pipe backpressure.
          let abandoned = make("window")
          do {
              let body = abandoned.responseBody(range: try MediaByteRange(start: 0, end: 20 * 1024 * 1024 - 1))
              var iterator = body.makeAsyncIterator()
              _ = try await iterator.next()
              try await Task.sleep(for: .milliseconds(300))
              withExtendedLifetime((body, iterator)) {}
          }
          try await Task.sleep(for: .milliseconds(50))
          try await idle(abandoned)
          // All 12 global permits and each 4-per-host budget must be reusable after cancellation.
          var permits = [BudgetPermit]()
          for _ in 0..<4 {
              guard let permit = await MediaDownloadBudget.shared.tryAcquireNow(host: "host-bound") else { preconditionFailure("host permit leak") }
              permits.append(permit)
          }
          check(await MediaDownloadBudget.shared.tryAcquireNow(host: "host-bound") == nil, "per-host cap bypassed while global budget free")
          for permit in permits { await MediaDownloadBudget.shared.release(permit) }
          permits.removeAll()
          for index in 0..<12 {
              guard let permit = await MediaDownloadBudget.shared.tryAcquireNow(host: "budget-\(index / 4)") else {
                  preconditionFailure("permit leaked after download/cancellation")
              }
              permits.append(permit)
          }
          check(await MediaDownloadBudget.shared.tryAcquireNow(host: "extra") == nil, "global cap bypassed")
          await MediaDownloadBudget.shared.release(permits[0])
          await MediaDownloadBudget.shared.release(permits[0])
          guard let replacement = await MediaDownloadBudget.shared.tryAcquireNow(host: "budget-0") else { preconditionFailure("release failed") }
          check(await MediaDownloadBudget.shared.tryAcquireNow(host: "budget-0") == nil, "duplicate release broke per-host cap")
          for permit in permits { await MediaDownloadBudget.shared.release(permit) }
          await MediaDownloadBudget.shared.release(replacement)
          print("PASS: consumer/header/body/verification/teardown cancellation, stream lifetime and global/per-host permit recovery")
      }
  }
SWIFT
server = TCPServer.new('127.0.0.1', 0)
port = server.addr[1]
backup_server = TCPServer.new('127.0.0.1', 0)
backup_port = backup_server.addr[1]
payload = (0...(4 * 1024 * 1024)).map { |i| i % 251 }.pack('C*').freeze
workers = []
acceptors = [server, backup_server].map do |listener|
Thread.new do
  loop do
    socket = listener.accept
    workers << Thread.new(socket) do |client|
      begin
        request = client.gets
        next unless request
        path, query = request.split[1].delete_prefix('/').split('?', 2)
        headers = {}
        while (line = client.gets) && line != "\r\n"
          key, value = line.split(':', 2)
          headers[key.downcase] = value.strip
        end
        raise 'identity encoding not requested' unless headers['accept-encoding'] == 'identity'
        start, finish = headers.fetch('range').match(/bytes=(\d+)-(\d+)/).captures.map(&:to_i)
        length = finish - start + 1
        localhost = headers['host'].start_with?('localhost:')
        sample = length <= 32 * 1024 && start.zero?
        sleep 3 if path == 'slow-header' || (path == 'verify-slow' && sample)
        status = if path == 'status200' then 200
                 elsif path == 'redirect' then 302
                 elsif path == 'fail' || (path == 'signed' && query == 'token=bad') || (path == 'port-backup' && client.addr[1] == port) then 500
                 elsif (path == 'retry' && !localhost) || (path == 'badref' && sample && localhost) then 500
                 else 206 end
        range_start = path == 'wrong' ? start + 1 : start
        total = if %w[unknown edge-window].include?(path) then '*'
                elsif path == 'total' then finish
                elsif path == 'tiny' then 64
                elsif %w[window window-cancel].include?(path) then 64 * 1024 * 1024
                else payload.bytesize end
        response = { 'Connection' => 'close', 'Content-Range' => "bytes #{range_start}-#{finish}/#{total}" }
        response.delete('Content-Range') if path == 'missing'
        response['Content-Length'] = (path == 'length' ? length + 1 : length).to_s unless %w[extra no-length].include?(path)
        if path == 'encoding'
          response['Content-Encoding'] = 'gzip'
          response.delete('Content-Length')
        end
        response['Location'] = "http://127.0.0.1:#{port}/valid" if path == 'redirect'
        client.write("HTTP/1.1 #{status} Test\r\n" + response.map { |k, v| "#{k}: #{v}\r\n" }.join + "\r\n")
        sleep 3 if path == 'slow-body' || (path == 'hedge' && !localhost && !sample) || (path == 'window-cancel' && start >= 16 * 1024 * 1024)
        body = if %w[window edge-window window-cancel].include?(path)
                 pattern = (0...251).to_a.pack('C*')
                 (pattern * ((start % 251 + length + 250) / 251)).byteslice(start % 251, length)
               else payload.byteslice(start, length) end
        body = body.byteslice(0, length - 1) if path == 'truncated'
        body += 'x' if path == 'extra'
        body = Zlib.gzip(body) if path == 'encoding'
        body = body.bytes.map { |byte| byte ^ 1 }.pack('C*') if (path == 'different' && localhost) || path == 'all-different'
        client.write(body)
      rescue Errno::EPIPE, Errno::ECONNRESET, IOError
        # The downloader intentionally cancels rejected or losing responses.
      ensure
        client.close
      end
    end
  end
end
end
begin
  Dir.mktmpdir('multi-cdn-') do |dir|
    File.write("#{dir}/Check.swift", swift)
    output, status = Open3.capture2e('xcrun', 'swiftc', '-swift-version', '6', '-O', '-warnings-as-errors', '-parse-as-library',
                                    '-module-cache-path', "#{dir}/modules",
                                    '-o', "#{dir}/check", *sources, "#{dir}/Check.swift")
    abort output unless status.success?
    Open3.popen2e("#{dir}/check", port.to_s, backup_port.to_s) do |input, output, process|
      input.close
      begin
        puts Timeout.timeout(60) { output.read }
        abort 'FAIL: multi-CDN production behavior' unless process.value.success?
      rescue Timeout::Error
        Process.kill('KILL', process.pid)
        process.value
        abort 'FAIL: multi-CDN behavior timed out (possible cancellation/backpressure deadlock)'
      end
    end
  end
ensure
  acceptors.each(&:kill)
  server.close
  backup_server.close
  workers.each(&:kill)
end
