/**
 * Standardized JSON response helpers for Edge Functions with allowlist-based CORS.
 *
 * Configure allowed browser origins via comma-separated `ALLOWED_ORIGINS` env var
 * (e.g. "https://kosmanage.vercel.app,http://localhost:5173").
 * Note: CORS is a browser-enforced policy and NEVER replaces JWT or ownership checks.
 */

const DEFAULT_ALLOWED_ORIGINS = [
  "http://localhost:5173",
  "http://127.0.0.1:5173",
  "http://localhost:3000",
  "http://127.0.0.1:3000",
];

const ALLOWED_HEADERS =
  "authorization, x-client-info, apikey, content-type, x-cron-secret";
const ALLOWED_METHODS = "GET, POST, OPTIONS";

export function getAllowedOrigins(
  envGetter: (key: string) => string | undefined = (k) => Deno.env.get(k),
): string[] {
  const configured = envGetter("ALLOWED_ORIGINS")?.trim() ?? "";
  if (!configured) return DEFAULT_ALLOWED_ORIGINS;
  return configured
    .split(",")
    .map((o) => o.trim())
    .filter((o) => o.length > 0 && o !== "*");
}

export function buildCorsHeaders(
  req?: Request,
  envGetter?: (key: string) => string | undefined,
): Record<string, string> {
  const origin = req?.headers.get("Origin")?.trim() ?? "";
  const allowed = getAllowedOrigins(envGetter);
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": ALLOWED_HEADERS,
    "Access-Control-Allow-Methods": ALLOWED_METHODS,
    "Vary": "Origin",
  };
  if (origin && allowed.includes(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
  }
  return headers;
}

export function jsonResponse(
  data: unknown,
  status = 200,
  req?: Request,
): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...buildCorsHeaders(req), "Content-Type": "application/json" },
  });
}

export function errorResponse(
  message: string,
  status = 400,
  code?: string,
  req?: Request,
): Response {
  return jsonResponse({ error: message, code: code ?? "BAD_REQUEST" }, status, req);
}

export function corsPreflightResponse(req?: Request): Response {
  return new Response("ok", { headers: buildCorsHeaders(req) });
}
