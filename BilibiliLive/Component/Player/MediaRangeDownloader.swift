//
//  MediaRangeDownloader.swift
//  BilibiliLive
//
//  会话级自适应多 CDN 并发 Range 下载器（PR2）。
//  职责：有界并发、子块切分、CDN 健康模型、慢请求竞速、严格校验、有序流式交付。
//  状态限定在当前媒体流/播放会话内，不跨视频持久化，不持有全局 CDN 排名。
//  ## [2026-12-30]
//  - Collect response bodies off the CDN actor while retaining bounded validation.
//

import Foundation

// MARK: - 全局并发预算（只管理资源数量，不持有 CDN 排名）

/// 所有活动媒体会话共享的总并发预算。
/// 只计数在途子请求数量，不记录任何 CDN 吞吐状态。
/// 许可与释放通过 BudgetPermit token 一一绑定：一次获取最多释放一次，
/// 未持许可的请求不得发送，避免绕过上限或重复释放破坏计数。
actor MediaDownloadBudget {
    static let shared = MediaDownloadBudget()

    /// 同时进行的全局请求上限（内部参数，实测调整）。
    private let globalMax = 12
    /// 同 host 上限（内部参数，实测调整）。
    private let perHostMax = 4

    /// 已发出的有效许可集合；释放时必须持有对应 token，否则忽略。
    private var outstanding = Set<BudgetPermit>()
    private var perHostActive = [String: Int]()

    /// 立即尝试获取许可；无槽位时返回 nil（由调用方有界等待后重试）。
    func tryAcquireNow(host: String) -> BudgetPermit? {
        guard outstanding.count < globalMax,
              (perHostActive[host] ?? 0) < perHostMax
        else { return nil }
        let permit = BudgetPermit(host: host)
        outstanding.insert(permit)
        perHostActive[host, default: 0] += 1
        return permit
    }

    /// 释放许可。同一 token 只生效一次；未知 token 直接忽略。
    func release(_ permit: BudgetPermit) {
        guard outstanding.remove(permit) != nil else { return }
        let host = permit.host
        if let current = perHostActive[host] {
            if current <= 1 {
                perHostActive[host] = nil
            } else {
                perHostActive[host] = current - 1
            }
        }
    }
}

/// 并发预算许可 token。一次获取、最多释放一次，不可伪造（仅预算 actor 可创建）。
struct BudgetPermit: Hashable, Sendable {
    /// 内部记账用的 host（URL host 小写形式）。
    let host: String
    private let id: UUID
    /// 仅 MediaDownloadBudget 可创建。
    fileprivate init(host: String) {
        self.host = host
        id = UUID()
    }
}

// MARK: - CDN 健康模型（当前媒体流内有效）

enum CDNErrorCategory: Sendable {
    case timeout
    case serverError(status: Int)
    case forbidden
    case notFound
    case rangeNotSatisfiable
    case tooManyRequests
    case truncated
    case mismatch
    case network(Error)
    case cancelled
}

struct CDNHostStats: Sendable {
    var successCount = 0
    var failureCount = 0
    var consecutiveFailures = 0
    var totalBytes: Int64 = 0
    var totalTransferTime: TimeInterval = 0
    var lastTTFB: TimeInterval?
    var isolatedUntil: Date?

    var estimatedMbps: Double? {
        guard totalTransferTime > 0, totalBytes > 0 else { return nil }
        return Double(totalBytes) * 8 / totalTransferTime / 1_000_000
    }

    var isIsolated: Bool {
        if let until = isolatedUntil {
            return Date() < until
        }
        return false
    }
}

// MARK: - 只读诊断快照

struct MediaRangeDiagnostics: Sendable {
    var transportMode: MediaTransportMode
    var activeHosts: Int
    /// 各 host 历史实测吞吐之和：多 host 并行时近似聚合上限，单 host 时即其实测值。
    /// 它是估计值，不是端到端实测的聚合吞吐，不得直接作为性能验收的吞吐结论。
    var estimatedAggregateMbps: Double
    var activeSubrequests: Int
    var failures: Int
    var retries: Int
    var deliveredBytes: Int64
    var extraBytes: Int64

    var redundancyRatio: Double {
        guard deliveredBytes > 0 else { return 0 }
        return Double(extraBytes) / Double(deliveredBytes)
    }
}

// MARK: - 有界异步数据通道

/// 单请求有序字节通道。满/空时只挂起 continuation，不阻塞线程、不轮询。
actor MediaBytePipe {
    enum PipeError: Error {
        case closed
        case invalidReadLength
    }

    private var buffer = Data()
    private let capacityBytes: Int
    private var closed = false
    private var failure: Error?
    private var readers = [UUID: CheckedContinuation<Void, Error>]()
    private var writers = [UUID: CheckedContinuation<Void, Error>]()

    init(capacityBytes: Int = 2 * 1024 * 1024) {
        self.capacityBytes = max(1, capacityBytes)
    }

    /// 异步写入。满时挂起直到消费者读取腾出空间；关闭/失败/取消时抛出。
    func write(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        var offset = 0
        while offset < data.count {
            try Task.checkCancellation()
            if let failure { throw failure }
            guard !closed else { throw PipeError.closed }
            if buffer.count == capacityBytes {
                try await wait(reading: false)
                continue
            }
            let take = min(data.count - offset, capacityBytes - buffer.count, 256 * 1024)
            let start = data.index(data.startIndex, offsetBy: offset)
            buffer.append(contentsOf: data[start..<data.index(start, offsetBy: take)])
            offset += take
            wake(reading: true)
        }
    }

    /// nil 仅表示正常 EOF；fail 会丢弃未交付字节并抛原始错误。
    func read(maxLength: Int) async throws -> Data? {
        guard maxLength > 0 else { throw PipeError.invalidReadLength }
        while true {
            try Task.checkCancellation()
            if let failure { throw failure }
            if !buffer.isEmpty { break }
            if closed { return nil }
            try await wait(reading: true)
        }
        let take = min(maxLength, buffer.count)
        let chunk = Data(buffer.prefix(take))
        buffer.removeFirst(take)
        wake(reading: false)
        return chunk
    }

    func close() {
        closed = true
        wake(reading: true)
        wake(reading: false)
    }

    func fail(_ error: Error) {
        if failure == nil { failure = error }
        buffer = Data()
        closed = true
        wake(reading: true)
        wake(reading: false)
    }

    private func wait(reading: Bool) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                if reading { readers[id] = continuation }
                else { writers[id] = continuation }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id, reading: reading) }
        }
    }

    private func cancelWaiter(_ id: UUID, reading: Bool) {
        let continuation = reading ? readers.removeValue(forKey: id) : writers.removeValue(forKey: id)
        continuation?.resume(throwing: CancellationError())
    }

    private func wake(reading: Bool) {
        let pending = reading ? readers : writers
        if reading { readers.removeAll() }
        else { writers.removeAll() }
        for continuation in pending.values { continuation.resume() }
    }
}

