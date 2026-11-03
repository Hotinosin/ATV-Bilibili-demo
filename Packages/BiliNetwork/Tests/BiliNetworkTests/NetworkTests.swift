import XCTest
import Foundation
import Darwin
import NIOCore
import Synchronization
@testable import BiliNetwork

private final class Peer {
    let fd: Int32
    private var received = Data()
    init(port: Int) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { Darwin.close(fd); throw POSIXError(.ECONNREFUSED) }
    }
    deinit { Darwin.close(fd) }
    func send(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.send(fd, bytes.baseAddress! + offset, bytes.count - offset, 0)
                guard count > 0 else { throw POSIXError(.EIO) }
                offset += count
            }
        }
    }
    func read(count: Int) throws -> Data {
        while received.count < count { try receive() }
        let result = Data(received.prefix(count)); received.removeFirst(count); return result
    }
    func header() throws -> String {
        let delimiter = Data("\r\n\r\n".utf8)
        while received.range(of: delimiter) == nil { try receive() }
        let end = received.range(of: delimiter)!.upperBound
        return String(data: try read(count: end), encoding: .utf8)!
    }
    func isClosed() -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, 0) == 0
    }
    private func receive() throws {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = recv(fd, &bytes, bytes.count, 0)
        guard count > 0 else { throw POSIXError(.EIO) }
        received.append(contentsOf: bytes.prefix(count))
    }
}

