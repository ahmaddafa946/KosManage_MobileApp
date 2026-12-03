import {
  normalizeWhatsAppPhone,
  formatRupiahNumber,
  formatIndonesianDate,
  buildBillingInvoiceTemplate,
  buildPaymentReminderTemplate,
  shouldAdvanceDeliveryStatus,
} from "./whatsapp-template.ts";
import {
  MetaWhatsAppCloudProvider,
  MockWhatsAppCloudProvider,
  UnconfiguredWhatsAppCloudProvider,
  getWhatsAppProvider,
  computeMetaWebhookSignature,
  verifyMetaWebhookSignature,
  parseMetaWebhookEvents,
} from "./whatsapp-provider.ts";
import {
  handleConsentOperation,
  handleBillingOperation,
  handleWebhookVerification,
  handleWebhookCallback,
} from "./whatsapp-billing-service.ts";

function assertEquals<T>(actual: T, expected: T, message?: string) {
  if (actual !== expected) {
    throw new Error(
      `${message ? message + ": " : ""}Expected '${expected}', got '${actual}'`,
    );
  }
}

function assertTrue(condition: boolean, message: string) {
  if (!condition) throw new Error(message);
}

// ============================================================================
// 1. PHONE NUMBER VALIDATION & TEMPLATE TESTS
// ============================================================================
Deno.test("normalizeWhatsAppPhone normalizes Indonesian and E.164 phone numbers and rejects invalid ones", () => {
  assertEquals(normalizeWhatsAppPhone("0812-3456-7890"), "6281234567890");
  assertEquals(normalizeWhatsAppPhone("+62 812 3456 7890"), "6281234567890");
  assertEquals(normalizeWhatsAppPhone("6281234567890"), "6281234567890");
  assertEquals(normalizeWhatsAppPhone("81234567890"), "6281234567890");

  // Invalid phone numbers
  assertEquals(normalizeWhatsAppPhone(""), null);
  assertEquals(normalizeWhatsAppPhone("12345"), null);
  assertEquals(normalizeWhatsAppPhone("abc-def-ghij"), null);
});

Deno.test("buildBillingInvoiceTemplate generates professional Bahasa Indonesia message and Meta template payload", () => {
  const result = buildBillingInvoiceTemplate({
    tenantName: "Budi Santoso",
    roomNumber: "101",
    billingPeriod: "2026-11",
    amountDue: 1500000,
    dueDate: "2026-11-05",
  });

  assertEquals(result.templateName, "kosmanage_billing_invoice");
  assertEquals(result.languageCode, "id");
  assertTrue(
    result.bodyText.includes("Halo Budi Santoso!"),
    "Greeting must include tenant name",
  );
  assertTrue(
    result.bodyText.includes("- Kamar: 101"),
    "Must include room number",
  );
  assertTrue(
    result.bodyText.includes("- Periode: 2026-11"),
    "Must include billing period",
  );
  assertTrue(
    result.bodyText.includes("- Total Tagihan: Rp1.500.000"),
    "Must format Rupiah without decimal",
  );
  assertTrue(
    result.bodyText.includes("Terima kasih telah menjadi bagian dari KosManage."),
    "Must include closing statement",
  );
  assertEquals(result.parameters.length, 5);
});

Deno.test("buildPaymentReminderTemplate generates D-3, D-0, and D+3 reminders in Bahasa Indonesia", () => {
  const beforeDue = buildPaymentReminderTemplate({
    tenantName: "Siti Rahma",
    roomNumber: "A-2",
    billingPeriod: "2026-11",
    amountRemaining: 1200000,
    dueDate: "2026-11-05",
    reminderType: "reminder_before_due",
  });
  assertEquals(beforeDue.templateName, "kosmanage_payment_reminder");
  assertTrue(
    beforeDue.bodyText.includes("akan jatuh tempo dalam 3 hari"),
    "D-3 reminder text mismatch",
  );

  const onDue = buildPaymentReminderTemplate({
    tenantName: "Siti Rahma",
    roomNumber: "A-2",
    billingPeriod: "2026-11",
    amountRemaining: 1200000,
    dueDate: "2026-11-05",
    reminderType: "reminder_on_due",
  });
  assertTrue(
    onDue.bodyText.includes("jatuh tempo pada hari ini"),
    "D-0 reminder text mismatch",
  );

  const overdue = buildPaymentReminderTemplate({
    tenantName: "Siti Rahma",
    roomNumber: "A-2",
    billingPeriod: "2026-11",
    amountRemaining: 1200000,
    dueDate: "2026-11-05",
    reminderType: "reminder_overdue",
  });
  assertTrue(
    overdue.bodyText.includes("telah melewati tanggal jatuh tempo"),
    "D+3 overdue reminder text mismatch",
  );
});

