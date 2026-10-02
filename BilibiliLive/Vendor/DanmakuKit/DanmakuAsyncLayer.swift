//
//  DanmakuAsyncLayer.swift
//  DanmakuKit
//
//  Created by Q YiZhong on 2020/8/16.
//

import UIKit
import Synchronization

final class Sentinel: Sendable {
    private let value = Mutex<Int32>(0)

    public func getValue() -> Int32 {
        value.withLock { $0 }
    }

    public func increase() {
        value.withLock { $0 &+= 1 }
    }
}

public typealias DanmakuDrawing = @Sendable (CGContext, CGSize, @Sendable () -> Bool) -> Void

@MainActor var pool: DanmakuQueuePool!

@MainActor
final class DanmakuAsyncLayer: CALayer {
    @MainActor private final class DisplayBridge {
        weak var layer: DanmakuAsyncLayer?
        nonisolated init() {}
        func display() {
            guard let layer else { return }
            layer.display(async: layer.displayAsync)
        }
    }
    private nonisolated let displayBridge = DisplayBridge()
    /// When true, it is drawn asynchronously and is ture by default.
    public var displayAsync = true

    public var willDisplay: (@MainActor (_ layer: DanmakuAsyncLayer) -> Void)?

    public var prepareDrawing: (@MainActor () -> DanmakuDrawing?)?

    public var didDisplay: (@MainActor (_ layer: DanmakuAsyncLayer, _ finished: Bool) -> Void)?

    private let sentinel = Sentinel()

    override init() {
        super.init()
        contentsScale = MainActor.assumeIsolated { UIScreen.main.scale }
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    deinit {
        sentinel.increase()
    }

    func bindDisplayBridge() {
        displayBridge.layer = self
    }

    nonisolated override func setNeedsDisplay() {
        // 1. Cancel the last drawing
        sentinel.increase()
        // 2. call super
        super.setNeedsDisplay()
    }

    nonisolated override func display() {
        // UIView-backed layer display is performed by UIKit on the main thread.
        let bridge = displayBridge
        MainActor.assumeIsolated { bridge.display() }
    }

    private func display(async: Bool) {
        willDisplay?(self)
        guard let drawing = prepareDrawing?() else {
            contents = nil
            didDisplay?(self, true)
            return
        }

        if async {
            let value = sentinel.getValue()
            let sentinel = sentinel
            let isCancelled: @Sendable () -> Bool = {
                value != sentinel.getValue()
            }
            let size = bounds.size
            let scale = contentsScale
            let opaque = isOpaque
            let backgroundColor = (opaque && self.backgroundColor != nil) ? self.backgroundColor : nil
            let complete: @MainActor @Sendable (UIImage?, Bool) -> Void = { [weak self] image, finished in
                guard let self else { return }
                if finished, !isCancelled() {
                    self.contents = image?.cgImage
                    self.didDisplay?(self, true)
                } else {
                    self.didDisplay?(self, false)
                }
            }
            pool.queue.async {
                guard !isCancelled() else { return }
                let format = UIGraphicsImageRendererFormat.preferred()
                format.opaque = opaque
                format.scale = scale
                let render = UIGraphicsImageRenderer(size: size, format: format)
                let image = render.image { rendererContext in
                    if opaque {
                        rendererContext.cgContext.saveGState()
                        if backgroundColor == nil || (backgroundColor?.alpha ?? 0) < 1 {
                            UIColor.white.setFill()
                            rendererContext.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
                        }
                        if let backgroundColor = backgroundColor {
                            UIColor(cgColor: backgroundColor).setFill()
                            rendererContext.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
                        }
                        rendererContext.cgContext.restoreGState()
                    }
                    drawing(rendererContext.cgContext, size, isCancelled)
                }
                if isCancelled() {
                    DispatchQueue.main.async {
                        complete(nil, false)
                    }
                    return
                }
                DispatchQueue.main.async {
                    complete(image, true)
                }
            }

        } else {
            sentinel.increase()
            let format = UIGraphicsImageRendererFormat.preferred()
            format.opaque = isOpaque
            format.scale = contentsScale
            let render = UIGraphicsImageRenderer(size: bounds.size, format: format)
            let image = render.image { rendererContext in
                drawing(rendererContext.cgContext, bounds.size, { false })
            }
            contents = image.cgImage
            didDisplay?(self, true)
        }
    }
}