final class NetworkTests: XCTestCase {
    func testProductionProtocolsAndShutdown() throws {
        let server = HttpServer()
        defer { server.stop() }
        let current = Mutex<NVASession?>(nil)
        let frames = Mutex<[NVASession.NVAFrame]>([])
        server["/subtitle"] = { request in .ok(.text(request.queryParams.first?.1 ?? "missing")) }
        server["/binary"] = { _ in .ok(.binary(Data([0, 255, 128, 1]))) }
        server["/projection"] = { _ in .nva(NVAConfiguration(uuid: "fixture",
            didConnect: { session in current.withLock { $0 = session } },
            processor: { session, frame in
                frames.withLock { $0.append(frame) }
                session.sendReply(content: ["volume": 30])
            })) }
        try server.start(0, host: "127.0.0.1")
        let http = try Peer(port: server.port())
        try http.send(Data("GET /subtitle?u=hello%20world HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8))
        XCTAssertTrue(try http.header().hasPrefix("HTTP/1.1 200 OK"))
        XCTAssertEqual(try http.read(count: 11), Data("hello world".utf8))
        let binary = try Peer(port: server.port())
        try binary.send(Data("GET /binary HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8))
        let binaryHeader = try binary.header()
        XCTAssertTrue(binaryHeader.contains("video/mp4"))
        XCTAssertTrue(binaryHeader.contains("Content-Length: 4"))
        XCTAssertEqual(try binary.read(count: 4), Data([0, 255, 128, 1]))

        let command: [UInt8] = [0xe0, 3, 0, 0, 0, 1, 1, 3, 100, 109, 67, 4, 80, 108, 97, 121, 0, 0, 0, 2, 123, 125]
        for index in 0..<20 {
            let peer = try Peer(port: server.port())
            let handshake = "SETUP /projection HTTP/1.1\r\nSession: fixture\r\n\r\n"
            if index % 2 == 0 { try peer.send(Data(handshake.prefix(7).utf8)) }
            var data = Data((index % 2 == 0 ? String(handshake.dropFirst(7)) : handshake).utf8)
            data.append(contentsOf: command)
            try peer.send(data)
            let header = try peer.header()
            XCTAssertTrue(header.hasPrefix("NVA 200 OK\r\n"))
            XCTAssertTrue(header.contains("UUID: fixture\r\n"))
            XCTAssertEqual(try peer.read(count: 6), Data([0xc0, 1, 0, 0, 0, 2]))
            let size = try peer.read(count: 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
            let reply = try JSONSerialization.jsonObject(with: peer.read(count: Int(size))) as! [String: Int]
            XCTAssertEqual(reply["volume"], 30)
        }
        XCTAssertEqual(frames.withLock { $0.count }, 20)
        XCTAssertTrue(frames.withLock { $0.allSatisfy { $0.command == "Cmd" && $0.action == "Play" && $0.body == "{}" } })

        let idle = try Peer(port: server.port())
        let active = try Peer(port: server.port())
        try active.send(Data("SETUP /projection HTTP/1.1\r\nSession: fixture\r\n\r\n".utf8))
        _ = try active.header()
        let stale = current.withLock { $0 }!
        server.stop()
        XCTAssertTrue(idle.isClosed())
        XCTAssertTrue(active.isClosed())
        XCTAssertFalse(stale.isActive)
        stale.sendEmpty()
        try server.start(0)
        let next = try Peer(port: server.port())
        try next.send(Data("SETUP /projection HTTP/1.1\r\nSession: fixture\r\n\r\n".utf8))
        XCTAssertTrue(try next.header().hasPrefix("NVA 200 OK"))
        let nextSession = current.withLock { $0 }!
        nextSession.sendEmpty()
        XCTAssertEqual(try next.read(count: 6), Data([0xc0, 0, 0, 0, 0, 2]))
        DispatchQueue.concurrentPerform(iterations: 1000) { _ in nextSession.sendEmpty() }
        let replies = try next.read(count: 6000)
        for index in 0..<1000 {
            let offset = index * 6
            XCTAssertEqual(Array(replies[offset..<(offset + 2)]), [0xc0, 0])
            let version = replies[(offset + 2)..<(offset + 6)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
            XCTAssertEqual(version, UInt32(index + 3))
        }
        try next.send(Data([0xe0, 4, 0, 0, 0, 1]))
        XCTAssertTrue(next.isClosed())
        let invalid = try Peer(port: server.port())
        try invalid.send(Data("SETUP /projection HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8))
        XCTAssertTrue(invalid.isClosed())
        for request in [
            "SETUP /wrong HTTP/1.1\r\nSession: fixture\r\n\r\n",
            "SETUP /projection HTTP/1.1\r\nSession: fixture\r\nSession: duplicate\r\n\r\n",
            "SETUP /projection HTTP/1.1\r\nSession: bad\u{01}value\r\n\r\n",
            "SETUP /projection HTTP/1.1\r\nSession: " + String(repeating: "x", count: 65_536) + "\r\n\r\n"
        ] {
            let rejected = try Peer(port: server.port())
            try rejected.send(Data(request.utf8))
            XCTAssertTrue(rejected.isClosed())
        }
        let slow = try Peer(port: server.port())
        try slow.send(Data("SETUP /projection HTTP/1.1\r\nSession: fixture\r\n\r\n".utf8))
        _ = try slow.header()
        let slowSession = current.withLock { $0 }!
        for _ in 0..<20 { slowSession.sendReply(content: ["payload": String(repeating: "x", count: 900_000)]) }
        XCTAssertFalse(slowSession.isActive)
    }
    func testFrameBoundaries() throws {
        let packet: [UInt8] = [0xe0, 3, 0, 0, 0, 1, 1, 3, 100, 109, 67, 4, 80, 108, 97, 121, 0, 0, 0, 2, 123, 125]
        for count in 0..<packet.count {
            var buffer = ByteBuffer(bytes: packet.prefix(count))
            XCTAssertNil(try NVASession.decode(&buffer))
            XCTAssertEqual(buffer.readerIndex, 0)
        }
        var invalid = ByteBuffer(bytes: [0xe0, 4, 0, 0, 0, 1])
        XCTAssertThrowsError(try NVASession.decode(&invalid))
        var oversized = ByteBuffer(bytes: packet.dropLast(6) + [0, 16, 0, 1])
        XCTAssertThrowsError(try NVASession.decode(&oversized))
        var invalidUTF8 = ByteBuffer(bytes: [0xe0, 1, 0, 0, 0, 1, 1, 1, 255])
        XCTAssertThrowsError(try NVASession.decode(&invalidUTF8))
        let url = "https://example.invalid/sub%20title?key=a&token=b%2Fc"
        var components = URLComponents(string: "http://127.0.0.1/subtitle")!
        components.queryItems = [URLQueryItem(name: "u", value: url)]
        let request = HttpRequest(method: "GET", path: components.string!, headers: [:], body: [])
        XCTAssertEqual(request.queryParams.first?.1, url)
    }
}
