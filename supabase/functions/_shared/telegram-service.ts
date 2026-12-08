/**
 * Core Telegram linking, webhook handling, preferences, and notification dispatch logic.
 * Pure & dependency-injected for thorough Deno unit testing.
 */
import { constantTimeEqual } from "./security-utils.ts";
import type { TelegramConfig, TelegramTransport } from "./telegram-client.ts";
import {
  buildTelegramMessage,
  mapEventToPreferenceKey,
  type TelegramNotificationEventType,
} from "./telegram-templates.ts";

export const LINK_TOKEN_TTL_MS = 10 * 60 * 1000; // 10 minutes max
export const TEST_RATE_LIMIT_MS = 30 * 1000; // 30 seconds between test notifications

export interface TelegramConnectionRecord {
  id: string;
  user_id: string;
  telegram_chat_id: string;
  telegram_username: string | null;
  telegram_first_name: string | null;
  is_active: boolean;
  is_blocked: boolean;
  linked_at: string;
}

export interface TelegramLinkTokenRecord {
  id: string;
  user_id: string;
  token_hash: string;
  expires_at: string;
  used_at: string | null;
}

export interface NotificationPreferencesRecord {
  user_id: string;
  telegram_enabled: boolean;
  notify_payments: boolean;
  notify_billing: boolean;
  notify_maintenance: boolean;
  notify_lease: boolean;
  notify_finance_summary: boolean;
}

export interface TelegramOutboxRecord {
  id: string;
  user_id: string;
  event_type: string;
  dedupe_key: string;
  status: "pending" | "sent" | "failed" | "skipped";
  telegram_message_id: number | null;
  retry_count: number;
  last_error: string | null;
  sent_at: string | null;
  created_at: string;
}

export interface TelegramStore {
  createLinkToken(
    userId: string,
    tokenHash: string,
    expiresAt: string,
  ): Promise<void>;
  invalidateUserLinkTokens(userId: string): Promise<void>;
  findLinkTokenByHash(tokenHash: string): Promise<TelegramLinkTokenRecord | null>;
  markLinkTokenUsed(tokenId: string, usedAt: string): Promise<boolean>;
  upsertTelegramConnection(input: {
    userId: string;
    telegramChatId: string;
    telegramUsername: string | null;
    telegramFirstName: string | null;
    linkedAt: string;
  }): Promise<{ ok: boolean; conflict?: boolean }>;
  getTelegramConnectionByUserId(
    userId: string,
  ): Promise<TelegramConnectionRecord | null>;
  markConnectionBlockedByChatId(chatId: string, blocked: boolean): Promise<void>;
  deleteTelegramConnectionByUserId(userId: string): Promise<boolean>;
  getNotificationPreferences(
    userId: string,
  ): Promise<NotificationPreferencesRecord | null>;
  insertOutboxIfNew(input: {
    userId: string;
    eventType: TelegramNotificationEventType;
    dedupeKey: string;
    payload: Record<string, unknown>;
  }): Promise<{ created: boolean; record: TelegramOutboxRecord | null }>;
  updateOutboxResult(
    outboxId: string,
    patch: {
      status: "sent" | "failed" | "skipped";
      telegram_message_id?: number | null;
      last_error?: string | null;
      sent_at?: string | null;
      incrementRetry?: boolean;
    },
  ): Promise<void>;
  getLastTestSentAt(userId: string): Promise<string | null>;
}