/// Stream 的 closure 拥有此状态；释放或取消即取消生产者，不形成 Task 自引用。
private final class MediaRangeBody: Sendable {
    let pipe = MediaBytePipe()
    let producer: Task<Void, Never>

    init(downloader: MediaRangeDownloader, range: MediaByteRange) {
        let pipe = pipe
        producer = Task { await downloader.stream(range: range, to: pipe) }
    }

    deinit { producer.cancel() }

    func next() async throws -> Data? {
        try await withTaskCancellationHandler {
            do {
                let chunk = try await pipe.read(maxLength: 256 * 1024)
                if chunk == nil { await producer.value }
                return chunk
            } catch {
                producer.cancel()
                await producer.value
                throw error
            }
        } onCancel: {
            producer.cancel()
        }
    }
}

/// 每次只持有一个窗口；父 Range 再大也不会展开或缓存其余窗口。
private actor SequentialMediaRangeBody {
    static let windowBytes: Int64 = 16 * 1024 * 1024
    private let downloader: MediaRangeDownloader
    private let range: MediaByteRange
    private var nextStart: Int64?
    private var current: MediaRangeBody?

    init(downloader: MediaRangeDownloader, range: MediaByteRange) {
        self.downloader = downloader
        self.range = range
        nextStart = range.start
    }

    func next() async throws -> Data? {
        do {
            while true {
                try Task.checkCancellation()
                if current == nil {
                    guard let start = nextStart else { return nil }
                    let end = start + min(Self.windowBytes - 1, range.end - start)
                    let window = try MediaByteRange(start: start, end: end)
                    nextStart = end == range.end ? nil : end + 1
                    current = MediaRangeBody(downloader: downloader, range: window)
                }
                if let chunk = try await current?.next() { return chunk }
                current = nil
            }
        } catch {
            current = nil
            nextStart = nil
            throw error
        }
    }
}

/// 重定向不能悄悄绕过候选 host 的预算和等价性校验。
private final class MediaRangeRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

private struct MediaCDNCandidate: Sendable {
    let url: URL
    let host: String
    var identity: String { url.absoluteString }
}

// MARK: - 下载器

