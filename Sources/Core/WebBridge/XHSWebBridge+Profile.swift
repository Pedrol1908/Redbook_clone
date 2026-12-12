import Foundation

enum ProfileSection: String, CaseIterable, Hashable {
    case note = "笔记"
    case collect = "收藏"
    case liked = "赞过"

    var localKind: InteractionLog.Kind? {
        switch self {
        case .note: return nil
        case .collect: return .collected
        case .liked: return .liked
        }
    }
}

extension XHSWebBridge {
    /// 别人的主页也包含当前登录者的 userInfo，只有与目标 ID 相同的字段才能用于展示。
    func currentProfile(userID: String) async -> XHSAccount? {
        let raw = await perform("""
        const id = \(Self.jsQuote(userID));
        if (location.pathname.split('/')[3] !== id) return '{}';
        const unwrap = x => x?.value ?? x?._value ?? x;
        const user = unwrap(window.__INITIAL_STATE__?.user) || {};
        const page = unwrap(user.userPageData) || unwrap(user.userPageDataBase) || {};
        const basic = unwrap(page.basicInfo) || unwrap(page.basic_info) || page;
        const selfInfo = unwrap(user.userInfo) || {};
        const userID = row => String(row?.userId || row?.user_id || row?.id || '');
        if (userID(basic) && userID(basic) !== id) return '{}';
        const own = userID(selfInfo) === id ? selfInfo : {};
        const root = document.querySelector('.user-page, .user-info, .user-header') || document;
        const text = selector => (root.querySelector(selector)?.innerText || '').trim();
        const counts = unwrap(page.interactions) || [];
        function count(keys, label) {
          const row = Array.isArray(counts) && counts.find(x => keys.includes(x.type) || x.name === label);
          if (row) return row.count ?? row.value;
          for (const key of keys) {
            if (basic[key] != null && typeof basic[key] !== 'boolean') return basic[key];
          }
          const block = Array.from(root.querySelectorAll('.user-interactions > div, .interactions > div'))
            .find(el => el.innerText.includes(label));
          return block?.querySelector('.count, .num')?.innerText || '';
        }
        const nickname = basic.nickname || basic.nickName || text('.user-name, .nickname') || own.nickname || '';
        const avatar = basic.image || basic.images || basic.avatar || root.querySelector('.user-image img,.user-avatar img,img.user-image')?.src || own.avatar || '';
        const redId = basic.redId || basic.red_id || text('.user-redId, .user-red-id').replace(/^小红书号[：: ]*/, '') || own.redId || '';
        const followText = text('.follow-button');
        const info = {userId: id, nickname, avatar, redId,
          desc: basic.desc || basic.description || text('.user-desc') || own.desc || '',
          ipLocation: basic.ipLocation || basic.ip_location || own.ipLocation || '',
          location: basic.location || own.location || '',
          follows: count(['follows','following','followCount'], '关注'),
          fans: count(['fans','followers','fansCount'], '粉丝'),
          interaction: count(['interaction','interactionCount','likeAndCollect'], '获赞与收藏'),
          followed: followText ? /已关注|互相关注/.test(followText) : (basic.followed ?? basic.isFollowed ?? false)
        };
        if (!nickname && !avatar && !redId) return '{}';
        return JSON.stringify({loggedIn: false, info});
        """)
        guard let profile = XHSAccount(bridgeJSON: raw), profile.userId == userID else { return nil }
        return profile
    }

    /// 切换后等到原列表退出。隐藏的分栏和网站未开放的分栏都不能复用笔记列表。
    func openProfileSection(_ section: ProfileSection, userID: String) async -> Bool {
        let result = await perform("""
        const id = \(Self.jsQuote(userID));
        const target = \(Self.jsQuote(section.rawValue));
        if (location.pathname.split('/')[3] !== id) return '';
        const labels = target === '赞过' ? ['赞过','喜欢'] : [target];
        const buttons = Array.from(document.querySelectorAll('.user-tab, .user-tabs .tab, .tab-item, .reds-tab-item, [role="tab"]'));
        const selected = buttons.find(el => el.getClientRects().length && labels.some(word => el.innerText.trim().startsWith(word)));
        if (!selected) return target === '笔记' ? 'default' : '';
        if (selected.matches('[disabled],[aria-disabled="true"]')) return '';
        if (selected.matches('.active,.selected,.reds-tab-item-active,[aria-selected="true"]')) return 'active';
        if (target === '笔记') return 'default';
        const ids = () => Array.from(document.querySelectorAll('section.note-item, .feeds-container .note-item'))
          .filter(el => el.getClientRects().length && !el.closest('[aria-hidden="true"]'))
          .map(el => el.dataset.noteId || el.querySelector('a[href*="/explore/"]')?.pathname || '').join(',');
        const old = ids();
        selected.click();
        const end = Date.now() + 4200;
        do {
          await new Promise(resolve => setTimeout(resolve, 180));
          if (location.pathname.split('/')[3] !== id) return '';
          const next = ids();
          if (next && next !== old) return 'changed';
        } while (Date.now() < end);
        return '';
        """)
        return ["active", "default", "changed"].contains(result)
    }
}
