import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";
import { corsPreflightResponse, errorResponse, jsonResponse } from "../_shared/response-helper.ts";
import { createTelegramTransport, getTelegramConfig } from "../_shared/telegram-client.ts";
import { sendTelegramTestNotification } from "../_shared/telegram-service.ts";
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
    const transport = createTelegramTransport(config);
    const admin = createAdminClient();
    const store = new SupabaseTelegramStore(admin);

    const result = await sendTelegramTestNotification(store, transport, user.id);
    return jsonResponse(result.body, result.status, req);
  } catch (err) {
    console.error("telegram-test error:", err instanceof Error ? err.message : "unknown");
    return errorResponse(
      "Gagal mengirim notifikasi percobaan Telegram.",
      500,
      "INTERNAL_ERROR",
      req,
    );
  }
});
