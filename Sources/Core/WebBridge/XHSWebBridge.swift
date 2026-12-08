import Foundation
import Observation
import WebKit

/// 借官方网页的登录态与签名取数据。
/// 原理：WKWebView 加载 www.xiaohongshu.com，页面自己带签名拉数据，我们只读它的 __INITIAL_STATE__。
///
/// 实现要点：
/// - 用 callAsyncJavaScript（脚本当作 async 函数体，可 await）；evaluateJavaScript 不认 Promise；
/// - 脚本跑在 .page 内容世界；
/// - 必须用桌面 UA：手机 UA 下网页版不给登录入口；
/// - 不改写页面原型；
/// - 多个 WebViewHost 可以同时挂载（根视图常驻一个、弹窗里一个），桥取最近挂载的那个；
/// - 登录态：官方会话 cookie 有一部分是「会话 cookie」，进程退出就丢，
///   所以快照进钥匙串（CookieVault）、启动时再塞回 WKWebsiteDataStore。
@Observable
final class XHSWebBridge: NSObject {
    static let defaultExploreURL = "https://www.xiaohongshu.com/explore"
    /// 桌面 UA：手机 UA 下小红书网页版只提示下载 App，没有登录入口
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private final class WeakBox {
        weak var value: WKWebView?
        init(_ value: WKWebView) { self.value = value }
    }

    private var boxes: [WeakBox] = []
    private var webView: WKWebView? { boxes.compactMap(\.value).last }

    private(set) var isLoaded = false
    private(set) var isBusy = false
    var lastResult: String = ""
    var kernelText: String = "未挂载"

    // MARK: - 统计与空闲休眠

    /// 一共发起过多少次页面加载（诊断面板用）
    private(set) var navigationCount = 0
    private(set) var lastActivityAt = Date()
    private(set) var isAsleep = false
    /// 有可见的网页界面（登录页 / 调试页）时不要休眠，否则用户正在操作页面会被刷掉
    var userFacingActive = false
    /// 空闲多久后把隐藏 WebView 挂到 about:blank，省内存与电量
    var idleTimeout: TimeInterval = 90
    private var idleTask: Task<Void, Never>?

    /// cookie 是否已经从钥匙串恢复过；没恢复之前不发起页面加载，否则第一页就是未登录态。
    /// 当前 WebView 停在哪个地址（同地址不重复加载）
    private var currentURLString: String = ""
    private var cookiesRestored = false
    private var restoreTask: Task<Void, Never>?
    private var pendingURLString: String?

    @MainActor
    func attach(_ webView: WKWebView) {
        boxes.removeAll { $0.value == nil || $0.value === webView }
        boxes.append(WeakBox(webView))
        webView.navigationDelegate = self
        isLoaded = false
        kernelText = "加载中…"
        load()
    }

    func detach(_ webView: WKWebView? = nil) {
        if let webView {
            boxes.removeAll { $0.value == nil || $0.value === webView }
        } else {
            boxes.removeAll { $0.value == nil }
        }
        if self.webView == nil {
            isLoaded = false
            kernelText = "未挂载"
        }
    }

