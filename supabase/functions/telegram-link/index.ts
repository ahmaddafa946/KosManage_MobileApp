import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";
import { corsPreflightResponse, errorResponse, jsonResponse } from "../_shared/response-helper.ts";
import { getTelegramConfig } from "../_shared/telegram-client.ts";
import { createTelegramLink } from "../_shared/telegram-service.ts";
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

    const config = getTelegramConfig();
    if (!config.botUsername) {
      return errorResponse(
        "Bot Telegram belum dikonfigurasi (TELEGRAM_BOT_USERNAME belum diatur di server).",
        503,
        "TELEGRAM_NOT_CONFIGURED",
        req,
      );
    }

    const admin = createAdminClient();
    const store = new SupabaseTelegramStore(admin);
    const result = await createTelegramLink(store, config, user.id);

    return jsonResponse(result, 200, req);
  } catch (err) {
    console.error("telegram-link error:", err instanceof Error ? err.message : "unknown");
    return errorResponse(
      "Gagal membuat tautan penghubung Telegram.",
      500,
      "INTERNAL_ERROR",
      req,
    );
  }
});
