import {
  MockTelegramBotClient,
  UnconfiguredTelegramClient,
  type TelegramConfig,
} from "./telegram-client.ts";
import {
  createTelegramLink,
  dispatchTelegramNotification,
  handleTelegramWebhookUpdate,
  sendTelegramTestNotification,
  verifyTelegramWebhookSecret,
  type NotificationPreferencesRecord,
  type TelegramConnectionRecord,
  type TelegramLinkTokenRecord,
  type TelegramOutboxRecord,
  type TelegramStore,
} from "./telegram-service.ts";
import { buildTelegramMessage } from "./telegram-templates.ts";

class InMemoryTelegramStore implements TelegramStore {
  tokens: TelegramLinkTokenRecord[] = [];
  connections: TelegramConnectionRecord[] = [];
  preferences = new Map<string, NotificationPreferencesRecord>();
  outbox: TelegramOutboxRecord[] = [];
  private seq = 1;

  createLinkToken(userId: string, tokenHash: string, expiresAt: string): Promise<void> {
    this.tokens.push({
      id: `tok-${this.seq++}`,
      user_id: userId,
      token_hash: tokenHash,
      expires_at: expiresAt,
      used_at: null,
    });
    return Promise.resolve();
  }

  invalidateUserLinkTokens(userId: string): Promise<void> {
    this.tokens = this.tokens.filter((t) => !(t.user_id === userId && t.used_at === null));
    return Promise.resolve();
  }

  findLinkTokenByHash(tokenHash: string): Promise<TelegramLinkTokenRecord | null> {
    return Promise.resolve(this.tokens.find((t) => t.token_hash === tokenHash) ?? null);
  }

  markLinkTokenUsed(tokenId: string, usedAt: string): Promise<boolean> {
    const token = this.tokens.find((t) => t.id === tokenId && t.used_at === null);
    if (!token) return Promise.resolve(false);
    token.used_at = usedAt;
    return Promise.resolve(true);
  }

  upsertTelegramConnection(input: {
    userId: string;
    telegramChatId: string;
    telegramUsername: string | null;
    telegramFirstName: string | null;
    linkedAt: string;
  }): Promise<{ ok: boolean; conflict?: boolean }> {
    const takenByOther = this.connections.find(
      (c) => c.telegram_chat_id === input.telegramChatId && c.user_id !== input.userId,
    );
    if (takenByOther) {
      return Promise.resolve({ ok: false, conflict: true });
    }
    const existing = this.connections.find((c) => c.user_id === input.userId);
    if (existing) {
      existing.telegram_chat_id = input.telegramChatId;
      existing.telegram_username = input.telegramUsername;
      existing.telegram_first_name = input.telegramFirstName;
      existing.is_active = true;
      existing.is_blocked = false;
      existing.linked_at = input.linkedAt;
    } else {
      this.connections.push({
        id: `conn-${this.seq++}`,
        user_id: input.userId,
        telegram_chat_id: input.telegramChatId,
        telegram_username: input.telegramUsername,
        telegram_first_name: input.telegramFirstName,
        is_active: true,
        is_blocked: false,
        linked_at: input.linkedAt,
      });
    }
    return Promise.resolve({ ok: true });
  }

  getTelegramConnectionByUserId(userId: string): Promise<TelegramConnectionRecord | null> {
    return Promise.resolve(this.connections.find((c) => c.user_id === userId) ?? null);
  }

  markConnectionBlockedByChatId(chatId: string, blocked: boolean): Promise<void> {
    const conn = this.connections.find((c) => c.telegram_chat_id === chatId);
    if (conn) conn.is_blocked = blocked;
    return Promise.resolve();
  }

  deleteTelegramConnectionByUserId(userId: string): Promise<boolean> {
    const before = this.connections.length;
    this.connections = this.connections.filter((c) => c.user_id !== userId);
    return Promise.resolve(this.connections.length < before);
  }

