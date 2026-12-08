import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import type {
  NotificationPreferencesRecord,
  TelegramConnectionRecord,
  TelegramLinkTokenRecord,
  TelegramOutboxRecord,
  TelegramStore,
} from "./telegram-service.ts";
import type { TelegramNotificationEventType } from "./telegram-templates.ts";

export class SupabaseTelegramStore implements TelegramStore {
  constructor(private readonly admin: SupabaseClient) {}

  async createLinkToken(
    userId: string,
    tokenHash: string,
    expiresAt: string,
  ): Promise<void> {
    const { error } = await this.admin.from("telegram_link_tokens").insert({
      user_id: userId,
      token_hash: tokenHash,
      expires_at: expiresAt,
    });
    if (error) throw new Error(`Failed to store link token: ${error.message}`);
  }

  async invalidateUserLinkTokens(userId: string): Promise<void> {
    await this.admin
      .from("telegram_link_tokens")
      .delete()
      .eq("user_id", userId)
      .is("used_at", null);
  }

  async findLinkTokenByHash(
    tokenHash: string,
  ): Promise<TelegramLinkTokenRecord | null> {
    const { data, error } = await this.admin
      .from("telegram_link_tokens")
      .select("id, user_id, token_hash, expires_at, used_at")
      .eq("token_hash", tokenHash)
      .maybeSingle();
    if (error) throw new Error(`Failed to lookup link token: ${error.message}`);
    return (data as TelegramLinkTokenRecord | null) ?? null;
  }

  async markLinkTokenUsed(tokenId: string, usedAt: string): Promise<boolean> {
    const { data, error } = await this.admin
      .from("telegram_link_tokens")
      .update({ used_at: usedAt })
      .eq("id", tokenId)
      .is("used_at", null)
      .select("id")
      .maybeSingle();
    if (error) return false;
    return Boolean(data?.id);
  }

  async upsertTelegramConnection(input: {
    userId: string;
    telegramChatId: string;
    telegramUsername: string | null;
    telegramFirstName: string | null;
    linkedAt: string;
  }): Promise<{ ok: boolean; conflict?: boolean }> {
    // Prevent hijacking a telegram_chat_id already owned by another KosManage user
    const { data: existingChat } = await this.admin
      .from("user_telegram_connections")
      .select("user_id")
      .eq("telegram_chat_id", input.telegramChatId)
      .maybeSingle();

    if (existingChat && existingChat.user_id !== input.userId) {
      return { ok: false, conflict: true };
    }

    const { error } = await this.admin.from("user_telegram_connections").upsert(
      {
        user_id: input.userId,
        telegram_chat_id: input.telegramChatId,
        telegram_username: input.telegramUsername,
        telegram_first_name: input.telegramFirstName,
        is_active: true,
        is_blocked: false,
        linked_at: input.linkedAt,
        updated_at: input.linkedAt,
      },
      { onConflict: "user_id" },
    );

    if (error) {
      return {
        ok: false,
        conflict: error.code === "23505",
      };
    }

    // Ensure default notification preferences exist for this user
    await this.admin.from("user_notification_preferences").upsert(
      { user_id: input.userId },
      { onConflict: "user_id", ignoreDuplicates: true },
    );

    return { ok: true };
  }

  async getTelegramConnectionByUserId(
    userId: string,
  ): Promise<TelegramConnectionRecord | null> {
    const { data, error } = await this.admin
      .from("user_telegram_connections")
      .select(
        "id, user_id, telegram_chat_id, telegram_username, telegram_first_name, is_active, is_blocked, linked_at",
      )
      .eq("user_id", userId)
      .maybeSingle();
    if (error) throw new Error(`Failed to fetch Telegram connection: ${error.message}`);
    return (data as TelegramConnectionRecord | null) ?? null;
  }

  async markConnectionBlockedByChatId(
    chatId: string,
    blocked: boolean,
  ): Promise<void> {
    await this.admin
      .from("user_telegram_connections")
      .update({
        is_blocked: blocked,
        updated_at: new Date().toISOString(),
      })
      .eq("telegram_chat_id", chatId);
  }

  async deleteTelegramConnectionByUserId(userId: string): Promise<boolean> {
    const { data, error } = await this.admin
      .from("user_telegram_connections")
      .delete()
      .eq("user_id", userId)
      .select("id");
    if (error) throw new Error(`Failed to delete Telegram connection: ${error.message}`);
    return Array.isArray(data) && data.length > 0;
  }

  async getNotificationPreferences(
    userId: string,
  ): Promise<NotificationPreferencesRecord | null> {
    const { data, error } = await this.admin
      .from("user_notification_preferences")
      .select(
        "user_id, telegram_enabled, notify_payments, notify_billing, notify_maintenance, notify_lease, notify_finance_summary",
      )
      .eq("user_id", userId)
      .maybeSingle();
    if (error) return null;
    return (data as NotificationPreferencesRecord | null) ?? null;
  }

  async insertOutboxIfNew(input: {
    userId: string;
    eventType: TelegramNotificationEventType;
    dedupeKey: string;
    payload: Record<string, unknown>;
  }): Promise<{ created: boolean; record: TelegramOutboxRecord | null }> {
    const { data, error } = await this.admin
      .from("telegram_notification_outbox")
      .insert({
        user_id: input.userId,
        event_type: input.eventType,
        dedupe_key: input.dedupeKey,
        payload: input.payload,
        status: "pending",
      })
      .select(
        "id, user_id, event_type, dedupe_key, status, telegram_message_id, retry_count, last_error, sent_at, created_at",
      )
      .single();

    if (error) {
      if (error.code === "23505") {
        return { created: false, record: null };
      }
      throw new Error(`Failed to insert outbox row: ${error.message}`);
    }

    return { created: true, record: data as TelegramOutboxRecord };
  }

  async updateOutboxResult(
    outboxId: string,
    patch: {
      status: "sent" | "failed" | "skipped";
      telegram_message_id?: number | null;
      last_error?: string | null;
      sent_at?: string | null;
      incrementRetry?: boolean;
    },
  ): Promise<void> {
    const updatePayload: Record<string, unknown> = {
      status: patch.status,
      updated_at: new Date().toISOString(),
    };
    if (patch.telegram_message_id !== undefined) {
      updatePayload.telegram_message_id = patch.telegram_message_id;
    }
    if (patch.last_error !== undefined) {
      updatePayload.last_error = patch.last_error;
    }
    if (patch.sent_at !== undefined) {
      updatePayload.sent_at = patch.sent_at;
    }
    if (patch.incrementRetry) {
      const { data: current } = await this.admin
        .from("telegram_notification_outbox")
        .select("retry_count")
        .eq("id", outboxId)
        .maybeSingle();
      updatePayload.retry_count = Number(current?.retry_count ?? 0) + 1;
    }

    await this.admin
      .from("telegram_notification_outbox")
      .update(updatePayload)
      .eq("id", outboxId);
  }

  async getLastTestSentAt(userId: string): Promise<string | null> {
    const { data } = await this.admin
      .from("telegram_notification_outbox")
      .select("sent_at, created_at")
      .eq("user_id", userId)
      .eq("event_type", "telegram_test")
      .eq("status", "sent")
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    return (data?.sent_at as string | null) ?? (data?.created_at as string | null) ?? null;
  }
}
