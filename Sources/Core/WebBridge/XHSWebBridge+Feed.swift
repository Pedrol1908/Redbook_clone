import Foundation

/// 首页与搜索的扩展读取：频道、关注流、热搜、筛选、相关推荐、评论子回复与点赞、用户分栏、关注粉丝列表。
extension XHSWebBridge {
    // MARK: - 首页频道

    /// 读官方首页顶部的频道名（推荐 / 穿搭 / 美食 …）
    func readChannels() async -> [String] {
        let raw = await perform("""
        const nodes = Array.from(document.querySelectorAll('.channel-container .channel, .channels .channel, .channel'));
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
        const nodes = Array.from(document.querySelectorAll('.channel-container .channel, .channels .channel, .channel'));
        const hit = nodes.find(function (n) { return (n.innerText || '').trim() === target; });
        if (!hit) return JSON.stringify({ ok: false });
        hit.click();
        await new Promise(function (r) { setTimeout(r, 1500); });
        return JSON.stringify({ ok: true });
        """)
        return raw.contains("\"ok\":true")
    }

    /// 关注流：官方首页的「关注」频道
    func loadFollowFeed() async -> Bool {
        _ = await loadPage("https://www.xiaohongshu.com/explore?channel_type=follow")
        let clicked = await selectChannel("关注")
        if !clicked {
            await perform("""
            const nodes = Array.from(document.querySelectorAll('a, button, span, div'));
            const hit = nodes.find(function (n) { return (n.innerText || '').trim() === '关注' && n.offsetParent !== null; });
            if (hit) { hit.click(); }
            await new Promise(function (r) { setTimeout(r, 1500); });
            return JSON.stringify({ ok: !!hit });
            """)
        }
        return true
    }

    // MARK: - 搜索

    /// 热搜榜：优先读页面状态，读不到再读 DOM
    func readHotSearch() async -> [String] {
        _ = await loadPage("https://www.xiaohongshu.com/search_result?keyword=%E7%83%AD%E9%97%A8")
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
            const t = (node.innerText || '').trim().split('\n')[0];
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
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        var url = "https://www.xiaohongshu.com/search_result?keyword=\(encoded)&source=web_search_result_notes"
        if onlyVideo { url += "&type=51" }
        switch sort {
        case "time_descending": url += "&sort=time_descending"
        case "popularity_descending": url += "&sort=popularity_descending"
        default: break
        }
        return url
    }

    // MARK: - 详情扩展

    /// 详情页的相关推荐：官方详情页底部/右侧也是 note-item 结构
    func readRelatedCards() async -> String {
        await readDOMCards(timeoutMs: 8000)
    }

    /// 收藏面板：官方点收藏后会弹「选择专辑」，这里补一次确定
    func confirmCollectIfNeeded() async {
        _ = await perform("""
        const deadline = Date.now() + 2500;
        while (Date.now() < deadline) {
          const nodes = Array.from(document.querySelectorAll('button, .btn, .confirm, [role="button"]'));
          const hit = nodes.find(function (n) {
            const t = (n.innerText || '').trim();
            return n.offsetParent !== null && (t === '确定' || t === '完成' || t === '保存' || t === '收藏');
          });
          if (hit) { hit.click(); await new Promise(function (r) { setTimeout(r, 400); }); return JSON.stringify({ ok: true }); }
          await new Promise(function (r) { setTimeout(r, 300); });
        }
        return JSON.stringify({ ok: false });
        """)
    }

    /// 评论点赞：点该条评论自己的 like 按钮
    func toggleCommentLike(commentId: String) async -> Bool {
        let raw = await perform("""
        const target = \(Self.jsQuote(commentId));
        const node = document.getElementById('comment-' + target) || document.querySelector('[data-comment-id="' + target + '"]');
        if (!node) return JSON.stringify({ ok: false });
        const like = node.querySelector('.like-wrapper, .like, .comment-like');
        if (!like) return JSON.stringify({ ok: false });
        like.click();
        await new Promise(function (r) { setTimeout(r, 900); });
        return JSON.stringify({ ok: true });
        """)
        return raw.contains("\"ok\":true")
    }