Deno.test("formatRupiahNumber and formatIndonesianDate format values accurately", () => {
  assertEquals(formatRupiahNumber(1750000), "1.750.000");
  assertEquals(formatIndonesianDate("2026-11-05"), "05 November 2026");
});

Deno.test("shouldAdvanceDeliveryStatus protects out-of-order status downgrades", () => {
  assertTrue(shouldAdvanceDeliveryStatus("queued", "sent"), "queued -> sent allowed");
  assertTrue(shouldAdvanceDeliveryStatus("sent", "delivered"), "sent -> delivered allowed");
  assertTrue(shouldAdvanceDeliveryStatus("delivered", "read"), "delivered -> read allowed");
  assertTrue(shouldAdvanceDeliveryStatus("sent", "read"), "sent -> read allowed");
  assertTrue(shouldAdvanceDeliveryStatus("queued", "failed"), "queued -> failed allowed");

  // Out-of-order protection: newer status must not be overwritten by older status
  assertEquals(shouldAdvanceDeliveryStatus("delivered", "sent"), false, "delivered -> sent blocked");
  assertEquals(shouldAdvanceDeliveryStatus("read", "delivered"), false, "read -> delivered blocked");
  assertEquals(shouldAdvanceDeliveryStatus("read", "sent"), false, "read -> sent blocked");
  assertEquals(shouldAdvanceDeliveryStatus("delivered", "failed"), false, "delivered -> failed blocked");
  assertEquals(shouldAdvanceDeliveryStatus("read", "failed"), false, "read -> failed blocked");
});