export async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function generateSecureLinkToken(): string {
  // 24 random bytes -> 48 lowercase hex chars (Telegram start param max is 64 chars)
  const bytes = new Uint8Array(24);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export interface CreateLinkResult {
  deep_link: string | null;
  expires_at: string;
  expires_in_seconds: number;
  bot_username: string | null;
  bot_configured: boolean;
  start_token_preview?: string;
}

export async function createTelegramLink(
  store: TelegramStore,
  config: TelegramConfig,
  userId: string,
  now = new Date(),
  rawTokenOverride?: string,
): Promise<CreateLinkResult> {
  const rawToken = rawTokenOverride ?? generateSecureLinkToken();
  const tokenHash = await sha256Hex(rawToken);
  const expiresAt = new Date(now.getTime() + LINK_TOKEN_TTL_MS).toISOString();

  await store.invalidateUserLinkTokens(userId);
  await store.createLinkToken(userId, tokenHash, expiresAt);

  const botUsername = config.botUsername ?? null;
  const deepLink = botUsername
    ? `https://t.me/${botUsername}?start=${rawToken}`
    : null;

  return {
    deep_link: deepLink,
    expires_at: expiresAt,
    expires_in_seconds: Math.floor(LINK_TOKEN_TTL_MS / 1000),
    bot_username: botUsername,
    bot_configured: Boolean(config.botToken && config.botUsername),
  };
}

export interface TelegramUpdate {
  update_id?: number;
  message?: {
    text?: string;
    chat?: {
      id?: number | string;
      type?: string;
      username?: string;
      first_name?: string;
    };
    from?: {
      id?: number | string;
      username?: string;
      first_name?: string;
      is_bot?: boolean;
    };
  };
  my_chat_member?: {
    chat?: { id?: number | string };
    new_chat_member?: { status?: string };
  };
}

export interface WebhookHandleResult {
  status: number;
  body: Record<string, unknown>;
}

export function verifyTelegramWebhookSecret(
  headerSecret: string | null,
  expectedSecret: string | undefined,
): boolean {
  if (!expectedSecret || !headerSecret) return false;
  return constantTimeEqual(headerSecret.trim(), expectedSecret.trim());
}

export function extractStartToken(text: string | undefined): string | null {
  if (!text) return null;
  const trimmed = text.trim();
  const match = /^\/start(?:@[A-Za-z0-9_]+)?\s+([A-Za-z0-9_-]{16,64})$/.exec(
    trimmed,
  );
  return match ? match[1] : null;
}

export async function handleTelegramWebhookUpdate(
  store: TelegramStore,
  transport: TelegramTransport,
  update: TelegramUpdate,
  now = new Date(),
): Promise<WebhookHandleResult> {
  // Handle bot blocked / unblocked events
  if (update.my_chat_member?.chat?.id !== undefined) {
    const chatId = String(update.my_chat_member.chat.id);
    const newStatus = update.my_chat_member.new_chat_member?.status;
    if (newStatus === "kicked" || newStatus === "left") {
      await store.markConnectionBlockedByChatId(chatId, true);
    } else if (newStatus === "member") {
      await store.markConnectionBlockedByChatId(chatId, false);
    }
    return { status: 200, body: { ok: true, handled: "my_chat_member" } };
  }

  const message = update.message;
  if (!message || !message.chat || message.chat.id === undefined) {
    return { status: 200, body: { ok: true, ignored: true } };
  }

  // Only allow private 1:1 chats for account linking
  if (message.chat.type && message.chat.type !== "private") {
    return { status: 200, body: { ok: true, ignored: "non_private_chat" } };
  }

  const chatId = String(message.chat.id);
  const rawToken = extractStartToken(message.text);

  if (!rawToken) {
    if (message.text?.trim().startsWith("/start")) {
      if (transport.isConfigured) {
        await transport.sendMessage(
          chatId,
          "Halo! Untuk menghubungkan akun Telegram dengan KosManage, silakan klik tombol 'Hubungkan Telegram' dari menu Pengaturan Notifikasi di aplikasi KosManage.",
        );
      }
      return { status: 200, body: { ok: true, handled: "start_without_token" } };
    }
    return { status: 200, body: { ok: true, ignored: "not_start_command" } };
  }

  const tokenHash = await sha256Hex(rawToken);
  const tokenRecord = await store.findLinkTokenByHash(tokenHash);

  if (!tokenRecord) {
    if (transport.isConfigured) {
      await transport.sendMessage(
        chatId,
        "Tautan penghubung tidak valid. Silakan buat tautan baru dari menu Pengaturan Notifikasi di KosManage.",
      );
    }
    return { status: 200, body: { ok: false, reason: "TOKEN_INVALID" } };
  }

  if (tokenRecord.used_at !== null) {
    if (transport.isConfigured) {
      await transport.sendMessage(
        chatId,
        "Tautan penghubung ini sudah pernah digunakan. Silakan buat tautan baru dari KosManage jika ingin menghubungkan ulang.",
      );
    }
    return { status: 200, body: { ok: false, reason: "TOKEN_ALREADY_USED" } };
  }

  if (new Date(tokenRecord.expires_at).getTime() <= now.getTime()) {
    if (transport.isConfigured) {
      await transport.sendMessage(
        chatId,
        "Tautan penghubung sudah kedaluwarsa (berlaku maksimal 10 menit). Silakan buat tautan baru di KosManage.",
      );
    }
    return { status: 200, body: { ok: false, reason: "TOKEN_EXPIRED" } };
  }

  const marked = await store.markLinkTokenUsed(tokenRecord.id, now.toISOString());
  if (!marked) {
    return { status: 200, body: { ok: false, reason: "TOKEN_ALREADY_USED" } };
  }

  const username = message.from?.username ?? message.chat.username ?? null;
  const firstName = message.from?.first_name ?? message.chat.first_name ?? null;

  const linked = await store.upsertTelegramConnection({
    userId: tokenRecord.user_id,
    telegramChatId: chatId,
    telegramUsername: username,
    telegramFirstName: firstName,
    linkedAt: now.toISOString(),
  });

  if (!linked.ok) {
    if (transport.isConfigured) {
      await transport.sendMessage(
        chatId,
        linked.conflict
          ? "Akun Telegram ini sudah terhubung ke akun KosManage lain. Putuskan koneksi sebelumnya terlebih dahulu."
          : "Gagal menyimpan koneksi Telegram. Silakan coba lagi.",
      );
    }
    return {
      status: 200,
      body: {
        ok: false,
        reason: linked.conflict ? "CHAT_ALREADY_LINKED" : "LINK_FAILED",
      },
    };
  }

  if (transport.isConfigured) {
    await transport.sendMessage(
      chatId,
      buildTelegramMessage("telegram_linked", {}),
    );
  }

  return {
    status: 200,
    body: { ok: true, linked: true, user_id: tokenRecord.user_id },
  };
}

export interface DispatchNotificationInput {
  userId: string;
  eventType: TelegramNotificationEventType;
  dedupeKey: string;
  data: Record<string, unknown>;
  bypassPreferences?: boolean;
}

export interface DispatchNotificationResult {
  status: "sent" | "skipped" | "failed" | "duplicate";
  reason?: string;
  messageId?: number;
  mocked?: boolean;
}

export async function dispatchTelegramNotification(
  store: TelegramStore,
  transport: TelegramTransport,
  input: DispatchNotificationInput,
  now = new Date(),
): Promise<DispatchNotificationResult> {
  const connection = await store.getTelegramConnectionByUserId(input.userId);
  if (!connection || !connection.is_active) {
    return { status: "skipped", reason: "TELEGRAM_NOT_LINKED" };
  }
  if (connection.is_blocked) {
    return { status: "skipped", reason: "BOT_BLOCKED_BY_USER" };
  }

  if (!input.bypassPreferences) {
    const prefs = await store.getNotificationPreferences(input.userId);
    if (prefs) {
      if (!prefs.telegram_enabled) {
        return { status: "skipped", reason: "TELEGRAM_DISABLED_BY_USER" };
      }
      const prefKey = mapEventToPreferenceKey(input.eventType);
      if (prefKey && prefs[prefKey] === false) {
        return { status: "skipped", reason: `PREFERENCE_DISABLED:${prefKey}` };
      }
    }
  }

  const outboxInsert = await store.insertOutboxIfNew({
    userId: input.userId,
    eventType: input.eventType,
    dedupeKey: input.dedupeKey,
    payload: input.data,
  });

  if (!outboxInsert.created || !outboxInsert.record) {
    return { status: "duplicate", reason: "ALREADY_DISPATCHED" };
  }

  if (!transport.isConfigured) {
    await store.updateOutboxResult(outboxInsert.record.id, {
      status: "failed",
      last_error: "TELEGRAM_NOT_CONFIGURED",
      incrementRetry: true,
    });
    return { status: "failed", reason: "TELEGRAM_NOT_CONFIGURED" };
  }

  const messageText = buildTelegramMessage(input.eventType, input.data);
  const sendRes = await transport.sendMessage(
    connection.telegram_chat_id,
    messageText,
  );

  if (sendRes.ok) {
    await store.updateOutboxResult(outboxInsert.record.id, {
      status: "sent",
      telegram_message_id: sendRes.messageId ?? null,
      sent_at: now.toISOString(),
    });
    return {
      status: "sent",
      messageId: sendRes.messageId,
      mocked: sendRes.mocked,
    };
  }

  if (sendRes.blocked) {
    await store.markConnectionBlockedByChatId(connection.telegram_chat_id, true);
  }

  await store.updateOutboxResult(outboxInsert.record.id, {
    status: "failed",
    last_error: sendRes.errorMessage ?? "Telegram send failed",
    incrementRetry: true,
  });

  return {
    status: "failed",
    reason: sendRes.blocked ? "BOT_BLOCKED_BY_USER" : (sendRes.errorMessage ?? "SEND_FAILED"),
    mocked: sendRes.mocked,
  };
}

export async function sendTelegramTestNotification(
  store: TelegramStore,
  transport: TelegramTransport,
  userId: string,
  now = new Date(),
): Promise<{ status: number; body: Record<string, unknown> }> {
  const connection = await store.getTelegramConnectionByUserId(userId);
  if (!connection || !connection.is_active) {
    return {
      status: 400,
      body: {
        error: "Akun Telegram belum terhubung. Hubungkan Telegram terlebih dahulu.",
        code: "TELEGRAM_NOT_LINKED",
      },
    };
  }

  if (connection.is_blocked) {
    return {
      status: 400,
      body: {
        error: "Bot Telegram diblokir oleh akun Anda. Buka blokir bot lalu hubungkan ulang.",
        code: "BOT_BLOCKED_BY_USER",
      },
    };
  }

  if (!transport.isConfigured) {
    return {
      status: 503,
      body: {
        error: "Bot Telegram belum dikonfigurasi pada server (TELEGRAM_BOT_TOKEN kosong).",
        code: "TELEGRAM_NOT_CONFIGURED",
      },
    };
  }

  const lastSentAt = await store.getLastTestSentAt(userId);
  if (lastSentAt) {
    const elapsed = now.getTime() - new Date(lastSentAt).getTime();
    if (elapsed >= 0 && elapsed < TEST_RATE_LIMIT_MS) {
      const waitSec = Math.ceil((TEST_RATE_LIMIT_MS - elapsed) / 1000);
      return {
        status: 429,
        body: {
          error: `Tunggu ${waitSec} detik sebelum mengirim notifikasi percobaan lagi.`,
          code: "RATE_LIMITED",
          retry_after_seconds: waitSec,
        },
      };
    }
  }

  const dedupeKey = `telegram_test:${userId}:${now.getTime()}`;
  const res = await dispatchTelegramNotification(
    store,
    transport,
    {
      userId,
      eventType: "telegram_test",
      dedupeKey,
      data: { sent_at: now.toISOString() },
      bypassPreferences: true,
    },
    now,
  );

  if (res.status === "sent") {
    return {
      status: 200,
      body: {
        ok: true,
        status: "sent",
        message_id: res.messageId ?? null,
        mocked: Boolean(res.mocked),
      },
    };
  }

  return {
    status: 502,
    body: {
      error: res.reason ?? "Gagal mengirim notifikasi percobaan ke Telegram.",
      code: "TELEGRAM_SEND_FAILED",
    },
  };
}
