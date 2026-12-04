import Foundation
import Observation
import WebKit

/// 借官方网页的登录态与签名取数据。
/// 原理：WKWebView 加载 www.xiaohongshu.com 后，页面自己的 fetch 会被站点脚本加上 x-s / x-t 签名，
/// 我们在页面上下文里发同源请求，再把 JSON 拿回原生。
///
/// 实现要点：
/// - 必须用 callAsyncJavaScript：脚本被当作 async 函数体，可以 await fetch。
///   evaluateJavaScript 遇到 Promise 会直接报「执行 JavaScript 返回结果的类型不受支持」；
/// - 脚本跑在 .page 内容世界，才能用站点自己装好的 fetch 签名；
/// - 不改写页面原型，只做只读探针与同源请求；
/// - WKWebView 由 WebViewHost 每次创建，桥只持弱引用，退出页面即释放。
@Observable
final class XHSWebBridge: NSObject {
    private weak var webView: WKWebView?
    private(set) var isLoaded = false
    private(set) var isBusy = false
    var lastResult: String = ""

    func attach(_ webView: WKWebView) {
        self.webView = webView
        webView.navigationDelegate = self
        isLoaded = false
        load()
    }

    func detach() {
        webView?.navigationDelegate = nil
        webView = nil
        isLoaded = false
    }

    func load(_ urlString: String = "https://www.xiaohongshu.com/explore") {
        guard let webView, let url = URL(string: urlString) else { return }
        isLoaded = false
        webView.load(URLRequest(url: url))
    }

    // MARK: - 在页面上下文执行 JS（脚本是 async 函数体）

    func run(_ js: String, timeout: TimeInterval = 20) async -> String {
        await withTaskGroup(of: String.self) { group in
            group.addTask { [weak self] in
                guard let self else { return "{\"error\":\"bridge released\"}" }
                return await self.evaluate(js)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return "{\"error\":\"timeout after \(Int(timeout))s\"}"
            }
            let first = await group.next() ?? "{\"error\":\"no result\"}"
            group.cancelAll()
            return first
        }
    }

