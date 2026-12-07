import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";
import { corsPreflightResponse, errorResponse, jsonResponse } from "../_shared/response-helper.ts";
import { SupabaseTelegramStore } from "../_shared/telegram-supabase-store.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);
  if (req.method !== "POST") {
    return errorResponse("Method not allowed", 405, "METHOD_NOT_ALLOWED", req);
  }

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) {
      return errorResponse("Autentikasi diperlukan.", 401, "UNAUTHORIZED", req);
    }

    const admin = createAdminClient();
    const store = new SupabaseTelegramStore(admin);
    await store.invalidateUserLinkTokens(user.id);
    const unlinked = await store.deleteTelegramConnectionByUserId(user.id);

    return jsonResponse({ ok: true, unlinked }, 200, req);
  } catch (err) {
    console.error("telegram-unlink error:", err instanceof Error ? err.message : "unknown");
    return errorResponse(
      "Gagal memutuskan koneksi Telegram.",
      500,
      "INTERNAL_ERROR",
      req,
    );
  }
});