  getNotificationPreferences(userId: string): Promise<NotificationPreferencesRecord | null> {
    return Promise.resolve(this.preferences.get(userId) ?? null);
  }

  insertOutboxIfNew(input: {
    userId: string;
    eventType: string;
    dedupeKey: string;
    payload: Record<string, unknown>;
  }): Promise<{ created: boolean; record: TelegramOutboxRecord | null }> {
    if (this.outbox.some((o) => o.dedupe_key === input.dedupeKey)) {
      return Promise.resolve({ created: false, record: null });
    }
    const record: TelegramOutboxRecord = {
      id: `out-${this.seq++}`,
      user_id: input.userId,
      event_type: input.eventType,
      dedupe_key: input.dedupeKey,
      status: "pending",
      telegram_message_id: null,
      retry_count: 0,
      last_error: null,
      sent_at: null,
      created_at: new Date().toISOString(),
    };
    this.outbox.push(record);
    return Promise.resolve({ created: true, record });
  }

  updateOutboxResult(
    outboxId: string,
    patch: {
      status: "sent" | "failed" | "skipped";
      telegram_message_id?: number | null;
      last_error?: string | null;
      sent_at?: string | null;
      incrementRetry?: boolean;
    },
  ): Promise<void> {
    const rec = this.outbox.find((o) => o.id === outboxId);
    if (!rec) return Promise.resolve();
    rec.status = patch.status;
    if (patch.telegram_message_id !== undefined) rec.telegram_message_id = patch.telegram_message_id;
    if (patch.last_error !== undefined) rec.last_error = patch.last_error;
    if (patch.sent_at !== undefined) rec.sent_at = patch.sent_at;
    if (patch.incrementRetry) rec.retry_count += 1;
    return Promise.resolve();
  }

  getLastTestSentAt(userId: string): Promise<string | null> {
    const tests = this.outbox
      .filter((o) => o.user_id === userId && o.event_type === "telegram_test" && o.status === "sent")
      .sort((a, b) => (b.sent_at ?? "").localeCompare(a.sent_at ?? ""));
    return Promise.resolve(tests[0]?.sent_at ?? null);
  }
}

const TEST_CONFIG: TelegramConfig = {
  botToken: "123456:TEST_TOKEN",
  webhookSecret: "super-secret-webhook-key",
  botUsername: "KosManageTestBot",
  allowMock: true,
};

Deno.test("1. Link token stores SHA-256 hash (not raw token), expires in 10 min, and links validly via webhook", async () => {
  const store = new InMemoryTelegramStore();
  const mockBot = new MockTelegramBotClient();
  const now = new Date("2026-12-07T10:00:00.000Z");

  const link = await createTelegramLink(store, TEST_CONFIG, "owner-1", now, "abcdef1234567890abcdef1234567890");
  if (link.deep_link !== "https://t.me/KosManageTestBot?start=abcdef1234567890abcdef1234567890") {
    throw new Error(`Unexpected deep_link: ${link.deep_link}`);
  }
  if (store.tokens[0].token_hash === "abcdef1234567890abcdef1234567890") {
    throw new Error("Raw token must NEVER be stored directly");
  }

  const hookRes = await handleTelegramWebhookUpdate(
    store,
    mockBot,
    {
      message: {
        text: "/start abcdef1234567890abcdef1234567890",
        chat: { id: 99887766, type: "private", username: "owner_kos" },
        from: { id: 99887766, username: "owner_kos", first_name: "Ahmad" },
      },
    },
    new Date("2026-12-07T10:05:00.000Z"),
  );

  if (!hookRes.body.linked || store.connections.length !== 1) {
    throw new Error("Expected Telegram connection to be linked");
  }
  if (store.connections[0].telegram_chat_id !== "99887766") {
    throw new Error("Unexpected chat_id stored");
  }
  if (mockBot.sentMessages.length !== 1 || !mockBot.sentMessages[0].text.includes("TELEGRAM TERHUBUNG")) {
    throw new Error("Expected confirmation message sent to Telegram user");
  }
});

