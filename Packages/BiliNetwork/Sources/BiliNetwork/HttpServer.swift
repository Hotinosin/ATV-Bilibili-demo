import Foundation
import NIOCore
import NIOHTTP1
import NIOTransportServices
import Synchronization

public struct HttpRequest: Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: [UInt8]
    public var queryParams: [(String, String)] {
        URLComponents(string: path)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? []
    }
    var route: String { path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path }
}
public enum HttpResponse: Sendable {
    public enum Body: Sendable { case text(String); case binary(Data) }
    case ok(Body)
    case badRequest(Body?)
    case notFound(Body? = nil)
    case internalServerError(Body?)
    case nva(NVAConfiguration)
    var status: HTTPResponseStatus {
        switch self {
        case .ok, .nva: .ok
        case .badRequest: .badRequest
        case .notFound: .notFound
        case .internalServerError: .internalServerError
        }
    }
    var text: String {
        let body: Body?
        switch self {
        case .ok(let value): body = value
        case .badRequest(let value), .notFound(let value), .internalServerError(let value): body = value
        case .nva: body = nil
        }
        if case .text(let value) = body { return value }
        return ""
    }
    var data: Data {
        if case .ok(.binary(let data)) = self { return data }
        return Data(text.utf8)
    }
    var contentType: String {
        if case .ok(.binary) = self { return "video/mp4" }
        return "text/plain; charset=utf-8"
    }
}

public final class HttpServer: Sendable {
    public typealias Handler = @Sendable (HttpRequest) -> HttpResponse
    private struct State: Sendable {
        var routes: [String: Handler] = [:]
        var generation = 0
        var running = false
        var listener: Channel?
        var children: [ObjectIdentifier: Channel] = [:]
    }
    private let state = Mutex(State())
    private static let group = NIOTSEventLoopGroup(loopCount: 1)
    public init() {}
    deinit { stop() }
    public subscript(path: String) -> Handler? {
        get { state.withLock { $0.routes[path] } }
        set { state.withLock { $0.routes[path] = newValue } }
    }
    public struct MethodRoutes: Sendable {
        let server: HttpServer
        let method: String
        public subscript(path: String) -> Handler? {
            get { server[method + " " + path] }
            nonmutating set { server[method + " " + path] = newValue }
        }
    }
    public var get: MethodRoutes { MethodRoutes(server: self, method: "GET") }
    public var post: MethodRoutes { MethodRoutes(server: self, method: "POST") }
    func response(_ request: HttpRequest) -> HttpResponse {
        let handler = state.withLock { $0.routes[request.method + " " + request.route] ?? $0.routes[request.route] }
        return handler?(request) ?? .notFound()
    }
    public func port() throws -> Int {
        guard let port = state.withLock({ $0.listener?.localAddress?.port }) else { throw ServerError.notRunning }
        return port
    }
    enum ServerError: Error { case notRunning, stoppedDuringStart }
    public func start(_ port: UInt16, host: String = "0.0.0.0") throws {
        stop()
        let generation = state.withLock { value in value.generation += 1; value.running = true; return value.generation }
        do {
            let listener = try NIOTSListenerBootstrap(group: Self.group)
                .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
                .childChannelOption(ChannelOptions.writeBufferWaterMark, value: ChannelOptions.Types.WriteBufferWaterMark(low: 65_536, high: 262_144))
                .childChannelInitializer { [weak self] channel in
                    guard let self else { return channel.close() }
                    let accepted = self.state.withLock { value in
                        guard value.running, value.generation == generation,
                              value.children.count < 16 else { return false }
                        value.children[ObjectIdentifier(channel)] = channel
                        return true
                    }
                    guard accepted else { return channel.close() }
                    channel.closeFuture.whenComplete { [weak self] _ in
                        _ = self?.state.withLock { $0.children.removeValue(forKey: ObjectIdentifier(channel)) }
                    }
                    do {
                        try channel.pipeline.syncOperations.addHandler(ProtocolEntry(server: self))
                        return channel.eventLoop.makeSucceededVoidFuture()
                    } catch { return channel.eventLoop.makeFailedFuture(error) }
                }.bind(host: host, port: Int(port)).wait()
            let accepted = state.withLock { value in
                guard value.running, value.generation == generation else { return false }
                value.listener = listener; return true
            }
            guard accepted else { listener.close(promise: nil); throw ServerError.stoppedDuringStart }
        } catch { stop(); throw error }
    }
    public func stop() {
        let channels = state.withLock { value in
            value.running = false; value.generation += 1
            let channels = Array(value.children.values) + (value.listener.map { [$0] } ?? [])
            value.children.removeAll(); value.listener = nil
            return channels
        }
        for channel in channels { channel.close(promise: nil) }
    }
}

