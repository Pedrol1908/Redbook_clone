import Foundation

extension XHSWebBridge {
    /// 只打开官网入口。用户在官网完成扫码、验证码和安全验证。
    @MainActor
    func openLoginModal() async -> Bool {
        guard isLoaded, !Task.isCancelled else { return false }
        let result = await perform("""
        const visible = el => el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
        if (Array.from(document.querySelectorAll('.login-container, .login-modal, [role="dialog"], .reds-login-container, [class*="login-modal"], input[type="tel"], input[autocomplete="one-time-code"]')).some(visible)) return 'present';
        const entry = Array.from(document.querySelectorAll('aside button, nav button, header button, a, .login-btn, .login-button, .side-bar button'))
          .find(el => visible(el) && !el.closest('form, [role="dialog"]') && !el.matches('[type="submit"]') &&
            /^(登录|登录\\/注册|立即登录)$/.test(el.innerText.trim()));
        if (!entry) return '';
        entry.click();
        return 'present';
        """)
        return result == "present"
    }

    /// 访客也可能有昵称和 ID。只认当前用户的登录标志或导航栏中的个人主页，不读取表单。
    @MainActor
    func accountOnPage() async -> XHSAccount? {
        guard isLoaded else { return nil }
        let raw = await perform("""
        const visible = el => el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
        const dialogs = document.querySelectorAll('.login-container, .login-modal, .reds-login-container, [class*="login-modal"]');
        if (Array.from(dialogs).some(visible)) return '{}';
        const unwrap = item => item?.value ?? item?._value ?? item;
        const user = unwrap(window.__INITIAL_STATE__?.user) || {};
        const info = unwrap(user.userInfo) || unwrap(user.me) || unwrap(user.user) || {};
        const logged = unwrap(user.loggedIn) ?? unwrap(user.isLogin) ?? unwrap(user.isLoggedIn) ?? unwrap(user.loginStatus);
        const guest = unwrap(info.guest) ?? unwrap(info.isGuest) ?? unwrap(user.guest);
        const links = document.querySelectorAll('aside a[href*="/user/profile/"], nav a[href*="/user/profile/"], .side-bar a[href*="/user/profile/"], .sidebar a[href*="/user/profile/"], a.user[href*="/user/profile/"]');
        const mine = Array.from(links).find(el => visible(el) && el.origin === location.origin &&
          /^(我|个人主页|我的主页)$/.test((el.innerText || el.getAttribute('aria-label') || '').trim()));
        const ownId = mine ? mine.pathname.split('/')[3] : '';
        const id = String(ownId || info.userId || info.user_id || info.id || '');
        const signedIn = !!ownId || (guest !== true && guest !== 1 && logged !== false && logged !== 0 &&
          (logged === true || logged === 1 || guest === false));
        if (!signedIn || !id || !/^[a-zA-Z0-9_-]+$/.test(id)) return '{}';
        const same = !ownId || (String(info.userId || info.user_id || info.id || '') === ownId && guest !== true);
        return JSON.stringify({loggedIn: true, guest: false, info: {
          userId: id, nickname: same ? (info.nickname || info.nickName || info.name || '') : '',
          avatar: (same && (info.avatar || info.image || info.avatarUrl)) || mine?.querySelector('img')?.src || '',
          redId: same ? (info.redId || info.red_id || '') : '',
          desc: same ? (info.desc || info.description || '') : ''
        }});
        """)
        guard let account = XHSAccount(bridgeJSON: raw), account.isLoggedIn, !account.userId.isEmpty else { return nil }
        return account
    }

    @MainActor
    func confirmedViewer(timeout: TimeInterval = 4) async -> XHSAccount? {
        let deadline = Date.now.addingTimeInterval(timeout)
        repeat {
            if let viewer = await accountOnPage() { return viewer }
            if Task.isCancelled || loadFailed || Date.now >= deadline { return nil }
            try? await Task.sleep(for: .milliseconds(300))
        } while !Task.isCancelled
        return nil
    }

    @MainActor
    func verifyFeedOwner() async throws {
        guard let expectedUserID else { return }
        let viewer = await confirmedViewer()
        try Task.checkCancellation()
        guard let viewer, viewer.userId == expectedUserID else {
            accountChanged?(nil)
            throw APIError.accountSessionUnavailable
        }
        accountChanged?(viewer)
    }
}
