// tayori の /mcp（と OAuth 探索用の /.well-known）だけを Service Binding で取り次ぐ。
// 認証は tayori 側（MCP_TOKENS）。ここでは何も判断せず、許可したパスをそのまま渡す。

export interface Env {
  TAYORI: Fetcher;
}

const ORIGIN = "https://tayori.kechiiiiin.com";

const EXACT = new Set(["/mcp", "/.well-known/openid-configuration"]);
const PREFIXES = [
  "/.well-known/oauth-protected-resource",
  "/.well-known/oauth-authorization-server",
];

export function isAllowed(pathname: string): boolean {
  if (EXACT.has(pathname)) return true;
  return PREFIXES.some((p) => pathname === p || pathname.startsWith(p + "/"));
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (!isAllowed(url.pathname)) {
      return new Response(JSON.stringify({ error: "not_found" }), {
        status: 404,
        headers: { "content-type": "application/json" },
      });
    }
    return env.TAYORI.fetch(new Request(ORIGIN + url.pathname + url.search, request));
  },
} satisfies ExportedHandler<Env>;
