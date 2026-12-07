import {
  corsPreflightResponse,
  errorResponse,
  jsonResponse,
} from "../_shared/response-helper.ts";

export interface DemoSendHandlerDeps {
  getAuthUser: (req: Request) => Promise<{ id: string } | null>;
  createAdmin: () => { from: (table: string) => any };
  getEnv?: (key: string) => string | undefined;
  fetcher?: typeof fetch;
}

/**
 * Creates the Owner-only WhatsApp Demo send handler (`hello_world` en_US to WHATSAPP_DEMO_RECIPIENT).
 * Strictly isolated from shared whatsapp-billing credentials (WHATSAPP_ACCESS_TOKEN / WHATSAPP_PHONE_NUMBER_ID).
 */
export function createDemoSendHandler(deps: DemoSendHandlerDeps) {
  const getEnv = deps.getEnv ?? ((k: string) => Deno.env.get(k));
  const fetcher = deps.fetcher ?? fetch;

  return async function handleDemoSend(req: Request): Promise<Response> {
    if (req.method === "OPTIONS") return corsPreflightResponse(req);

    try {
      const user = await deps.getAuthUser(req);
      if (!user) {
        return errorResponse("Unauthorized", 401, "UNAUTHORIZED", req);
      }

      const admin = deps.createAdmin();
      const { data: profile } = await admin
        .from("profiles")
        .select("role")
        .eq("id", user.id)
        .single();

      if (!profile || profile.role !== "owner") {
        return errorResponse(
          "Forbidden: Hanya pemilik kos yang dapat mengirim pesan demo WhatsApp.",
          403,
          "FORBIDDEN",
          req,
        );
      }

      const demoMode = (getEnv("WHATSAPP_DEMO_MODE")?.trim() ?? "").toLowerCase() === "true";
      const demoAccessToken = getEnv("WHATSAPP_DEMO_ACCESS_TOKEN")?.trim() ?? "";
      const demoPhoneNumberId = getEnv("WHATSAPP_DEMO_PHONE_NUMBER_ID")?.trim() ?? "";
      const recipient = getEnv("WHATSAPP_DEMO_RECIPIENT")?.trim() ?? "";
      const rawVersion = getEnv("WHATSAPP_GRAPH_API_VERSION")?.trim() || "v26.0";
      const apiVersion = rawVersion.replace(/^v?/i, "v");

      const credentialsReady = Boolean(demoAccessToken && demoPhoneNumberId && recipient);
      const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};
      const action = req.method === "GET" ? "status" : String(body?.action ?? "send").trim();

      if (action === "status") {
        return jsonResponse(
          {
            demoMode,
            credentialsReady,
            providerMode: demoMode && credentialsReady ? "meta_test_account" : "demo_unconfigured",
          },
          200,
          req,
        );
      }

      if (!demoMode) {
        return errorResponse(
          "Mode demo WhatsApp tidak aktif (WHATSAPP_DEMO_MODE != true).",
          403,
          "DEMO_MODE_DISABLED",
          req,
        );
      }

      if (!credentialsReady) {
        return errorResponse(
          "Kredensial khusus Meta WhatsApp Demo belum lengkap di server.",
          503,
          "WHATSAPP_DEMO_CREDENTIALS_MISSING",
          req,
        );
      }

      const endpoint = `https://graph.facebook.com/${apiVersion}/${demoPhoneNumberId}/messages`;
      const payload = {
        messaging_product: "whatsapp",
        to: recipient,
        type: "template",
        template: {
          name: "hello_world",
          language: {
            code: "en_US",
          },
        },
      };

      const metaRes = await fetcher(endpoint, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${demoAccessToken}`,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify(payload),
      });

      const metaJson = (await metaRes.json().catch(() => ({}))) as Record<string, unknown>;
      const now = new Date().toISOString();

      if (!metaRes.ok) {
        const errObj =
          typeof metaJson.error === "object" && metaJson.error !== null
            ? (metaJson.error as Record<string, unknown>)
            : {};
        const errorCode = String(errObj.code ?? metaRes.status);
        const errorMessage = String(errObj.message ?? `Meta Graph API HTTP ${metaRes.status}`);

        await admin.from("whatsapp_message_logs").insert({
          billing_notification_id: null,
          wamid: `wamid.demo.failed.${Date.now()}`,
          direction: "outbound_api",
          delivery_status: "failed",
          recipient_phone: recipient,
          error_code: errorCode,
          error_message: errorMessage,
          signature_verified: true,
          raw_payload: metaJson,
          processed_at: now,
        });

        return errorResponse(errorMessage, 502, "META_API_ERROR", req);
      }

      const messages = Array.isArray(metaJson.messages)
        ? (metaJson.messages as Array<Record<string, unknown>>)
        : [];
      const wamid = String(messages[0]?.id ?? "").trim() || `wamid.demo.sent.${Date.now()}`;

      await admin.from("whatsapp_message_logs").insert({
        billing_notification_id: null,
        wamid,
        direction: "outbound_api",
        delivery_status: "sent",
        recipient_phone: recipient,
        signature_verified: true,
        raw_payload: metaJson,
        processed_at: now,
      });

      return jsonResponse(
        {
          status: "sent",
          wamid,
          recipient,
          template: "hello_world",
        },
        200,
        req,
      );
    } catch (err) {
      console.error("whatsapp-demo-send error:", err instanceof Error ? err.message : "unknown");
      return errorResponse(
        err instanceof Error ? err.message : "Internal server error",
        500,
        "INTERNAL_ERROR",
        req,
      );
    }
  };
}