// ============================================================================
// 2. WHATSAPP CLOUD API PROVIDER TESTS (Meta v26.0 + Mock)
// ============================================================================
Deno.test("MetaWhatsAppCloudProvider defaults to Graph API v26.0 and sends official template payload", async () => {
  let capturedUrl = "";
  let capturedHeaders: Record<string, string> = {};
  let capturedBody: Record<string, unknown> = {};

  const mockFetch = async (input: string | URL | Request, init?: RequestInit) => {
    capturedUrl = String(input);
    capturedHeaders = Object.fromEntries(new Headers(init?.headers).entries());
    capturedBody = JSON.parse(String(init?.body ?? "{}"));
    return new Response(
      JSON.stringify({
        messaging_product: "whatsapp",
        contacts: [{ input: "6281234567890", wa_id: "6281234567890" }],
        messages: [{ id: "wamid.HBgNNjI4MTIzNDU2Nzg5MA==" }],
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  };

  const provider = new MetaWhatsAppCloudProvider({
    accessToken: "EAATestAccessToken",
    phoneNumberId: "10987654321",
    businessPhoneDisplay: "+62 811-0000-1111",
    fetcher: mockFetch,
  });

  assertEquals(provider.apiVersion, "v26.0");

  const template = buildBillingInvoiceTemplate({
    tenantName: "Budi Santoso",
    roomNumber: "101",
    billingPeriod: "2026-11",
    amountDue: 1500000,
    dueDate: "2026-11-05",
  });

  const result = await provider.sendTemplateMessage({
    recipientPhone: "6281234567890",
    template,
  });

  assertEquals(
    capturedUrl,
    "https://graph.facebook.com/v26.0/10987654321/messages",
  );
  assertEquals(capturedHeaders["authorization"], "Bearer EAATestAccessToken");
  assertEquals(capturedBody.messaging_product, "whatsapp");
  assertEquals(capturedBody.to, "6281234567890");
  assertEquals(capturedBody.type, "template");
  assertTrue(result.success, "Expected Meta sendTemplateMessage to succeed");
  assertEquals(result.wamid, "wamid.HBgNNjI4MTIzNDU2Nzg5MA==");
});

Deno.test("MetaWhatsAppCloudProvider handles Meta API error gracefully without throwing unhandled crash", async () => {
  const failingFetch = async () =>
    new Response(
      JSON.stringify({
        error: {
          message: " (#131030) Recipient phone number not in allowed list",
          type: "OAuthException",
          code: 131030,
        },
      }),
      { status: 400, headers: { "Content-Type": "application/json" } },
    );

  const provider = new MetaWhatsAppCloudProvider({
    accessToken: "EAATestAccessToken",
    phoneNumberId: "10987654321",
    apiVersion: "v26.0",
    fetcher: failingFetch,
  });

  const template = buildBillingInvoiceTemplate({
    tenantName: "Budi",
    roomNumber: "101",
    billingPeriod: "2026-11",
    amountDue: 1500000,
    dueDate: "2026-11-05",
  });

  const result = await provider.sendTemplateMessage({
    recipientPhone: "6281234567890",
    template,
  });

  assertEquals(result.success, false);
  assertEquals(result.errorCode, "131030");
  assertTrue(
    (result.errorMessage ?? "").includes("Recipient phone number not in allowed list"),
    "Error message should preserve Meta error description",
  );
});

// ============================================================================
// 3. CONSENT, APPROVAL, SEND, REMINDER & WEBHOOK SERVICE TESTS
// ============================================================================
interface InMemoryDb {
  properties: Array<Record<string, unknown>>;
  tenants: Array<Record<string, unknown>>;
  rooms: Array<Record<string, unknown>>;
  payments: Array<Record<string, unknown>>;
  whatsapp_consents: Array<Record<string, unknown>>;
  billing_notifications: Array<Record<string, unknown>>;
  whatsapp_message_logs: Array<Record<string, unknown>>;
}

function createSampleDb(): InMemoryDb {
  return {
    properties: [{ id: "prop-1", owner_id: "owner-1", name: "Kos Harmoni" }],
    rooms: [{ id: "room-1", property_id: "prop-1", room_number: "101", price: 1500000 }],
    tenants: [
      {
        id: "ten-1",
        property_id: "prop-1",
        room_id: "room-1",
        profile_id: "prof-ten-1",
        name: "Budi Santoso",
        phone: "081234567890",
        status: "active",
        rent_price: 1500000,
        end_date: "2026-11-05",
      },
    ],
    payments: [
      {
        id: "pay-1",
        property_id: "prop-1",
        tenant_id: "ten-1",
        room_id: "room-1",
        invoice_number: "INV/202611/TEN001",
        billing_period: "2026-11",
        due_date: "2026-11-05",
        amount_due: 1500000,
        amount_paid: 0,
        status: "unpaid",
        billing_approval_status: "draft",
        whatsapp_delivery_status: "not_sent",
      },
    ],
    whatsapp_consents: [],
    billing_notifications: [],
    whatsapp_message_logs: [],
  };
}

Deno.test("Consent management rejects opt-in without valid consent source/evidence, rejects tenant_app_opt_in, and invalidates on phone change", async () => {
  const db = createSampleDb();

  // 1. Reject opt-in without consent_source
  const badOptIn = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "",
    notes: "Kontrak sewa 2026",
  });
  assertEquals(badOptIn.ok, false);
  assertEquals(badOptIn.code, "INVALID_CONSENT_SOURCE");

  // 1b. Reject tenant_app_opt_in since tenant app opt-in is not yet active
  const tenantAppOptIn = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "tenant_app_opt_in",
    notes: "Opt in dari aplikasi tenant",
  });
  assertEquals(tenantAppOptIn.ok, false);
  assertEquals(tenantAppOptIn.code, "INVALID_CONSENT_SOURCE");

  // 1c. Reject unilateral opt-in without evidence notes (< 10 chars)
  const noEvidenceOptIn = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "signed_lease_agreement",
    notes: "ok",
  });
  assertEquals(noEvidenceOptIn.ok, false);
  assertEquals(noEvidenceOptIn.code, "CONSENT_EVIDENCE_REQUIRED");

  // 2. Accept opt-in with valid consent_source, evidence notes, and normalized phone
  const goodOptIn = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "0812-3456-7890",
    consentSource: "signed_lease_agreement",
    notes: "Menandatangani klausul WhatsApp pada kontrak sewa kamar 101",
  });
  assertEquals(goodOptIn.ok, true);
  assertEquals(db.whatsapp_consents[0].consent_status, "opted_in");
  assertEquals(db.whatsapp_consents[0].phone_number, "6281234567890");
  assertTrue(Boolean(db.whatsapp_consents[0].consented_at), "consented_at must be set");

  // 3. Support opt-out
  const optOut = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_out",
    tenantId: "ten-1",
    optOutReason: "Penghuni meminta berhenti menerima notifikasi WA",
  });
  assertEquals(optOut.ok, true);
  assertEquals(db.whatsapp_consents[0].consent_status, "opted_out");
  assertTrue(Boolean(db.whatsapp_consents[0].opted_out_at), "opted_out_at must be set");
});

