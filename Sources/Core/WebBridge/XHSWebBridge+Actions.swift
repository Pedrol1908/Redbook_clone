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
      const entry = map[id];
      const note = entry ? (entry.note || entry) : {};
      const info = (note && note.interactInfo) || {};
      function active(selector, fallback) {
        const el = document.querySelector('.engage-bar ' + selector + ', .interaction-container ' + selector);
        const pressed = el?.getAttribute('aria-pressed');
        if (pressed != null) return pressed === 'true';
        if (el?.matches('.active,.liked,.collected')) return true;
        const use = el?.querySelector('use');
        const symbol = use?.getAttribute('href') || use?.getAttribute('xlink:href') || '';
        if (['#liked','#collected'].includes(symbol)) return true;
        if (['#like','#collect'].includes(symbol)) return false;
        return !!fallback;
      }
      return {
        liked: active('.like-wrapper', info.liked),
        collected: active('.collect-wrapper', info.collected),
        followed: !!info.followed,
        likedCount: document.querySelector('.engage-bar .like-wrapper .count')?.innerText || String(info.likedCount ?? 0),
        collectedCount: document.querySelector('.engage-bar .collect-wrapper .count')?.innerText || String(info.collectedCount ?? 0),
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
        if (location.pathname.split('/').filter(Boolean).pop() !== id) return '{}';
        function findTarget() {
          const scopes = ['.engage-bar', '.interaction-container', '.note-container .interact-container'];
          for (const scope of scopes) {
            const root = document.querySelector(scope);
            if (!root) continue;
            const el = root.querySelector('\(selector)');
            if (el && !el.closest('.comment-item,.note-item') && el.getClientRects().length) return el;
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
        if (location.pathname.split('/')[3] !== \(Self.jsQuote(userId))) return '{}';
        function findFollow() {
          const selectors = [
            '.note-detail-follow-btn button.follow-button',
            '.user-info button.follow-button',
            '.user-header .follow-button',
            '.user-page .user-info .follow-button'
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
        const current = findFollow();
        if (!current) return '{}';
        const after = isFollowed(current);
        return JSON.stringify({ ok: true, followed: after, changed: before !== after });
        """)
    }

    /// 回复必须先定位到这条评论，定位失败时不要改发成顶层评论。
    func postComment(noteId: String, token: String?, text: String, replyTo: String? = nil) async -> String {
        guard await ensureNotePage(noteId: noteId, token: token) else { return "{}" }
        return await perform("""
        const noteID = \(Self.jsQuote(noteId));
        const text = \(Self.jsQuote(text));
        const replyID = \(Self.jsQuote(replyTo ?? ""));
        const onNote = () => location.pathname.split('/').filter(Boolean).pop() === noteID;
        if (!onNote()) return '{}';
        const visible = el => !!el && el.getClientRects().length > 0;
        const inputField = () => Array.from(document.querySelectorAll('#content-textarea,.comment-input textarea,.comment-input [contenteditable="true"],.interaction-container textarea,.interaction-container [contenteditable="true"]')).find(visible);
        if (replyID) {
          const node = document.getElementById('comment-' + replyID) ||
            Array.from(document.querySelectorAll('[data-comment-id]')).find(n => n.dataset.commentId === replyID);
          if (!node) return '{}';
          const reply = Array.from(node.querySelectorAll('button,span,[role="button"],a,.reply'))
            .find(el => visible(el) && /^(回复|回复他|回复她)$/.test(el.innerText.trim()) && el.closest('.comment-item') === node);
          if (!reply) return '{}';
          reply.click();
          await new Promise(resolve => setTimeout(resolve, 500));
        } else if (!inputField()) {
          document.querySelector('.engage-bar .chat-wrapper')?.click();
          await new Promise(resolve => setTimeout(resolve, 500));
        }
        const input = inputField();
        const container = input?.closest('.comment-input, .input-box, .interaction-container, .engage-bar, .input-container');
        if (!onNote() || !container) return '{}';
        if (!replyID && container.querySelector('.reply-to, .reply-info, [data-reply-id]')) return '{}';
        const postedCount = () => Array.from(document.querySelectorAll('.comment-item .content, .comment-item .note-text'))
          .filter(el => el.innerText.trim().endsWith(text)).length;
        const before = postedCount();
        input.focus();
        if (input.isContentEditable) input.textContent = text;
        else if (input instanceof HTMLTextAreaElement) {
          Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(input, text);
        } else return '{}';
        input.dispatchEvent(new Event('input',{bubbles:true}));
        await new Promise(resolve => setTimeout(resolve, 300));
        const send = Array.from(container.querySelectorAll('button, .btn, .submit, [role="button"]'))
          .find(el => visible(el) && !el.disabled && /^(发送|发布|发送评论)$/.test(el.innerText.trim()));
        if (!send || !onNote()) return '{}';
        send.click();
        const end = Date.now() + 5000;
        do {
          await new Promise(resolve => setTimeout(resolve, 300));
          if (!onNote()) return '{}';
          if (postedCount() > before) return JSON.stringify({ok:true});
        } while (Date.now() < end);
        return '{}';
        """)
    }

    /// 用户搜索：官方搜索页 type=54，结果在 state.search.userLists
    func readUserSearchCards(keyword: String) async -> String {
        guard let url = URL.xhsOfficialSearch(keyword: keyword),
              await loadPage(url.absoluteString + "&type=54") else { return "[]" }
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
}
