import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient } from "../_shared/supabase-admin.ts";
import { corsPreflightResponse, errorResponse, jsonResponse } from "../_shared/response-helper.ts";
import { createTelegramTransport, getTelegramConfig } from "../_shared/telegram-client.ts";
import {
  handleTelegramWebhookUpdate,
  verifyTelegramWebhookSecret,
  type TelegramUpdate,
} from "../_shared/telegram-service.ts";
import { SupabaseTelegramStore } from "../_shared/telegram-supabase-store.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);
  if (req.method !== "POST") {
    return errorResponse("Method not allowed", 405, "METHOD_NOT_ALLOWED", req);
  }

  try {
    const config = getTelegramConfig();
    if (!config.webhookSecret) {
      return errorResponse(
        "TELEGRAM_WEBHOOK_SECRET belum dikonfigurasi.",
        503,
        "WEBHOOK_NOT_CONFIGURED",
        req,
      );
    }

    const headerSecret = req.headers.get("X-Telegram-Bot-Api-Secret-Token");
    if (!verifyTelegramWebhookSecret(headerSecret, config.webhookSecret)) {
      return errorResponse("Invalid webhook secret token", 401, "INVALID_WEBHOOK_SECRET", req);
    }

    const rawBody = await req.json().catch(() => null);
    if (!rawBody || typeof rawBody !== "object" || Array.isArray(rawBody)) {
      return errorResponse("Invalid JSON payload", 400, "INVALID_PAYLOAD", req);
    }

    const admin = createAdminClient();
    const store = new SupabaseTelegramStore(admin);
    const transport = createTelegramTransport(config);

    const result = await handleTelegramWebhookUpdate(
      store,
      transport,
      rawBody as TelegramUpdate,
    );

    return jsonResponse(result.body, result.status, req);
  } catch (err) {
    console.error("telegram-webhook error:", err instanceof Error ? err.message : "unknown");
    return errorResponse("Internal webhook processing error", 500, "INTERNAL_ERROR", req);
  }
});