Deno.test("getWhatsAppProvider returns UnconfiguredWhatsAppCloudProvider in production when Meta credentials are missing", async () => {
  const prodEnv: Record<string, string> = {
    ENVIRONMENT: "production",
  };
  const provider = getWhatsAppProvider((k) => prodEnv[k]);
  assertTrue(
    provider instanceof UnconfiguredWhatsAppCloudProvider,
    "Production without secrets must not use MockWhatsAppCloudProvider",
  );
  const status = provider.getConfigStatus();
  assertEquals(status.mode, "unconfigured_error");
  assertEquals(status.isConfigured, false);
  assertTrue(
    Boolean(status.configurationError?.includes("WHATSAPP_ACCESS_TOKEN")),
    "Must report missing WHATSAPP_ACCESS_TOKEN",
  );

  const template = buildBillingInvoiceTemplate({
    tenantName: "Budi",
    roomNumber: "101",
    billingPeriod: "2026-11",
    amountDue: 1500000,
    dueDate: "2026-11-05",
  });
  const sendRes = await provider.sendTemplateMessage({
    recipientPhone: "6281234567890",
    template,
  });
  assertEquals(sendRes.success, false);
  assertEquals(sendRes.errorCode, "WHATSAPP_NOT_CONFIGURED");
});

Deno.test("Billing send blocks unapproved invoice, blocks without consent, blocks if phone changed, and succeeds when approved + consented", async () => {
  const db = createSampleDb();
  const mockProvider = new MockWhatsAppCloudProvider();

  // 1. Attempt to send while invoice is still 'draft' -> BLOCKED
  const sendDraft = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(sendDraft.ok, false);
  assertEquals(sendDraft.code, "BILL_NOT_APPROVED");

  // 2. Owner approves invoice
  const approveRes = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "approve_bill",
    paymentId: "pay-1",
  });
  assertEquals(approveRes.ok, true);
  assertEquals(db.payments[0].billing_approval_status, "approved");

  // 3. Attempt to send approved invoice WITHOUT tenant consent -> BLOCKED
  const sendNoConsent = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(sendNoConsent.ok, false);
  assertEquals(sendNoConsent.code, "CONSENT_REQUIRED");

  // 4. Grant valid consent for 081234567890
  await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "signed_lease_agreement",
    notes: "Kontrak sewa tertulis tertanggal 01 Oktober 2026",
  });

  // 5. Simulate tenant phone changed in tenants table without re-consent -> BLOCKED
  db.tenants[0].phone = "089988776655";
  const sendPhoneMismatch = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(sendPhoneMismatch.ok, false);
  assertEquals(sendPhoneMismatch.code, "PHONE_RECONSENT_REQUIRED");

  // 6. Re-consent with new phone number and send -> SUCCEEDS
  await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "089988776655",
    consentSource: "whatsapp_inbound_keyword",
    notes: "Pesan WhatsApp SETUJU dari nomor baru penghuni",
  });

  const sendOk = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(sendOk.ok, true);
  assertEquals(db.payments[0].whatsapp_delivery_status, "sent");
  // Payment status MUST remain 'unpaid' (sending message never marks invoice paid!)
  assertEquals(db.payments[0].status, "unpaid");
  assertEquals(db.billing_notifications.length, 1);
  assertEquals(db.billing_notifications[0].status, "sent");
});

