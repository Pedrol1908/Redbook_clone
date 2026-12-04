import Foundation
import Observation
import WebKit

/// 借官方网页的登录态与签名取数据。
/// 原理：WKWebView 加载 www.xiaohongshu.com 后，页面自己的 fetch 会被站点脚本加上 x-s / x-t 签名，
/// 我们在页面上下文里发同源请求（或读页面自己发过的响应），再把 JSON 拿回原生。
@Observable
final class XHSWebBridge: NSObject {
    let webView: WKWebView
    private(set) var isLoaded = false
    private(set) var isBusy = false
    var lastResult: String = ""

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let controller = WKUserContentController()
        controller.addUserScript(
            WKUserScript(source: Self.hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        config.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    func load(_ urlString: String = "https://www.xiaohongshu.com/explore") {
        guard let url = URL(string: urlString) else { return }
        isLoaded = false
        webView.load(URLRequest(url: url))
    }

    // MARK: - 在页面上下文执行 JS

    func run(_ js: String) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: "{\"error\":\"bridge released\"}")
                    return
                }
                self.webView.evaluateJavaScript(js) { result, error in
                    if let error {
                        continuation.resume(returning: "{\"error\":\"\(Self.escape(error.localizedDescription))\"}")
                    } else {
                        continuation.resume(returning: (result as? String) ?? "{\"error\":\"result is not a string\"}")
                    }
                }
            }
        }
    }

    // MARK: - 验证用探针

    func checkLogin() async {
        await perform("""
        (() => {
          const s = window.__INITIAL_STATE__ || {};
          const u = (s.user && s.user.userInfo) || null;
          return JSON.stringify({
            cookieHasSession: document.cookie.indexOf('web_session') >= 0,
            cookieHasA1: document.cookie.indexOf('a1') >= 0,
            loggedIn: !!(u && (u.userId || u.nickname)),
            nickname: u ? (u.nickname || '') : '',
            feedsInState: (s.feed && s.feed.feeds && s.feed.feeds.length) || 0,
            captured: (window.__xhsCaptured || []).length
          });
        })()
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

    func dumpCaptured() async {
        await perform("""
        (() => {
          const list = window.__xhsCaptured || [];
          return JSON.stringify(list.map(function (c) {
            return {
              url: c.url,
              length: (c.body || '').length,
              hasNoteCard: (c.body || '').indexOf('noteCard') >= 0,
              head: (c.body || '').slice(0, 300)
            };
          }));
        })()
        """)
    }

    // MARK: - 私有

    private func perform(_ js: String) async {
        isBusy = true
        lastResult = "运行中…"
        let result = await run(js)
        lastResult = result
        isBusy = false
    }

    private func fetchJS(path: String, method: String, body: String?) -> String {
        let bodyLiteral = body.map { "'\($0)'" } ?? "undefined"
        return """
        (async () => {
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
              hasItems: text.indexOf('"items"') >= 0,
              head: text.slice(0, 1500)
            });
          } catch (e) {
            return JSON.stringify({ error: String(e) });
          }
        })()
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

    /// 页面加载一开始就挂上：把站点自己发的 /api/sns/web/* 响应存下来，
    /// 这样即使我们主动 fetch 拿不到签名，也能读到页面自己请求成功的数据。
    private static let hookJS = """
    (function () {
      if (window.__xhsHooked) { return; }
      window.__xhsHooked = true;
      window.__xhsCaptured = window.__xhsCaptured || [];
      function keep(url, text) {
        try {
          if (!/\\/api\\/sns\\/web\\//.test(url || '')) { return; }
          if (window.__xhsCaptured.length > 20) { window.__xhsCaptured.shift(); }
          window.__xhsCaptured.push({ url: String(url), body: String(text || '').slice(0, 300000) });
        } catch (e) {}
      }
      var origFetch = window.fetch;
      if (origFetch) {
        window.fetch = function () {
          var args = arguments;
          var url = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url) || '';
          return origFetch.apply(this, args).then(function (res) {
            try { res.clone().text().then(function (t) { keep(url, t); }); } catch (e) {}
            return res;
          });
        };
      }
      var origOpen = XMLHttpRequest.prototype.open;
      var origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (method, url) {
        this.__xhsUrl = url;
        return origOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function () {
        var self = this;
        this.addEventListener('load', function () {
          try { keep(self.__xhsUrl || '', self.responseText || ''); } catch (e) {}
        });
        return origSend.apply(this, arguments);
      };
    })();
    """
}

extension XHSWebBridge: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastResult = "load failed: \(error.localizedDescription)"
    }
}
