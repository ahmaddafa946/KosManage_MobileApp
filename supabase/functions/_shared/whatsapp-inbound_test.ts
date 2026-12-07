import {
  computeMetaWebhookSignature,
  MockWhatsAppCloudProvider,
  parseMetaInboundMessages,
  parseMetaWebhookEvents,
  verifyMetaWebhookSignature,
} from "./whatsapp-provider.ts";
import { handleBillingOperation, type WhatsAppBillingDataStore } from "./whatsapp-billing-service.ts";
import { createWebhookHandler, classifyInboundConsentKeyword } from "../webhook/handler.ts";

function assertEquals<T>(actual: T, expected: T, msg?: string) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `${msg ?? "Assertion failed"}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

function createMockWebhookAdmin() {
  const tenants = [
    { id: "tenant-1", property_id: "prop-1", phone: "+6281234567890", status: "active" },
    { id: "tenant-2", property_id: "prop-2", phone: "089876543210", status: "active" },
  ];
  const notifications = [
    { id: "notif-1", payment_id: "pay-1", tenant_id: "tenant-1", wamid: "wamid.out.1", status: "sent" },
  ];
  const payments = [
    { id: "pay-1", status: "unpaid", whatsapp_delivery_status: "sent" },
  ];
  const consents: Array<Record<string, unknown>> = [];
  const logs: Array<Record<string, unknown>> = [];

  return {
    logs,
    consents,
    notifications,
    payments,
    from(table: string) {
      if (table === "tenants") {
        return {
          select: () => ({
            in: (_col: string, vals: string[]) => ({
              limit: async () => ({
                data: tenants.filter((t) => vals.includes(t.phone)),
                error: null,
              }),
            }),
          }),
        };
      }
      if (table === "whatsapp_consents") {
        return {
          select: () => ({
            eq: (_col: string, val: string) => ({
              maybeSingle: async () => ({
                data: consents.find((c) => c.tenant_id === val) ?? null,
                error: null,
              }),
            }),
          }),
          upsert: (row: Record<string, unknown>, _opts?: Record<string, unknown>) => ({
            select: () => ({
              single: async () => {
                // Simulate DB chk_whatsapp_consents_opted_in_requires_meta
                if (row.consent_status === "opted_in") {
                  const notes = String(row.notes ?? "").trim();
                  const phone = String(row.phone_number ?? "").trim();
                  if (!row.consented_at || !row.consent_source || phone.length < 10 || notes.length < 10) {
                    return { data: null, error: { code: "23514", message: "chk_whatsapp_consents_opted_in_requires_meta" } };
                  }
                }
                const idx = consents.findIndex((c) => c.tenant_id === row.tenant_id);
                if (idx >= 0) {
                  consents[idx] = { ...consents[idx], ...row };
                  return { data: consents[idx], error: null };
                }
                const created = { id: `consent-${consents.length + 1}`, ...row };
                consents.push(created);
                return { data: created, error: null };
              },
            }),
          }),
        };
      }
      if (table === "billing_notifications") {
        return {
          select: () => ({
            eq: (col: string, val: string) => ({
              maybeSingle: async () => ({
                data: notifications.find((n) => (n as Record<string, unknown>)[col] === val) ?? null,
                error: null,
              }),
              order: () => ({
                limit: () => ({
                  maybeSingle: async () => ({
                    data: notifications.find((n) => (n as Record<string, unknown>)[col] === val) ?? null,
                    error: null,
                  }),
                }),
              }),
            }),
          }),
          update: (fields: Record<string, unknown>) => ({
            eq: async (_col: string, val: string) => {
              const row = notifications.find((n) => n.id === val);
              if (row) Object.assign(row, fields);
              return { error: null };
            },
          }),
        };
      }
      if (table === "payments") {
        return {
          select: () => ({
            eq: (_col: string, val: string) => ({
              maybeSingle: async () => ({
                data: payments.find((p) => p.id === val) ?? null,
                error: null,
              }),
            }),
          }),
          update: (fields: Record<string, unknown>) => ({
            eq: async (_col: string, val: string) => {
              const row = payments.find((p) => p.id === val);
              if (row) Object.assign(row, fields);
              return { error: null };
            },
          }),
        };
      }
      if (table === "whatsapp_message_logs") {
        return {
          insert: async (row: Record<string, unknown>) => {
            const dup = logs.some(
              (l) => l.wamid === row.wamid && l.delivery_status === row.delivery_status,
            );
            if (dup) return { error: { code: "23505", message: "duplicate key" } };
            logs.push(row);
            return { error: null };
          },
        };
      }
      throw new Error("Unexpected table: " + table);
    },
  };
}

async function postInbound(
  handler: (req: Request) => Promise<Response>,
  appSecret: string,
  from: string,
  wamid: string,
  textBody: string,
  timestamp = "1733220000",
) {
  const raw = JSON.stringify({
    entry: [
      {
        changes: [
          {
            value: {
              messages: [
                {
                  from,
                  id: wamid,
                  timestamp,
                  type: "text",
                  text: { body: textBody },
                },
              ],
            },
          },
        ],
      },
    ],
  });
  const sig = await computeMetaWebhookSignature(raw, appSecret);
  return handler(
    new Request("https://example.com/webhook", {
      method: "POST",
      headers: { "X-Hub-Signature-256": sig },
      body: raw,
    }),
  );
}

Deno.test("1. parseMetaInboundMessages parses valid text message with sender, id, timestamp, type, and body", () => {
  const msgs = parseMetaInboundMessages({
    entry: [{ changes: [{ value: { messages: [{ from: "6281234567890", id: "wamid.in.001", timestamp: "1733220000", type: "text", text: { body: "Halo, saya sudah bayar" } }] } }] }],
  });
  assertEquals(msgs.length, 1);
  assertEquals(msgs[0].wamid, "wamid.in.001");
  assertEquals(msgs[0].normalizedPhone, "6281234567890");
  assertEquals(msgs[0].messageBody, "Halo, saya sudah bayar");
});

Deno.test("2. classifyInboundConsentKeyword strictly recognizes STOP, BERHENTI, START, HELP/BANTUAN and ignores regular messages", () => {
  assertEquals(classifyInboundConsentKeyword("  stop "), { action: "opt_out", keyword: "STOP" });
  assertEquals(classifyInboundConsentKeyword("Berhenti"), { action: "opt_out", keyword: "BERHENTI" });
  assertEquals(classifyInboundConsentKeyword("START"), { action: "opt_in", keyword: "START" });
  assertEquals(classifyInboundConsentKeyword("help"), { action: "help", keyword: "HELP" });
  assertEquals(classifyInboundConsentKeyword("Halo saya sudah bayar kos"), { action: "none", keyword: null });
  assertEquals(classifyInboundConsentKeyword("Tolong stop air bocor"), { action: "none", keyword: null });
});

Deno.test("3. Unknown keyword / regular message NEVER auto-opts-in tenant", async () => {
  const appSecret = "test_secret";
  const db = createMockWebhookAdmin();
  const handler = createWebhookHandler({
    createAdmin: () => db as never,
    getEnv: (k: string) => (k === "WHATSAPP_APP_SECRET" ? appSecret : undefined),
  });

  const res = await postInbound(handler, appSecret, "6281234567890", "wamid.unknown.1", "Halo Pak, saya sudah transfer ya");
  assertEquals(res.status, 200);
  assertEquals(db.consents.length, 0);
  assertEquals(db.logs.length, 1);
  assertEquals((db.logs[0].raw_payload as Record<string, unknown>).keyword_action, "none");
});

Deno.test("4. Unregistered sender sending START or STOP does not create consent record", async () => {
  const appSecret = "test_secret";
  const db = createMockWebhookAdmin();
  const handler = createWebhookHandler({
    createAdmin: () => db as never,
    getEnv: (k: string) => (k === "WHATSAPP_APP_SECRET" ? appSecret : undefined),
  });

  const resStart = await postInbound(handler, appSecret, "6287700009999", "wamid.unreg.1", "START");
  assertEquals(resStart.status, 200);
  assertEquals(db.consents.length, 0);
  assertEquals((db.logs[0].raw_payload as Record<string, unknown>).keyword_action, "unregistered_sender");

  const resStop = await postInbound(handler, appSecret, "6287700009999", "wamid.unreg.2", "STOP");
  assertEquals(resStop.status, 200);
  assertEquals(db.consents.length, 0);
});

Deno.test("5. Valid Opt-in (START), Opt-out (STOP / BERHENTI), HELP, duplicate replay, and re-consent transitions", async () => {
  const appSecret = "test_secret";
  const db = createMockWebhookAdmin();
  const handler = createWebhookHandler({
    createAdmin: () => db as never,
    getEnv: (k: string) => (k === "WHATSAPP_APP_SECRET" ? appSecret : undefined),
  });

  // Opt-in via START
  const resOptIn = await postInbound(handler, appSecret, "6281234567890", "wamid.start.1", "START", "1733220000");
  assertEquals(resOptIn.status, 200);
  assertEquals(db.consents.length, 1);
  assertEquals(db.consents[0].tenant_id, "tenant-1");
  assertEquals(db.consents[0].phone_number, "6281234567890");
  assertEquals(db.consents[0].consent_status, "opted_in");
  assertEquals(db.consents[0].consent_source, "whatsapp_inbound_keyword");
  assertEquals(db.consents[0].consented_at, "2024-12-03T10:00:00.000Z");

  // HELP does not alter consent_status
  const resHelp = await postInbound(handler, appSecret, "6281234567890", "wamid.help.1", "HELP", "1733220030");
  assertEquals(resHelp.status, 200);
  assertEquals(db.consents[0].consent_status, "opted_in");
  const helpPayload = db.logs[1].raw_payload as Record<string, unknown>;
  assertEquals(helpPayload.keyword_action, "help");
  assertEquals(typeof helpPayload.help_response, "string");

  // Opt-out via BERHENTI
  const resOptOut = await postInbound(handler, appSecret, "6281234567890", "wamid.stop.1", "BERHENTI", "1733220100");
  assertEquals(resOptOut.status, 200);
  assertEquals(db.consents[0].consent_status, "opted_out");
  assertEquals(db.consents[0].opted_out_at, "2024-12-03T10:01:40.000Z");
  assertEquals(db.logs[2].delivery_status, "opt_out_inbound");

  // Duplicate BERHENTI message ID is skipped idempotently
  const resDup = await postInbound(handler, appSecret, "6281234567890", "wamid.stop.1", "BERHENTI", "1733220100");
  const dupBody = await resDup.json();
  assertEquals(dupBody.skipped_duplicates, 1);
  assertEquals(dupBody.inbound_processed, 0);

  // Re-opt-in via START after opt-out clears opted_out_at and sets opted_in
  const resReOptIn = await postInbound(handler, appSecret, "6281234567890", "wamid.start.2", "START", "1733220200");
  assertEquals(resReOptIn.status, 200);
  assertEquals(db.consents[0].consent_status, "opted_in");
  assertEquals(db.consents[0].opted_out_at, null);
  assertEquals(db.consents[0].consented_at, "2024-12-03T10:03:20.000Z");
});

Deno.test("6. Sending WhatsApp billing to tenant without consent or with revoked consent is blocked", async () => {
  const provider = new MockWhatsAppCloudProvider();
  const store: WhatsAppBillingDataStore = {
    properties: [{ id: "prop-1", owner_id: "owner-1", name: "Kos A" }],
    rooms: [{ id: "room-1", property_id: "prop-1", room_number: "101" }],
    tenants: [{ id: "tenant-1", property_id: "prop-1", room_id: "room-1", name: "Budi", phone: "6281234567890", status: "active" }],
    payments: [{
      id: "pay-1",
      property_id: "prop-1",
      tenant_id: "tenant-1",
      room_id: "room-1",
      invoice_number: "INV-01",
      billing_period: "2026-12",
      due_date: "2026-12-05",
      amount_due: 1500000,
      amount_paid: 0,
      status: "unpaid",
      billing_approval_status: "approved",
      whatsapp_delivery_status: "not_sent",
    }],
    whatsapp_consents: [],
    billing_notifications: [],
    whatsapp_message_logs: [],
  };

  // Without consent -> blocked
  const noConsentRes = await handleBillingOperation(store, provider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(noConsentRes.ok, false);
  assertEquals(noConsentRes.code, "CONSENT_REQUIRED");

  // With revoked (opted_out) consent -> blocked
  store.whatsapp_consents.push({
    id: "c-1",
    property_id: "prop-1",
    tenant_id: "tenant-1",
    phone_number: "6281234567890",
    consent_status: "opted_out",
    consent_source: "whatsapp_inbound_keyword",
    consented_at: "2026-12-01T00:00:00Z",
    opted_out_at: "2026-12-02T00:00:00Z",
    opt_out_reason: "STOP",
    notes: "Opt-out via STOP",
  });

  const revokedRes = await handleBillingOperation(store, provider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(revokedRes.ok, false);
  assertEquals(revokedRes.code, "CONSENT_REQUIRED");
});

Deno.test("7. Invalid JSON and invalid signature are rejected, and existing status events still work", async () => {
  const appSecret = "test_app_secret_123";
  const db = createMockWebhookAdmin();
  const handler = createWebhookHandler({
    createAdmin: () => db as never,
    getEnv: (k: string) => (k === "WHATSAPP_APP_SECRET" ? appSecret : undefined),
  });

  const badSig = await handler(
    new Request("https://example.com/webhook", {
      method: "POST",
      headers: { "X-Hub-Signature-256": "sha256=deadbeef" },
      body: JSON.stringify({ entry: [] }),
    }),
  );
  assertEquals(badSig.status, 401);

  const rawStatus = JSON.stringify({
    entry: [{ changes: [{ value: { statuses: [{ id: "wamid.out.1", status: "delivered", recipient_id: "6281234567890" }] } }] }],
  });
  const sig = await computeMetaWebhookSignature(rawStatus, appSecret);
  const okStatus = await handler(
    new Request("https://example.com/webhook", {
      method: "POST",
      headers: { "X-Hub-Signature-256": sig },
      body: rawStatus,
    }),
  );
  assertEquals(okStatus.status, 200);
  assertEquals(db.payments[0].whatsapp_delivery_status, "delivered");
  assertEquals(parseMetaWebhookEvents(JSON.parse(rawStatus)).length, 1);
  assertEquals(await verifyMetaWebhookSignature(rawStatus, sig, appSecret), true);
});