    @MainActor
    func load(_ urlString: String = XHSWebBridge.defaultExploreURL) {
        guard let webView, let url = URL(string: urlString) else { return }
        isLoaded = false
        isAsleep = false
        currentURLString = urlString
        navigationCount += 1
        touch()
        kernelText = "加载中…"
        if cookiesRestored {
            webView.load(URLRequest(url: url))
            return
        }
        // cookie 还没恢复：先记下要去的地址，恢复完再加载
        pendingURLString = urlString
        guard restoreTask == nil else { return }
        restoreTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.restoreCookiesIfNeeded()
            self.restoreTask = nil
            self.resumePendingLoad()
        }
    }

    @MainActor
    private func resumePendingLoad() {
        guard let pending = pendingURLString else { return }
        pendingURLString = nil
        load(pending)
    }

    // MARK: - 登录态持久化（桥只负责搬运 cookie，存哪儿由 AppEnvironment 决定）

    /// 启动时由 AppEnvironment 注入：当前账号要恢复的 cookie
    var cookieProvider: (() async -> [HTTPCookie])?
    /// cookie 快照交给 AppEnvironment 落盘
    var cookieSink: (([HTTPCookie]) async -> Void)?

    /// 当前 WKWebView 里的 xiaohongshu.com cookie
    @MainActor
    func cookieSnapshot() async -> [HTTPCookie] {
        let cookies = await Self.allCookies(in: WKWebsiteDataStore.default().httpCookieStore)
        return cookies.filter { $0.domain.contains("xiaohongshu.com") }
    }

    /// 把给定 cookie 塞回 WKWebView；已经存在的同名同域 cookie 不覆盖。返回实际恢复的个数。
    @discardableResult
    @MainActor
    func restoreCookies(_ cookies: [HTTPCookie]) async -> Int {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let existing = await Self.allCookies(in: store)
        var known = Set<String>()
        for cookie in existing { known.insert("\(cookie.domain)|\(cookie.name)") }
        var restored = 0
        for cookie in cookies where !known.contains("\(cookie.domain)|\(cookie.name)") {
            await Self.setCookie(cookie, in: store)
            restored += 1
        }
        cookiesRestored = true
        if restored > 0 { lastResult = "已恢复 \(restored) 个 cookie" }
        return restored
    }

    @MainActor
    func restoreCookiesIfNeeded() async {
        guard !cookiesRestored else { return }
        let cookies = await cookieProvider?() ?? []
        _ = await restoreCookies(cookies)
    }

    /// 把当前 cookie 交给 AppEnvironment 落盘
    @MainActor
    func snapshotCookies() async {
        let mine = await cookieSnapshot()
        guard !mine.isEmpty else { return }
        await cookieSink?(mine)
        lastResult = "cookie 快照已更新（\(mine.count) 个）"
    }

    /// 清掉 WKWebView 的 cookie / localStorage / IndexedDB（切账号、退出登录都用它）
    @MainActor
    func clearWebsiteData() async {
        let store = WKWebsiteDataStore.default()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
        cookiesRestored = true
    }

    /// 退出登录：清站点数据后回到首页
    @MainActor
    func logout() async {
        await clearWebsiteData()
        lastResult = "已清空站点数据"
        load(Self.defaultExploreURL)
    }

    @MainActor
    private static func allCookies(in store: WKHTTPCookieStore) async -> [HTTPCookie] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[HTTPCookie], Never>) in
            store.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }

    @MainActor
    private static func setCookie(_ cookie: HTTPCookie, in store: WKHTTPCookieStore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            // setCookie 的 completionHandler 不带参数（没有 error）
            store.setCookie(cookie) {
                continuation.resume()
            }
        }
    }

    // MARK: - 在页面上下文执行 JS

    @MainActor
    func run(_ js: String, arguments: [String: Any] = [:], timeout: TimeInterval = 20) async -> String {
        await withTaskGroup(of: String.self) { group in
            group.addTask { [weak self] in
                guard let self else { return "{\"error\":\"bridge released\"}" }
                return await self.evaluate(js, arguments: arguments)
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
    func evaluate(_ js: String, arguments: [String: Any] = [:]) async -> String {
        guard let webView else { return "{\"error\":\"no web view\"}" }
        do {
            let value = try await webView.callAsyncJavaScript(js, arguments: arguments, in: nil, contentWorld: .page)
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

    /// 等隐藏 WebView 挂载（启动时桥比视图先跑）
    @MainActor
    func waitUntilMounted(timeout: TimeInterval = 6) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if webView != nil { return true }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return webView != nil
    }

    @MainActor
    func waitUntilReady(timeout: TimeInterval = 18) async -> Bool {
        guard webView != nil else {
            kernelText = "未挂载"
            return false
        }
        let deadline = Date().addingTimeInterval(timeout)
        var sawState = false
        while Date() < deadline, !Task.isCancelled {
            let raw = await run(Self.probeJS, timeout: 5)
            guard !Task.isCancelled else { return false }
            if let data = raw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let href = obj["href"] as? String {
                let ready = (obj["ready"] as? String) == "complete"
                let hasState = (obj["hasState"] as? Bool) ?? false
                sawState = sawState || hasState
                kernelText = "\(ready ? "complete" : "loading") · \(hasState ? "state✓" : "state✗")"
                // 只要文档加载完就算就绪：详情页不一定会带 __INITIAL_STATE__，
                // 之前强求 state 会让每次进详情都白等 25~30 秒。
                if href.contains("xiaohongshu.com"), ready {
                    isLoaded = true
                    kernelText = sawState ? "就绪" : "就绪（无状态对象）"
                    return true
                }
            } else {
                kernelText = "探测失败"
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        return false
    }

    /// 加载指定页面并等它就绪；就绪后顺手把 cookie 快照进钥匙串（会话 cookie 会被换新）。
    @MainActor
    func loadPage(_ urlString: String) async -> Bool {
        // 已经停在这个地址就别再整页重载：重载一次要几 MB 流量 + 好几秒
        if urlString == currentURLString, isLoaded, !isAsleep, webView != nil {
            return true
        }
        load(urlString)
        let ready = await waitUntilReady(timeout: 20)
        if ready { await snapshotCookies() }
        return ready
    }

    // MARK: - 账号与登录态

    /// 登录态：站点用户状态 + cookie 键名诊断（web_session 是 HttpOnly，看不到值）
    func checkLoginRaw() async -> String {
        _ = await waitUntilReady()
        return await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const user = s.user || {};
        const info = (user.userInfo && user.userInfo.value) || user.userInfo
          || (user.user && user.user.value) || user.user || null;
        const nickname = (info && (info.nickname || info.nickName || info.name)) || user.nickname || '';
        const userId = (info && (info.userId || info.id)) || user.userId || '';
        const flag = (user.loggedIn && user.loggedIn.value) ?? user.loggedIn
          ?? (user.isLogin && user.isLogin.value) ?? user.isLogin;
        const loggedIn = !!(nickname || userId || flag);
        return JSON.stringify({
          href: location.href,
          loggedIn: loggedIn,
          nickname: nickname,
          avatar: (info && (info.avatar || info.image)) || user.avatar || '',
          cookieKeys: document.cookie.split(';').map(function (c) { return c.split('=')[0].trim(); }).slice(0, 20),
          userKeys: Object.keys(user).slice(0, 20)
        });
        """)
    }

    func checkLogin() async {
        _ = await checkLoginRaw()
    }

    /// 当前登录账号（供「我」页与启动恢复用）。
    /// 返回 { href, loggedIn, info, userKeys }；info 是解包后的用户对象。
    func readAccountRaw() async -> String {
        _ = await waitUntilReady(timeout: 12)
        return await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const user = s.user || {};
        function unwrap(v) {
          if (v && typeof v === 'object' && 'value' in v) { return v.value; }
          return v;
        }
        const info = unwrap(user.userInfo) || unwrap(user.user) || unwrap(user.me) || unwrap(user.profile) || {};
        const flag = unwrap(user.loggedIn) ?? unwrap(user.isLogin) ?? unwrap(user.loginStatus);
        const loggedIn = !!(info && (info.nickname || info.nickName || info.userId || info.id)) || !!flag;
        return JSON.stringify({
          href: location.href,
          loggedIn: loggedIn,
          info: (info && typeof info === 'object') ? info : {},
          userKeys: Object.keys(user).slice(0, 30)
        });
        """)
    }

    /// 打开自己的主页读更全的账号字段（关注 / 粉丝 / 获赞与收藏 / 简介）。
    func readProfileRaw(userId: String) async -> String? {
        guard !userId.isEmpty else { return nil }
        guard await loadPage("https://www.xiaohongshu.com/user/profile/\(userId)") else { return nil }
        return await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const user = s.user || {};
        function unwrap(v) {
          if (v && typeof v === 'object' && 'value' in v) { return v.value; }
          return v;
        }
        const page = unwrap(user.userPageData) || unwrap(user.userPageDataBase) || {};
        const info = unwrap(user.userInfo) || {};
        const merged = {};
        for (const src of [info, page]) {
          if (src && typeof src === 'object') {
            for (const k of Object.keys(src)) {
              const v = src[k];
              if (v !== undefined && v !== null && v !== '') { merged[k] = v; }
            }
          }
        }
        return JSON.stringify({ href: location.href, loggedIn: true, info: merged });
        """)
    }

    /// 主页上已渲染的笔记卡片（复用首页的 note-item 结构）
    func readProfileNotes(userId: String) async -> String {
        guard !userId.isEmpty else { return "[]" }
        guard await loadPage("https://www.xiaohongshu.com/user/profile/\(userId)") else { return "[]" }
        return await readDOMCards(timeoutMs: 12000)
    }

    // MARK: - 读页面状态（官方页面自己带签名拉数据）

    /// 首页 feed 卡片数组（原始 JSON）
    func readFeedCards(timeoutMs: Int = 15000) async -> String {
        await perform(cardsJS(path: "feed", timeoutMs: timeoutMs))
    }

    /// 搜索结果卡片数组（原始 JSON）
    func readSearchCards(timeoutMs: Int = 15000) async -> String {
        await perform(cardsJS(path: "search", timeoutMs: timeoutMs))
    }

    /// DOM 兜底：官方状态对象没有更新时，直接读页面已经渲染的卡片。
    /// 官方组件结构：section.note-item[data-note-id]，a.title、.cover img、
    /// .author-wrapper .name、.author-wrapper img.author-avatar、.like-wrapper .count。
    func readDOMCards(timeoutMs: Int = 15000, scrollPasses: Int = 0, takeLast: Int = 0) async -> String {
        await perform("""
        function parseCount(text) {
          const raw = String(text || '').trim().replace(/,/g, '');
          let numberText = '';
          let dot = false;
          for (const ch of raw) {
            if (ch >= '0' && ch <= '9') { numberText += ch; continue; }
            if (ch === '.' && !dot) { numberText += ch; dot = true; continue; }
            break;
          }
          const n = Number(numberText) || 0;
          const lower = raw.toLowerCase();
          if (raw.indexOf('万') >= 0 || lower.indexOf('w') >= 0) { return Math.round(n * 10000); }
          if (raw.indexOf('千') >= 0 || lower.indexOf('k') >= 0) { return Math.round(n * 1000); }
          return Math.round(n);
        }
        function readCards() {
          const nodes = Array.from(document.querySelectorAll('section.note-item[data-note-id]'));
          return nodes.map(function (sec) {
            const id = sec.getAttribute('data-note-id') || '';
            const titleEl = sec.querySelector('a.title') || sec.querySelector('.title');
            const title = titleEl ? (titleEl.innerText || '').trim() : '';
            const link = sec.querySelector('a.title[href]') || sec.querySelector('a[href*="/explore/"]');
            const href = link ? link.href : '';
            let token = '';
            try { token = new URL(href, location.origin).searchParams.get('xsec_token') || ''; } catch (e) {}
            const img = sec.querySelector('.cover img') || sec.querySelector('img');
            const cover = img ? (img.currentSrc || img.src || img.getAttribute('data-src') || '') : '';
            const authorEl = sec.querySelector('.author-wrapper .name') || sec.querySelector('.author .name') || sec.querySelector('.name');
            const author = authorEl ? (authorEl.innerText || '').trim() : '';
            const avatarEl = sec.querySelector('.author-wrapper img.author-avatar')
              || sec.querySelector('.author-wrapper .avatar-container img')
              || sec.querySelector('.author-wrapper img')
              || sec.querySelector('.author img');
            const avatar = avatarEl ? (avatarEl.currentSrc || avatarEl.src || avatarEl.getAttribute('data-src') || '') : '';
            const authorLink = sec.querySelector('.author-wrapper a.author[href]')
              || sec.querySelector('.author-wrapper a[href*="/user/profile/"]');
            let authorId = '';
            try {
              const authorHref = authorLink ? (authorLink.getAttribute('href') || '') : '';
              const marker = '/user/profile/';
              const at = authorHref.indexOf(marker);
              if (at >= 0) {
                const rest = authorHref.slice(at + marker.length);
                let id = '';
                for (const ch of rest) {
                  const isDigit = ch >= '0' && ch <= '9';
                  const isLower = ch >= 'a' && ch <= 'z';
                  const isUpper = ch >= 'A' && ch <= 'Z';
                  if (isDigit || isLower || isUpper) { id += ch; } else { break; }
                }
                authorId = id;
              }
            } catch (e) {}
            const likeEl = sec.querySelector('.like-wrapper .count, .like-container .count, .footer .count, .interact .count, .like .count');
            const likedCount = parseCount(likeEl ? likeEl.innerText : '');
            const dw = Number(sec.getAttribute('data-width')) || 0;
            const dh = Number(sec.getAttribute('data-height')) || 0;
            const width = (img && img.naturalWidth) || dw;
            const height = (img && img.naturalHeight) || dh;
            const isVideo = !!sec.querySelector('.play-icon, video');
            const poiEl = sec.querySelector('.poi, .location, .footer .poi, .card-bottom .location');
            let poiName = '';
            let poiDistance = '';
            if (poiEl) {
              const text = (poiEl.innerText || '').trim();
              const parts = text.split(' ').filter(function (p) { return p.length > 0; });
              poiName = parts[0] || '';
              poiDistance = parts.length > 1 ? parts[parts.length - 1] : '';
            }
            return {
              id: id,
              xsecToken: token,
              noteCard: {
                noteId: id,
                displayTitle: title,
                type: isVideo ? 'video' : 'normal',
                user: { nickname: author, avatar: avatar, userId: authorId },
                cover: { urlDefault: cover, url: cover, width: width, height: height },
                interactInfo: { likedCount: likedCount },
                poi: { name: poiName, distance: poiDistance }
              }
            };
          }).filter(function (item) { return !!item.id; });
        }
        const deadline = Date.now() + \(timeoutMs);
        let cards = readCards();
        const passes = \(scrollPasses);
        if (passes > 0) {
          // 滚到底触发官方无限流，拿到比首屏更新的一批。
          // 必须校验「卡片数量真的变多了」：视口太小或页面没接管滚动时，
          // 单纯 scrollTo 不会触发加载，之前就是这样刷不出新帖。
          let lastCount = cards.length;
          for (let i = 0; i < passes; i++) {
            window.scrollTo(0, document.body.scrollHeight);
            await new Promise(function (r) { setTimeout(r, 900); });
            let next = readCards();
            if (next.length <= lastCount) {
              window.scrollBy(0, 700);
              await new Promise(function (r) { setTimeout(r, 800); });
              next = readCards();
            }
            if (next.length > lastCount) { cards = next; lastCount = next.length; }
          }
          window.scrollTo(0, 0);
        } else {
          let scrolls = 0;
          while (!cards.length && Date.now() < deadline) {
            if (scrolls < 3) { window.scrollBy(0, 700); scrolls += 1; }
            await new Promise(function (r) { setTimeout(r, 500); });
            cards = readCards();
          }
        }
        const limit = \(takeLast);
        if (limit > 0 && cards.length > limit) { cards = cards.slice(cards.length - limit); }
        return JSON.stringify(cards);
        """)
    }

    /// 给调试页用：直接返回卡片数量和首卡 DOM，确认选择器是否命中。
    func readDOMDebug() async -> String {
        await perform("""
        const nodes = Array.from(document.querySelectorAll('section.note-item[data-note-id]'));
        return JSON.stringify({
          href: location.href,
          count: nodes.length,
          first: nodes.length ? nodes[0].outerHTML.slice(0, 2500) : ''
        });
        """)
    }

    /// 笔记详情对象（原始 JSON）。
    /// 必须按 noteId 取：官方 SPA 的 noteDetailMap 会同时留着上一篇，
    /// 直接取 Object.values(map)[0] 就会出现「点第二篇显示第一篇」。
    func readNoteDetailJSON(noteId: String, timeoutMs: Int = 15000) async -> String {
        await perform("""
        const target = \(Self.jsQuote(noteId));
        const deadline = Date.now() + \(timeoutMs);
        let note = null;
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          const map = (s.note && s.note.noteDetailMap) || {};
          let entry = map[target] || null;
          if (!entry) {
            for (const key of Object.keys(map)) {
              const value = map[key];
              const candidate = value && (value.note || value);
              if (candidate && (candidate.noteId === target || key === target)) { entry = value; break; }
            }
          }
          if (entry) { note = entry.note || entry; break; }
          await new Promise(function (r) { setTimeout(r, 400); });
        }
        return JSON.stringify(note || {});
        """)
    }

    private func cardsJS(path: String, timeoutMs: Int) -> String {
        """
        function findCards(node, depth) {
          if (!node || depth > 5) { return null; }
          if (Array.isArray(node)) {
            if (node.length && node[0] && (node[0].noteCard || node[0].displayTitle || node[0].noteId)) { return node; }
            for (const item of node) {
              const hit = findCards(item, depth + 1);
              if (hit) { return hit; }
            }
            return null;
          }
          if (typeof node === 'object') {
            for (const k of Object.keys(node)) {
              const hit = findCards(node[k], depth + 1);
              if (hit) { return hit; }
            }
          }
          return null;
        }
        const deadline = Date.now() + \(timeoutMs);
        let feeds = [];
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          feeds = (s.\(path) && s.\(path).feeds) || [];
          if (!feeds.length) { feeds = findCards(s, 0) || []; }
          if (feeds.length) { break; }
          await new Promise(function (r) { setTimeout(r, 500); });
        }
        return JSON.stringify(feeds);
        """
    }

    /// 搜索联想：加载搜索页，读站点状态里的 suggestions / hintWord。
    /// 字段名做了多候选兜底（keyword/name/text/word/suggest/content/title/value），
    /// 取不到就返回空数组，不猜结构。
    func readSearchSuggestions(keyword: String) async -> String {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        guard await loadPage("https://www.xiaohongshu.com/search_result?keyword=\(encoded)") else {
            return "[]"
        }
        return await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const search = s.search || {};
        const raw = search.suggestions || search.suggestionList || search.suggest || [];
        const list = Array.isArray(raw) ? raw : (raw.list || raw.items || raw.data || []);
        const words = [];
        for (const item of list) {
          if (typeof item === 'string') { words.push(item); continue; }
          if (!item || typeof item !== 'object') { continue; }
          const t = item.keyword || item.name || item.text || item.word || item.suggest
            || item.content || item.title || item.value;
          if (typeof t === 'string' && t.trim()) { words.push(t.trim()); }
        }
        if (!words.length && typeof search.hintWord === 'string' && search.hintWord.trim()) {
          words.push(search.hintWord.trim());
        }
        return JSON.stringify(words);
        """)
    }

    /// 评论区：先滚几次触发懒加载，再读状态里的评论列表。
    /// 列表与游标字段都做了多候选兜底，取不到就返回空列表。
    func readCommentsJSON(scrollTimes: Int = 3) async -> String {
        await perform("""
        for (let i = 0; i < \(scrollTimes); i++) {
          window.scrollTo(0, document.body.scrollHeight);
          await new Promise(function (r) { setTimeout(r, 700); });
        }
        const s = window.__INITIAL_STATE__ || {};
        const note = s.note || {};
        const map = note.noteDetailMap || {};
        const first = Object.values(map)[0];
        const noteObj = first ? (first.note || first) : {};
        const comments = noteObj.comments || note.comments || (first && first.comments) || {};
        let list = [];
        if (Array.isArray(comments)) {
          list = comments;
        } else {
          list = comments.list || comments.comments || comments.items || comments.data || [];
        }
        const cursor = comments.cursor || comments.nextCursor || comments.next_cursor
          || comments.pageToken || comments.page_token || null;
        return JSON.stringify({
          list: Array.isArray(list) ? list : [],
          cursor: cursor,
          hasMore: !!(comments.hasMore || comments.has_more || cursor)
        });
        """)
    }

    func readState() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const feeds = (s.feed && s.feed.feeds) || [];
        const first = feeds.length ? feeds[0] : null;
        return JSON.stringify({
          href: location.href,
          feeds: feeds.length,
          firstKeys: first ? Object.keys(first) : [],
          head: first ? JSON.stringify(first).slice(0, 1200) : ''
        });
        """)
    }

    // MARK: - 调试探针

    func readFeedState() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const feeds = (s.feed && s.feed.feeds) || [];
        const first = feeds.length ? feeds[0] : null;
        return JSON.stringify({
          href: location.href,
          count: feeds.length,
          firstKeys: first ? Object.keys(first) : [],
          head: first ? JSON.stringify(first).slice(0, 1500) : ''
        });
        """)
    }

    func readSearchState() async {
        await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const feeds = (s.search && s.search.feeds) || [];
        const first = feeds.length ? feeds[0] : null;
        return JSON.stringify({
          href: location.href,
          count: feeds.length,
          firstKeys: first ? Object.keys(first) : [],
          head: first ? JSON.stringify(first).slice(0, 1500) : ''
        });
        """)
    }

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

    /// 在页面里找到「登录」入口并点开登录弹窗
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
    @MainActor
    func perform(_ js: String, arguments: [String: Any] = [:]) async -> String {
        isBusy = true
        lastResult = "运行中…"
        touch()
        let result = await run(js, arguments: arguments)
        lastResult = result
        isBusy = false
        return result
    }

    // MARK: - 空闲休眠（省内存与电量）

    /// 记录一次活动，并把休眠定时器重新计时
    @MainActor
    func touch() {
        lastActivityAt = Date()
        scheduleIdleSleep()
    }

    @MainActor
    private func scheduleIdleSleep() {
        idleTask?.cancel()
        guard idleTimeout > 0 else {
            idleTask = nil
            return
        }
        let timeout = idleTimeout
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.sleep()
        }
    }

    /// 把隐藏 WebView 挂到 about:blank：WebContent 进程可以被回收，页面里的定时器与视频全部停掉。
    @MainActor
    func sleep() {
        guard !isAsleep, !userFacingActive, let webView else { return }
        isAsleep = true
        isLoaded = false
        kernelText = "已休眠"
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    @MainActor
    func wake() {
        guard isAsleep else { return }
        isAsleep = false
        load(Self.defaultExploreURL)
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