/// 单个播放会话拥有的 actor。
/// 播放器不需要知道一个 Range 被拆成几个下载任务。
actor MediaRangeDownloader {
    // 内部自适应参数（初始建议值，非最优声明，实测调整）。
    private let subrangeTargetBytes: Int64 = 512 * 1024 // 256KiB–1MiB 区间内
    private let subrangeMaxBytes: Int64 = 1 * 1024 * 1024
    private let subrangeMinBytes: Int64 = 256 * 1024
    private let maxConcurrentPerMedia = 4
    private let maxBufferedBytes: Int64 = 4 * 1024 * 1024
    private let maxRetriesPerSubrange = 2
    private let hedgingDelayNanoseconds: UInt64 = 1_000_000_000 // 1s
    private let singleRequestMemoryCap = SequentialMediaRangeBody.windowBytes
    /// 跨 CDN 等价性采样长度：候选 URL 首次参与拼接前，与参照源比对该字节数。
    /// 并发首次验证可能重复采样，但均受全局预算限制且随请求取消。
    private let equivalenceSampleBytes: Int64 = 32 * 1024

    private let candidates: [MediaCDNCandidate]
    private var preferredCandidateID: String?
    private let referer: String
    private let userAgent: String
    private let mode: MediaTransportMode

    private var hostStats = [String: CDNHostStats]()
    private var knownTotalLength: Int64?
    private var deliveredBytes: Int64 = 0
    private var extraBytes: Int64 = 0
    private var failureCount = 0
    private var retryCount = 0
    private var hedgedCount = 0
    private var activeSubrequests = 0
    /// 当前实际在途的子请求按 host 计数（诊断用，与累计统计 hostStats.keys 区分）。
    private var activeHostCounts = [String: Int]()
    /// AIMD 自适应并发上限：成功且无竞速/失败时 +1，失败时减半；
    /// 范围 [1, maxConcurrentPerMedia]，初始 2。仅调节并发数，不共享 CDN 排名。
    private var adaptiveConcurrency = 2
    /// 已通过跨 CDN 等价性采样的完整 URL（本媒体流内有效）。未采样候选的字节
    /// 不得参与拼接，防止不同版本内容混入同一 Range 解码。
    private var equivalenceVerifiedCandidates = Set<String>()
    /// SIDX 锚点：播放列表生成时从 sidx 探测 URL 取回的 (索引区间, 原始字节)，
    /// 作为等价性验证的可信参照（免去第二路采样）。缺失时退化为双边采样。
    private var trustAnchor: (range: MediaByteRange, bytes: Data)?

    private var session: URLSession?
    private var cancelled = false
    private var activePipes = [UUID: MediaBytePipe]()

    init(candidates: [String], referer: String, userAgent: String = Keys.userAgent, mode: MediaTransportMode = .accelerated) {
        var seen = Set<String>()
        self.candidates = candidates.compactMap {
            guard let url = Self.candidateURL($0), let host = url.host?.lowercased(),
                  seen.insert(url.absoluteString).inserted else { return nil }
            return MediaCDNCandidate(url: url, host: host)
        }
        self.referer = referer
        self.userAgent = userAgent
        self.mode = mode
    }

    deinit {
        session?.invalidateAndCancel()
    }

    // MARK: 对外接口

    /// 任意有界 Range 逐窗口拉取，无 yield 队列；首次 next 前不启动下载。
    /// 消费取消或释放 stream 会释放当前窗口并取消其生产者。
    nonisolated func responseBody(range: MediaByteRange) -> AsyncThrowingStream<Data, Error> {
        let body = SequentialMediaRangeBody(downloader: self, range: range)
        return AsyncThrowingStream(unfolding: { try await body.next() })
    }

    /// 播放会话终止后不可复用；唤醒背压等待并取消所有在途网络请求。
    func cancel() async {
        cancelled = true
        session?.invalidateAndCancel()
        let pipes = Array(activePipes.values)
        for pipe in pipes { await pipe.fail(CancellationError()) }
    }

    /// 单个 ≤16MiB 窗口：按顺序向 pipe 交付已验证字节，完成后 close，失败时 fail。
    /// 同一个请求最多交付一次，每次交付严格递增。
    func stream(range: MediaByteRange, to pipe: MediaBytePipe) async {
        let id = UUID()
        activePipes[id] = pipe
        defer { activePipes[id] = nil }
        do {
            try Task.checkCancellation()
            guard !cancelled else { throw CancellationError() }
            guard !candidates.isEmpty else {
                await pipe.fail(MediaRangeError.invalidURL)
                return
            }
            guard range.length <= singleRequestMemoryCap else {
                // responseBody 负责切窗；直接调用此底层接口时同样不能无界展开。
                await pipe.fail(MediaRangeError.resourceTooLarge)
                return
            }
            let subranges = split(range: range)
            if subranges.count == 1 {
                await streamSingle(range: range, to: pipe)
                return
            }
            await streamConcurrent(parentRange: range, subranges: subranges, to: pipe)
        } catch is CancellationError {
            await pipe.fail(CancellationError())
        } catch {
            await pipe.fail(error)
        }
    }

    /// 一次性获取（供测试与小请求复用）。内部复用流式链路收集，避免两套校验。
    func fetch(range: MediaByteRange) async throws -> Data {
        try Task.checkCancellation()
        guard range.length <= singleRequestMemoryCap else { throw MediaRangeError.resourceTooLarge }
        var result = Data()
        result.reserveCapacity(Int(min(range.length, singleRequestMemoryCap)))
        for try await chunk in responseBody(range: range) {
            result.append(chunk)
        }
        guard Int64(result.count) == range.length else {
            throw MediaRangeError.truncated
        }
        return result
    }

    func diagnostics() -> MediaRangeDiagnostics {
        // activeHosts 必须是当前实际在途的 host 数，而非累计出现过的 host 数。
        let activeHosts = activeHostCounts.count
        // 有效总吞吐按各 host 实测吞吐求和：多 host 并行时体现聚合，
        // 单 host 串行时退化为该 host 的实测值。累计字节/累计时间之比会低估并行吞吐。
        let mbps = hostStats.values.compactMap(\.estimatedMbps).reduce(0, +)
        return MediaRangeDiagnostics(
            transportMode: mode,
            activeHosts: activeHosts,
            estimatedAggregateMbps: mbps,
            activeSubrequests: activeSubrequests,
            failures: failureCount,
            retries: retryCount,
            deliveredBytes: deliveredBytes,
            extraBytes: extraBytes
        )
    }

    /// 设置 SIDX 信任锚点（播放列表生成时调用，幂等覆盖同一值）。
    /// 锚点仅用于等价性验证的参照，不参与媒体数据交付。
    func setTrustAnchor(range: MediaByteRange, bytes: Data) {
        if trustAnchor == nil, range.length <= subrangeMaxBytes, Int64(bytes.count) == range.length {
            trustAnchor = (range, bytes)
        }
    }

    func updateKnownTotal(_ total: Int64?) {
        if let total, total > 0 {
            if let known = knownTotalLength, known != total {
                // 总长不一致：不覆盖，由调用方按 mismatch 处理
                return
            }
            knownTotalLength = total
        }
    }

    // MARK: 切分

    func split(range: MediaByteRange) -> [MediaByteRange] {
        if range.length <= subrangeMinBytes {
            return [range]
        }
        var result = [MediaByteRange]()
        var cursor = range.start
        // 目标 512KiB，大请求分块，小请求不强拆
        let chunk: Int64 = min(max(subrangeTargetBytes, range.length / Int64(maxConcurrentPerMedia)), subrangeMaxBytes)
        while cursor <= range.end {
            let end = cursor + min(chunk - 1, range.end - cursor)
            // 避免产生过小的尾块：剩余不足 min 则并入当前块
            let remaining = range.end - end
            if remaining > 0, remaining < subrangeMinBytes, range.end - cursor < subrangeMaxBytes {
                if let merged = try? MediaByteRange(start: cursor, end: range.end) {
                    result.append(merged)
                }
                break
            }
            if let piece = try? MediaByteRange(start: cursor, end: end) {
                result.append(piece)
            }
            if end == range.end { break }
            cursor = end + 1
        }
        return result.isEmpty ? [range] : result
    }

    // MARK: 单路（proxy 测试模式）

    private func streamSingle(range: MediaByteRange, to pipe: MediaBytePipe) async {
        do {
            let data = try await fetchSubrangeWithHedging(range, allowHedging: false)
            try await pipe.write(data)
            deliveredBytes += Int64(data.count)
            await pipe.close()
        } catch is CancellationError {
            await pipe.fail(CancellationError())
        } catch {
            await pipe.fail(error)
        }
    }

    // MARK: 并发流式

    //
    //  单一 TaskGroup 协调器：子区间下载工作以内联子任务形式运行，
    //  group.next() 即真正的 first-completion 通知。选出首个完成即交付或继续，
    //  落选者在 cancelAll 后因工作内联、可取消而迅速退出——不存在只取消
    //  Task.value 等待者、底层下载继续跑的情况。

    private func streamConcurrent(parentRange: MediaByteRange, subranges: [MediaByteRange], to pipe: MediaBytePipe) async {
        // 有序交付状态（仅本请求内有效）
        var pending = [Int: Data]()
        var pendingBytes: Int64 = 0
        var nextToDeliver = 0
        var nextToStart = 0
        // 本次 stream 的 outcome 快照（AIMD 用）：开始前记录，结束后比较
        let failuresBefore = failureCount
        let hedgesBefore = hedgedCount

        // 子区间初始分配按完整 URL 轮转，不丢弃同 host 的备用地址。
        // AIMD 当前上限快照（本请求内固定，避免中途抖动）
        let concurrencyLimit = mode == .proxy ? 1 : max(1, min(maxConcurrentPerMedia, adaptiveConcurrency))
        // 本请求的独立在途计数：同一下载器可同时服务多个 Range 请求，
        // 调度槽位必须按请求隔离；共享的 activeSubrequests 仅作诊断，
        // 跨请求的真实网络并发上限由 MediaDownloadBudget 负责。
        var inFlight = 0
        do {
            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                while nextToDeliver < subranges.count {
                    if Task.isCancelled {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    // 优先交付已就绪的最早分块（播放截止时间优先）
                    if let ready = pending[nextToDeliver] {
                        do {
                            try await pipe.write(ready)
                        } catch {
                            group.cancelAll()
                            throw error
                        }
                        deliveredBytes += Int64(ready.count)
                        pendingBytes -= Int64(ready.count)
                        pending[nextToDeliver] = nil
                        nextToDeliver += 1
                        continue
                    }
                    // 按本请求的独立计数补充在途任务（背压：已完成未交付超限则暂停）
                    while nextToStart < subranges.count,
                          inFlight < concurrencyLimit,
                          pendingBytes < maxBufferedBytes
                    {
                        let index = nextToStart
                        let sub = subranges[index]
                        let candidates = candidatesForSubrange(index)
                        nextToStart += 1
                        inFlight += 1
                        group.addTask {
                            let data = try await self.fetchSubrangeWithHedging(sub, allowHedging: self.mode == .accelerated, candidateURLs: candidates)
                            return (index, data)
                        }
                    }
                    // first-completion：工作内联，取消即作用于下载本身。
                    // next() 返回即同步扣减本请求计数，不经延迟的 Task 跳转，
                    // 调度器看到的槽位永远是最新的。
                    guard let (index, data) = try await group.next() else {
                        throw MediaRangeError.truncated
                    }
                    inFlight -= 1
                    // 长度校验：必须是请求子区间的准确长度
                    guard Int64(data.count) == subranges[index].length else {
                        group.cancelAll()
                        failureCount += 1
                        throw MediaRangeError.truncated
                    }
                    pending[index] = data
                    pendingBytes += Int64(data.count)
                }
            }
            // 完整覆盖校验
            guard nextToDeliver == subranges.count else {
                await pipe.fail(MediaRangeError.truncated)
                adjustConcurrencyAfterStream(failuresBefore: failuresBefore, hedgesBefore: hedgesBefore, succeeded: false)
                return
            }
            adjustConcurrencyAfterStream(failuresBefore: failuresBefore, hedgesBefore: hedgesBefore, succeeded: true)
            await pipe.close()
        } catch is CancellationError {
            adjustConcurrencyAfterStream(failuresBefore: failuresBefore, hedgesBefore: hedgesBefore, succeeded: false)
            await pipe.fail(CancellationError())
        } catch {
            // 失败计数已在成因处恰好记一次（recordFailure/isolateCandidates/等价性验证），
            // 此处不再重复累加，保证诊断诚实；取消与预算耗尽本就不计入 CDN 失败。
            adjustConcurrencyAfterStream(failuresBefore: failuresBefore, hedgesBefore: hedgesBefore, succeeded: false)
            await pipe.fail(error)
        }
    }

    /// 加速模式按完整 URL 轮转；proxy 保持一个首选来源，但仍允许失败换 URL。
    private func candidatesForSubrange(_ index: Int) -> [MediaCDNCandidate] {
        let base = orderedCandidates()
        guard mode == .accelerated, base.count > 1 else { return base }
        let r = index % base.count
        return Array(base[r...] + base[..<r])
    }

    /// AIMD：干净成功（无新增失败、无竞速）则 +1 试探；失败则减半。
    /// 缓冲背压（pendingBytes 上限暂停新任务）独立于该调节，始终生效。
    private func adjustConcurrencyAfterStream(failuresBefore: Int, hedgesBefore: Int, succeeded: Bool) {
        if succeeded, failureCount == failuresBefore, hedgedCount == hedgesBefore {
            adaptiveConcurrency = min(maxConcurrentPerMedia, adaptiveConcurrency + 1)
        } else if !succeeded {
            adaptiveConcurrency = max(1, adaptiveConcurrency / 2)
        }
        // 成功但发生过竞速/失败：保持当前上限不变
    }

    // MARK: 子区间获取（含竞速与重试）

    //
    //  单一 TaskGroup 协调器：主路与备路的下载工作以内联子任务运行，
    //  group.next() 即真正的 first-completion 通知。胜者选出后 cancelAll
    //  直接取消落选者的下载工作（fetch 内各处检查取消并使用可取消的
    //  URLSession 异步接口），不存在只取消 Task.value 等待者的情况。

    private enum HedgeLane: Sendable {
        case primary
        case secondary
    }

    private enum HedgeOutcome: Sendable {
        case data(lane: HedgeLane, data: Data, candidate: MediaCDNCandidate)
        case failed(lane: HedgeLane)
        case hedgeTimer
        case compareTimer
    }

    /// 跨 Task 传递子任务的原始错误（TaskGroup 元素须 Sendable，Error 不是）。
    /// 每个 hedging 操作独占一个 box，不存在并发操作间的串扰。
    private final class HedgeErrorBox: @unchecked Sendable {
        private let lock = NSLock()
        private var errors = [HedgeLane: Error]()
        func set(_ error: Error, for lane: HedgeLane) {
            lock.lock()
            errors[lane] = error
            lock.unlock()
        }

        func error(for lane: HedgeLane) -> Error? {
            lock.lock()
            defer { lock.unlock() }
            return errors[lane]
        }
    }

    private func fetchSubrangeWithHedging(
        _ subrange: MediaByteRange,
        allowHedging: Bool,
        candidateURLs: [MediaCDNCandidate]? = nil
    ) async throws -> Data {
        try Task.checkCancellation()
        // candidateURLs 由调用方按轮转/统计排好序，原样采用，不再二次排序，
        // 保证初始分配即分散；nil 时回退到当前统计排序。
        let candidates = candidateURLs ?? orderedCandidates()
        guard !candidates.isEmpty else { throw MediaRangeError.unsatisfiable(total: knownTotalLength) }
        if !allowHedging || candidates.count == 1 || subrange.length < subrangeMinBytes {
            let (data, candidate) = try await fetchSubrangeWithRetry(subrange, candidates: candidates)
            try await ensureCandidateVerified(candidate, candidates: candidates)
            return data
        }
        // Slow-Request Hedging：主请求慢时在另一 CDN 启动竞争。
        // 触发考虑 TTFB、已接收字节/吞吐、剩余字节与播放紧迫度（此处用固定 1s 延迟
        // + 剩余长度门限近似；首字节与吞吐在 fetchAttempt 内实测并记入统计）。
        let alternate = alternateCandidates(excludingFirstOf: candidates)
        let errorBox = HedgeErrorBox()
        return try await withThrowingTaskGroup(of: HedgeOutcome.self) { group in
            group.addTask {
                do {
                    let (data, candidate) = try await self.fetchSubrangeWithRetry(subrange, candidates: candidates)
                    return .data(lane: .primary, data: data, candidate: candidate)
                } catch is CancellationError {
                    // 外部取消或组取消：向上传播，保证及时退出；
                    // 计时哨兵不走此路径（sleep 封装在独立子任务内）。
                    if Task.isCancelled { throw CancellationError() }
                    errorBox.set(CancellationError(), for: .primary)
                    return .failed(lane: .primary)
                } catch {
                    errorBox.set(error, for: .primary)
                    return .failed(lane: .primary)
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(nanoseconds: self.hedgingDelayNanoseconds)
                    return .hedgeTimer
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    // 极少见：sleep 非取消失败，视为计时到期处理
                    return .hedgeTimer
                }
            }
            var secondaryStarted = false
            var primaryFailed = false
            var secondaryFailed = false
            var winnerLane: HedgeLane?
            var winnerData: Data?
            var winnerCandidate: MediaCDNCandidate?
            while let outcome = try await group.next() {
                switch outcome {
                case let .data(lane, data, candidate):
                    if winnerData == nil {
                        winnerLane = lane
                        winnerData = data
                        winnerCandidate = candidate
                        if secondaryStarted {
                            // 备路已启动：给落选者短宽限以完成并做字节级比较
                            group.addTask {
                                do {
                                    try await Task.sleep(nanoseconds: 100_000_000)
                                    return .compareTimer
                                } catch {
                                    if Task.isCancelled { throw CancellationError() }
                                    return .compareTimer
                                }
                            }
                        } else {
                            // 备路尚未启动：先停计时器，再过等价性门控后交付
                            group.cancelAll()
                            try await ensureCandidateVerified(candidate, candidates: candidates)
                            return data
                        }
                    } else {
                        // 落选者在宽限内完成：必须来自另一 lane，与胜者逐字节比较
                        if lane == winnerLane {
                            group.cancelAll()
                            try await ensureCandidateVerified(winnerCandidate!, candidates: candidates)
                            return winnerData!
                        }
                        if data != winnerData {
                            isolateCandidates(candidates, reason: "overlap-mismatch")
                            throw MediaRangeError.mismatch
                        }
                        addExtra(Int64(data.count))
                        group.cancelAll()
                        try await ensureCandidateVerified(winnerCandidate!, candidates: candidates)
                        return winnerData!
                    }
                case let .failed(lane):
                    if winnerData != nil {
                        // 胜者已定，落选者失败可忽略
                        group.cancelAll()
                        try await ensureCandidateVerified(winnerCandidate!, candidates: candidates)
                        return winnerData!
                    }
                    if lane == .primary {
                        primaryFailed = true
                    } else {
                        secondaryFailed = true
                    }
                    if !secondaryStarted {
                        // 主路在备路启动前即失败：重试已在 fetchSubrangeWithRetry 内耗尽，
                        // 直接传播原始错误，不等待计时器
                        group.cancelAll()
                        throw errorBox.error(for: lane) ?? MediaRangeError.truncated
                    }
                    if primaryFailed, secondaryFailed {
                        group.cancelAll()
                        throw errorBox.error(for: .primary) ?? MediaRangeError.truncated
                    }
                // 另一路仍在跑，继续等待
                case .hedgeTimer:
                    if winnerData != nil {
                        continue
                    }
                    if !secondaryStarted {
                        secondaryStarted = true
                        retryCount += 1
                        hedgedCount += 1
                        // 第二路：排除首选 host，优先不同 host
                        group.addTask {
                            do {
                                let (data, candidate) = try await self.fetchSubrangeWithRetry(subrange, candidates: alternate)
                                return .data(lane: .secondary, data: data, candidate: candidate)
                            } catch is CancellationError {
                                if Task.isCancelled { throw CancellationError() }
                                errorBox.set(CancellationError(), for: .secondary)
                                return .failed(lane: .secondary)
                            } catch {
                                errorBox.set(error, for: .secondary)
                                return .failed(lane: .secondary)
                            }
                        }
                    }
                case .compareTimer:
                    // 比较宽限到期：落选者未完成，门控胜者后交付
                    // （落选者被 cancelAll 中止，已传输的部分字节已在其中止路径计入 extra）
                    group.cancelAll()
                    if let winnerData, let winnerCandidate {
                        try await ensureCandidateVerified(winnerCandidate, candidates: candidates)
                        return winnerData
                    }
                    continue
                }
            }
            // 组耗尽仍无结果（理论不可达）：按失败处理；若意外持有胜者仍需过门控
            if let winnerData, let winnerCandidate {
                try await ensureCandidateVerified(winnerCandidate, candidates: candidates)
                return winnerData
            }
            throw errorBox.error(for: .primary) ?? MediaRangeError.truncated
        }
    }

    private func fetchSubrangeWithRetry(_ subrange: MediaByteRange, candidates: [MediaCDNCandidate]) async throws -> (data: Data, candidate: MediaCDNCandidate) {
        var lastError: Error = MediaRangeError.unsatisfiable(total: knownTotalLength)
        let attempts = min(candidates.count, maxRetriesPerSubrange + 1)
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            guard !cancelled else { throw CancellationError() }
            if attempt > 0 { retryCount += 1 }
            let candidate = candidates[attempt]
            do {
                let data = try await fetchAttempt(subrange: subrange, candidate: candidate)
                preferredCandidateID = candidate.identity
                return (data, candidate)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                // 取消不计入 CDN 健康失败（由上层区分）
                continue
            }
        }
        throw lastError
    }

    /// 完整 URL 独立验证；同 host 的另一端口、路径或签名不能继承验证结论。
    private func ensureCandidateVerified(_ candidate: MediaCDNCandidate, candidates: [MediaCDNCandidate]) async throws {
        guard mode == .accelerated, trustAnchor != nil || candidates.count > 1 else { return }
        if equivalenceVerifiedCandidates.contains(candidate.identity) { return }
        try await verifyCandidateEquivalence(candidate, candidates: candidates)
    }

    /// 小范围重叠采样：候选 URL 的字节在首次参与拼接前必须先证明与同资源
    /// 其他来源一致。验证源优先使用 SIDX 锚点（播放列表生成时已从 sidx 探测
    /// URL 取回的索引字节，无需第二次网络往返）；无锚点时退化为与参照源的
    /// 双边采样（已验证者优先，否则为第一个其他候选）。
    /// - 通过：记为已验证，采样流量计入 extra（与后续整取重叠/纯开销）。
    /// - 锚点或双边冲突：无法确定正确来源，
    ///   按 mismatch 终止（不隔离任何一方，由播放器级恢复回退直连）；
    ///   失败计数恰好记一次。
    /// - 参照源取样失败：结论不定，拒绝未验证字节。
    /// - 候选 URL 自身取样失败：直接透出，由播放器级恢复处理。
    private func verifyCandidateEquivalence(_ candidate: MediaCDNCandidate, candidates: [MediaCDNCandidate]) async throws {
        try Task.checkCancellation()
        if let anchor = trustAnchor {
            let sample = try await fetchAttempt(subrange: anchor.range, candidate: candidate)
            addExtra(Int64(sample.count))
            if sample == anchor.bytes {
                equivalenceVerifiedCandidates.insert(candidate.identity)
                return
            }
            // SIDX 定义后续分块边界，不能用另一个资源的共同样本替换可信锚点。
            failureCount += 1
            throw MediaRangeError.mismatch
        }
        // 文件小于 32KiB 时缩短样本，不以 416 为由跳过验证。
        let sampleEnd = min(equivalenceSampleBytes, knownTotalLength ?? equivalenceSampleBytes) - 1
        let sampleRange = try MediaByteRange(start: 0, end: sampleEnd)
        let reference = candidates.first(where: { $0.identity != candidate.identity && equivalenceVerifiedCandidates.contains($0.identity) })
            ?? candidates.first(where: { $0.identity != candidate.identity })
        guard let reference else { throw MediaRangeError.invalidURL }
        let hostSample = try await fetchAttempt(subrange: sampleRange, candidate: candidate)
        addExtra(Int64(hostSample.count))
        // 再取参照样本：失败则拒绝交付，不能未经证明参与拼接。
        let refSample = try await fetchAttempt(subrange: sampleRange, candidate: reference)
        // 两份样本均为已验证的 206 准确字节，此时比较才有意义
        addExtra(Int64(refSample.count))
        guard hostSample == refSample else {
            failureCount += 1
            throw MediaRangeError.mismatch
        }
        equivalenceVerifiedCandidates.insert(candidate.identity)
        equivalenceVerifiedCandidates.insert(reference.identity)
    }

    private func orderedCandidates() -> [MediaCDNCandidate] {
        // 隔离中的 host 沉底；其余按实测吞吐降序，TTFB 小者优先
        return candidates.sorted { a, b in
            if mode == .proxy {
                let aPreferred = a.identity == preferredCandidateID
                let bPreferred = b.identity == preferredCandidateID
                if aPreferred != bPreferred { return aPreferred }
            }
            let sa = hostStats[a.host]
            let sb = hostStats[b.host]
            let aIso = sa?.isIsolated ?? false
            let bIso = sb?.isIsolated ?? false
            if aIso != bIso { return !aIso }
            let aMbps = sa?.estimatedMbps ?? -1
            let bMbps = sb?.estimatedMbps ?? -1
            if aMbps != bMbps { return aMbps > bMbps }
            let aTTFB = sa?.lastTTFB ?? .greatestFiniteMagnitude
            let bTTFB = sb?.lastTTFB ?? .greatestFiniteMagnitude
            return aTTFB < bTTFB
        }
    }

    private func alternateCandidates(excludingFirstOf candidates: [MediaCDNCandidate]) -> [MediaCDNCandidate] {
        guard candidates.count > 1, let first = candidates.first else { return candidates }
        let rest = candidates.dropFirst()
        return rest.filter { $0.host != first.host } + rest.filter { $0.host == first.host } + [first]
    }

    private nonisolated static func candidateURL(_ value: String) -> URL? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.fragment == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              let url = components.url else { return nil }
        return url
    }

    private func isolateCandidates(_ candidates: [MediaCDNCandidate], reason: String) {
        let until = Date().addingTimeInterval(30)
        for host in Set(candidates.map(\.host)) {
            var stats = hostStats[host] ?? CDNHostStats()
            stats.isolatedUntil = until
            stats.consecutiveFailures += 1
            stats.failureCount += 1
            hostStats[host] = stats
        }
        failureCount += 1
        _ = reason
    }

    private func addExtra(_ bytes: Int64) {
        extraBytes += bytes
    }

    // MARK: 单次尝试（含严格校验）

    private func fetchAttempt(subrange: MediaByteRange, candidate: MediaCDNCandidate) async throws -> Data {
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        guard subrange.length <= subrangeMaxBytes else { throw MediaRangeError.resourceTooLarge }
        let url = candidate.url
        let host = candidate.host
        // 全局预算：许可 token 一一绑定，成功/失败路径均 await 释放一次。
        // 有界等待超时直接抛 budgetExhausted，绝不无许可发送。
        let permit: BudgetPermit
        if let acquired = await MediaDownloadBudget.shared.tryAcquireNow(host: host) {
            permit = acquired
        } else {
            permit = try await waitForBudget(host: host)
        }
        // 诊断用实际在途 host 计数（与累计统计区分），退出时配对扣减
        activeHostCounts[host, default: 0] += 1
        activeSubrequests += 1
        defer {
            activeSubrequests -= 1
            if let current = self.activeHostCounts[host] {
                self.activeHostCounts[host] = current > 1 ? current - 1 : nil
            }
        }
        do {
            let data = try await fetchPermitted(subrange: subrange, url: url, host: host)
            await MediaDownloadBudget.shared.release(permit)
            return data
        } catch {
            await MediaDownloadBudget.shared.release(permit)
            throw error
        }
    }

    private func fetchPermitted(subrange: MediaByteRange, url: URL, host: String) async throws -> Data {
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
        let session = ensureSession()
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=\(subrange.start)-\(subrange.end)", forHTTPHeaderField: "Range")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.timeoutInterval = 15

        let startDate = Date()
        let (asyncBytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (asyncBytes, response) = try await session.bytes(for: request, delegate: MediaRangeRedirectPolicy())
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            recordFailure(host: host, category: classify(error: error, status: nil))
            throw error
        }
        // 头校验拒绝、超长、截断等所有退出路径都取消真实 URLSession task。
        defer { asyncBytes.task.cancel() }
        // TTFB：首字节（响应头）到达耗时
        let ttfb = Date().timeIntervalSince(startDate)
        guard let http = response as? HTTPURLResponse else {
            recordFailure(host: host, category: .network(NSError(domain: "cdn", code: -1)))
            throw MediaRangeError.upstream(status: -1)
        }
        // 取消不计入失败：调用方已取消时直接退出
        if Task.isCancelled || cancelled {
            throw CancellationError()
        }
        guard http.statusCode == 206 else {
            recordFailure(host: host, category: classify(error: nil, status: http.statusCode))
            if http.statusCode == 403 || http.statusCode == 404 || http.statusCode == 416 {
                // 403/404/416 分类，避免无限重复同一无效候选
                isolateSingle(host: host)
            }
            throw MediaRangeError.upstream(status: http.statusCode)
        }
        // Content-Range 校验
        guard let contentRangeValue = http.value(forHTTPHeaderField: "Content-Range"),
              let parsed = MediaRangeParsing.parseContentRange(contentRangeValue)
        else {
            // 200 或缺失 Content-Range：拒绝不正确响应，不交付
            recordFailure(host: host, category: .mismatch)
            throw MediaRangeError.mismatch
        }
        guard parsed.range == subrange else {
            recordFailure(host: host, category: .mismatch)
            isolateSingle(host: host)
            throw MediaRangeError.mismatch
        }
        if let total = parsed.total {
            if let known = knownTotalLength, known != total {
                recordFailure(host: host, category: .mismatch)
                isolateSingle(host: host)
                throw MediaRangeError.mismatch
            }
            // 区间不得超出总长
            if subrange.end >= total {
                recordFailure(host: host, category: .mismatch)
                throw MediaRangeError.unsatisfiable(total: total)
            }
        }
        if let encoding = http.value(forHTTPHeaderField: "Content-Encoding"),
           encoding.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "identity" {
            recordFailure(host: host, category: .mismatch)
            throw MediaRangeError.mismatch
        }
        if let length = http.value(forHTTPHeaderField: "Content-Length"),
           MediaRangeParsing.parseNonNegativeInt64(length.trimmingCharacters(in: .whitespaces)) != subrange.length {
            recordFailure(host: host, category: .mismatch)
            throw MediaRangeError.mismatch
        }
        let data: Data
        do {
            data = try await Self.readBody(asyncBytes, length: subrange.length)
        } catch let failure as BodyReadFailure {
            addExtra(failure.received)
            if Task.isCancelled || cancelled || failure.cancelled { throw CancellationError() }
            if failure.mismatch {
                recordFailure(host: host, category: .mismatch)
                throw MediaRangeError.mismatch
            }
            recordFailure(host: host, category: .truncated)
            throw MediaRangeError.truncated
        }
        if Task.isCancelled || cancelled {
            addExtra(Int64(data.count))
            throw CancellationError()
        }
        // 实际数据长度校验
        guard Int64(data.count) == subrange.length else {
            addExtra(Int64(data.count))
            recordFailure(host: host, category: .truncated)
            throw MediaRangeError.truncated
        }
        // actor 在读 body 时可重入；必须在交付前再次确认 total 没有被另一请求改变。
        if let total = parsed.total {
            if let known = knownTotalLength, known != total {
                addExtra(Int64(data.count))
                recordFailure(host: host, category: .mismatch)
                throw MediaRangeError.mismatch
            }
            knownTotalLength = total
        }
        let transferTime = Date().timeIntervalSince(startDate)
        recordSuccess(host: host, bytes: Int64(data.count), ttfb: ttfb, transferTime: transferTime)
        return data
    }

    private struct BodyReadFailure: Error {
        let received: Int64
        let cancelled: Bool
        let mismatch: Bool
    }

    // Keep the byte loop off the actor so parallel responses do not serialize.
    @concurrent private static func readBody(_ bytes: URLSession.AsyncBytes, length: Int64) async throws -> Data {
        var data = Data()
        data.reserveCapacity(Int(length))
        do {
            try await withTaskCancellationHandler {
                for try await byte in bytes {
                    guard Int64(data.count) < length else { throw MediaRangeError.mismatch }
                    if data.count & 0xFFFF == 0 { try Task.checkCancellation() }
                    data.append(byte)
                }
                try Task.checkCancellation()
            } onCancel: {
                bytes.task.cancel()
            }
            return data
        } catch {
            throw BodyReadFailure(received: Int64(data.count),
                                  cancelled: error is CancellationError || (error as? URLError)?.code == .cancelled,
                                  mismatch: error as? MediaRangeError == .mismatch)
        }
    }

    /// 有界等待预算许可。超时不再无许可通行，而是抛 budgetExhausted，
    /// 由上层按失败传播（播放器级恢复做有预算的降级），并保持 release 配对。
    private func waitForBudget(host: String) async throws -> BudgetPermit {
        // 有界等待：最多 10s，每 50ms 重试一次，可取消
        let deadline = Date().addingTimeInterval(10)
        while true {
            try Task.checkCancellation()
            guard !cancelled else { throw CancellationError() }
            if let permit = await MediaDownloadBudget.shared.tryAcquireNow(host: host) {
                return permit
            }
            if Date() > deadline {
                throw MediaRangeError.budgetExhausted
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func ensureSession() -> URLSession {
        if let session { return session }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let created = URLSession(configuration: config)
        session = created
        return created
    }

    private func recordSuccess(host: String, bytes: Int64, ttfb: TimeInterval, transferTime: TimeInterval) {
        var stats = hostStats[host] ?? CDNHostStats()
        stats.successCount += 1
        stats.consecutiveFailures = 0
        stats.isolatedUntil = nil
        stats.totalBytes += bytes
        // 有效吞吐按首字节之后的传输耗时近似（total - ttfb，至少 1ms）
        stats.totalTransferTime += max(0.001, transferTime - ttfb)
        stats.lastTTFB = ttfb
        hostStats[host] = stats
    }

    private func recordFailure(host: String, category: CDNErrorCategory) {
        if case .cancelled = category { return }
        var stats = hostStats[host] ?? CDNHostStats()
        stats.failureCount += 1
        stats.consecutiveFailures += 1
        failureCount += 1
        // 连续失败 3 次则隔离 30s，避免无限重复同一无效候选
        if stats.consecutiveFailures >= 3 {
            stats.isolatedUntil = Date().addingTimeInterval(30)
        }
        hostStats[host] = stats
    }

    private func isolateSingle(host: String) {
        var stats = hostStats[host] ?? CDNHostStats()
        stats.isolatedUntil = Date().addingTimeInterval(30)
        stats.consecutiveFailures += 1
        hostStats[host] = stats
    }

    private func classify(error: Error?, status: Int?) -> CDNErrorCategory {
        if let status {
            switch status {
            case 403: return .forbidden
            case 404: return .notFound
            case 416: return .rangeNotSatisfiable
            case 429: return .tooManyRequests
            case 500...599: return .serverError(status: status)
            default: return .serverError(status: status)
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: return .timeout
            case .cancelled: return .cancelled
            default: return .network(urlError)
            }
        }
        if error is CancellationError { return .cancelled }
        return .network(error ?? NSError(domain: "cdn", code: -1))
    }
}