    /// 读评论（含楼中楼）。
    /// 官方评论是进详情页之后异步拉的，刚加载完时 noteDetailMap 里还没有 comments，
    /// 所以要「滚动触发 + 轮询等待 + DOM 兜底」，一次读不到就再等。
    func readCommentsWithReplies(scrollTimes: Int = 3, timeoutMs: Int = 12000) async -> String {
        await perform("""
        function collect() {
          const s = window.__INITIAL_STATE__ || {};
          const note = s.note || {};
          const map = note.noteDetailMap || {};
          const first = Object.values(map)[0];
          const noteObj = first ? (first.note || first) : {};
          const comments = noteObj.comments || note.comments || (first && first.comments) || {};
          let list = Array.isArray(comments) ? comments : (comments.list || comments.comments || comments.items || comments.data || []);
          const out = (Array.isArray(list) ? list : []).map(function (item) {
            const subs = item.subComments || item.sub_comments || item.replies || [];
            return {
              comment: item,
              replies: Array.isArray(subs) ? subs : (subs.list || subs.items || [])
            };
          });
          return { list: out, cursor: comments.cursor || null, hasMore: !!comments.hasMore };
        }
        function collectDOM() {
          const nodes = Array.from(document.querySelectorAll('.comment-item'));
          return nodes.map(function (node) {
            const nameEl = node.querySelector('.name, .author .name, .username');
            const contentEl = node.querySelector('.content, .note-text, .desc');
            const likeEl = node.querySelector('.like-wrapper .count, .count');
            const img = node.querySelector('img');
            const id = (node.id || '').replace('comment-', '') || (node.getAttribute('data-comment-id') || '');
            return {
              comment: {
                commentId: id,
                content: contentEl ? (contentEl.innerText || '').trim() : '',
                user: {
                  nickname: nameEl ? (nameEl.innerText || '').trim() : '',
                  avatar: img ? (img.currentSrc || img.src || '') : ''
                },
                interactInfo: { likedCount: likeEl ? (likeEl.innerText || '').trim() : '0' }
              },
              replies: []
            };
          }).filter(function (item) { return item.comment.content; });
        }
        const deadline = Date.now() + \(timeoutMs);
        let result = { list: [], cursor: null, hasMore: false };
        let rounds = 0;
        while (Date.now() < deadline) {
          result = collect();
          if (result.list.length) { break; }
          // 评论区在页面底部，滚下去才会触发官方拉评论
          if (rounds < \(scrollTimes)) {
            window.scrollTo(0, document.body.scrollHeight);
            rounds += 1;
          } else {
            window.scrollBy(0, 400);
          }
          await new Promise(function (r) { setTimeout(r, 700); });
        }
        if (!result.list.length) {
          const domList = collectDOM();
          if (domList.length) { result.list = domList; }
        }
        window.scrollTo(0, 0);
        return JSON.stringify(result);
        """)
    }

    // MARK: - 用户主页分栏

    /// 切换官方用户主页的 tab：note / collect / liked
    func selectUserTab(_ tab: String) async -> Bool {
        let raw = await perform("""
        const target = \(Self.jsQuote(tab));
        const labels = { note: ['笔记'], collect: ['收藏'], liked: ['赞过'] };
        const wanted = labels[target] || ['笔记'];
        const nodes = Array.from(document.querySelectorAll('.user-tab, .tab-item, .reds-tab-item, [role="tab"]'));
        const hit = nodes.find(function (n) {
          const t = (n.innerText || '').trim();
          return wanted.some(function (w) { return t.indexOf(w) >= 0; });
        });
        if (!hit) return JSON.stringify({ ok: false });
        hit.click();
        await new Promise(function (r) { setTimeout(r, 1800); });
        return JSON.stringify({ ok: true });
        """)
        return raw.contains("\"ok\":true")
    }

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

    /// 把官方消息列表滚到底，触发加载更多
    func scrollNotifications() async {
        _ = await perform("""
        const list = document.querySelector('.notification-list, .message-list, .notice-list, .notifications');
        if (list) { list.scrollTop = list.scrollHeight; } else { window.scrollTo(0, document.body.scrollHeight); }
        await new Promise(function (r) { setTimeout(r, 1200); });
        return JSON.stringify({ ok: true });
        """)
    }

    /// 消息未读数
    func readUnreadCount() async -> Int {
        let raw = await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const n = (s.notification && s.notification.notificationCount) || {};
        return JSON.stringify({ unread: n.unreadCount || 0, mentions: n.mentions || 0, likes: n.likes || 0, connections: n.connections || 0 });
        """)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let unread = obj["unread"] as? Int else { return 0 }
        return unread
    }

    /// 回复某条评论：找到该评论的「回复」按钮 → 填内容 → 发送
    func replyToComment(commentId: String, text: String) async -> String {
        await perform("""
        const target = \(Self.jsQuote(commentId));
        const content = \(Self.jsQuote(text));
        const node = document.getElementById('comment-' + target) || document.querySelector('[data-comment-id="' + target + '"]');
        if (!node) return JSON.stringify({ ok: false, reason: 'no-comment' });
        const candidates = Array.from(node.querySelectorAll('button, span, div, a'));
        const replyBtn = candidates.find(function (b) {
          const t = (b.innerText || '').trim();
          return b.offsetParent !== null && (t === '回复' || t === '回复他');
        });
        if (replyBtn) {
          replyBtn.click();
          await new Promise(function (r) { setTimeout(r, 900); });
        }
        const input = document.querySelector('#content-textarea, .comment-input textarea, .comment-input [contenteditable="true"], .input-box textarea, textarea');
        if (!input) return JSON.stringify({ ok: false, reason: 'no-input' });
        const tag = input.tagName.toLowerCase();
        if (tag === 'textarea' || tag === 'input') {
          const proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value');
          if (setter && setter.set) { setter.set.call(input, content); } else { input.value = content; }
        } else {
          input.textContent = content;
        }
        input.dispatchEvent(new Event('input', { bubbles: true }));
        input.dispatchEvent(new Event('change', { bubbles: true }));
        await new Promise(function (r) { setTimeout(r, 400); });
        const send = Array.from(document.querySelectorAll('button, .btn, [role="button"]')).find(function (b) {
          const t = (b.innerText || '').trim();
          return b.offsetParent !== null && (t === '发送' || t === '发布' || t === '评论');
        });
        if (!send) return JSON.stringify({ ok: false, reason: 'no-send' });
        send.click();
        await new Promise(function (r) { setTimeout(r, 2000); });
        return JSON.stringify({ ok: true });
        """)
    }
}

