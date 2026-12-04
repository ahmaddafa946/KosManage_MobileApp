/**
 * Official Meta WhatsApp Business Cloud API Provider & Mock Provider Abstraction.
 * Defaults to Meta Graph API v26.0 and allows overriding via WHATSAPP_GRAPH_API_VERSION.
 */
import {
  normalizeWhatsAppPhone,
  type WhatsAppDeliveryStatus,
  type WhatsAppTemplatePayload,
} from "./whatsapp-template.ts";
import { constantTimeEqual } from "./security-utils.ts";

export interface SendWhatsAppTemplateParams {
  recipientPhone: string;
  template: WhatsAppTemplatePayload;
}

export interface SendWhatsAppResult {
  success: boolean;
  provider: "meta_cloud_api" | "mock_local";
  wamid?: string;
  errorCode?: string;
  errorMessage?: string;
  rawResponse: Record<string, unknown>;
}

export interface WhatsAppConfigStatus {
  mode: "live_meta_cloud_api" | "mock_sandbox" | "unconfigured_error";
  isConfigured: boolean;
  apiVersion: string;
  businessPhoneDisplay: string;
  phoneNumberIdConfigured: boolean;
  accessTokenConfigured: boolean;
  appSecretConfigured: boolean;
  webhookVerifyTokenConfigured: boolean;
  invoiceTemplateName: string;
  reminderTemplateName: string;
  configurationError?: string;
}

export interface WhatsAppCloudProvider {
  readonly name: "meta_cloud_api" | "mock_local" | "unconfigured_production";
  readonly apiVersion: string;
  sendTemplateMessage(
    params: SendWhatsAppTemplateParams,
  ): Promise<SendWhatsAppResult>;
  getConfigStatus(): WhatsAppConfigStatus;
}

export interface MetaWhatsAppProviderOptions {
  accessToken: string;
  phoneNumberId: string;
  apiVersion?: string;
  businessPhoneDisplay?: string;
  appSecretConfigured?: boolean;
  webhookVerifyTokenConfigured?: boolean;
  invoiceTemplateName?: string;
  reminderTemplateName?: string;
  fetcher?: typeof fetch;
}

export class MetaWhatsAppCloudProvider implements WhatsAppCloudProvider {
  readonly name = "meta_cloud_api" as const;
  readonly apiVersion: string;

  private readonly accessToken: string;
  private readonly phoneNumberId: string;
  private readonly businessPhoneDisplay: string;
  private readonly appSecretConfigured: boolean;
  private readonly webhookVerifyTokenConfigured: boolean;
  private readonly invoiceTemplateName: string;
  private readonly reminderTemplateName: string;
  private readonly fetcher: typeof fetch;

  constructor(options: MetaWhatsAppProviderOptions) {
    this.accessToken = options.accessToken.trim();
    this.phoneNumberId = options.phoneNumberId.trim();
    this.apiVersion = (options.apiVersion?.trim() || "v26.0").replace(
      /^v?/i,
      "v",
    );
    this.businessPhoneDisplay =
      options.businessPhoneDisplay?.trim() || "Terhubung ke Meta Cloud API";
    this.appSecretConfigured = Boolean(options.appSecretConfigured);
    this.webhookVerifyTokenConfigured = Boolean(
      options.webhookVerifyTokenConfigured,
    );
    this.invoiceTemplateName =
      options.invoiceTemplateName?.trim() || "kosmanage_billing_invoice";
    this.reminderTemplateName =
      options.reminderTemplateName?.trim() || "kosmanage_payment_reminder";
    this.fetcher = options.fetcher ?? fetch;
  }

  getConfigStatus(): WhatsAppConfigStatus {
    return {
      mode: "live_meta_cloud_api",
      isConfigured:
        this.accessToken.length > 0 && this.phoneNumberId.length > 0,
      apiVersion: this.apiVersion,
      businessPhoneDisplay: this.businessPhoneDisplay,
      phoneNumberIdConfigured: this.phoneNumberId.length > 0,
      accessTokenConfigured: this.accessToken.length > 0,
      appSecretConfigured: this.appSecretConfigured,
      webhookVerifyTokenConfigured: this.webhookVerifyTokenConfigured,
      invoiceTemplateName: this.invoiceTemplateName,
      reminderTemplateName: this.reminderTemplateName,
    };
  }