    private func evaluate(_ js: String) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [weak self] in
                guard let webView = self?.webView else {
                    continuation.resume(returning: "{\"error\":\"no web view\"}")
                    return
                }
                webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page) { result in
                    switch result {
                    case .success(let value):
                        if let text = value as? String {
                            continuation.resume(returning: text)
                        } else {
                            continuation.resume(returning: "{\"error\":\"result is not a string\"}")
                        }
                    case .failure(let error):
                        continuation.resume(returning: "{\"error\":\"\(Self.escape(error.localizedDescription))\"}")
                    }
                }
            }
        }
    }

    // MARK: - 验证用探针

    func checkLogin() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const u = (s.user && s.user.userInfo) || null;
        return JSON.stringify({
          url: location.href,
          cookieHasSession: document.cookie.indexOf('web_session') >= 0,
          cookieHasA1: document.cookie.indexOf('a1') >= 0,
          loggedIn: !!(u && (u.userId || u.nickname)),
          nickname: u ? (u.nickname || '') : '',
          feedsInState: (s.feed && s.feed.feeds && s.feed.feeds.length) || 0
        });
        """)
    }

    /// 只读：页面自己拉完数据后，状态里有没有笔记
    func readState() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const feeds = (s.feed && s.feed.feeds) || [];
        const first = feeds.length ? (feeds[0].noteCard || {}) : {};
        return JSON.stringify({
          feeds: feeds.length,
          noteId: first.noteId || '',
          xsecToken: first.xsecToken || '',
          title: first.displayTitle || '',
          keys: Object.keys(first).slice(0, 24)
        });
        """)
    }

    func testHomeFeed() async {
        await perform(fetchJS(
            path: "/api/sns/web/v1/homefeed",
            method: "POST",
            body: #"{"source":"explore_feed","num":18,"cursor_score":""}"#
        ))
    }

    func testSearch(keyword: String = "咖啡") async {
        let body = "{\"keyword\":\"\(keyword)\",\"page\":1,\"page_size\":20,\"search_id\":\"\(Self.randomHex(32))\",\"sort\":\"general\",\"note_type\":0}"
        await perform(fetchJS(path: "/api/sns/web/v1/search/notes", method: "POST", body: body))
    }

    func testDetail(noteId: String, xsecToken: String) async {
        let body = "{\"source_note_id\":\"\(noteId)\",\"image_formats\":[\"jpg\",\"webp\",\"avif\"],\"extra\":{\"need_body\":true},\"xsec_token\":\"\(xsecToken)\"}"
        await perform(fetchJS(path: "/api/sns/web/v1/feed", method: "POST", body: body))
    }

    func testComments(noteId: String) async {
        let path = "/api/sns/web/v2/comment/page?note_id=\(noteId)&cursor=&top_comment_id=&image_formats=jpg,webp,avif"
        await perform(fetchJS(path: path, method: "GET", body: nil))
    }

    /// 等页面加载完成（站点的签名脚本装好之后才能发登录请求）
    func waitUntilLoaded(timeout: TimeInterval = 8) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !isLoaded && Date() < deadline {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    // MARK: - 登录（手机号验证码 / 扫码）

    /// 发送短信验证码：GET /api/sns/web/v2/login/send_code
    func sendLoginCode(phone: String, zone: String) async -> String {
        await waitUntilLoaded()
        return await perform(rawFetchJS(
            path: "/api/sns/web/v2/login/send_code?phone=\(phone)&zone=\(zone)&type=login",
            method: "GET",
            body: nil
        ))
    }

    /// 验证码登录：POST /api/sns/web/v2/login/code
    func loginWithCode(phone: String, code: String, zone: String) async -> String {
        await waitUntilLoaded()
        let body = "{\"phone\":\"\(phone)\",\"code\":\"\(code)\",\"zone\":\"\(zone)\",\"type\":\"login\"}"
        return await perform(rawFetchJS(path: "/api/sns/web/v2/login/code", method: "POST", body: body))
    }

    /// 创建扫码登录二维码：POST /api/sns/web/v1/login/qrcode/create
    func createLoginQrCode() async -> String {
        await waitUntilLoaded()
        return await perform(rawFetchJS(path: "/api/sns/web/v1/login/qrcode/create", method: "POST", body: "{}"))
    }

    /// 轮询二维码状态：GET /api/sns/web/v1/login/qrcode/status
    func pollLoginQrCode(qrId: String) async -> String {
        await waitUntilLoaded()
        return await perform(rawFetchJS(
            path: "/api/sns/web/v1/login/qrcode/status?qr_id=\(qrId)",
            method: "GET",
            body: nil
        ))
    }

    /// 当前登录用户：GET /api/sns/web/v2/user/me
    func fetchMe() async -> String {
        await waitUntilLoaded()
        return await perform(rawFetchJS(path: "/api/sns/web/v2/user/me", method: "GET", body: nil))
    }

    // MARK: - 私有

    @discardableResult
    private func perform(_ js: String) async -> String {
        isBusy = true
        lastResult = "运行中…"
        let result = await run(js)
        lastResult = result
        isBusy = false
        return result
    }

    private func fetchJS(path: String, method: String, body: String?) -> String {
        let bodyLiteral = body.map { "'\($0)'" } ?? "undefined"
        return """
        try {
          const res = await fetch('\(path)', {
            method: '\(method)',
            headers: {
              'Content-Type': 'application/json;charset=UTF-8',
              'Accept': 'application/json, text/plain, */*'
            },
            body: \(bodyLiteral)
          });
          const text = await res.text();
          return JSON.stringify({
            status: res.status,
            length: text.length,
            hasNoteCard: text.indexOf('noteCard') >= 0,
            head: text.slice(0, 1200)
          });
        } catch (e) {
          return JSON.stringify({ error: String(e) });
        }
        """
    }

    /// 返回原始响应文本（登录类接口要看 code/msg/data）
    private func rawFetchJS(path: String, method: String, body: String?) -> String {
        let bodyLiteral = body.map { "'\($0)'" } ?? "undefined"
        return """
        try {
          const res = await fetch('\(path)', {
            method: '\(method)',
            headers: {
              'Content-Type': 'application/json;charset=UTF-8',
              'Accept': 'application/json, text/plain, */*'
            },
            body: \(bodyLiteral),
            credentials: 'include'
          });
          const text = await res.text();
          return JSON.stringify({ status: res.status, text: text.slice(0, 4000) });
        } catch (e) {
          return JSON.stringify({ error: String(e) });
        }
        """
    }

    private static func randomHex(_ count: Int) -> String {
        let chars = Array("0123456789abcdef")
        return String((0..<count).map { _ in chars.randomElement() ?? "0" })
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

extension XHSWebBridge: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastResult = "load failed: \(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        lastResult = "load failed: \(error.localizedDescription)"
    }
}
