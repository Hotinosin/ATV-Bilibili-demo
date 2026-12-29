//
//  CookieManager.swift
//  BilibiliLive
//
//  Created by Etan Chen on 2021/3/28.
//  ## [2026-12-30]
//  - Merge one account's renewed credentials without discarding web cookies.
//

import Foundation

struct StoredCookie: Codable, Equatable, Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expiresDate: Date?
    let isSecure: Bool
    let isHTTPOnly: Bool

    init(cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        expiresDate = cookie.expiresDate
        isSecure = cookie.isSecure
        isHTTPOnly = cookie.isHTTPOnly
    }

    static func merging(_ previous: [Self], updates: [Self], now: Date = Date()) -> [Self] {
        func normalized(_ domain: String) -> String {
            domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        }
        var merged = previous.filter { $0.expiresDate.map { $0 > now } ?? true }
        for cookie in updates {
            merged.removeAll { $0.name == cookie.name && $0.path == cookie.path && normalized($0.domain) == normalized(cookie.domain) }
            if cookie.expiresDate.map({ $0 > now }) ?? true { merged.append(cookie) }
        }
        return merged
    }

    func makeHTTPCookie() -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: domain,
            .name: name,
            .path: path,
            .value: value,
        ]
        if let expiresDate {
            properties[.expires] = expiresDate
        }
        if isSecure {
            properties[.secure] = "TRUE"
        }
        properties[HTTPCookiePropertyKey("HttpOnly")] = isHTTPOnly ? "TRUE" : "FALSE"
        return HTTPCookie(properties: properties)
    }
}

final class CookieHandler: Sendable {
    static let shared: CookieHandler = .init()

    let cookieStorage = HTTPCookieStorage.shared

    func getCookie(forURL url: String) -> [HTTPCookie] {
        let computedUrl = URL(string: url)
        let cookies = cookieStorage.cookies(for: computedUrl!) ?? []
        return cookies
    }

    func currentStoredCookies() -> [StoredCookie] {
        cookieStorage.cookies?.map(StoredCookie.init) ?? []
    }

    @MainActor
    func replaceCookies(with cookies: [StoredCookie]) {
        removeCookie()
        cookies.compactMap { $0.makeHTTPCookie() }.forEach { cookieStorage.setCookie($0) }
    }

    @MainActor
    func backupCookies() {
        AccountManager.shared.syncActiveAccountCookies()
    }

    @MainActor
    func removeCookie() {
        for cookie in cookieStorage.cookies ?? [] {
            cookieStorage.deleteCookie(cookie)
        }
    }

    @MainActor
    func saveCookie(list: [HTTPCookie], syncWithAccount: Bool = true) {
        removeCookie()
        list.forEach({ cookieStorage.setCookie($0) })
        if syncWithAccount {
            backupCookies()
        }
    }

    func csrf() -> String? {
        let cookies = getCookie(forURL: "https://bilibili.com")
        return cookies.first(where: { $0.name == "bili_jct" })?.value
    }

    func buvid3() -> String {
        let cookies = getCookie(forURL: "https://bilibili.com")
        return cookies.first(where: { $0.name == "buvid3" })?.value ?? ""
    }
}
