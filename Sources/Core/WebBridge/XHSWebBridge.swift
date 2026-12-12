import Foundation
import Observation
import WebKit

@Observable
final class XHSWebBridge: NSObject {
    static let defaultExploreURL = "https://www.xiaohongshu.com/explore"
    let dataStore: WKWebsiteDataStore
    let expectedUserID: String?
    @ObservationIgnored private weak var webView: WKWebView?
    @ObservationIgnored private var navigation: WKNavigation?
    @ObservationIgnored var accountChanged: (@MainActor (XHSAccount?) -> Void)?
    private(set) var isLoaded = false
    private(set) var isAsleep = false
    private(set) var loadFailed = false
    private(set) var kernelText = "未挂载"
    private(set) var host = "www.xiaohongshu.com"
    private var requestedURL: String?
    var userFacingActive = false
    var idleTimeout: TimeInterval = 90
    @ObservationIgnored private var idleTask: Task<Void, Never>?

    @MainActor
    init(dataStore: WKWebsiteDataStore, expectedUserID: String? = nil) {
        self.dataStore = dataStore
        self.expectedUserID = expectedUserID
    }

    static func isOfficialPage(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return host == "xiaohongshu.com" || host.hasSuffix(".xiaohongshu.com")
    }

    @MainActor
    func attach(_ view: WKWebView) {
        webView = view
        view.navigationDelegate = self
        navigation = nil
        requestedURL = nil
        isAsleep = false
        isLoaded = false
        loadFailed = false
        kernelText = "已挂载"
    }

    @MainActor
    func detach(_ view: WKWebView) {
        guard webView === view else { return }
        idleTask?.cancel()
        webView = nil
        navigation = nil
        isLoaded = false
        kernelText = "未挂载"
    }

