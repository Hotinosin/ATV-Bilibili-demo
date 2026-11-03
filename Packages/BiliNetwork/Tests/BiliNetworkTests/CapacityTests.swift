import XCTest
import Foundation
import Darwin
import NIOCore
import NIOEmbedded
import Synchronization
@testable import BiliNetwork

final class CapacityTests: XCTestCase {
    func testConnectionLimitAndSlotRecovery() throws {
        let server = HttpServer()
        defer { server.stop() }
        let disconnected = expectation(description: "slot released")
        let firstDisconnect = Mutex(true)
        server["/projection"] = { _ in .nva(NVAConfiguration(uuid: "fixture", didDisconnect: { _ in
            if firstDisconnect.withLock({ first in let value = first; first = false; return value }) {
                disconnected.fulfill()
            }
        })) }
        try server.start(0, host: "127.0.0.1")
        var peers: [CapacityPeer] = []
        for _ in 0..<16 {
            let peer = try CapacityPeer(port: server.port())
            try peer.setup()
            peers.append(peer)
        }
        let excess = try CapacityPeer(port: server.port())
        XCTAssertTrue(excess.isClosed())
        shutdown(peers[0].fd, SHUT_RDWR)
        wait(for: [disconnected], timeout: 2)
        let replacement = try CapacityPeer(port: server.port())
        try replacement.setup()
        withExtendedLifetime(peers) {}
    }

    @MainActor
    func testCommandOverloadIsGlobalAndClosedSessionsDoNotExecute() throws {
        let first = EmbeddedChannel()
        let second = EmbeddedChannel()
        try first.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 1234)).wait()
        try second.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 1235)).wait()
        let firstSession = NVASession(channel: first)
        let secondSession = NVASession(channel: second)
        for _ in 0..<64 {
            firstSession.enqueueCommand(frame: NVASession.NVAFrame()) { XCTFail("closed session executed command") }
        }
        secondSession.enqueueCommand(frame: NVASession.NVAFrame()) { XCTFail("overloaded session executed command") }
        XCTAssertFalse(secondSession.isActive)
        XCTAssertTrue(firstSession.isActive)
        firstSession.finish()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        let replacement = NVASession(channel: EmbeddedChannel())
        let processed = expectation(description: "budget recovered")
        replacement.enqueueCommand(frame: NVASession.NVAFrame()) { processed.fulfill() }
        wait(for: [processed], timeout: 2)
        replacement.finish()
        _ = try first.finish(acceptAlreadyClosed: true)
        _ = try second.finish(acceptAlreadyClosed: true)
    }

    func testPendingCommandsBoundCountAndBytesAndRecover() {
        let budget = PendingCommands()
        for _ in 0..<64 { XCTAssertTrue(budget.reserve(bytes: 1)) }
        XCTAssertFalse(budget.reserve(bytes: 1))
        for _ in 0..<64 { budget.release(bytes: 1) }
        XCTAssertTrue(budget.reserve(bytes: 4_194_304))
        XCTAssertFalse(budget.reserve(bytes: 1))
        budget.release(bytes: 4_194_304)
        XCTAssertTrue(budget.reserve(bytes: 1))
        budget.release(bytes: 1)
    }

    func testNVAIdleTimeoutResetsOnTrafficAndDisconnects() throws {
        let channel = EmbeddedChannel()
        let disconnected = expectation(description: "disconnect")
        try channel.pipeline.syncOperations.addHandler(NVAHandler(channel: channel,
            configuration: NVAConfiguration(uuid: "fixture", didDisconnect: { _ in disconnected.fulfill() }),
            idleTimeout: .seconds(10)))
        try channel.connect(to: SocketAddress(ipAddress: "127.0.0.1", port: 1234)).wait()
        channel.embeddedEventLoop.advanceTime(by: .seconds(9))
        XCTAssertTrue(channel.isActive)
        try channel.writeInbound(ByteBuffer(bytes: [0xe4, 0, 0, 0, 0, 1]))
        channel.embeddedEventLoop.advanceTime(by: .seconds(9))
        XCTAssertTrue(channel.isActive)
        try channel.writeOutbound(ByteBuffer(bytes: [0xe4, 0, 0, 0, 0, 2]))
        let output: ByteBuffer? = try channel.readOutbound()
        XCTAssertNotNil(output)
        channel.embeddedEventLoop.advanceTime(by: .seconds(9))
        XCTAssertTrue(channel.isActive)
        channel.embeddedEventLoop.advanceTime(by: .seconds(1))
        XCTAssertFalse(channel.isActive)
        wait(for: [disconnected], timeout: 1)
        _ = try channel.finish(acceptAlreadyClosed: true)
    }
}

private final class CapacityPeer {
    let fd: Int32
    init(port: Int) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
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
    func isClosed() -> Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, 0) == 0
    }
    func setup() throws {
        let request = Array("SETUP /projection HTTP/1.1\r\nSession: fixture\r\n\r\n".utf8)
        let sent = request.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
        guard sent == request.count else { throw POSIXError(.EIO) }
        var response = Data()
        while response.range(of: Data("\r\n\r\n".utf8)) == nil {
            var bytes = [UInt8](repeating: 0, count: 1024)
            let count = recv(fd, &bytes, bytes.count, 0)
            guard count > 0 else { throw POSIXError(.EIO) }
            response.append(contentsOf: bytes.prefix(count))
        }
        XCTAssertTrue(String(decoding: response, as: UTF8.self).hasPrefix("NVA 200 OK"))
    }
}