  async sendTemplateMessage(
    params: SendWhatsAppTemplateParams,
  ): Promise<SendWhatsAppResult> {
    const endpoint = `https://graph.facebook.com/${this.apiVersion}/${this.phoneNumberId}/messages`;

    const payload = {
      messaging_product: "whatsapp",
      recipient_type: "individual",
      to: params.recipientPhone,
      type: "template",
      template: {
        name: params.template.templateName,
        language: {
          code: params.template.languageCode,
        },
        components: [
          {
            type: "body",
            parameters: params.template.parameters.map((text) => ({
              type: "text",
              text,
            })),
          },
        ],
      },
    };

    try {
      const response = await this.fetcher(endpoint, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${this.accessToken}`,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify(payload),
      });

      const data = (await response.json().catch(() => ({}))) as Record<
        string,
        unknown
      >;

      if (!response.ok) {
        const errObj =
          typeof data.error === "object" && data.error !== null
            ? (data.error as Record<string, unknown>)
            : {};
        return {
          success: false,
          provider: this.name,
          errorCode: String(errObj.code ?? response.status),
          errorMessage: String(
            errObj.message ?? `Meta Graph API HTTP ${response.status}`,
          ),
          rawResponse: data,
        };
      }

      const messages = Array.isArray(data.messages) ? data.messages : [];
      const firstMsg =
        typeof messages[0] === "object" && messages[0] !== null
          ? (messages[0] as Record<string, unknown>)
          : {};
      const wamid =
        typeof firstMsg.id === "string" && firstMsg.id.trim().length > 0
          ? firstMsg.id.trim()
          : `wamid.meta.${Date.now()}`;

      return {
        success: true,
        provider: this.name,
        wamid,
        rawResponse: data,
      };
    } catch (error) {
      return {
        success: false,
        provider: this.name,
        errorCode: "NETWORK_ERROR",
        errorMessage:
          error instanceof Error
            ? error.message
            : "Failed to reach Meta WhatsApp Cloud API",
        rawResponse: {},
      };
    }
  }
}

export class MockWhatsAppCloudProvider implements WhatsAppCloudProvider {
  readonly name = "mock_local" as const;
  readonly apiVersion: string;
  private shouldFailNext = false;
  private failureReason = "Simulated Meta Cloud API delivery error";

  constructor(apiVersion = "v26.0") {
    this.apiVersion = apiVersion;
  }

  setSimulateFailure(shouldFail: boolean, reason?: string): void {
    this.shouldFailNext = shouldFail;
    if (reason) this.failureReason = reason;
  }

  getConfigStatus(): WhatsAppConfigStatus {
    return {
      mode: "mock_sandbox",
      isConfigured: false,
      apiVersion: this.apiVersion,
      businessPhoneDisplay: "Mode Simulasi Lokal (Mock Provider)",
      phoneNumberIdConfigured: false,
      accessTokenConfigured: false,
      appSecretConfigured: false,
      webhookVerifyTokenConfigured: false,
      invoiceTemplateName: "kosmanage_billing_invoice",
      reminderTemplateName: "kosmanage_payment_reminder",
    };
  }

  sendTemplateMessage(
    params: SendWhatsAppTemplateParams,
  ): Promise<SendWhatsAppResult> {
    if (this.shouldFailNext) {
      return Promise.resolve({
        success: false,
        provider: this.name,
        errorCode: "MOCK_API_ERROR",
        errorMessage: this.failureReason,
        rawResponse: {
          simulated: true,
          error: this.failureReason,
        },
      });
    }

    const wamid = `wamid.mock.${params.recipientPhone}.${Date.now()}`;
    return Promise.resolve({
      success: true,
      provider: this.name,
      wamid,
      rawResponse: {
        messaging_product: "whatsapp",
        simulated: true,
        contacts: [
          { input: params.recipientPhone, wa_id: params.recipientPhone },
        ],
        messages: [{ id: wamid }],
      },
    });
  }
}

/**
 * Provider used in production when Meta credentials are missing or invalid.
 * Explicitly fails with a configuration error instead of pretending the message was sent.
 */
export class UnconfiguredWhatsAppCloudProvider implements WhatsAppCloudProvider {
  readonly name = "unconfigured_production" as const;
  readonly apiVersion: string;
  private readonly missingKeys: string[];

  constructor(apiVersion = "v26.0", missingKeys: string[] = []) {
    this.apiVersion = apiVersion;
    this.missingKeys = missingKeys;
  }

  getConfigStatus(): WhatsAppConfigStatus {
    const missingDesc = this.missingKeys.length > 0
      ? `Kredensial Meta belum dikonfigurasi: ${this.missingKeys.join(", ")}`
      : "Kredensial Meta WhatsApp Cloud API belum dikonfigurasi pada environment production.";
    return {
      mode: "unconfigured_error",
      isConfigured: false,
      apiVersion: this.apiVersion,
      businessPhoneDisplay: "Belum Terhubung (Konfigurasi Wajib)",
      phoneNumberIdConfigured: !this.missingKeys.includes("WHATSAPP_PHONE_NUMBER_ID"),
      accessTokenConfigured: !this.missingKeys.includes("WHATSAPP_ACCESS_TOKEN"),
      appSecretConfigured: !this.missingKeys.includes("WHATSAPP_APP_SECRET"),
      webhookVerifyTokenConfigured: !this.missingKeys.includes("WHATSAPP_WEBHOOK_VERIFY_TOKEN"),
      invoiceTemplateName: "kosmanage_billing_invoice",
      reminderTemplateName: "kosmanage_payment_reminder",
      configurationError: missingDesc,
    };
  }

  sendTemplateMessage(
    _params: SendWhatsAppTemplateParams,
  ): Promise<SendWhatsAppResult> {
    const status = this.getConfigStatus();
    return Promise.resolve({
      success: false,
      provider: "meta_cloud_api",
      errorCode: "WHATSAPP_NOT_CONFIGURED",
      errorMessage: status.configurationError ??
        "WhatsApp Business Cloud API belum dikonfigurasi.",
      rawResponse: {
        error: status.configurationError,
      },
    });
  }
}

/**
 * Factory that resolves MetaWhatsAppCloudProvider when secrets are present in Supabase Env.
 * In production (or when WHATSAPP_ALLOW_MOCK=false / ENVIRONMENT=production), missing credentials
 * return UnconfiguredWhatsAppCloudProvider so the system reports a configuration error instead of
 * pretending a message was sent. MockWhatsAppCloudProvider is strictly limited to development/test.
 */
export function getWhatsAppProvider(
  envGetter: (key: string) => string | undefined = (k) => Deno.env.get(k),
): WhatsAppCloudProvider {
  const accessToken = envGetter("WHATSAPP_ACCESS_TOKEN")?.trim() ?? "";
  const phoneNumberId = envGetter("WHATSAPP_PHONE_NUMBER_ID")?.trim() ?? "";
  const apiVersion = envGetter("WHATSAPP_GRAPH_API_VERSION")?.trim() || "v26.0";
  const businessPhoneDisplay =
    envGetter("WHATSAPP_BUSINESS_PHONE_DISPLAY")?.trim() ||
    "Meta WhatsApp Business";
  const appSecret = envGetter("WHATSAPP_APP_SECRET")?.trim() ?? "";
  const verifyToken =
    envGetter("WHATSAPP_WEBHOOK_VERIFY_TOKEN")?.trim() ?? "";
  const invoiceTemplate =
    envGetter("WHATSAPP_INVOICE_TEMPLATE_NAME")?.trim() ||
    "kosmanage_billing_invoice";
  const reminderTemplate =
    envGetter("WHATSAPP_REMINDER_TEMPLATE_NAME")?.trim() ||
    "kosmanage_payment_reminder";

  if (accessToken.length > 0 && phoneNumberId.length > 0) {
    return new MetaWhatsAppCloudProvider({
      accessToken,
      phoneNumberId,
      apiVersion,
      businessPhoneDisplay,
      appSecretConfigured: appSecret.length > 0,
      webhookVerifyTokenConfigured: verifyToken.length > 0,
      invoiceTemplateName: invoiceTemplate,
      reminderTemplateName: reminderTemplate,
    });
  }

  const appEnv = (
    envGetter("APP_ENV") ||
    envGetter("DENO_ENV") ||
    envGetter("ENVIRONMENT") ||
    "development"
  )
    .trim()
    .toLowerCase();
  const allowMockEnv = envGetter("WHATSAPP_ALLOW_MOCK")?.trim().toLowerCase();
  const isProduction =
    appEnv === "production" ||
    appEnv === "prod" ||
    allowMockEnv === "false";

  if (isProduction) {
    const missing: string[] = [];
    if (!accessToken) missing.push("WHATSAPP_ACCESS_TOKEN");
    if (!phoneNumberId) missing.push("WHATSAPP_PHONE_NUMBER_ID");
    if (!appSecret) missing.push("WHATSAPP_APP_SECRET");
    if (!verifyToken) missing.push("WHATSAPP_WEBHOOK_VERIFY_TOKEN");
    return new UnconfiguredWhatsAppCloudProvider(apiVersion, missing);
  }

  return new MockWhatsAppCloudProvider(apiVersion);
}

/**
 * Computes HMAC-SHA256 signature in Meta format: "sha256=<hex>"
 */
export async function computeMetaWebhookSignature(
  rawBody: string,
  appSecret: string,
): Promise<string> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(appSecret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sigBuffer = await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(rawBody),
  );
  const hex = Array.from(new Uint8Array(sigBuffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  return `sha256=${hex}`;
}

/**
 * Constant-time verification of Meta's X-Hub-Signature-256 header against the raw request body.
 */
export async function verifyMetaWebhookSignature(
  rawBody: string,
  signatureHeader: string | null | undefined,
  appSecret: string,
): Promise<boolean> {
  if (!signatureHeader || !appSecret || !signatureHeader.startsWith("sha256=")) {
    return false;
  }
  const expected = await computeMetaWebhookSignature(rawBody, appSecret);
  return constantTimeEqual(expected, signatureHeader);
}

export interface ParsedMetaStatusEvent {
  wamid: string;
  status: WhatsAppDeliveryStatus;
  recipientPhone?: string;
  timestamp?: string;
  errorCode?: string;
  errorMessage?: string;
}

/**
 * Extracts message status events from a Meta WhatsApp Business Account webhook payload.
 */
export function parseMetaWebhookEvents(
  payload: Record<string, unknown>,
): ParsedMetaStatusEvent[] {
  const results: ParsedMetaStatusEvent[] = [];
  const entries = Array.isArray(payload.entry) ? payload.entry : [];

  for (const entry of entries) {
    if (typeof entry !== "object" || entry === null) continue;
    const changes = Array.isArray((entry as Record<string, unknown>).changes)
      ? ((entry as Record<string, unknown>).changes as unknown[])
      : [];

    for (const change of changes) {
      if (typeof change !== "object" || change === null) continue;
      const value = (change as Record<string, unknown>).value;
      if (typeof value !== "object" || value === null) continue;

      const statuses = Array.isArray((value as Record<string, unknown>).statuses)
        ? ((value as Record<string, unknown>).statuses as unknown[])
        : [];

      for (const st of statuses) {
        if (typeof st !== "object" || st === null) continue;
        const stObj = st as Record<string, unknown>;
        const wamid = typeof stObj.id === "string" ? stObj.id.trim() : "";
        const rawStatus =
          typeof stObj.status === "string" ? stObj.status.trim() : "";
        if (!wamid) continue;

        let mappedStatus: WhatsAppDeliveryStatus | null = null;
        if (
          rawStatus === "sent" ||
          rawStatus === "delivered" ||
          rawStatus === "read" ||
          rawStatus === "failed"
        ) {
          mappedStatus = rawStatus;
        }
        if (!mappedStatus) continue;

        const errors = Array.isArray(stObj.errors) ? stObj.errors : [];
        const firstErr =
          typeof errors[0] === "object" && errors[0] !== null
            ? (errors[0] as Record<string, unknown>)
            : undefined;

        results.push({
          wamid,
          status: mappedStatus,
          recipientPhone:
            typeof stObj.recipient_id === "string"
              ? stObj.recipient_id
              : undefined,
          timestamp:
            typeof stObj.timestamp === "string" ? stObj.timestamp : undefined,
          errorCode:
            firstErr?.code !== undefined ? String(firstErr.code) : undefined,
          errorMessage:
            typeof firstErr?.title === "string"
              ? firstErr.title
              : typeof firstErr?.message === "string"
                ? firstErr.message
                : undefined,
        });
      }
    }
  }

  return results;
}

export interface ParsedMetaInboundMessage {
  wamid: string;
  senderPhone: string;
  normalizedPhone: string | null;
  messageType: string;
  messageBody: string | null;
  timestampIso: string;
}

function extractInboundBody(msgObj: Record<string, unknown>, messageType: string): string | null {
  if (messageType === "text" && typeof msgObj.text === "object" && msgObj.text !== null) {
    const body = (msgObj.text as Record<string, unknown>).body;
    return typeof body === "string" ? body : null;
  }
  if (messageType === "button" && typeof msgObj.button === "object" && msgObj.button !== null) {
    const text = (msgObj.button as Record<string, unknown>).text;
    return typeof text === "string" ? text : null;
  }
  if (messageType === "interactive" && typeof msgObj.interactive === "object" && msgObj.interactive !== null) {
    const inter = msgObj.interactive as Record<string, unknown>;
    const btnReply = typeof inter.button_reply === "object" && inter.button_reply !== null
      ? (inter.button_reply as Record<string, unknown>).title
      : undefined;
    const listReply = typeof inter.list_reply === "object" && inter.list_reply !== null
      ? (inter.list_reply as Record<string, unknown>).title
      : undefined;
    if (typeof btnReply === "string") return btnReply;
    if (typeof listReply === "string") return listReply;
  }
  const mediaObj = msgObj[messageType];
  if (typeof mediaObj === "object" && mediaObj !== null) {
    const caption = (mediaObj as Record<string, unknown>).caption;
    if (typeof caption === "string") return caption;
  }
  return null;
}

function parseMetaTimestampIso(rawTs: unknown): string {
  if (typeof rawTs === "string" && /^\d+$/.test(rawTs.trim())) {
    const ms = Number(rawTs.trim()) * 1000;
    const d = new Date(ms);
    if (!Number.isNaN(d.getTime())) return d.toISOString();
  }
  return new Date().toISOString();
}

/**
 * Extracts inbound user messages from a Meta WhatsApp Business Account webhook payload.
 */
export function parseMetaInboundMessages(
  payload: Record<string, unknown>,
): ParsedMetaInboundMessage[] {
  const results: ParsedMetaInboundMessage[] = [];
  const entries = Array.isArray(payload?.entry) ? payload.entry : [];

  for (const entry of entries) {
    if (typeof entry !== "object" || entry === null) continue;
    const changes = Array.isArray((entry as Record<string, unknown>).changes)
      ? ((entry as Record<string, unknown>).changes as unknown[])
      : [];

    for (const change of changes) {
      if (typeof change !== "object" || change === null) continue;
      const value = (change as Record<string, unknown>).value;
      if (typeof value !== "object" || value === null) continue;

      const messages = Array.isArray((value as Record<string, unknown>).messages)
        ? ((value as Record<string, unknown>).messages as unknown[])
        : [];

      for (const msg of messages) {
        if (typeof msg !== "object" || msg === null) continue;
        const msgObj = msg as Record<string, unknown>;
        const wamid = typeof msgObj.id === "string" ? msgObj.id.trim() : "";
        const senderPhone = typeof msgObj.from === "string" ? msgObj.from.trim() : "";
        if (!wamid || !senderPhone) continue;

        const messageType = typeof msgObj.type === "string" && msgObj.type.trim()
          ? msgObj.type.trim()
          : "unknown";

        results.push({
          wamid,
          senderPhone,
          normalizedPhone: normalizeWhatsAppPhone(senderPhone),
          messageType,
          messageBody: extractInboundBody(msgObj, messageType),
          timestampIso: parseMetaTimestampIso(msgObj.timestamp),
        });
      }
    }
  }

  return results;
}