    @MainActor
    func load(_ urlString: String = XHSWebBridge.defaultExploreURL) {
        guard let webView, let url = URL(string: urlString), Self.isOfficialPage(url) else { return }
        requestedURL = urlString
        isLoaded = false
        isAsleep = false
        loadFailed = false
        kernelText = "加载中…"
        touch()
        navigation = webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    @MainActor
    func waitUntilMounted(timeout: TimeInterval = 6) async -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while webView == nil, Date.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
        }
        return webView != nil && !Task.isCancelled
    }

    @MainActor
    func waitUntilReady(timeout: TimeInterval = 18) async -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while let webView, !Task.isCancelled, Date.now < deadline {
            if loadFailed || isAsleep { return false }
            if isLoaded, Self.isOfficialPage(webView.url) { return true }
            try? await Task.sleep(for: .milliseconds(140))
        }
        return false
    }

    @MainActor
    func loadPage(_ urlString: String, forceReload: Bool = false) async -> Bool {
        guard Self.isOfficialPage(URL(string: urlString)), await waitUntilMounted() else { return false }
        // 等这一次导航提交，避免刚发起跳转就把上一页的 readyState 当作新页面。
        if forceReload || requestedURL != urlString || isAsleep || loadFailed ||
            (isLoaded && webView?.url?.path != URL(string: urlString)?.path) {
            load(urlString)
        }
        guard await waitUntilReady(timeout: 25), requestedURL == urlString else { return false }
        touch()
        return true
    }

    @MainActor
    func logout() async {
        webView?.stopLoading()
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    @MainActor
    func run(_ js: String, arguments: [String: Any] = [:]) async -> String {
        guard let webView, Self.isOfficialPage(webView.url), !Task.isCancelled else { return "{}" }
        do {
            let script = """
            if (location.origin !== 'https://www.xiaohongshu.com') return '{}';
            \(js)
            """
            let value = try await webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
            guard !Task.isCancelled, self.webView === webView else { return "{}" }
            return value as? String ?? "{}"
        } catch {
            return "{}"
        }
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
        await perform("""
        const deadline = Date.now() + \(timeoutMs);
        const unwrap = raw => raw?.value ?? raw?._value ?? raw;
        do {
          const feed = unwrap(window.__INITIAL_STATE__?.feed);
          const cards = unwrap(feed?.feeds);
          if (Array.isArray(cards) && cards.length) return JSON.stringify(cards);
          await new Promise(resolve => setTimeout(resolve, 250));
        } while (Date.now() < deadline);
        return '[]';
        """)
    }

    /// 搜索结果卡片数组（原始 JSON）
    func readSearchCards(timeoutMs: Int = 15000) async -> String {
        await perform(cardsJS(path: "search", timeoutMs: timeoutMs))
    }

    /// DOM 兜底：官方状态对象没有更新时，直接读页面已经渲染的卡片。
    /// 官方组件结构：section.note-item[data-note-id]，a.title、.cover img、
    /// .author-wrapper .name、.author-wrapper img.author-avatar、.like-wrapper .count。
    func readDOMCards(timeoutMs: Int = 15000, scrollPasses: Int = 0) async -> String {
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
          const nodes = Array.from(document.querySelectorAll('section.note-item, .feeds-container .note-item'));
          return nodes.map(function (sec) {
            const permalink = sec.querySelector('a[href*="/explore/"], a[href*="/search_result/"]');
            const key = permalink ? permalink.pathname.split('/').filter(Boolean).pop() : '';
            const id = sec.getAttribute('data-note-id') || key || '';
            const titleEl = sec.querySelector('a.title') || sec.querySelector('.title');
            const title = titleEl ? (titleEl.innerText || '').trim() : '';
            const link = permalink || sec.querySelector('a.title[href]');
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
        const cards = new Map();
        function collect() {
          for (const item of readCards()) cards.set(item.id, item);
        }
        function scrollArea() {
          let el = document.querySelector('section.note-item, .feeds-container .note-item')?.parentElement;
          while (el) {
            if (el.scrollHeight > el.clientHeight && /auto|scroll/.test(getComputedStyle(el).overflowY)) return el;
            el = el.parentElement;
          }
          return document.scrollingElement || document.documentElement;
        }
        collect();
        while (!cards.size && Date.now() < deadline) {
          await new Promise(resolve => setTimeout(resolve, 250));
          collect();
        }
        for (let pass = 0; cards.size && pass < \(scrollPasses); pass++) {
          const area = scrollArea();
          const before = cards.size;
          area.scrollTop = area.scrollHeight;
          // 虚拟列表会复用节点，按笔记 ID 判断有没有新内容，保留滚动位置供下次翻页。
          do {
            await new Promise(resolve => setTimeout(resolve, 350));
            collect();
          } while (cards.size === before && Date.now() < deadline);
        }
        return JSON.stringify(Array.from(cards.values()));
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
            if (node.length && node[0] && (node[0].noteCard || node[0].note_card || node[0].displayTitle || node[0].noteId)) { return node; }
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
          if (!feeds.length) { feeds = findCards(s.\(path), 0) || []; }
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

    @discardableResult
    @MainActor
    func perform(_ js: String, arguments: [String: Any] = [:]) async -> String {
        touch()
        return await run(js, arguments: arguments)
    }

    // MARK: - 空闲休眠（省内存与电量）

    /// 记录一次活动，并把休眠定时器重新计时
    @MainActor
    func touch() {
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

}

extension XHSWebBridge: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.targetFrame?.isMainFrame == false || url?.absoluteString == "about:blank" {
            decisionHandler(.allow)
        } else if !Self.isOfficialPage(url) {
            decisionHandler(.cancel)
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            if let url { load(url.absoluteString) }
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        self.navigation = navigation
        isLoaded = false
        loadFailed = false
        kernelText = "加载中…"
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let name = webView.url?.host { host = name }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard self.navigation === navigation, !isAsleep else { return }
        isLoaded = Self.isOfficialPage(webView.url)
        kernelText = isLoaded ? "已加载" : "等待官网"
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard self.navigation === navigation, (error as? URLError)?.code != .cancelled else { return }
        loadFailed = true
        isLoaded = false
        kernelText = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        loadFailed = true
        kernelText = "网页已关闭，请重新加载"
    }
}
