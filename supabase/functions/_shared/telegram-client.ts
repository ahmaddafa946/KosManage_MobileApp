/**
 * Telegram Bot API client & configuration helpers.
 * All communication with Telegram Bot API happens strictly inside Supabase Edge Functions.
 * Bot tokens are read ONLY from Supabase Secrets and NEVER logged or returned to clients.
 */

export interface TelegramConfig {
  botToken: string | undefined;
  webhookSecret: string | undefined;
  botUsername: string | undefined;
  allowMock: boolean;
}

export interface TelegramSendResult {
  ok: boolean;
  messageId?: number;
  blocked?: boolean;
  rateLimited?: boolean;
  retryAfterSeconds?: number;
  errorCode?: number;
  errorMessage?: string;
  mocked?: boolean;
}

export interface TelegramTransport {
  readonly isConfigured: boolean;
  readonly isMock: boolean;
  sendMessage(chatId: string, text: string): Promise<TelegramSendResult>;
}

export class TelegramConfigurationError extends Error {
  readonly code = "TELEGRAM_NOT_CONFIGURED";
  readonly httpStatus = 503;

  constructor(
    message = "Integrasi Telegram belum dikonfigurasi pada server.",
  ) {
    super(message);
    this.name = "TelegramConfigurationError";
  }
}

export function getTelegramConfig(
  envGetter: (key: string) => string | undefined = (k) => Deno.env.get(k),
): TelegramConfig {
  const rawToken = envGetter("TELEGRAM_BOT_TOKEN")?.trim();
  const rawSecret = envGetter("TELEGRAM_WEBHOOK_SECRET")?.trim();
  const rawUsername = envGetter("TELEGRAM_BOT_USERNAME")?.trim().replace(/^@/, "");
  const allowMock = envGetter("TELEGRAM_ALLOW_MOCK") === "true";

  return {
    botToken: rawToken && rawToken.length > 0 ? rawToken : undefined,
    webhookSecret: rawSecret && rawSecret.length > 0 ? rawSecret : undefined,
    botUsername: rawUsername && rawUsername.length > 0 ? rawUsername : undefined,
    allowMock,
  };
}

export class TelegramBotApiClient implements TelegramTransport {
  readonly isConfigured = true;
  readonly isMock = false;
  private readonly botToken: string;

  constructor(botToken: string) {
    this.botToken = botToken;
  }

  async sendMessage(chatId: string, text: string): Promise<TelegramSendResult> {
    const endpoint = `https://api.telegram.org/bot${this.botToken}/sendMessage`;
    try {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({
          chat_id: chatId,
          text,
          disable_web_page_preview: true,
        }),
      });

      const payload = (await response.json().catch(() => null)) as
        | {
          ok?: boolean;
          result?: { message_id?: number };
          error_code?: number;
          description?: string;
          parameters?: { retry_after?: number };
        }
        | null;

      if (response.ok && payload?.ok) {
        return {
          ok: true,
          messageId: payload.result?.message_id,
        };
      }

      const errorCode = payload?.error_code ?? response.status;
      const description = payload?.description ?? `HTTP ${response.status}`;
      const lowerDesc = description.toLowerCase();
      const blocked =
        errorCode === 403 ||
        lowerDesc.includes("bot was blocked by the user") ||
        lowerDesc.includes("user is deactivated") ||
        lowerDesc.includes("chat not found");

      return {
        ok: false,
        blocked,
        rateLimited: errorCode === 429,
        retryAfterSeconds: payload?.parameters?.retry_after,
        errorCode,
        errorMessage: description,
      };
    } catch (err) {
      // Never include endpoint/botToken in error messages.
      const msg = err instanceof Error ? err.message : "Network error";
      return {
        ok: false,
        errorMessage: `Gagal menghubungi Telegram Bot API: ${msg}`,
      };
    }
  }
}

export class MockTelegramBotClient implements TelegramTransport {
  readonly isConfigured = true;
  readonly isMock = true;
  readonly sentMessages: Array<{ chatId: string; text: string; messageId: number }> = [];
  private nextId = 1000;
  public nextError: Partial<TelegramSendResult> | null = null;

  sendMessage(chatId: string, text: string): Promise<TelegramSendResult> {
    if (this.nextError) {
      const err = this.nextError;
      this.nextError = null;
      return Promise.resolve({
        ok: false,
        mocked: true,
        ...err,
      });
    }
    const messageId = this.nextId++;
    this.sentMessages.push({ chatId, text, messageId });
    return Promise.resolve({
      ok: true,
      messageId,
      mocked: true,
    });
  }
}

export class UnconfiguredTelegramClient implements TelegramTransport {
  readonly isConfigured = false;
  readonly isMock = false;

  sendMessage(_chatId: string, _text: string): Promise<TelegramSendResult> {
    return Promise.resolve({
      ok: false,
      errorCode: 503,
      errorMessage: "TELEGRAM_BOT_TOKEN belum dikonfigurasi pada server.",
    });
  }
}

export function createTelegramTransport(config: TelegramConfig): TelegramTransport {
  if (config.botToken) {
    return new TelegramBotApiClient(config.botToken);
  }
  if (config.allowMock) {
    return new MockTelegramBotClient();
  }
  return new UnconfiguredTelegramClient();
}
