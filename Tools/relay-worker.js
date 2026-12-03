/**
 * JustOneAPI 中转服务（Cloudflare Worker）
 * 作用：把付费 Token 留在服务端，客户端只认自己的域名。
 * 部署：wrangler deploy，然后设置 secret：
 *   wrangler secret put JUSTONEAPI_TOKEN
 *   wrangler secret put APP_KEY
 * 配置（wrangler.toml）：
 *   [vars]
 *   UPSTREAM = "https://api.justoneapi.com"
 */

const ALLOWED_PATHS = new Set([
  "/api/xiaohongshu/search-note/v4",
  "/api/xiaohongshu/get-note-detail/v6",
  "/api/xiaohongshu/get-note-comment/v4",
  "/api/xiaohongshu/get-note-sub-comment/v2",
]);

// 简易限流：每个实例内存计数，生产建议换 Durable Object / KV。
const buckets = new Map();
function allow(key, limit = 60, windowMs = 60_000) {
  const now = Date.now();
  const entry = buckets.get(key) ?? { count: 0, reset: now + windowMs };
  if (now > entry.reset) {
    entry.count = 0;
    entry.reset = now + windowMs;
  }
  entry.count += 1;
  buckets.set(key, entry);
  return entry.count <= limit;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (!ALLOWED_PATHS.has(url.pathname)) {
      return json({ code: 404, message: "path not allowed" }, 404);
    }
    if (request.method !== "GET") {
      return json({ code: 405, message: "method not allowed" }, 405);
    }
    if (env.APP_KEY && request.headers.get("x-app-key") !== env.APP_KEY) {
      return json({ code: 401, message: "unauthorized" }, 401);
    }

    const ip = request.headers.get("cf-connecting-ip") ?? "anonymous";
    if (!allow(ip)) {
      return json({ code: 429, message: "rate limited" }, 429);
    }

    const upstream = new URL(url.pathname, env.UPSTREAM ?? "https://api.justoneapi.com");
    url.searchParams.forEach((value, key) => upstream.searchParams.set(key, value));
    upstream.searchParams.set("token", env.JUSTONEAPI_TOKEN);

    const started = Date.now();
    let response;
    try {
      response = await fetch(upstream.toString(), {
        method: "GET",
        headers: { accept: "application/json" },
      });
    } catch (error) {
      return json({ code: 502, message: "upstream error" }, 502);
    }

    const body = await response.text();
    const headers = new Headers({
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-relay-ms": String(Date.now() - started),
    });
    return new Response(body, { status: response.status, headers });
  },
};

function json(payload, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}