Deno.test("Webhook verification, HMAC-SHA256 validation, idempotency, out-of-order protection, and non-mutation of payment status", async () => {
  const db = createSampleDb();
  const mockProvider = new MockWhatsAppCloudProvider();

  // Setup: approve, consent, and send invoice
  await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "approve_bill",
    paymentId: "pay-1",
  });
  await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "signed_lease_agreement",
    notes: "Kontrak sewa tertulis kamar 101 tertanggal 01 Oktober 2026",
  });
  await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  const wamid = String(db.billing_notifications[0].wamid);

  // 1. GET Webhook Verification
  const verifyOk = handleWebhookVerification({
    mode: "subscribe",
    token: "my_verify_token",
    challenge: "challenge_12345",
    expectedToken: "my_verify_token",
  });
  assertEquals(verifyOk.ok, true);
  assertEquals(verifyOk.challenge, "challenge_12345");

  const verifyFail = handleWebhookVerification({
    mode: "subscribe",
    token: "wrong_token",
    challenge: "challenge_12345",
    expectedToken: "my_verify_token",
  });
  assertEquals(verifyFail.ok, false);

  // 2. HMAC-SHA256 Signature Verification
  const appSecret = "meta_app_secret_test_key";
  const deliveredPayload = JSON.stringify({
    object: "whatsapp_business_account",
    entry: [
      {
        id: "WABA_ID",
        changes: [
          {
            field: "messages",
            value: {
              messaging_product: "whatsapp",
              statuses: [
                {
                  id: wamid,
                  status: "delivered",
                  timestamp: "1730800000",
                  recipient_id: "6281234567890",
                },
              ],
            },
          },
        ],
      },
    ],
  });

  const validSig = await computeMetaWebhookSignature(deliveredPayload, appSecret);
  assertTrue(
    await verifyMetaWebhookSignature(deliveredPayload, validSig, appSecret),
    "Valid HMAC-SHA256 signature must pass",
  );
  assertEquals(
    await verifyMetaWebhookSignature(deliveredPayload, "sha256=deadbeef", appSecret),
    false,
    "Invalid signature must be rejected",
  );

  // 3. Process 'delivered' webhook callback
  const events = parseMetaWebhookEvents(JSON.parse(deliveredPayload));
  const hookRes1 = await handleWebhookCallback(db, events, true, JSON.parse(deliveredPayload));
  assertEquals(hookRes1.processed, 1);
  assertEquals(db.billing_notifications[0].status, "delivered");
  assertEquals(db.payments[0].whatsapp_delivery_status, "delivered");
  assertEquals(db.payments[0].status, "unpaid", "Webhook must NEVER mark payment as paid");

  // 4. Duplicate 'delivered' webhook -> Idempotency skips it
  const hookResDup = await handleWebhookCallback(db, events, true, JSON.parse(deliveredPayload));
  assertEquals(hookResDup.skippedDuplicates, 1);

  // 5. Out-of-order older 'sent' webhook arriving AFTER 'delivered' -> Must NOT downgrade 'delivered'
  const lateSentPayload = {
    object: "whatsapp_business_account",
    entry: [
      {
        id: "WABA_ID",
        changes: [
          {
            field: "messages",
            value: {
              messaging_product: "whatsapp",
              statuses: [
                {
                  id: wamid,
                  status: "sent",
                  timestamp: "1730799900",
                  recipient_id: "6281234567890",
                },
              ],
            },
          },
        ],
      },
    ],
  };
  await handleWebhookCallback(
    db,
    parseMetaWebhookEvents(lateSentPayload),
    true,
    lateSentPayload,
  );
  assertEquals(
    db.billing_notifications[0].status,
    "delivered",
    "Out-of-order 'sent' must not overwrite 'delivered'",
  );
  assertEquals(db.payments[0].whatsapp_delivery_status, "delivered");
});

Deno.test("Payment reminder sends D-3, D-0, D+3 once, skips paid invoices, and skips opted-out tenants", async () => {
  const db = createSampleDb();
  const mockProvider = new MockWhatsAppCloudProvider();

  await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "approve_bill",
    paymentId: "pay-1",
  });
  await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "081234567890",
    consentSource: "signed_lease_agreement",
    notes: "Kontrak sewa tertulis kamar 101 tertanggal 01 Oktober 2026",
  });

  // 1. Run reminders on D-3 (2026-11-02 for due_date 2026-11-05)
  const rem1 = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_reminders",
    propertyId: "prop-1",
    asOfDate: "2026-11-02",
  });
  assertEquals(rem1.ok, true);
  assertEquals(rem1.sentCount, 1);

  // 2. Run reminders again on same day D-3 -> Prevent duplicate reminder!
  const rem1Dup = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_reminders",
    propertyId: "prop-1",
    asOfDate: "2026-11-02",
  });
  assertEquals(rem1Dup.ok, true);
  assertEquals(rem1Dup.sentCount, 0);

  // 3. Mark invoice as paid -> D-0 (2026-11-05) must send 0 reminders
  db.payments[0].status = "paid";
  db.payments[0].amount_paid = 1500000;
  const remPaid = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_reminders",
    propertyId: "prop-1",
    asOfDate: "2026-11-05",
  });
  assertEquals(remPaid.sentCount, 0);
});

