import XCTest
import Foundation
import Darwin
import NIOCore
import Synchronization
@testable import BiliNetwork

final class HTTPStreamingTests: XCTestCase {
    func testKnownLengthStreamExceedsOrdinaryResponseLimit() throws {
        let server = HttpServer()
        defer { server.stop() }
        let pulls = Mutex(0)
        server["/stream"] = { _ in
            .stream(status: 206, headers: ["Content-Type": "video/mp4", "Content-Range": "bytes 0-8388607/8388608"],
                    contentLength: 8_388_608, body: {
                AsyncThrowingStream(unfolding: {
                    let index = pulls.withLock { value in value += 1; return value }
                    return index <= 32 ? Data(repeating: UInt8(index), count: 262_144) : nil
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request()
        let header = try peer.header()
        XCTAssertTrue(header.hasPrefix("HTTP/1.1 206 Partial Content"))
        XCTAssertTrue(header.contains("Content-Length: 8388608"))
        XCTAssertTrue(header.contains("Content-Range: bytes 0-8388607/8388608"))
        for index in 1...32 {
            XCTAssertEqual(try peer.read(count: 262_144), Data(repeating: UInt8(index), count: 262_144))
        }
        XCTAssertEqual(try peer.toEOF(), Data())
        XCTAssertEqual(pulls.withLock { $0 }, 33)
    }

    func testUnknownLengthUsesChunkedFramingAndNormalEndOnlyAtEOF() throws {
        let server = HttpServer()
        defer { server.stop() }
        let pulls = Mutex(0)
        server["/stream"] = { _ in
            .stream(status: 200, headers: ["Content-Length": "999", "Transfer-Encoding": "gzip"], contentLength: nil, body: {
                AsyncThrowingStream(unfolding: {
                    let index = pulls.withLock { value in value += 1; return value }
                    return index == 1 ? Data("abc".utf8) : nil
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request()
        let header = try peer.header().lowercased()
        XCTAssertTrue(header.contains("transfer-encoding: chunked"))
        XCTAssertFalse(header.contains("content-length:"))
        XCTAssertEqual(try peer.toEOF(), Data("3\r\nabc\r\n0\r\n\r\n".utf8))
    }

    func testHEADDoesNotEvenCreateStreamAndEmptyResponseCarriesCustomStatus() throws {
        let server = HttpServer()
        defer { server.stop() }
        let factories = Mutex(0)
        server["/stream"] = { _ in
            .stream(status: 206, headers: ["Accept-Ranges": "bytes"], contentLength: 123, body: {
                factories.withLock { $0 += 1 }
                return AsyncThrowingStream(unfolding: { XCTFail("HEAD pulled body"); return nil })
            })
        }
        server["/empty"] = { _ in .response(status: 416, headers: ["Content-Range": "bytes */123"]) }
        try server.start(0, host: "127.0.0.1")
        let head = try StreamPeer(port: server.port())
        try head.request(method: "HEAD")
        let header = try head.header()
        XCTAssertTrue(header.contains("Content-Length: 123"))
        XCTAssertEqual(try head.toEOF(), Data())
        XCTAssertEqual(factories.withLock { $0 }, 0)
        let empty = try StreamPeer(port: server.port())
        try empty.request(path: "/empty")
        let emptyHeader = try empty.header()
        XCTAssertTrue(emptyHeader.hasPrefix("HTTP/1.1 416 Range Not Satisfiable"))
        XCTAssertTrue(emptyHeader.contains("Content-Range: bytes */123"))
        XCTAssertTrue(emptyHeader.contains("Content-Length: 0"))
        XCTAssertEqual(try empty.toEOF(), Data())
    }

    func testInvalidStreamsTruncateWithoutNormalChunkedEnd() throws {
        enum Failure: Error { case upstream }
        for mode in 0..<4 {
            let server = HttpServer()
            defer { server.stop() }
            let pulls = Mutex(0)
            server["/stream"] = { _ in
                .stream(status: 200, headers: [:], contentLength: mode == 0 ? 4 : mode == 1 ? 2 : nil, body: {
                    AsyncThrowingStream(unfolding: {
                        let index = pulls.withLock { value in value += 1; return value }
                        if index == 1 { return Data("abc".utf8) }
                        if mode == 2 { throw Failure.upstream }
                        if mode == 3 { return Data(repeating: 1, count: 262_145) }
                        return nil
                    })
                })
            }
            try server.start(0, host: "127.0.0.1")
            let peer = try StreamPeer(port: server.port())
            try peer.request()
            _ = try peer.header()
            let result = try peer.toEOF()
            XCTAssertEqual(result, mode == 0 ? Data("abc".utf8) : mode == 1 ? Data() : Data("3\r\nabc\r\n".utf8), "mode \(mode)")
        }
    }

    func testUnknownLengthHEADDoesNotCreateFactoryOrUseChunkedFraming() throws {
        let server = HttpServer()
        defer { server.stop() }
        let factories = Mutex(0)
        server["/stream"] = { _ in
            .stream(status: 200, headers: ["Accept-Ranges": "bytes"], contentLength: nil, body: {
                factories.withLock { $0 += 1 }
                return AsyncThrowingStream(unfolding: { XCTFail("HEAD consumed body"); return nil })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request(method: "HEAD")
        let header = try peer.header().lowercased()
        XCTAssertTrue(header.hasPrefix("http/1.1 200 ok"))
        XCTAssertTrue(header.contains("accept-ranges: bytes"))
        XCTAssertFalse(header.contains("transfer-encoding:"))
        XCTAssertFalse(header.contains("content-length:"))
        XCTAssertEqual(try peer.toEOF(), Data())
        XCTAssertEqual(factories.withLock { $0 }, 0)
    }

    func testDisconnectAndStopCancelSuspendedProducerAndReleaseResources() throws {
        for stopServer in [false, true] {
            let server = HttpServer()
            defer { server.stop() }
            let started = expectation(description: "producer entered")
            let cancelled = expectation(description: "producer cancelled")
            let released = expectation(description: "producer released")
            server["/stream"] = { _ in
                .stream(status: 200, headers: [:], contentLength: nil, body: {
                    let resource = StreamResource { released.fulfill() }
                    return AsyncThrowingStream(unfolding: {
                        _ = resource
                        started.fulfill()
                        do { try await Task.sleep(for: .seconds(30)) }
                        catch { cancelled.fulfill(); throw error }
                        return nil
                    })
                })
            }
            try server.start(0, host: "127.0.0.1")
            let peer = try StreamPeer(port: server.port())
            try peer.request()
            _ = try peer.header()
            wait(for: [started], timeout: 2)
            if stopServer { server.stop() } else { peer.disconnect() }
            wait(for: [cancelled, released], timeout: 2)
        }
    }

    func testSlowReaderBoundsPullsAndStopReleasesBlockedWriter() throws {
        let server = HttpServer()
        defer { server.stop() }
        let pulls = Mutex(0)
        let released = expectation(description: "blocked writer resource released")
        server["/stream"] = { _ in
            .stream(status: 200, headers: [:], contentLength: nil, body: {
                let resource = StreamResource { released.fulfill() }
                return AsyncThrowingStream(unfolding: {
                    _ = resource
                    pulls.withLock { $0 += 1 }
                    return Data(repeating: 42, count: 262_144)
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port(), receiveBuffer: 1024)
        try peer.request()
        _ = try peer.header()
        Thread.sleep(forTimeInterval: 0.4)
        let first = pulls.withLock { $0 }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(pulls.withLock { $0 }, first, "producer must stop pulling while the peer does not read")
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 128, "must not eagerly buffer an unlimited body")
        // A stalled writer must not block the shared, single-threaded event loop.
        server["/fast"] = { _ in .ok(.text("ready")) }
        let fast = try StreamPeer(port: server.port())
        try fast.request(path: "/fast")
        _ = try fast.header()
        XCTAssertEqual(try fast.toEOF(), Data("ready".utf8))
        peer.setReceiveBuffer(1_048_576)
        _ = try peer.read(count: (first + 2) * 262_144)
        XCTAssertGreaterThan(pulls.withLock { $0 }, first, "reading must resume the producer")
        server.stop()
        wait(for: [released], timeout: 2)
    }

    func testSlowReaderDisconnectReleasesBlockedWriter() throws {
        let server = HttpServer()
        defer { server.stop() }
        let released = expectation(description: "disconnected blocked writer released")
        server["/stream"] = { _ in
            .stream(status: 200, headers: [:], contentLength: nil, body: {
                let resource = StreamResource { released.fulfill() }
                return AsyncThrowingStream(unfolding: {
                    _ = resource
                    return Data(repeating: 42, count: 262_144)
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port(), receiveBuffer: 1024)
        try peer.request()
        _ = try peer.header()
        Thread.sleep(forTimeInterval: 0.2)
        peer.disconnect()
        wait(for: [released], timeout: 2)
    }

    func testStreamTimeoutTracksProgressInsteadOfTotalDuration() throws {
        let server = HttpServer(streamInactivityTimeout: .milliseconds(250))
        defer { server.stop() }
        let pulls = Mutex(0)
        server["/stream"] = { _ in
            .stream(status: 200, headers: [:], contentLength: 6, body: {
                AsyncThrowingStream(unfolding: {
                    let index = pulls.withLock { value in value += 1; return value }
                    guard index <= 6 else { return nil }
                    try await Task.sleep(for: .milliseconds(100))
                    return Data([42])
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request()
        _ = try peer.header()
        XCTAssertEqual(try peer.toEOF(), Data(repeating: 42, count: 6))
    }

    func testStalledProducerTimesOutAndCancelsWithoutNormalEnd() throws {
        let server = HttpServer(streamInactivityTimeout: .milliseconds(150))
        defer { server.stop() }
        let cancelled = expectation(description: "idle producer cancelled")
        server["/stream"] = { _ in
            .stream(status: 200, headers: [:], contentLength: nil, body: {
                AsyncThrowingStream(unfolding: {
                    do { try await Task.sleep(for: .seconds(30)) }
                    catch { cancelled.fulfill(); throw error }
                    return Data([42])
                })
            })
        }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request()
        _ = try peer.header()
        XCTAssertEqual(try peer.toEOF(), Data())
        wait(for: [cancelled], timeout: 2)
    }

    func testOrdinaryResponseCapIsUnchanged() throws {
        let server = HttpServer()
        defer { server.stop() }
        server["/stream"] = { _ in .ok(.binary(Data(repeating: 0, count: 4_194_305))) }
        try server.start(0, host: "127.0.0.1")
        let peer = try StreamPeer(port: server.port())
        try peer.request()
        XCTAssertEqual(try peer.toEOF(), Data())
    }
}

private final class StreamResource: Sendable {
    let release: @Sendable () -> Void
    init(_ release: @escaping @Sendable () -> Void) { self.release = release }
    deinit { release() }
}

private final class StreamPeer {
    let fd: Int32
    private var received = Data()
    init(port: Int, receiveBuffer: Int32 = 65_536) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var size = receiveBuffer
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { Darwin.close(fd); throw POSIXError(.ECONNREFUSED) }
    }
    deinit { Darwin.close(fd) }
    func disconnect() { shutdown(fd, SHUT_RDWR) }
    func setReceiveBuffer(_ size: Int32) {
        var size = size
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
    }
    func request(method: String = "GET", path: String = "/stream") throws {
        let bytes = Data("\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
        let count = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        guard count == bytes.count else { throw POSIXError(.EIO) }
    }
    func header() throws -> String {
        let delimiter = Data("\r\n\r\n".utf8)
        while received.range(of: delimiter) == nil { try receive() }
        let end = received.range(of: delimiter)!.upperBound
        return String(decoding: try read(count: end), as: UTF8.self)
    }
    func read(count: Int) throws -> Data {
        while received.count < count { try receive() }
        let result = Data(received.prefix(count))
        received.removeFirst(count)
        return result
    }
    func toEOF() throws -> Data {
        while try receive(allowEOF: true) {}
        let result = received
        received.removeAll()
        return result
    }
    @discardableResult
    private func receive(allowEOF: Bool = false) throws -> Bool {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        let count = recv(fd, &bytes, bytes.count, 0)
        if count == 0, allowEOF { return false }
        guard count > 0 else { throw POSIXError(.EIO) }
        received.append(contentsOf: bytes.prefix(count))
        return true
    }
}
