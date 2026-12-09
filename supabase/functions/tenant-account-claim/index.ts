import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";

const DEFAULT_ALLOWED_ORIGINS = [
  "http://localhost:5173",
  "http://127.0.0.1:5173",
  "http://localhost:3000",
  "http://127.0.0.1:3000",
  "https://kos-manage.vercel.app",
];

function getAllowedOrigins(): string[] {
  const configured = Deno.env.get("ALLOWED_ORIGINS")?.trim() ?? "";
  const extras = configured
    .split(",")
    .map((origin) => origin.trim())
    .filter(Boolean);
  return [...new Set([...DEFAULT_ALLOWED_ORIGINS, ...extras])];
}

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get("Origin")?.trim() ?? "";
  const headers: Record<string, string> = {
    "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  if (origin && getAllowedOrigins().includes(origin)) {
    headers["Access-Control-Allow-Origin"] = origin;
  }
  return headers;
}

function jsonResponse(req: Request, data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders(req), "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders(req) });
  }

  if (req.method !== "POST") {
    return jsonResponse(req, { error: "Method not allowed.", code: "METHOD_NOT_ALLOWED" }, 405);
  }

  const origin = req.headers.get("Origin")?.trim() ?? "";
  if (origin && !getAllowedOrigins().includes(origin)) {
    return jsonResponse(req, { error: "Origin is not allowed.", code: "ORIGIN_NOT_ALLOWED" }, 403);
  }

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) {
      return jsonResponse(req, { error: "Autentikasi diperlukan.", code: "UNAUTHORIZED" }, 401);
    }

    // The RPC checks verified email, tenant intent, role, uniqueness, and
    // tenant-row ownership atomically. Only the service-role client can run it.
    const admin = createAdminClient();
    const { data, error } = await admin.rpc("claim_tenant_record_for_user", {
      p_user_id: user.id,
    });

    if (error) {
      const rawMessage = error.message ?? "";
      const code = rawMessage.includes("TENANT_EMAIL_NOT_VERIFIED")
        ? "EMAIL_NOT_VERIFIED"
        : rawMessage.includes("TENANT_RECORD_NOT_FOUND")
          ? "TENANT_RECORD_NOT_FOUND"
          : rawMessage.includes("TENANT_EMAIL_AMBIGUOUS")
            ? "TENANT_EMAIL_AMBIGUOUS"
            : rawMessage.includes("TENANT_RECORD_ALREADY_LINKED")
              ? "TENANT_RECORD_ALREADY_LINKED"
              : "TENANT_LINK_FAILED";
      const message = code === "EMAIL_NOT_VERIFIED"
        ? "Verifikasi email terlebih dahulu sebelum mengaktifkan akun penghuni."
        : code === "TENANT_RECORD_NOT_FOUND"
          ? "Data penghuni aktif dengan email tersebut belum ditemukan. Pastikan pemilik kos sudah mencatat email yang sama."
          : code === "TENANT_EMAIL_AMBIGUOUS"
            ? "Email ini tercatat pada lebih dari satu data penghuni aktif. Hubungi pemilik kos untuk memperbaikinya."
            : code === "TENANT_RECORD_ALREADY_LINKED"
              ? "Data penghuni ini sudah terhubung ke akun lain. Hubungi pemilik kos."
              : "Akun penghuni belum dapat dihubungkan. Pastikan pendaftaran dilakukan sebagai penghuni dan email sudah diverifikasi.";

      const status = code === "TENANT_RECORD_NOT_FOUND" ? 404
        : code === "TENANT_EMAIL_AMBIGUOUS" || code === "TENANT_RECORD_ALREADY_LINKED" ? 409
          : 403;
      return jsonResponse(req, { error: message, code }, status);
    }

    return jsonResponse(req, {
      ok: true,
      linked: true,
      tenant_id: data?.tenant_id ?? null,
      already_linked: Boolean(data?.already_linked),
    });
  } catch (error) {
    console.error(
      "tenant-account-claim error:",
      error instanceof Error ? error.name : "unknown",
    );
    return jsonResponse(req, {
      error: "Gagal menghubungkan akun penghuni. Silakan coba kembali.",
      code: "INTERNAL_ERROR",
    }, 500);
  }
});
