import Network
import SwiftUI
import UIKit

// Input images and a gated HTTP transport only; all comment rendering is production code.
@MainActor private final class CommentImageServer: ObservableObject {
    @Published var baseURL: URL?
    @Published var requests = [String: Int]()
    @Published var releases = [String: Int]()
    private let listener: NWListener
    private let queue = DispatchQueue(label: "CommentProbe.loopback")
    private var pending = [String: [NWConnection]]()
    private var released = Set<String>()
    private var connections = [NWConnection]()

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                if case .ready = state, let self, let port = listener.port {
                    baseURL = URL(string: "http://127.0.0.1:\(port.rawValue)/\(UUID().uuidString)/")
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in self?.accept(connection) }
        }
        listener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        receive(connection, accumulated: Data())
    }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                var request = accumulated
                request.append(data ?? Data())
                if let header = String(data: request, encoding: .utf8), header.contains("\r\n\r\n") {
                    let path = header.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let color = path.hasSuffix("red.png") ? "red" : "green"
                    requests[color, default: 0] += 1
                    if released.contains(color) { send(color, to: connection) }
                    else { pending[color, default: []].append(connection) }
                } else if error != nil || complete || request.count > 8192 {
                    connection.cancel()
                } else { receive(connection, accumulated: request) }
            }
        }
    }

    func release(_ color: String) {
        released.insert(color)
        releases[color, default: 0] += 1
        for connection in pending.removeValue(forKey: color) ?? [] { send(color, to: connection) }
    }

    private func send(_ color: String, to connection: NWConnection) {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36)).image { context in
            (color == "red" ? UIColor.red : UIColor.green).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 36, height: 36))
            UIColor.black.setFill()
            context.fill(CGRect(x: 12, y: 12, width: 12, height: 12))
        }.pngData()!
        var response = Data("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: \(image.count)\r\nConnection: close\r\n\r\n".utf8)
        response.append(image)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }

    func stop() {
        listener.cancel()
        connections.forEach { $0.cancel() }
        connections.removeAll()
        pending.removeAll()
    }
}

@MainActor private final class CommentProbeState: ObservableObject {
    @Published var showB = false
    @Published var diagnostics = "{}"
    let server: CommentImageServer

    init(server: CommentImageServer) { self.server = server }

    func reply(base: URL) -> Replys.Reply {
        let color = showB ? "green" : "red"
        let tag = showB ? "[GREEN]" : "[RED]"
        let message = showB ? "SHORT B \(tag) B END" :
            "LONG START \(tag)\n" + (1...10).map { "Line \($0) controlled full comment text." }.joined(separator: "\n") + "\nLONG END \(tag)"
        return Replys.Reply(member: .init(uname: showB ? "Author B" : "Author A", avatar: ""),
                           content: .init(message: message, pictures: nil,
                                          emote: [tag: .init(text: tag, url: base.appendingPathComponent("\(color).png").absoluteString)], jump_url: nil),
                           replies: nil, rpid: 1, parent: nil, like: 12, rcount: 3, ctime: 1_700_000_000)
    }
}

private struct CommentProbeScreen: View {
    @ObservedObject var state: CommentProbeState
    @ObservedObject var server: CommentImageServer
    @FocusState private var action: String?

    var body: some View {
        VStack(spacing: 24) {
            if let base = server.baseURL {
                // No .id: replacing data exercises the same production representable instance.
                CommentCard(reply: state.reply(base: base), focused: false, fullText: true)
                    .frame(width: 1600)
                CommentCard(reply: state.reply(base: base), focused: false)
                    .frame(width: 1600, height: 80)
                HStack(spacing: 40) {
                    control("Release red", id: "releaseRed") { server.release("red") }
                    control("Show B", id: "showB") { state.showB = true }
                    control("Release green", id: "releaseGreen") { server.release("green") }
                    control("Show A", id: "showA") { state.showB = false }
                }
                Text("Production comment diagnostics")
                    .accessibilityIdentifier("comment.probe.diagnostics")
                    .accessibilityValue(state.diagnostics)
            } else { Text("Starting loopback image server") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .task(id: server.baseURL) { if server.baseURL != nil { action = "releaseRed" } }
    }

    private func control(_ title: String, id: String, action callback: @escaping () -> Void) -> some View {
        Button(title, action: callback)
            .focused($action, equals: id)
            .accessibilityIdentifier("comment.probe.\(id)")
    }
}

@MainActor private final class CommentProbeController: UIViewController {
    private let state: CommentProbeState
    private var timer: Timer?
    private var host: UIHostingController<CommentProbeScreen>?

    init(server: CommentImageServer) {
        state = CommentProbeState(server: server)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: CommentProbeScreen(state: state, server: state.server))
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                                     host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                     host.view.topAnchor.constraint(equalTo: view.topAnchor),
                                     host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        host.didMove(toParent: self)
        self.host = host
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.inspect() }
        }
    }

    private func inspect() {
        func labels(_ view: UIView) -> [UILabel] {
            (view as? UILabel).map { [$0] } ?? [] + view.subviews.flatMap { labels($0) }
        }
        guard let host, let window = view.window else { return }
        let bodies = labels(host.view).filter { ($0.attributedText?.string ?? "").contains(state.showB ? "SHORT B" : "LONG START") }
        guard let full = bodies.first(where: { $0.numberOfLines == 0 }),
              let compact = bodies.first(where: { $0.numberOfLines == 1 }), let text = full.attributedText else { return }
        var count = 0
        var loaded = 0
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment {
                count += 1
                if attachment.image != nil { loaded += 1 }
            }
        }
        let rect = full.convert(full.bounds, to: window)
        let measured = full.sizeThatFits(CGSize(width: full.bounds.width, height: .greatestFiniteMagnitude))
        let snapshot: [String: Any] = ["id": String(describing: ObjectIdentifier(full)), "text": text.string,
                                     "x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height,
                                     "requiredHeight": ceil(measured.height), "compactLines": compact.numberOfLines,
                                     "compactHeight": compact.bounds.height, "attachments": count, "loaded": loaded,
                                     "redRequests": state.server.requests["red", default: 0],
                                     "greenRequests": state.server.requests["green", default: 0],
                                     "redReleases": state.server.releases["red", default: 0]]
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: .sortedKeys),
           let json = String(data: data, encoding: .utf8), state.diagnostics != json { state.diagnostics = json }
    }

    isolated deinit {
        timer?.invalidate()
        state.server.stop()
    }
}

@MainActor private final class CommentProbeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "CommentProbe", sessionRole: session.role)
        config.delegateClass = CommentProbeSceneDelegate.self
        return config
    }
}

@MainActor private final class CommentProbeSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        do {
            let server = try CommentImageServer()
            window.rootViewController = CommentProbeController(server: server)
        }
        catch { fatalError("Loopback server failed: \(error)") }
        window.overrideUserInterfaceStyle = .dark
        window.makeKeyAndVisible()
        self.window = window
    }
}

@main private struct CommentProbeEntry {
    @MainActor static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(CommentProbeAppDelegate.self))
    }
}
