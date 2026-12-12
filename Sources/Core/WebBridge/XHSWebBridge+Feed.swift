import Foundation

/// 首页与搜索的扩展读取：频道、关注流、热搜、筛选、相关推荐、评论子回复与点赞、用户分栏、关注粉丝列表。
extension XHSWebBridge {
    // MARK: - 首页频道

    /// 读官方首页顶部的频道名（推荐 / 穿搭 / 美食 …）
    func readChannels() async -> [String] {
        let raw = await perform("""
        const nodes = Array.from(document.querySelectorAll('.channel-container .channel, .channels .channel, .channel-item, .channel'))
          .filter(el => el.getClientRects().length);
        const names = [];
        for (const node of nodes) {
          const text = (node.innerText || '').trim();
          if (text && text.length <= 8 && names.indexOf(text) < 0) { names.push(text); }
        }
        return JSON.stringify(names);
        """)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return list
    }

    /// 点官方首页的某个频道，然后返回是否点中
    func selectChannel(_ name: String) async -> Bool {
        let raw = await perform("""
        const target = \(Self.jsQuote(name));
        const nodes = Array.from(document.querySelectorAll('.channel-container .channel, .channels .channel, .channel-item, .channel'))
          .filter(el => el.getClientRects().length);
        const hit = nodes.find(function (n) { return (n.innerText || '').trim() === target; });
        if (!hit) return JSON.stringify({ ok: false });
        if (hit.matches('.active,.selected,[aria-selected="true"]')) return JSON.stringify({ok:true});
        const ids = () => Array.from(document.querySelectorAll('section.note-item, .feeds-container .note-item'))
          .filter(el => el.getClientRects().length)
          .map(el => el.dataset.noteId || el.querySelector('a[href*="/explore/"]')?.pathname || '').join(',');
        const old = ids();
        hit.click();
        const end = Date.now() + 5500;
        do {
          await new Promise(resolve => setTimeout(resolve, 240));
          const next = ids();
          if (next && next !== old) return JSON.stringify({ok:true});
        } while (Date.now() < end);
        return JSON.stringify({ok:false});
        """)
        return raw.contains("\"ok\":true")
    }

    // MARK: - 搜索

