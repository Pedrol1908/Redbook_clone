import Foundation

extension XHSWebBridge {
    @MainActor
    func openLoginModal() async -> Bool {
        guard !Task.isCancelled, await waitUntilReady(), !Task.isCancelled else { return false }
        let raw = await perform("""
        if (location.origin !== 'https://www.xiaohongshu.com') return JSON.stringify({ ok: false });
        function visible(el) { return !!el && el.offsetParent !== null; }
        function hasModal() {
          const containers = document.querySelectorAll('.login-container, .login-modal, .reds-login-container, [class*="login-modal"], [class*="loginContainer"]');
          return Array.from(containers).some(visible);
        }
        if (hasModal()) return JSON.stringify({ ok: true });
        const nodes = Array.from(document.querySelectorAll('button, a, span, div'));
        const entry = nodes.find(function (el) {
          const t = (el.innerText || '').trim();
          return visible(el) && (t === '登录' || t === '登录/注册' || t === '立即登录');
        });
        if (!entry) return JSON.stringify({ ok: false });
        entry.click();
        await new Promise(function (r) { setTimeout(r, 1000); });
        return JSON.stringify({ ok: hasModal() });
        """)
        return raw.contains("\"ok\":true")
    }

    @MainActor
    func switchToQRCodeTab() async {
        guard !Task.isCancelled else { return }
        _ = await perform("""
        if (location.origin !== 'https://www.xiaohongshu.com') return;
        function visible(el) { return !!el && el.offsetParent !== null; }
        const containers = document.querySelectorAll('.login-container, .login-modal, .reds-login-container, [class*="login-modal"], [class*="loginContainer"]');
        const dialog = Array.from(containers).find(visible);
        if (!dialog) return;
        const nodes = Array.from(dialog.querySelectorAll('button, a, [role="button"], [role="tab"], span'));
        const hit = nodes.find(function (n) {
          const labels = [n.getAttribute('aria-label'), n.getAttribute('title'), n.innerText];
          return visible(n) && labels.some(label => /^(扫码登录|二维码登录|切换扫码登录)$/.test((label || '').trim()));
        });
        if (hit) hit.click();
        """)
    }
}