Deno.test("2. Expired link token (>10 min) is rejected", async () => {
  const store = new InMemoryTelegramStore();
  const mockBot = new MockTelegramBotClient();
  const createdAt = new Date("2026-12-07T10:00:00.000Z");
  await createTelegramLink(store, TEST_CONFIG, "owner-1", createdAt, "expiredtoken1234567890abcdef1234");

  const hookRes = await handleTelegramWebhookUpdate(
    store,
    mockBot,
    {
      message: {
        text: "/start expiredtoken1234567890abcdef1234",
        chat: { id: 112233, type: "private" },
      },
    },
    new Date("2026-12-07T10:11:00.000Z"),
  );

  if (hookRes.body.reason !== "TOKEN_EXPIRED" || store.connections.length !== 0) {
    throw new Error(`Expected TOKEN_EXPIRED, got ${JSON.stringify(hookRes.body)}`);
  }
});

Deno.test("3. Link token is strictly single-use (second use rejected)", async () => {
  const store = new InMemoryTelegramStore();
  const mockBot = new MockTelegramBotClient();
  const now = new Date("2026-12-07T10:00:00.000Z");
  await createTelegramLink(store, TEST_CONFIG, "owner-1", now, "singleusetoken1234567890abcdef12");

  await handleTelegramWebhookUpdate(
    store,
    mockBot,
    { message: { text: "/start singleusetoken1234567890abcdef12", chat: { id: 555, type: "private" } } },
    new Date("2026-12-07T10:01:00.000Z"),
  );

  const replay = await handleTelegramWebhookUpdate(
    store,
    mockBot,
    { message: { text: "/start singleusetoken1234567890abcdef12", chat: { id: 666, type: "private" } } },
    new Date("2026-12-07T10:02:00.000Z"),
  );

  if (replay.body.reason !== "TOKEN_ALREADY_USED") {
    throw new Error(`Expected TOKEN_ALREADY_USED, got ${JSON.stringify(replay.body)}`);
  }
  if (store.connections[0].telegram_chat_id !== "555") {
    throw new Error("Original chat_id must not be overwritten by token replay");
  }
});

Deno.test("4. Cross-account chat_id hijack is blocked and webhook secret verification fails closed", async () => {
  if (verifyTelegramWebhookSecret("wrong-secret", "super-secret")) {
    throw new Error("Wrong webhook secret must fail");
  }
  if (verifyTelegramWebhookSecret(null, "super-secret")) {
    throw new Error("Missing webhook secret header must fail");
  }
  if (!verifyTelegramWebhookSecret("super-secret", "super-secret")) {
    throw new Error("Matching webhook secret must pass");
  }

  const store = new InMemoryTelegramStore();
  const mockBot = new MockTelegramBotClient();
  const now = new Date("2026-12-07T10:00:00.000Z");

  await createTelegramLink(store, TEST_CONFIG, "owner-1", now, "user1token1234567890abcdef123456");
  await handleTelegramWebhookUpdate(
    store,
    mockBot,
    { message: { text: "/start user1token1234567890abcdef123456", chat: { id: 777, type: "private" } } },
    now,
  );

  await createTelegramLink(store, TEST_CONFIG, "owner-2", now, "user2token1234567890abcdef123456");
  const conflict = await handleTelegramWebhookUpdate(
    store,
    mockBot,
    { message: { text: "/start user2token1234567890abcdef123456", chat: { id: 777, type: "private" } } },
    now,
  );

  if (conflict.body.reason !== "CHAT_ALREADY_LINKED") {
    throw new Error(`Expected CHAT_ALREADY_LINKED, got ${JSON.stringify(conflict.body)}`);
  }
});

