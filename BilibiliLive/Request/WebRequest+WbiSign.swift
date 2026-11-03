//
//  WebRequest+WbiSign.swift
//  BilibiliLive
//
//  Created by yicheng on 1/12/2024.
//

import Alamofire
import CryptoKit
import Foundation
import SwiftyJSON
import Synchronization

final class WbiRefreshCache<Value: Sendable>: Sendable {
    private struct State {
        var value: Value?
        var expires = Date.distantPast
        var generation = UUID()
        var waiters: [UUID: @Sendable (Value?) -> Void] = [:]
        var cancel: (@Sendable () -> Void)?
    }
    private let state = Mutex(State())

    func clear() {
        let previous = state.withLock { state in
            let previous = state
            state = State()
            return previous
        }
        // Detach the old generation before cancellation can synchronously call back.
        previous.cancel?()
        previous.waiters.values.forEach { $0(nil) }
    }

    func load(cancellation: RequestCancellation, lifetime: TimeInterval,
              start: @Sendable (@escaping @Sendable (Value?) -> Void) -> (@Sendable () -> Void),
              completion: @escaping @Sendable (Value?) -> Void) {
        let id = UUID()
        cancellation.install {
            let removed = self.state.withLock { state -> ((@Sendable (Value?) -> Void)?, (@Sendable () -> Void)?) in
                let waiter = state.waiters.removeValue(forKey: id)
                guard waiter != nil, state.waiters.isEmpty else { return (waiter, nil) }
                let cancel = state.cancel
                state.cancel = nil
                state.generation = UUID()
                return (waiter, cancel)
            }
            removed.1?()
            removed.0?(nil)
        }
        var immediate = false
        var cached: Value?
        let generation: UUID? = state.withLock { state in
            if cancellation.isCancelled { immediate = true; return nil }
            if Date() < state.expires {
                immediate = true; cached = state.value; return nil
            }
            let first = state.waiters.isEmpty
            state.waiters[id] = completion
            return first ? state.generation : nil
        }
        if immediate { completion(cached); return }
        guard let generation else { return }
        let cancel = start { value in
            let waiters = self.state.withLock { state -> [@Sendable (Value?) -> Void] in
                guard state.generation == generation, !state.waiters.isEmpty else { return [] }
                state.value = value
                state.expires = Date().addingTimeInterval(value == nil ? 5 : lifetime)
                state.cancel = nil
                state.generation = UUID()
                let waiters = Array(state.waiters.values)
                state.waiters.removeAll()
                return waiters
            }
            waiters.forEach { $0(value) }
        }
        let abandoned = state.withLock { state in
            guard state.generation == generation, !state.waiters.isEmpty else { return true }
            state.cancel = cancel
            return false
        }
        if abandoned { cancel() }
    }
}

extension WebRequest {
    private static let keyRefresh = WbiRefreshCache<WbiMaterial>()
    private static let webRefresh = WbiRefreshCache<String>()
    private struct WbiMaterial: Sendable {
        let imgKey: String
        let subKey: String
        let version: UUID
    }

    static func addWbiSign(method: HTTPMethod = .get,
                           url: URLConvertible,
                           parameters: Parameters = [:],
                           cancellation: RequestCancellation = RequestCancellation(),
                           onComplete: @escaping @Sendable (String?) -> Void)
    {
        do {
            let urlObj = try url.asURL()
            if method == .get {
                var request = URLRequest(url: urlObj)
                request.method = .get
                request = try URLEncoding.queryString.encode(request, with: parameters)
                if let query = request.url?.query(percentEncoded: true) {
                    biliWbiSign(param: query, cancellation: cancellation) { res in
                        if let res {
                            var components = URLComponents(url: urlObj, resolvingAgainstBaseURL: false)
                            components?.percentEncodedQuery = res
                            onComplete(components?.url?.absoluteString)
                            return
                        } else {
                            onComplete(nil)
                        }
                    }
                    return
                }
            }
            onComplete(nil)
        } catch {
            onComplete(nil)
        }
    }

