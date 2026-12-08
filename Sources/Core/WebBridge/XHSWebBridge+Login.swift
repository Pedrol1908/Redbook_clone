import Foundation

/// 登录步骤结果：ok 成功；needsManual 表示这一步官方页面不配合，应该切到内嵌官方页让用户手点。
struct LoginStepResult {
    var ok: Bool = false
    var message: String = ""
    var needsManual: Bool = false
}

/// 原生登录：UI 是原生的，动作驱动官方登录弹窗完成。
///
/// 为什么不自己发接口：发码 / 登录接口要 x-s 签名和 x-s-common，
/// 签名函数 _webmsxyw 是运行时由 signConfig 脚本注入的，还要 a1 指纹。
/// 直接驱动官方弹窗等于让官方页面自己签名、自己带指纹，成功率最高；
/// 官方一旦弹滑块 / 安全码，就交给内嵌官方页让用户手动完成。
extension XHSWebBridge {
    // MARK: - 打开登录弹窗

    func openLoginModal() async -> Bool {
        guard await loadPage("https://www.xiaohongshu.com/explore") else { return false }
        let raw = await perform("""
        function visible(el) { return !!el && el.offsetParent !== null; }
        function hasModal() {
          return !!document.querySelector('.login-container, .login-modal, .reds-login-container, [class*="login-modal"], [class*="loginContainer"]');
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

    // MARK: - 手机号

    /// 把手机号填进官方弹窗的输入框
    func fillPhone(_ phone: String, areaCode: String) async -> LoginStepResult {
        let raw = await perform("""
        const phone = \(Self.jsQuote(phone));
        function visible(el) { return !!el && el.offsetParent !== null; }
        function setNative(el, value) {
          const tag = el.tagName.toLowerCase();
          const proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value');
          if (setter && setter.set) { setter.set.call(el, value); } else { el.value = value; }
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        const inputs = Array.from(document.querySelectorAll('input'));
        const phoneInput = inputs.find(function (el) {
          const ph = (el.getAttribute('placeholder') || '');
          return visible(el) && (ph.indexOf('手机') >= 0 || el.type === 'tel');
        }) || inputs.find(function (el) { return visible(el) && el.type !== 'checkbox'; });
        if (!phoneInput) return JSON.stringify({ ok: false, needsManual: true, message: '没找到手机号输入框' });
        phoneInput.focus();
        setNative(phoneInput, phone);
        await new Promise(function (r) { setTimeout(r, 300); });
        return JSON.stringify({ ok: true, message: '手机号已填入' });
        """)
        return Self.parseLoginStep(raw)
    }

    /// 点官方的「获取验证码」
    func requestSMSCode() async -> LoginStepResult {
        let raw = await perform("""
        function visible(el) { return !!el && el.offsetParent !== null; }
        const nodes = Array.from(document.querySelectorAll('button, span, div, a'));
        const hit = nodes.find(function (b) {
          const t = (b.innerText || '').trim();
          return visible(b) && (t === '获取验证码' || t === '发送验证码' || t === '获取短信验证码' || t === '发送');
        });
        if (!hit) return JSON.stringify({ ok: false, needsManual: true, message: '没找到「获取验证码」按钮' });
        hit.click();
        await new Promise(function (r) { setTimeout(r, 1600); });
        const errEl = document.querySelector('.login-container .error, .error-tip, .reds-toast, .toast, [class*="error"]');
        const err = errEl ? (errEl.innerText || '').trim() : '';
        if (err) return JSON.stringify({ ok: false, needsManual: true, message: err });
        return JSON.stringify({ ok: true, message: '验证码已发送' });
        """)
        return Self.parseLoginStep(raw)
    }

    /// 填验证码并点登录
    func submitSMSCode(_ code: String) async -> LoginStepResult {
        let raw = await perform("""
        const code = \(Self.jsQuote(code));
        function visible(el) { return !!el && el.offsetParent !== null; }
        function setNative(el, value) {
          const tag = el.tagName.toLowerCase();
          const proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value');
          if (setter && setter.set) { setter.set.call(el, value); } else { el.value = value; }
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        const inputs = Array.from(document.querySelectorAll('input'));
        const codeInput = inputs.find(function (el) {
          const ph = (el.getAttribute('placeholder') || '');
          return visible(el) && (ph.indexOf('验证码') >= 0 || ph.indexOf('code') >= 0);
        });
        if (!codeInput) return JSON.stringify({ ok: false, needsManual: true, message: '没找到验证码输入框' });
        setNative(codeInput, code);
        await new Promise(function (r) { setTimeout(r, 300); });
        const buttons = Array.from(document.querySelectorAll('button, .btn, [role="button"]'));
        const submit = buttons.find(function (b) {
          const t = (b.innerText || '').trim();
          return visible(b) && (t === '登录' || t === '立即登录' || t === '确认登录');
        });
        if (!submit) return JSON.stringify({ ok: false, needsManual: true, message: '没找到登录按钮' });
        submit.click();
        await new Promise(function (r) { setTimeout(r, 2600); });
        const s = window.__INITIAL_STATE__ || {};
        const user = s.user || {};
        const info = (user.userInfo && user.userInfo.value) || user.userInfo || {};
        const loggedIn = !!(info.nickname || info.userId);
        return JSON.stringify({
          ok: loggedIn,
          needsManual: !loggedIn,
          message: loggedIn ? '登录成功' : '登录没完成，可能触发了安全验证'
        });
        """)
        return Self.parseLoginStep(raw)
    }

    // MARK: - 扫码

    /// 切到官方的扫码 / 微信登录 tab
    func switchToQRCodeTab() async -> Bool {
        let raw = await perform("""
        function visible(el) { return !!el && el.offsetParent !== null; }
        const nodes = Array.from(document.querySelectorAll('span, div, button, a'));
        const hit = nodes.find(function (n) {
          const t = (n.innerText || '').trim();
          return visible(n) && (t === '扫码登录' || t === '二维码登录' || t === '微信登录');
        });
        if (!hit) return JSON.stringify({ ok: false });
        hit.click();
        await new Promise(function (r) { setTimeout(r, 1400); });
        return JSON.stringify({ ok: true });
        """)
        return raw.contains("\"ok\":true")
    }

    /// 读官方弹窗里的二维码（data:image base64 或图片地址）
    func readQRCodeImage() async -> String {
        let raw = await perform("""
        function visible(el) { return !!el && el.offsetParent !== null; }
        const nodes = Array.from(document.querySelectorAll('img, canvas'));
        const hit = nodes.find(function (el) {
          const cls = String(el.className || '');
          const src = el.currentSrc || el.src || '';
          return visible(el) && (cls.indexOf('qr') >= 0 || src.indexOf('data:image') >= 0 || src.indexOf('qrcode') >= 0);
        });
        if (!hit) return JSON.stringify({ image: '' });
        if (hit.tagName.toLowerCase() === 'canvas') {
          try { return JSON.stringify({ image: hit.toDataURL('image/png') }); } catch (e) { return JSON.stringify({ image: '' }); }
        }
        return JSON.stringify({ image: hit.currentSrc || hit.src || '' });
        """)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let image = obj["image"] as? String else { return "" }
        return image
    }

    /// 轮询是否已登录（扫码确认后官方页面会把 userInfo 写进去）
    func checkLoggedIn() async -> Bool {
        let raw = await perform("""
        const s = window.__INITIAL_STATE__ || {};
        const user = s.user || {};
        const info = (user.userInfo && user.userInfo.value) || user.userInfo || {};
        const flag = (user.loggedIn && user.loggedIn.value) ?? user.loggedIn;
        const guest = (user.guest && user.guest.value) ?? user.guest;
        const loggedIn = !guest && (!!(info.nickname || info.userId) || !!flag);
        return JSON.stringify({ loggedIn: loggedIn });
        """)
        return raw.contains("\"loggedIn\":true")
    }

    // MARK: - 解析

    static func parseLoginStep(_ raw: String) -> LoginStepResult {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return LoginStepResult(ok: false, message: "官方页面没有响应", needsManual: true)
        }
        if let error = obj["error"] as? String {
            return LoginStepResult(ok: false, message: "页面脚本错误：" + error, needsManual: true)
        }
        return LoginStepResult(
            ok: (obj["ok"] as? Bool) ?? false,
            message: (obj["message"] as? String) ?? "",
            needsManual: (obj["needsManual"] as? Bool) ?? false
        )
    }
}