Deno.test("5. Notification dispatch respects preferences, deduplication, and bot-blocked detection", async () => {
  const store = new InMemoryTelegramStore();
  const mockBot = new MockTelegramBotClient();
  await store.upsertTelegramConnection({
    userId: "owner-1",
    telegramChatId: "888",
    telegramUsername: "owner",
    telegramFirstName: "Owner",
    linkedAt: new Date().toISOString(),
  });
  store.preferences.set("owner-1", {
    user_id: "owner-1",
    telegram_enabled: true,
    notify_payments: true,
    notify_billing: true,
    notify_maintenance: false,
    notify_lease: true,
    notify_finance_summary: true,
  });

  // Disabled category skipped
  const skipped = await dispatchTelegramNotification(store, mockBot, {
    userId: "owner-1",
    eventType: "maintenance_created",
    dedupeKey: "maint:1",
    data: { room_number: "A-02", category: "Elektrikal", title: "Lampu mati" },
  });
  if (skipped.status !== "skipped") {
    throw new Error(`Expected skipped, got ${skipped.status}`);
  }

  // Enabled category sent once, duplicate blocked
  const first = await dispatchTelegramNotification(store, mockBot, {
    userId: "owner-1",
    eventType: "payment_success",
    dedupeKey: "pay:order-1",
    data: { tenant_name: "Ahmad", room_number: "A-02", amount: 750000, status: "Berhasil" },
  });
  const second = await dispatchTelegramNotification(store, mockBot, {
    userId: "owner-1",
    eventType: "payment_success",
    dedupeKey: "pay:order-1",
    data: { tenant_name: "Ahmad", room_number: "A-02", amount: 750000, status: "Berhasil" },
  });

  if (first.status !== "sent" || second.status !== "duplicate") {
    throw new Error(`Expected sent then duplicate, got ${first.status} / ${second.status}`);
  }

  // Bot blocked by user marks connection is_blocked=true
  mockBot.nextError = { blocked: true, errorCode: 403, errorMessage: "Forbidden: bot was blocked by the user" };
  const blockedRes = await dispatchTelegramNotification(store, mockBot, {
    userId: "owner-1",
    eventType: "billing_created",
    dedupeKey: "bill:2026-12",
    data: { billing_period: "Desember 2026", created_count: 2, due_date: "10 Desember 2026" },
  });
  if (blockedRes.status !== "failed" || !store.connections[0].is_blocked) {
    throw new Error("Expected failed and connection marked is_blocked=true");
  }
});

Deno.test("6. Test notification enforces 503 when unconfigured and rate limit when sent", async () => {
  const store = new InMemoryTelegramStore();
  await store.upsertTelegramConnection({
    userId: "owner-1",
    telegramChatId: "999",
    telegramUsername: "owner",
    telegramFirstName: "Owner",
    linkedAt: new Date().toISOString(),
  });

  const unconfigured = await sendTelegramTestNotification(
    store,
    new UnconfiguredTelegramClient(),
    "owner-1",
  );
  if (unconfigured.status !== 503) {
    throw new Error(`Expected 503 when bot unconfigured, got ${unconfigured.status}`);
  }

  const mockBot = new MockTelegramBotClient();
  const t0 = new Date("2026-12-07T10:00:00.000Z");
  const ok = await sendTelegramTestNotification(store, mockBot, "owner-1", t0);
  const limited = await sendTelegramTestNotification(
    store,
    mockBot,
    "owner-1",
    new Date("2026-12-07T10:00:10.000Z"),
  );
  if (ok.status !== 200 || limited.status !== 429) {
    throw new Error(`Expected 200 then 429, got ${ok.status} / ${limited.status}`);
  }

  // Sanity check template formatting
  const msg = buildTelegramMessage("tenant_billing_created", {
    billing_period: "Desember 2026",
    room_number: "A-02",
    amount: 750000,
    due_date: "10 Desember 2026",
  });
  if (!msg.includes("Rp750.000") || !msg.includes("KOSMANAGE - TAGIHAN BARU")) {
    throw new Error(`Unexpected formatted template: ${msg}`);
  }
});