    /// 热搜榜：优先读页面状态，读不到再读 DOM
    func readHotSearch() async -> [String] {
        guard await loadPage("https://www.xiaohongshu.com/search_result?keyword=%E7%83%AD%E9%97%A8") else { return [] }
        let raw = await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const search = s.search || {};
        const raw = search.hotSearch || search.hotWordList || search.hotList || search.trending || [];
        const list = Array.isArray(raw) ? raw : (raw.list || raw.items || raw.data || []);
        const words = [];
        for (const item of list) {
          if (typeof item === 'string') { words.push(item); continue; }
          if (!item || typeof item !== 'object') { continue; }
          const t = item.title || item.word || item.keyword || item.name || item.text;
          if (typeof t === 'string' && t.trim()) { words.push(t.trim()); }
        }
        if (!words.length) {
          const nodes = Array.from(document.querySelectorAll('.hot-search-item, .hot-item, .trending-item, .hotword'));
          for (const node of nodes) {
            const t = (node.innerText || '').trim().split('\\n')[0];
            if (t && t.length <= 24) { words.push(t); }
          }
        }
        return JSON.stringify(words.slice(0, 20));
        """)
        guard let data = raw.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return list
    }

    /// 带筛选的搜索：sort = general / time_descending / popularity_descending；onlyVideo 走 type=51
    func searchURL(keyword: String, sort: String, onlyVideo: Bool) -> String {
        guard let search = URL.xhsOfficialSearch(keyword: keyword) else { return "" }
        var url = search.absoluteString + "&source=web_search_result_notes"
        if onlyVideo { url += "&type=51" }
        switch sort {
        case "time_descending": url += "&sort=time_descending"
        case "popularity_descending": url += "&sort=popularity_descending"
        default: break
        }
        return url
    }

    // MARK: - 详情扩展

    func toggleCommentLike(noteId: String, commentId: String) async -> Bool {
        let raw = await perform("""
        if (location.pathname.split('/').filter(Boolean).pop() !== \(Self.jsQuote(noteId))) return '';
        const id = \(Self.jsQuote(commentId));
        const read = () => {
          const node = document.getElementById('comment-' + id) ||
            Array.from(document.querySelectorAll('[data-comment-id]')).find(el => el.dataset.commentId === id);
          return node?.querySelector('.like-wrapper, .like, .comment-like');
        };
        const state = el => [el.getAttribute('aria-pressed'),el.className,el.innerText,el.querySelector('use')?.getAttribute('href')].join('|');
        const button = read();
        if (!button) return '';
        const before = state(button);
        button.click();
        await new Promise(resolve => setTimeout(resolve, 1000));
        const after = read();
        return after && state(after) !== before ? 'changed' : '';
        """)
        return raw == "changed"
    }

    /// 同一个页面状态可能留有多篇笔记。框定笔记后再合并滚动加载的评论和楼中楼。
    func readCommentsWithReplies(noteId: String, cursor: String?, timeoutMs: Int = 4500) async -> String {
        await perform("""
        const id = \(Self.jsQuote(noteId));
        const previous = \(Self.jsQuote(cursor ?? ""));
        const unwrap = x => x?.value ?? x?._value ?? x;
        const deadline = Date.now() + \(timeoutMs);
        function row(el) {
          const field = s => (el.querySelector(s)?.innerText || '').trim();
          const author = el.querySelector('a[href*="/user/profile/"]');
          return {
            commentId: (el.id || '').replace(/^comment-/, '') || el.dataset.commentId,
            content: field('.content, .note-text, .desc'),
            user: {nickname: field('.name, .author .name, .username'),
              avatar: el.querySelector('.avatar img, img.avatar, .author img')?.src || '',
              userId: author?.pathname.split('/')[3] || ''},
            interactInfo: {likedCount: field('.like-wrapper .count, .like .count'),
              liked: !!el.querySelector('.like-wrapper.active,.like-wrapper.liked,.like-wrapper[aria-pressed="true"]')},
            createTime: field('.date, .time')
          };
        }
        function collect() {
          if (location.pathname.split('/').filter(Boolean).pop() !== id) return null;
          const store = unwrap(window.__INITIAL_STATE__?.note);
          const entry = unwrap(unwrap(store?.noteDetailMap)?.[id]);
          const comments = unwrap(entry?.comments) || unwrap(entry?.note?.comments) || {};
          const raw = Array.isArray(comments) ? comments : unwrap(comments.list || comments.comments || comments.items || comments.data);
          const results = new Map();
          for (const c of Array.isArray(raw) ? raw : []) {
            const key = c.commentId || c.comment_id || c.id;
            if (!key) continue;
            const subs = unwrap(c.subComments || c.sub_comments || c.replies) || [];
            results.set(String(key), {comment:c, replies:Array.isArray(subs) ? subs : (subs.list || subs.items || [])});
          }
          for (const el of document.querySelectorAll('.comment-item')) {
            if (el.parentElement.closest('.comment-item, .reply-container, .sub-comments')) continue;
            const item = row(el);
            if (!item.commentId || !item.content) continue;
            const existing = results.get(item.commentId) || {comment:item,replies:[]};
            const group = el.closest('.parent-comment') || el;
            const replies = new Map(existing.replies.map(v => [String(v.commentId || v.comment_id || v.id),v]));
            for (const sub of group.querySelectorAll('.comment-item')) {
              if (sub === el) continue;
              const child = row(sub);
              if (child.commentId && child.content && !replies.has(child.commentId)) replies.set(child.commentId,child);
            }
            existing.replies = Array.from(replies.values());
            results.set(item.commentId,existing);
          }
          const list = Array.from(results.values());
          const tail = list[list.length-1]?.comment;
          const end = document.querySelector('.comments-container .end-container, .comments-container .no-more');
          const more = unwrap(comments.hasMore ?? comments.has_more);
          const next = String(unwrap(comments.cursor) || tail?.commentId || tail?.id || '');
          return {list, cursor:next, hasMore: !!next && !end && more !== false && more !== 0};
        }
        const cards = () => document.querySelector('.comments-container, .comments-list, .note-scroller, .comment-list');
        function advance() {
          let el = cards();
          while (el && !(el.scrollHeight > el.clientHeight && /scroll|auto/.test(getComputedStyle(el).overflowY))) {
            el = el.parentElement;
          }
          el = el || document.scrollingElement || document.documentElement;
          if (previous) el.scrollTop = el.scrollHeight;
          else cards()?.scrollIntoView({block:'nearest'});
        }
        let result = collect();
        if (!result) return '{}';
        const count = result.list.length;
        if (previous || !count) advance();
        while (Date.now() < deadline) {
          if (!previous && result.list.length) break;
          if (previous && (result.list.length > count || result.cursor !== previous && result.list.length)) break;
          if (!result.hasMore && result.list.length) break;
          await new Promise(resolve => setTimeout(resolve, 250));
          result = collect();
          if (!result) return '{}';
        }
        return JSON.stringify(result);
        """)
    }

    // MARK: - 用户主页分栏

    /// 关注 / 粉丝列表：点开官方弹窗后读里面的用户项
    func readFollowList(userId: String, kind: String) async -> String {
        guard !userId.isEmpty else { return "[]" }
        _ = await loadPage("https://www.xiaohongshu.com/user/profile/\(userId)")
        let opened = await perform("""
        const target = \(Self.jsQuote(kind));
        const labels = target == 'fans' ? ['粉丝'] : ['关注'];
        const nodes = Array.from(document.querySelectorAll('.user-interactions div, .user-info div, .info div, span, button'));
        const hit = nodes.find(function (n) {
          const t = (n.innerText || '').trim();
          return n.offsetParent !== null && labels.some(function (w) { return t.indexOf(w) === 0 && t.length <= 12; });
        });
        if (hit) { hit.click(); await new Promise(function (r) { setTimeout(r, 1500); }); }
        return JSON.stringify({ ok: !!hit });
        """)
        guard opened.contains("\"ok\":true") else { return "[]" }
        return await perform("""
        const nodes = Array.from(document.querySelectorAll('.user-list .user-item, .follow-list .user-item, .user-item, .user-card'));
        const out = nodes.map(function (node) {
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
          const descEl = node.querySelector('.desc');
          return {
            userId: id,
            nickname: nameEl ? (nameEl.innerText || '').trim() : '',
            avatar: img ? (img.currentSrc || img.src || '') : '',
            desc: descEl ? (descEl.innerText || '').trim() : ''
          };
        }).filter(function (item) { return !!item.userId; });
        return JSON.stringify(out);
        """)
    }
}
