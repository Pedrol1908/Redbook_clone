import Foundation
import Observation
import WebKit

/// 借官方网页的登录态与签名取数据。
/// 原理：WKWebView 加载 www.xiaohongshu.com 后，页面自己的 fetch 会被站点脚本加上 x-s / x-t 签名，
/// 我们在页面上下文里发同源请求，再把 JSON 拿回原生。
///
/// 实现要点：
/// - 用 callAsyncJavaScript（脚本当作 async 函数体，可 await fetch）；evaluateJavaScript 不认 Promise；
/// - 脚本跑在 .page 内容世界，才能用站点自己装好的 fetch 签名；
/// - 请求前先确认页面真的加载完（域名对 + readyState complete + 站点状态对象在），
///   否则相对路径没有 base，fetch 会直接抛 "URL is not valid"；
/// - URL 一律写绝对地址，避免依赖文档 base；
/// - 不改写页面原型；WKWebView 每次新建，桥只持弱引用。
@Observable
final class XHSWebBridge: NSObject {
    private static let origin = "https://www.xiaohongshu.com"

    private weak var webView: WKWebView?
    private(set) var isLoaded = false
    private(set) var isBusy = false
    var lastResult: String = ""
    var kernelText: String = "加载中…"

    /// 桌面 UA：手机 UA 下小红书网页版不给登录（只提示下载 App），桌面 UA 才有扫码/短信/微信登录弹窗
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    func attach(_ webView: WKWebView) {
        self.webView = webView
        webView.navigationDelegate = self
        isLoaded = false
        kernelText = "加载中…"
        load()
    }

    func detach() {
        webView?.navigationDelegate = nil
        webView = nil
        isLoaded = false
        kernelText = "未挂载"
    }

