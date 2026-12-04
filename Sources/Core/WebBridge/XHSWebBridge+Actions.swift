import Foundation
import WebKit

/// 写操作与扩展读取：全部在官方页面上下文里完成（点官方按钮 / 填官方输入框），
/// 这样签名、cookie、风控参数都由页面自己带上；我们自己不发裸请求（网关会拒）。
extension XHSWebBridge {
    /// 把 Swift 字符串安全地转成 JS 字面量
    static func jsQuote(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: []),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(json.dropFirst().dropLast())
    }

    /// 读当前笔记的互动状态（点赞 / 收藏 / 关注 + 计数），官方权威字段在 note.interactInfo
    private static let noteStateJS = """
    function noteState(id) {
      const s = window.__INITIAL_STATE__ || {};
      const map = (s.note && s.note.noteDetailMap) || {};
      const entry = map[id] || Object.values(map)[0];
      const note = entry ? (entry.note || entry) : {};
      const info = (note && note.interactInfo) || {};
      return {
        liked: !!info.liked,
        collected: !!info.collected,
        followed: !!info.followed,
        likedCount: info.likedCount == null ? '' : String(info.likedCount),
        collectedCount: info.collectedCount == null ? '' : String(info.collectedCount),
        commentCount: info.commentCount == null ? '' : String(info.commentCount)
      };
    }
    """

    /// 确保隐藏 WebView 停在这篇笔记的详情页上
    func ensureNotePage(noteId: String, token: String?) async -> Bool {
        var url = "https://www.xiaohongshu.com/explore/\(noteId)"
        if let token, !token.isEmpty {
            url += "?xsec_token=\(token)&xsec_source=pc_feed"
        }
        return await loadPage(url)
    }

    private func toggleEngage(noteId: String, token: String?, selector: String, flag: String, count: String) async -> String {
        guard await ensureNotePage(noteId: noteId, token: token) else {
            return "{\"ok\":false,\"reason\":\"页面未就绪\"}"
        }
        let js = Self.noteStateJS + """

        const id = \(Self.jsQuote(noteId));
        function findTarget() {
          const scopes = ['.engage-bar', '.interaction-container', '.note-container', '#noteContainer', 'body'];
          for (const scope of scopes) {
            const root = document.querySelector(scope);
            if (!root) continue;
            const el = root.querySelector('\(selector)');
            if (el) return el;
          }
          return null;
        }
        const el = findTarget();
        if (!el) return JSON.stringify({ ok: false, reason: 'not-found' });
        const before = noteState(id);
        el.click();
        const deadline = Date.now() + 6000;
        let after = noteState(id);
        while (Date.now() < deadline && after.\(flag) === before.\(flag) && after.\(count) === before.\(count)) {
          await new Promise(function (r) { setTimeout(r, 300); });
          after = noteState(id);
        }
        return JSON.stringify({ ok: true, state: after, changed: after.\(flag) !== before.\(flag) });
        """
        return await perform(js)
    }

    /// 点赞 / 取消点赞（点官方 .like-wrapper）
    func toggleLike(noteId: String, token: String?) async -> String {
        await toggleEngage(noteId: noteId, token: token, selector: ".like-wrapper", flag: "liked", count: "likedCount")
    }

    /// 收藏 / 取消收藏（点官方 .collect-wrapper）
    func toggleCollect(noteId: String, token: String?) async -> String {
        await toggleEngage(noteId: noteId, token: token, selector: ".collect-wrapper", flag: "collected", count: "collectedCount")
    }

    /// 关注 / 取关（点官方 .follow-button）
    func toggleFollow(userId: String) async -> String {
        guard !userId.isEmpty else { return "{\"ok\":false,\"reason\":\"no-user\"}" }
        guard await loadPage("https://www.xiaohongshu.com/user/profile/\(userId)") else {
            return "{\"ok\":false,\"reason\":\"页面未就绪\"}"
        }
        return await perform("""
        function findFollow() {
          const selectors = [
            '.note-detail-follow-btn button.follow-button',
            '.user-info button.follow-button',
            'button.follow-button',
            '.follow-button'
          ];
          for (const sel of selectors) {
            const el = document.querySelector(sel);
            if (el) return el;
          }
          return null;
        }
        function isFollowed(el) {
          if (!el) return false;
          if ((el.className || '').indexOf('followed') >= 0) return true;
          const t = (el.innerText || '').trim();
          return t.indexOf('已关注') >= 0 || t.indexOf('互相关注') >= 0;
        }
        const el = findFollow();
        if (!el) return JSON.stringify({ ok: false, reason: 'not-found' });
        const before = isFollowed(el);
        el.click();
        await new Promise(function (r) { setTimeout(r, 1800); });
        const after = isFollowed(findFollow());
        return JSON.stringify({ ok: true, followed: after, changed: before !== after });
        """)
    }

    /// 发评论：找到官方评论输入框，填内容，点发送
    func postComment(noteId: String, token: String?, text: String) async -> String {
        guard await ensureNotePage(noteId: noteId, token: token) else {
            return "{\"ok\":false,\"reason\":\"页面未就绪\"}"
        }
        let js = Self.noteStateJS + """

        const id = \(Self.jsQuote(noteId));
        const text = \(Self.jsQuote(text));
        function visible(el) { return !!el && el.offsetParent !== null; }
        function findInput() {
          const selectors = [
            '#content-textarea',
            '.comment-input textarea',
            '.comment-input input',
            '.comment-input [contenteditable="true"]',
            '.input-box textarea',
            '.input-box input',
            '.input-box [contenteditable="true"]',
            'textarea[placeholder*="说点"]',
            'input[placeholder*="说点"]',
            '[contenteditable="true"][data-placeholder*="说点"]',
            '.interaction-container textarea',
            '.interaction-container [contenteditable="true"]'
          ];
          for (const sel of selectors) {
            const el = document.querySelector(sel);
            if (visible(el)) return el;
          }
          const all = Array.from(document.querySelectorAll('textarea, [contenteditable="true"]'));
          return all.find(visible) || null;
        }
        function setValue(el, value) {
          const tag = el.tagName.toLowerCase();
          if (tag === 'textarea' || tag === 'input') {
            const proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value');
            if (setter && setter.set) { setter.set.call(el, value); } else { el.value = value; }
          } else {
            el.textContent = value;
          }
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        function findSend() {
          const scopes = ['.comment-input', '.input-box', '.interaction-container', '.comment-container', 'body'];
          for (const scope of scopes) {
            const root = document.querySelector(scope);
            if (!root) continue;
            const buttons = Array.from(root.querySelectorAll('button, .btn, .submit, [role="button"]'));
            const hit = buttons.find(function (b) {
              const t = (b.innerText || '').trim();
              return t === '发送' || t === '发布' || t === '评论' || t === '发送评论';
            });
            if (hit) return hit;
          }
          return null;
        }
        const chat = document.querySelector('.engage-bar .chat-wrapper') || document.querySelector('.chat-wrapper');
        if (chat && !findInput()) {
          chat.click();
          await new Promise(function (r) { setTimeout(r, 900); });
        }
        const input = findInput();
        if (!input) return JSON.stringify({ ok: false, reason: 'no-input' });
        input.focus();
        setValue(input, text);
        await new Promise(function (r) { setTimeout(r, 400); });
        const send = findSend();
        if (!send) return JSON.stringify({ ok: false, reason: 'no-send' });
        send.click();
        await new Promise(function (r) { setTimeout(r, 2600); });
        return JSON.stringify({ ok: true, state: noteState(id) });
        """
        return await perform(js)
    }

    /// 用户搜索：官方搜索页 type=54，结果在 state.search.userLists
    func readUserSearchCards(keyword: String) async -> String {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        guard await loadPage("https://www.xiaohongshu.com/search_result?keyword=\(encoded)&type=54") else { return "[]" }
        return await perform("""
        const deadline = Date.now() + 12000;
        let list = [];
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          const search = s.search || {};
          const raw = search.userLists || search.users || search.userList || [];
          list = Array.isArray(raw) ? raw : (raw.list || raw.items || raw.data || []);
          if (list.length) break;
          await new Promise(function (r) { setTimeout(r, 600); });
        }
        if (!list.length) {
          const nodes = Array.from(document.querySelectorAll('.user-item, .user-card, .user-list-item'));
          list = nodes.map(function (node) {
            const link = node.querySelector('a[href*="/user/profile/"]');
            const href = link ? (link.getAttribute('href') || '') : '';
            const marker = '/user/profile/';
            const at = href.indexOf(marker);
            let id = '';
            if (at >= 0) {
              const rest = href.slice(at + marker.length);
              for (const ch of rest) {
                if ((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')) { id += ch; } else { break; }
              }
            }
            const nameEl = node.querySelector('.name, .username, .nickname');
            const img = node.querySelector('img');
            const descEl = node.querySelector('.desc, .description');
            return {
              userId: id,
              nickname: nameEl ? (nameEl.innerText || '').trim() : '',
              avatar: img ? (img.currentSrc || img.src || '') : '',
              desc: descEl ? (descEl.innerText || '').trim() : ''
            };
          }).filter(function (item) { return !!item.userId; });
        }
        return JSON.stringify(list);
        """)
    }

    /// 消息中心：官方全局 store 里的 notification.notificationMap[kind].messageList
    func readNotifications(kind: String) async -> String {
        _ = await loadPage("https://www.xiaohongshu.com/notification")
        return await perform("""
        const kind = \(Self.jsQuote(kind));
        const deadline = Date.now() + 12000;
        let out = { list: [], cursor: '', hasMore: false, counts: {}, href: location.href, domCount: 0 };
        while (Date.now() < deadline) {
          const s = window.__INITIAL_STATE__ || {};
          const n = s.notification || {};
          const map = n.notificationMap || {};
          const bucket = map[kind] || {};
          const list = bucket.messageList || bucket.list || [];
          out = {
            list: Array.isArray(list) ? list : [],
            cursor: bucket.cursor || '',
            hasMore: !!bucket.hasMore,
            counts: n.notificationCount || {},
            href: location.href,
            domCount: 0
          };
          if (out.list.length) break;
          await new Promise(function (r) { setTimeout(r, 700); });
        }
        if (!out.list.length) {
          out.domCount = document.querySelectorAll('.notification-item, .message-item, .notice-item').length;
        }
        return JSON.stringify(out);
        """)
    }

    /// 创作服务平台发布页：把标题 / 正文填进页面的输入框（选择器随官方改版会变，填不上就返回 filled=0）
    func fillPublishPage(title: String, body: String) async -> String {
        return await perform("""
        const titleText = \(Self.jsQuote(title));
        const bodyText = \(Self.jsQuote(body));
        function setNative(el, value) {
          const tag = el.tagName.toLowerCase();
          if (tag === 'textarea' || tag === 'input') {
            const proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value');
            if (setter && setter.set) { setter.set.call(el, value); } else { el.value = value; }
          } else {
            el.textContent = value;
          }
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        const inputs = Array.from(document.querySelectorAll('input[type="text"], input:not([type]), textarea, [contenteditable="true"]'));
        let filled = 0;
        for (const el of inputs) {
          const ph = (el.getAttribute('placeholder') || el.getAttribute('data-placeholder') || '').trim();
          if (ph.indexOf('标题') >= 0 && titleText) { setNative(el, titleText); filled += 1; continue; }
          if ((ph.indexOf('正文') >= 0 || ph.indexOf('内容') >= 0 || ph.indexOf('说点什么') >= 0) && bodyText) {
            setNative(el, bodyText);
            filled += 1;
          }
        }
        return JSON.stringify({ ok: filled > 0, filled: filled, inputs: inputs.length, href: location.href });
        """)
    }

    /// 发布页注入图片：用 DataTransfer 往 input[type=file] 里塞文件（页面没这个输入框就返回 false）
    func injectPublishImages(base64Images: [String], names: [String]) async -> String {
        let js = """
        const images = arguments.images || [];
        const names = arguments.names || [];
        const input = document.querySelector('input[type="file"]');
        if (!input) return JSON.stringify({ ok: false, reason: 'no-file-input', href: location.href });
        try {
          const dt = new DataTransfer();
          for (let i = 0; i < images.length; i++) {
            const bin = atob(images[i]);
            const bytes = new Uint8Array(bin.length);
            for (let j = 0; j < bin.length; j++) { bytes[j] = bin.charCodeAt(j); }
            const file = new File([bytes], names[i] || ('image' + i + '.jpg'), { type: 'image/jpeg' });
            dt.items.add(file);
          }
          input.files = dt.files;
          input.dispatchEvent(new Event('change', { bubbles: true }));
          return JSON.stringify({ ok: true, count: dt.files.length });
        } catch (e) {
          return JSON.stringify({ ok: false, reason: String((e && e.message) || e) });
        }
        """
        return await perform(js, arguments: ["images": base64Images, "names": names])
    }
}
