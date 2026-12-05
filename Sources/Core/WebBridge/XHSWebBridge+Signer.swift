import Foundation

/// 页面内签名：发现官方签名函数并调用它。
///
/// 官方签名脚本是混淆的，导出的全局名每次发版都会变（形如 _8IF23lQV0rI6n），
/// 所以不能写死名字，只能运行时扫描 + 试调 + 缓存。
extension XHSWebBridge {
    private static let signerCacheKey = "__xhscloneSignerName"

    /// 找到签名函数并缓存
    private static let discoverJS = """
    function looksLikeSigner(fn) {
      if (typeof fn !== 'function') return false;
      const src = Function.prototype.toString.call(fn);
      return src.length > 200;
    }
    function tryCall(name, fn) {
      try {
        const out = fn('/api/sns/web/v1/homefeed', '{}');
        if (!out || typeof out !== 'object') return null;
        const keys = Object.keys(out);
        const hit = keys.some(function (k) { return /^x-s$/i.test(k) || /^x-t$/i.test(k); });
        if (!hit) return null;
        return { name: name, keys: keys, sample: JSON.stringify(out).slice(0, 300) };
      } catch (e) {
        return null;
      }
    }
    const cacheKey = '\(signerCacheKey)';
    const cached = window[cacheKey];
    if (cached && typeof window[cached] === 'function') {
      const hit = tryCall(cached, window[cached]);
      if (hit) return JSON.stringify({ found: true, name: hit.name, keys: hit.keys, sample: hit.sample, message: 'cached' });
    }
    const names = Object.getOwnPropertyNames(window).filter(function (n) {
      return /^_[A-Za-z0-9]{8,}$/.test(n);
    });
    for (const name of names) {
      let fn = null;
      try { fn = window[name]; } catch (e) { continue; }
      if (!looksLikeSigner(fn)) continue;
      const hit = tryCall(name, fn);
      if (hit) {
        window[cacheKey] = name;
        return JSON.stringify({ found: true, name: hit.name, keys: hit.keys, sample: hit.sample, message: 'discovered' });
      }
    }
    return JSON.stringify({
      found: false,
      message: '没找到签名函数（候选 ' + names.length + ' 个）',
      names: names.slice(0, 20)
    });
    """

    /// 自检：页面里到底有没有可用的签名函数
    func probeWebSigner() async -> String {
        _ = await loadPage(Self.defaultExploreURL)
        return await perform(Self.discoverJS)
    }

    /// 给指定 path + body 生成签名头
    func webSignature(path: String, body: String) async -> [String: String] {
        let js = """
        const cacheKey = '\(Self.signerCacheKey)';
        const path = \(Self.jsQuote(path));
        const body = \(Self.jsQuote(body));
        function pick(fn) {
          try {
            const out = fn(path, body);
            if (!out || typeof out !== 'object') return null;
            const headers = {};
            for (const k of Object.keys(out)) {
              const v = out[k];
              if (typeof v === 'string' || typeof v === 'number') { headers[k] = String(v); }
            }
            if (headers['X-s'] || headers['x-s']) { return headers; }
            return null;
          } catch (e) { return null; }
        }
        const cached = window[cacheKey];
        if (cached && typeof window[cached] === 'function') {
          const hit = pick(window[cached]);
          if (hit) return JSON.stringify(hit);
        }
        const names = Object.getOwnPropertyNames(window).filter(function (n) { return /^_[A-Za-z0-9]{8,}$/.test(n); });
        for (const name of names) {
          let fn = null;
          try { fn = window[name]; } catch (e) { continue; }
          if (typeof fn !== 'function') continue;
          const hit = pick(fn);
          if (hit) { window[cacheKey] = name; return JSON.stringify(hit); }
        }
        return JSON.stringify({});
        """
        let raw = await perform(js)
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            if let s = v as? String { out[k] = s }
        }
        return out
    }
}