    func load(_ urlString: String = "https://www.xiaohongshu.com/explore") {
        guard let webView, let url = URL(string: urlString) else { return }
        isLoaded = false
        kernelText = "加载中…"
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

    @MainActor
    private func evaluate(_ js: String) async -> String {
        guard let webView else { return "{\"error\":\"no web view\"}" }
        do {
            let value = try await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
            if let text = value as? String { return text }
            return "{\"error\":\"result is not a string\"}"
        } catch {
            return "{\"error\":\"\(Self.escape(error.localizedDescription))\"}"
        }
    }

    // MARK: - 页面就绪探测

    private static let probeJS = """
    return JSON.stringify({
      href: location.href,
      ready: document.readyState,
      hasState: !!window.__INITIAL_STATE__
    });
    """

    /// 等页面真正可用：域名是 xiaohongshu、文档 complete、站点状态对象已注入
    func waitUntilReady(timeout: TimeInterval = 25) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let raw = await run(Self.probeJS, timeout: 5)
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let href = obj["href"] as? String {
                let ready = (obj["ready"] as? String) == "complete"
                let hasState = (obj["hasState"] as? Bool) ?? false
                kernelText = "\(ready ? "complete" : "loading") · \(hasState ? "state✓" : "state✗")"
                if href.contains("xiaohongshu.com"), ready, hasState {
                    isLoaded = true
                    kernelText = "就绪"
                    return true
                }
            } else {
                kernelText = "探测失败"
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        return false
    }

    // MARK: - 验证用探针

    func checkLogin() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const u = (s.user && s.user.userInfo) || null;
        return JSON.stringify({
          href: location.href,
          cookieHasSession: document.cookie.indexOf('web_session') >= 0,
          cookieHasA1: document.cookie.indexOf('a1') >= 0,
          loggedIn: !!(u && (u.userId || u.nickname)),
          nickname: u ? (u.nickname || '') : '',
          feedsInState: (s.feed && s.feed.feeds && s.feed.feeds.length) || 0
        });
        """)
    }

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

    // MARK: - 登录（手机号验证码 / 扫码）

    /// 发送短信验证码：GET /api/sns/web/v2/login/send_code
    func sendLoginCode(phone: String, zone: String) async -> String {
        guard await waitUntilReady() else { return notReady() }
        return await perform(rawFetchJS(
            path: "/api/sns/web/v2/login/send_code?phone=\(phone)&zone=\(zone)&type=login",
            method: "GET",
            body: nil
        ))
    }

    /// 验证码登录：POST /api/sns/web/v2/login/code
    func loginWithCode(phone: String, code: String, zone: String) async -> String {
        guard await waitUntilReady() else { return notReady() }
        let body = "{\"phone\":\"\(phone)\",\"code\":\"\(code)\",\"zone\":\"\(zone)\",\"type\":\"login\"}"
        return await perform(rawFetchJS(path: "/api/sns/web/v2/login/code", method: "POST", body: body))
    }

    /// 创建扫码登录二维码：POST /api/sns/web/v1/login/qrcode/create
    func createLoginQrCode() async -> String {
        guard await waitUntilReady() else { return notReady() }
        return await perform(rawFetchJS(path: "/api/sns/web/v1/login/qrcode/create", method: "POST", body: "{}"))
    }

    /// 轮询二维码状态：GET /api/sns/web/v1/login/qrcode/status
    func pollLoginQrCode(qrId: String) async -> String {
        guard await waitUntilReady() else { return notReady() }
        return await perform(rawFetchJS(
            path: "/api/sns/web/v1/login/qrcode/status?qr_id=\(qrId)",
            method: "GET",
            body: nil
        ))
    }

    /// 当前登录用户：GET /api/sns/web/v2/user/me
    func fetchMe() async -> String {
        guard await waitUntilReady() else { return notReady() }
        return await perform(rawFetchJS(path: "/api/sns/web/v2/user/me", method: "GET", body: nil))
    }

    private func notReady() -> String {
        "{\"error\":\"页面未就绪\",\"kernel\":\"\(Self.escape(kernelText))\"}"
    }

    // MARK: - 读页面状态（不自己发请求：让官方页面自己带签名拉数据，我们只读它的状态）

    /// 加载指定页面并等它就绪
    func loadPage(_ urlString: String) async -> Bool {
        load(urlString)
        return await waitUntilReady(timeout: 30)
    }

    /// 首页 feed：在页面里轮询 feed.feeds，直到有数据或超时
    func readFeedState(timeoutMs: Int = 15000) async -> String {
        await perform("""
        const deadline = Date.now() + \(timeoutMs);
        let feeds = [];
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          feeds = (s.feed && s.feed.feeds) || [];
          if (feeds.length) { break; }
          await new Promise(function (r) { setTimeout(r, 500); });
        }
        const first = feeds.length ? feeds[0] : null;
        return JSON.stringify({
          href: location.href,
          count: feeds.length,
          firstKeys: first ? Object.keys(first) : [],
          head: first ? JSON.stringify(first).slice(0, 1500) : ''
        });
        """)
    }

    /// 搜索结果：轮询 search.feeds
    func readSearchState(timeoutMs: Int = 15000) async -> String {
        await perform("""
        const deadline = Date.now() + \(timeoutMs);
        let feeds = [];
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          feeds = (s.search && s.search.feeds) || [];
          if (feeds.length) { break; }
          await new Promise(function (r) { setTimeout(r, 500); });
        }
        const first = feeds.length ? feeds[0] : null;
        return JSON.stringify({
          href: location.href,
          count: feeds.length,
          firstKeys: first ? Object.keys(first) : [],
          head: first ? JSON.stringify(first).slice(0, 1500) : ''
        });
        """)
    }

    /// 笔记详情页：读 note 状态
    func readNoteState(timeoutMs: Int = 15000) async -> String {
        await perform("""
        const deadline = Date.now() + \(timeoutMs);
        let note = {};
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          note = s.note || {};
          const map = note.noteDetailMap || {};
          if (Object.keys(map).length) { break; }
          await new Promise(function (r) { setTimeout(r, 500); });
        }
        return JSON.stringify({
          href: location.href,
          noteKeys: Object.keys(note),
          head: JSON.stringify(note).slice(0, 2000)
        });
        """)
    }

    /// 页面上有没有可用的签名函数（决定原生直连接口是否可行）
    func checkSigner() async {
        await perform("""
        const keys = Object.keys(window).filter(function (k) { return /webms|sign|xhs|encrypt/i.test(k); });
        return JSON.stringify({
          href: location.href,
          webmsxyw: typeof window._webmsxyw,
          suspiciousGlobals: keys.slice(0, 20)
        });
        """)
    }

    /// 在页面里找到「登录」入口并点开登录弹窗（官方登录页路径已 404，改走首页入口）
    func openLoginEntry() async {
        await perform("""
        const nodes = Array.from(document.querySelectorAll('button, a, span, div'));
        const exact = nodes.find(function (el) {
          const t = (el.innerText || '').trim();
          return t === '登录' || t === '登录/注册';
        });
        const loose = exact || nodes.find(function (el) {
          const t = (el.innerText || '').trim();
          return t.length > 0 && t.length <= 6 && t.indexOf('登录') === 0;
        });
        if (loose) {
          loose.click();
          return JSON.stringify({ clicked: true, tag: loose.tagName, text: (loose.innerText || '').slice(0, 20), href: location.href });
        }
        return JSON.stringify({ clicked: false, href: location.href });
        """)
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
          const res = await fetch('\(Self.origin)\(path)', {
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
          return JSON.stringify({ error: String(e), href: location.href, ready: document.readyState });
        }
        """
    }

    /// 返回原始响应文本（登录类接口要看 code/msg/data）
    private func rawFetchJS(path: String, method: String, body: String?) -> String {
        let bodyLiteral = body.map { "'\($0)'" } ?? "undefined"
        return """
        try {
          const res = await fetch('\(Self.origin)\(path)', {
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
          return JSON.stringify({ error: String(e), href: location.href, ready: document.readyState });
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
        kernelText = "已加载"
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        kernelText = "加载失败：\(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        kernelText = "加载失败：\(error.localizedDescription)"
    }
}
