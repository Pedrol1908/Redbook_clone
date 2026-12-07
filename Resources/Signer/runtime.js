// 小红书签名引擎：把 fe-login 包的 635 个模块搬进 JavaScriptCore 里跑。
// 由 Swift 调用 __xhsSignerInit(modulesJson) 初始化，然后 __xhsSign(path, body, id) 触发签名。
// 结果通过宿主注入的 __nativeSignerDone(id, json) 回传。
(function () {
  var g = this;
  function noop() {}

  // ---- 浏览器环境最小桩 ----
  function anchorEl() {
    var href = 'https://www.xiaohongshu.com/';
    return {
      get href() { return href; },
      set href(v) { href = String(v); },
      get protocol() { return 'https:'; },
      get host() { return 'www.xiaohongshu.com'; },
      get hostname() { return 'www.xiaohongshu.com'; },
      get port() { return ''; },
      get pathname() { return '/'; },
      get search() { return ''; },
      get hash() { return ''; },
      get origin() { return 'https://www.xiaohongshu.com'; },
      setAttribute: function (k, v) { if (k === 'href') href = String(v); },
      getAttribute: function (k) { return k === 'href' ? href : null; },
      style: {}, appendChild: noop, addEventListener: noop, removeEventListener: noop,
      click: noop, remove: noop
    };
  }

  function el(tag) {
    if (tag === 'a') return anchorEl();
    var ctx2d = {
      fillRect: noop, clearRect: noop, putImageData: noop, drawImage: noop,
      fillText: noop, measureText: function () { return { width: 1 }; },
      beginPath: noop, arc: noop, fill: noop, closePath: noop, save: noop,
      restore: noop, translate: noop, rotate: noop, scale: noop,
      createLinearGradient: function () { return { addColorStop: noop }; },
      createRadialGradient: function () { return { addColorStop: noop }; },
      getImageData: function () { return { data: new Uint8ClampedArray(4) }; },
      getContextAttributes: function () { return {}; },
      canvas: { width: 1, height: 1 }
    };
    return {
      style: {}, appendChild: noop, removeChild: noop, setAttribute: noop,
      getAttribute: function () { return null; }, addEventListener: noop,
      removeEventListener: noop, dispatchEvent: noop,
      getContext: function () { return ctx2d; },
      toDataURL: function () { return 'data:image/png;base64,AAAA'; },
      width: 1, height: 1,
      getBoundingClientRect: function () { return { x: 0, y: 0, width: 1, height: 1, top: 0, left: 0, right: 1, bottom: 1 }; },
      remove: noop, insertBefore: noop, querySelector: function () { return null; },
      querySelectorAll: function () { return []; }, focus: noop, blur: noop, click: noop,
      innerHTML: '', textContent: '', children: [], childNodes: [], parentNode: null, parentElement: null
    };
  }

  var listeners = {};
  function addL(t, f) { (listeners[t] = listeners[t] || []).push(f); }
  function remL(t, f) { if (listeners[t]) listeners[t] = listeners[t].filter(function (x) { return x !== f; }); }
  function fire(t, ev) { (listeners[t] || []).forEach(function (f) { try { f(ev || { type: t }); } catch (e) {} }); }

  var UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15';
  g.window = g; g.self = g; g.top = g; g.parent = g; g.frames = g;

  if (!g.navigator) g.navigator = {};
  g.navigator.userAgent = UA;
  g.navigator.appVersion = '5.0 (Macintosh)';
  g.navigator.platform = 'MacIntel';
  g.navigator.language = 'zh-CN';
  g.navigator.languages = ['zh-CN', 'zh'];
  g.navigator.hardwareConcurrency = 8;
  g.navigator.webdriver = false;
  g.navigator.plugins = [];
  g.navigator.mimeTypes = [];
  g.navigator.cookieEnabled = true;
  g.navigator.onLine = true;
  g.navigator.vendor = 'Apple Computer, Inc.';

  if (!g.location) {
    g.location = {
      href: 'https://www.xiaohongshu.com/explore', origin: 'https://www.xiaohongshu.com',
      protocol: 'https:', host: 'www.xiaohongshu.com', hostname: 'www.xiaohongshu.com',
      port: '', pathname: '/explore', search: '', hash: '',
      reload: noop, replace: noop, assign: noop,
      toString: function () { return 'https://www.xiaohongshu.com/explore'; }
    };
  }

  g.screen = { width: 1920, height: 1080, availWidth: 1920, availHeight: 1040, colorDepth: 24, pixelDepth: 24 };
  g.devicePixelRatio = 2;
  g.innerWidth = 1920; g.innerHeight = 1080; g.outerWidth = 1920; g.outerHeight = 1080;

  var store = { getItem: function () { return null; }, setItem: noop, removeItem: noop, clear: noop, key: function () { return null; }, length: 0 };
  g.localStorage = store; g.sessionStorage = store;

  if (!g.document) {
    g.document = {
      createElement: el, createElementNS: function () { return el(); },
      documentElement: el(), body: el(), head: el(),
      addEventListener: addL, removeEventListener: remL,
      dispatchEvent: function (e) { fire(e && e.type, e); },
      querySelector: function () { return null; }, querySelectorAll: function () { return []; },
      cookie: '', referrer: 'https://www.xiaohongshu.com/', visibilityState: 'visible', hidden: false,
      getElementsByTagName: function () { return []; },
      createTextNode: function () { return {}; }, createDocumentFragment: function () { return el(); }
    };
  }
  g.document.readyState = 'complete';

  g.addEventListener = addL;
  g.removeEventListener = remL;
  g.dispatchEvent = function (e) { fire(e && e.type, e); };
  g.getComputedStyle = function () { return { getPropertyValue: function () { return ''; } }; };
  g.history = { pushState: noop, replaceState: noop };
  g.performance = g.performance || { now: function () { return Date.now(); }, timing: {} };
  g.requestAnimationFrame = function (cb) { return 0; };
  g.XMLHttpRequest = function () { this.open = noop; this.send = noop; this.setRequestHeader = noop; this.addEventListener = noop; this.readyState = 4; this.status = 200; };
  g.fetch = function () { return Promise.reject(new Error('offline')); };
  g.MutationObserver = function () { this.observe = noop; this.disconnect = noop; this.takeRecords = function () { return []; }; };
  g.IntersectionObserver = function () { this.observe = noop; this.disconnect = noop; };
  g.Image = function () { this.src = ''; };
  if (!g.URLSearchParams) g.URLSearchParams = function () { this.append = noop; this.toString = function () { return ''; }; };
  if (!g.URL) g.URL = function (u) { this.href = String(u); this.origin = 'https://www.xiaohongshu.com'; this.host = 'www.xiaohongshu.com'; this.pathname = '/'; this.search = ''; };
  if (!g.TextEncoder) g.TextEncoder = function () { this.encode = function (s) { var a = []; for (var i = 0; i < s.length; i++) a.push(s.charCodeAt(i) & 0xff); return a; }; };
  if (!g.TextDecoder) g.TextDecoder = function () { this.decode = function (b) { return String.fromCharCode.apply(null, b || []); }; };
  if (!g.atob) g.atob = function (s) { return s; };
  if (!g.btoa) g.btoa = function (s) { return s; };
  if (!g.crypto) g.crypto = { getRandomValues: function (a) { for (var i = 0; i < a.length; i++) a[i] = Math.floor(Math.random() * 256); return a; } };
  // JSC 没有定时器：桥到宿主，否则 SDK 里任何 Promise.race(超时) 都会永久挂起
  var timerSeq = 0;
  var timers = {};
  g.setTimeout = function (fn, ms) {
    var id = 't' + (++timerSeq);
    if (typeof fn === 'function') timers[id] = fn;
    try { __nativeSetTimer(id, Number(ms) || 0); } catch (e) {}
    return id;
  };
  g.clearTimeout = function (id) { delete timers[id]; };
  g.setInterval = function (fn, ms) { return g.setTimeout(fn, ms); };
  g.clearInterval = function (id) { delete timers[id]; };
  g.__nativeTimerFire = function (id) {
    var fn = timers[id];
    if (!fn) return;
    delete timers[id];
    try { fn(); } catch (e) {}
  };
  if (!g.queueMicrotask) g.queueMicrotask = function (fn) { Promise.resolve().then(fn); };

  // ---- 迷你 webpack ----
  var mods = null;
  var cache = {};
  function req(id) {
    if (cache[id]) return cache[id].exports;
    var src = mods[id];
    if (src === undefined) throw new Error('no module ' + id);
    var module = { exports: {} };
    cache[id] = module;
    var factory = (0, eval)('(' + src + ')');
    factory(module, module.exports, req);
    return module.exports;
  }
  req.d = function (e, d) { for (var k in d) if (!Object.prototype.hasOwnProperty.call(e, k)) Object.defineProperty(e, k, { enumerable: true, get: d[k] }); };
  req.r = function (e) { if (typeof Symbol !== 'undefined' && Symbol.toStringTag) Object.defineProperty(e, Symbol.toStringTag, { value: 'Module' }); Object.defineProperty(e, '__esModule', { value: true }); };
  req.n = function (m) { var getter = m && m.__esModule ? function () { return m['default']; } : function () { return m; }; req.d(getter, { a: getter }); return getter; };
  req.o = function (o, p) { return Object.prototype.hasOwnProperty.call(o, p); };
  req.nmd = function (m) { m.paths = []; if (!m.children) m.children = []; return m; };
  req.e = function () { return Promise.resolve(); };
  req.m = mods; req.c = cache;

  // ---- 假 http 容器 ----
  function mkChain(name) {
    var hs = [];
    return { __name: name, handlers: hs, use: function (fn) { hs.push(fn); return hs.length - 1; }, eject: noop };
  }
  function makeHttp() {
    var http = {
      interceptors: { spam: mkChain('spam'), dispatch: mkChain('dispatch'), request: mkChain('request'), response: mkChain('response') },
      defaults: { headers: {} }
    };
    http.post = function () { return Promise.resolve({ data: {}, status: 200, headers: {}, config: {} }); };
    http.get = function () { return Promise.resolve({ data: {}, status: 200, headers: {}, config: {} }); };
    return http;
  }

  var installed = false;
  var installError = null;
  var stageName = 'boot';

  function stage(name) {
    stageName = name;
    try { if (typeof __nativeStage === 'function') __nativeStage(name); } catch (e) {}
  }
  g.__xhsStageName = function () { return stageName; };

  function ensureInstalled() {
    if (installed) return;
    try {
      stage('require-87662');
      var anti = req('87662');
      stage('install-call');
      var http = makeHttp();
      anti.Ay.install({}, { http: http, isBrowser: true }, {});
      g.__xhsHttp = http;
      installed = true;
      stage('installed');
    } catch (e) {
      installError = String((e && e.message) || e);
      stage('install-failed');
    }
  }

  function runHandlers(chain, cfg) {
    return new Promise(function (resolve) {
      var hs = chain.handlers;
      var i = 0;
      function next() {
        if (i >= hs.length) return resolve(cfg);
        var h = hs[i++];
        var out;
        try { out = h(cfg); } catch (e) { return next(); }
        if (out && typeof out.then === 'function') {
          out.then(function (v) { if (v) cfg = v; next(); }, function () { next(); });
        } else {
          if (out) cfg = out;
          next();
        }
      }
      next();
    });
  }

  function mkCfg(path, body) {
    var headers = {};
    return {
      url: path, method: 'post', baseURL: 'https://edith.xiaohongshu.com',
      headers: headers, data: body, withCredentials: true,
      setHeader: function (k, v) { headers[k] = v; },
      getHeader: function (k) { return headers[k]; }
    };
  }

  g.__xhsSignerInit = function (modulesJson) {
    stage('parse-modules');
    mods = JSON.parse(modulesJson);
    stage('modules-parsed:' + Object.keys(mods).length);
    try { stage('sdk-eval'); req('66695').C(); stage('sdk-eval-done'); } catch (e) { stage('sdk-eval-error'); }
    ensureInstalled();
    return JSON.stringify({ modules: Object.keys(mods).length, installed: installed, error: installError });
  };

  g.__xhsSign = function (path, body, cbId) {
    try { ensureInstalled(); } catch (e) {}
    if (!installed) {
      g.__nativeSignerDone(cbId, JSON.stringify({ error: installError || 'install failed' }));
      return;
    }
    var http = g.__xhsHttp;
    var cfg = mkCfg(path, body);
    var finished = false;
    function finish(payload) {
      if (finished) return;
      finished = true;
      g.__nativeSignerDone(cbId, JSON.stringify(payload));
    }
    function collect(c) {
      var out = {};
      var h = (c && c.headers) || {};
      for (var k in h) if (Object.prototype.hasOwnProperty.call(h, k)) out[k] = String(h[k]);
      return out;
    }
    // 兜底：拦截器里若有永不 resolve 的等待，也要把头回传出去
    g.setTimeout(function () { finish({ headers: collect(cfg), note: 'timeout-fallback', stage: stageName }); }, 6000);
    stage('chain-request');
    runHandlers(http.interceptors.request, cfg)
      .then(function (c) { stage('chain-dispatch'); return runHandlers(http.interceptors.dispatch, c); })
      .then(function (c) { stage('chain-done'); finish({ headers: collect(c) }); })
      .catch(function (e) { stage('chain-error'); finish({ error: String((e && e.message) || e) }); });
  };
}).call(this);