private final class ProtocolEntry: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    private let server: HttpServer
    private var bytes = ByteBufferAllocator().buffer(capacity: 1024)
    private var deadline: Scheduled<Void>?
    init(server: HttpServer) { self.server = server }
    func handlerAdded(context: ChannelHandlerContext) {
        let channel = context.channel
        deadline = context.eventLoop.scheduleTask(in: .seconds(15)) { channel.close(promise: nil) }
    }
    func handlerRemoved(context: ChannelHandlerContext) { deadline?.cancel(); deadline = nil }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var input = unwrapInboundIn(data)
        guard bytes.readableBytes + input.readableBytes <= 1_114_624 else { context.channel.close(promise: nil); return }
        bytes.writeBuffer(&input)
        let content = Data(bytes.readableBytesView)
        guard let end = content.range(of: Data("\r\n\r\n".utf8)) else {
            if content.count > 65_536 { context.channel.close(promise: nil) }
            return
        }
        guard end.upperBound <= 65_536, let header = String(data: content[..<end.lowerBound], encoding: .utf8) else {
            context.channel.close(promise: nil); return
        }
        do {
            let pipeline = context.pipeline.syncOperations
            if header.hasPrefix("SETUP ") {
                let lines = header.components(separatedBy: "\r\n")
                let requestLine = lines[0].split(separator: " ")
                guard requestLine.count == 3, requestLine[1] == "/projection" else { context.channel.close(promise: nil); return }
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { context.channel.close(promise: nil); return }
                    let key = String(line[..<colon]).lowercased()
                    guard headers[key] == nil else { context.channel.close(promise: nil); return }
                    headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                guard let session = headers["session"], !session.isEmpty, session.utf8.count <= 1024,
                      session.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else { context.channel.close(promise: nil); return }
                let request = HttpRequest(method: "SETUP", path: "/projection", headers: headers, body: [])
                guard case .nva(let configuration) = server.response(request) else { context.channel.close(promise: nil); return }
                pipeline.removeHandler(context: context, promise: nil)
                var response = context.channel.allocator.buffer(capacity: 256)
                response.writeString("NVA 200 OK\r\nSession: \(session)\r\nNvaVersion: 1\r\nConnection: Keep-Alive\r\nUUID: \(configuration.uuid)\r\nUser-Agent: Linux/3.0.0 UPnP/1.0 Platinum/1.0.5.13\r\n\r\n")
                context.channel.writeAndFlush(response, promise: nil)
                try pipeline.addHandler(NVAHandler(channel: context.channel, configuration: configuration))
                bytes.moveReaderIndex(forwardBy: end.upperBound)
            } else {
                pipeline.removeHandler(context: context, promise: nil)
                try pipeline.addHandler(HTTPResponseEncoder())
                try pipeline.addHandler(ByteToMessageHandler(HTTPRequestDecoder()))
                try pipeline.addHandler(HTTPHandler(server: server))
            }
            context.pipeline.fireChannelRead(bytes)
            bytes.clear()
        } catch { context.channel.close(promise: nil) }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.channel.close(promise: nil) }
}

private final class HTTPHandler: ChannelInboundHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart
    private let server: HttpServer
    private var head: HTTPRequestHead?
    private var body: [UInt8] = []
    private var deadline: Scheduled<Void>?
    init(server: HttpServer) { self.server = server }
    func handlerAdded(context: ChannelHandlerContext) {
        let channel = context.channel
        deadline = context.eventLoop.scheduleTask(in: .seconds(15)) { channel.close(promise: nil) }
    }
    func handlerRemoved(context: ChannelHandlerContext) { deadline?.cancel(); deadline = nil }
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let value): head = value; body.removeAll(keepingCapacity: true)
        case .body(let bytes):
            guard body.count + bytes.readableBytes <= 1_048_576 else { context.close(promise: nil); return }
            body.append(contentsOf: bytes.readableBytesView)
        case .end:
            guard let head else { context.close(promise: nil); return }
            var headers: [String: String] = [:]
            for (key, value) in head.headers { headers[key.lowercased()] = value }
            let response = server.response(HttpRequest(method: head.method.rawValue, path: head.uri, headers: headers, body: body))
            let data = response.data
            guard data.count <= 4_194_304, context.channel.isWritable else { context.close(promise: nil); return }
            let responseHead = HTTPResponseHead(version: head.version, status: response.status,
                headers: ["Content-Length": String(data.count), "Content-Type": response.contentType, "Connection": "close"])
            context.write(wrapOutboundOut(.head(responseHead)), promise: nil)
            var bytes = context.channel.allocator.buffer(capacity: data.count); bytes.writeBytes(data)
            context.write(wrapOutboundOut(.body(.byteBuffer(bytes))), promise: nil)
            let channel = context.channel
            context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in channel.close(promise: nil) }
            self.head = nil; body.removeAll()
        }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
}