    // https://github.com/SocialSisterYi/bilibili-API-collect/blob/master/docs/misc/sign/wbi.md#Swift
    private static func biliWbiSign(param: String, cancellation: RequestCancellation, completion: @escaping @Sendable (String?) -> Void) {
        @Sendable func getWebId(completion: @escaping @Sendable (String?) -> Void) {
            // Generate random visit_id (16 char lowercase hex string)
            let visitId = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
            let urlString = "https://live.bilibili.com/p/eden/area-tags?parentAreaId=2&areaId=0&visit_id=\(visitId)"

            guard let url = URL(string: urlString) else {
                completion(nil)
                return
            }

            var request = URLRequest(url: url)
            request.setValue(Keys.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(Keys.liveReferer, forHTTPHeaderField: "Referer")

            if let cookies = HTTPCookieStorage.shared.cookies(for: url) {
                let cookieHeaders = HTTPCookie.requestHeaderFields(with: cookies)
                for (key, value) in cookieHeaders {
                    request.setValue(value, forHTTPHeaderField: key)
                }
            }

            request.timeoutInterval = 10
            let webRequest = request
            webRefresh.load(cancellation: cancellation, lifetime: 2 * 60 * 60, start: { done in
                let task = WebSession.session.request(webRequest).validate(statusCode: 200..<300).responseData { response in
                    let data = response.data
                    let error = response.error
                    guard let data = data,
                          let html = String(data: data, encoding: .utf8),
                          error == nil
                    else {
                        done(nil)
                        return
                    }

                    do {
                        // Look for window._render_data_ = {"access_id":"..."}
                        let regex = try NSRegularExpression(pattern: #"window\._render_data_\s*=\s*\{\"access_id\":\"([^\"]+)\""#, options: [])
                        if let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                           let range = Range(match.range(at: 1), in: html)
                        {
                            let accessId = String(html[range])
                            done(accessId)
                            return
                        }
                    } catch {}

                    done(nil)
                }
                return { task.cancel() }
            }, completion: completion)
        }

        @Sendable func getWbiKeys(completion: @escaping @Sendable (Result<WbiMaterial, Error>) -> Void) {
            let cached = WbiKeysCache.shared.snapshot
            if let imgKey = cached.imgKey,
               let subKey = cached.subKey,
               validWbiKey(imgKey), validWbiKey(subKey),
               let lastUpdate = cached.lastUpdate,
               Date().timeIntervalSince(lastUpdate) < 60 * 60 * 2,
               Calendar.current.isDate(Date(), inSameDayAs: lastUpdate)
            {
                completion(.success(WbiMaterial(imgKey: imgKey, subKey: subKey, version: cached.version)))
                return
            }

            let headers: HTTPHeaders = [
                "User-Agent": Keys.userAgent,
                "Referer": Keys.referer,
            ]

            keyRefresh.load(cancellation: cancellation, lifetime: 0, start: { done in
                let task = WebSession.session.request("https://api.bilibili.com/x/web-interface/nav", headers: headers).validate(statusCode: 200..<300).responseData { response in
                    switch response.result {
                    case let .success(value):
                        let json = JSON(value)
                        let imgURL = json["data"]["wbi_img"]["img_url"].string ?? ""
                        let subURL = json["data"]["wbi_img"]["sub_url"].string ?? ""
                        let imgKey = imgURL.components(separatedBy: "/").last?.components(separatedBy: ".").first ?? ""
                        let subKey = subURL.components(separatedBy: "/").last?.components(separatedBy: ".").first ?? ""
                        guard json["code"].int == 0, validWbiKey(imgKey), validWbiKey(subKey) else {
                            done(nil)
                            return
                        }
                        done(WbiMaterial(imgKey: imgKey, subKey: subKey, version: cached.version))
                    case .failure:
                        done(nil)
                    }
                }
                return { task.cancel() }
            }) { keys in
                if let keys {
                    guard WbiKeysCache.shared.update(imgKey: keys.imgKey, subKey: keys.subKey, version: keys.version) else {
                        completion(.failure(RequestError.networkFail))
                        return
                    }
                    completion(.success(keys))
                } else { completion(.failure(RequestError.networkFail)) }
            }
        }

        getWbiKeys { result in
            guard !cancellation.isCancelled else { completion(nil); return }
            switch result {
            case let .success(keys):
                getWebId { webId in
                    guard !cancellation.isCancelled else { completion(nil); return }
                    var components = URLComponents()
                    components.percentEncodedQuery = param
                    var spdDicParam = [String: String]()
                    for item in components.queryItems ?? [] {
                        spdDicParam[item.name] = item.value ?? ""
                    }

                    // Add w_webid parameter
                    if let webId = webId {
                        spdDicParam["w_webid"] = webId
                    }

                    completion(signedWbiQuery(params: spdDicParam, imgKey: keys.imgKey, subKey: keys.subKey))
                }
            case let .failure(error):
                print("Error getting keys: \(error)")
                completion(nil)
            }
        }
    }

    static func validWbiKey(_ key: String) -> Bool {
        key.utf8.count == 32 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func signedWbiQuery(params: [String: String], imgKey: String, subKey: String,
                               timestamp: Int = Int(Date().timeIntervalSince1970)) -> String? {
        guard validWbiKey(imgKey), validWbiKey(subKey) else { return nil }
        let table = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
                     27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13]
        let key = Array((imgKey + subKey).utf8)
        let mixin = String(decoding: table.map { key[$0] }, as: UTF8.self)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var params = params
        params.removeValue(forKey: "w_rid")
        params["wts"] = String(timestamp)
        let query = params.sorted { $0.key < $1.key }.map { name, value in
            let value = value.filter { !"!'()*".contains($0) }
            return "\(name.addingPercentEncoding(withAllowedCharacters: allowed)!)=\(value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&")
        let digest = Insecure.MD5.hash(data: Data((query + mixin).utf8))
            .map { String(format: "%02hhx", $0) }.joined()
        return query + "&w_rid=" + digest
    }

    // MARK: - WbiKeys Cache

    final class WbiKeysCache: Sendable {
        struct State: Sendable {
            var version = UUID()
            var imgKey: String?
            var subKey: String?
            var lastUpdate: Date?
        }
        private let storage = Mutex(State())
        var snapshot: State { storage.withLock { $0 } }

        static let shared = WbiKeysCache()

        private init() {}

        @discardableResult
        func update(imgKey: String, subKey: String, version: UUID) -> Bool {
            storage.withLock { state in
                guard state.version == version else { return false }
                state.imgKey = imgKey
                state.subKey = subKey
                state.lastUpdate = Date()
                return true
            }
        }

        func clear() {
            storage.withLock { $0 = State() }
            WebRequest.keyRefresh.clear()
            WebRequest.webRefresh.clear()
        }
    }
}