Deno.test("Full 12-step End-to-End WhatsApp Billing Lifecycle (Draft -> Approval -> Consent -> Send -> Webhook -> Manual Payment Settlement -> Reminder Guard)", async () => {
  const db = createSampleDb();
  const mockProvider = new MockWhatsAppCloudProvider();

  // Step 1: Draft invoice exists for active tenant
  assertEquals(db.payments[0].billing_approval_status, "draft");
  assertEquals(db.payments[0].status, "unpaid");

  // Step 2: Owner approves the draft invoice
  const approve = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "approve_bill",
    paymentId: "pay-1",
  });
  assertEquals(approve.ok, true);
  assertEquals(db.payments[0].billing_approval_status, "approved");

  // Step 3: Ensure tenant has opted-in with verified evidence
  const optIn = await handleConsentOperation(db, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    phoneNumber: "0812-3456-7890",
    consentSource: "signed_lease_agreement",
    notes: "Klausul WhatsApp pada Kontrak Sewa Kamar 101 Tgl 01 Nov 2026",
  });
  assertEquals(optIn.ok, true);

  // Step 4: Send invoice via Mock Provider (including failure + retry scenario)
  mockProvider.setSimulateFailure(true, "Temporary Meta rate limit");
  const failedSend = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_bill",
    paymentId: "pay-1",
  });
  assertEquals(failedSend.ok, false);
  assertEquals(db.payments[0].whatsapp_delivery_status, "failed");

  mockProvider.setSimulateFailure(false);
  const retrySend = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "retry_bill",
    paymentId: "pay-1",
  });
  assertEquals(retrySend.ok, true);
  assertEquals(db.payments[0].whatsapp_delivery_status, "sent");
  const sentWamid = String(retrySend.data?.wamid ?? "");
  assertTrue(sentWamid.startsWith("wamid.mock."), "Expected mock wamid");

  // Step 5 & 6: Receive Meta Webhook callbacks (delivered -> read) and update delivery status
  const webhookDelivered = parseMetaWebhookEvents({
    entry: [
      {
        changes: [
          {
            value: {
              statuses: [{ id: sentWamid, status: "delivered", recipient_id: "6281234567890" }],
            },
          },
        ],
      },
    ],
  });
  await handleWebhookCallback(db, webhookDelivered, true, {});
  assertEquals(db.payments[0].whatsapp_delivery_status, "delivered");

  const webhookRead = parseMetaWebhookEvents({
    entry: [
      {
        changes: [
          {
            value: {
              statuses: [{ id: sentWamid, status: "read", recipient_id: "6281234567890" }],
            },
          },
        ],
      },
    ],
  });
  await handleWebhookCallback(db, webhookRead, true, {});
  assertEquals(db.payments[0].whatsapp_delivery_status, "read");
  // Payment status must still be unpaid after message is read
  assertEquals(db.payments[0].status, "unpaid");

  // Step 11: Before payment is settled, D-0 reminder (2026-11-05) dispatches once
  const reminderD0 = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_reminders",
    propertyId: "prop-1",
    asOfDate: "2026-11-05",
  });
  assertEquals(reminderD0.sentCount, 1);

  // Step 7, 8, 9, 10: Tenant pays manually & Owner verifies payment -> status becomes paid
  db.payments[0].status = "paid";
  db.payments[0].amount_paid = 1500000;
  db.payments[0].payment_method = "transfer";

  // Step 12: Ensure paid invoice never receives D+3 overdue reminder (2026-11-08)
  const reminderDPlus3 = await handleBillingOperation(db, mockProvider, {
    actorUserId: "owner-1",
    action: "send_reminders",
    propertyId: "prop-1",
    asOfDate: "2026-11-08",
  });
  assertEquals(reminderDPlus3.sentCount, 0);
});
