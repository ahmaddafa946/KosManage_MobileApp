import {
  amountsMatch,
  constantTimeEqual,
  isValidSha512Hex,
  normalizePaymentRelation,
  parseDecimalToMinorUnits,
} from "./security-utils.ts";
import { buildCorsHeaders } from "./response-helper.ts";
import {
  handleBillingOperation,
  handleConsentOperation,
  type WhatsAppBillingDataStore,
} from "./whatsapp-billing-service.ts";
import { MockWhatsAppCloudProvider } from "./whatsapp-provider.ts";

function makeStore(): WhatsAppBillingDataStore {
  return {
    properties: [
      { id: "prop-1", owner_id: "owner-1", name: "Kos A" },
      { id: "prop-2", owner_id: "owner-2", name: "Kos B" },
    ],
    tenants: [
      {
        id: "ten-1",
        property_id: "prop-1",
        profile_id: "tenant-user-1",
        name: "Budi",
        phone: "6281234567890",
        status: "active",
      },
      {
        id: "ten-2",
        property_id: "prop-1",
        profile_id: "tenant-user-2",
        name: "Siti",
        phone: "6281999888777",
        status: "active",
      },
    ],
    rooms: [],
    payments: [],
    whatsapp_consents: [],
    billing_notifications: [],
    whatsapp_message_logs: [],
  };
}

Deno.test("constantTimeEqual and isValidSha512Hex behave accurately", () => {
  if (!constantTimeEqual("secret-token-123", "secret-token-123")) {
    throw new Error("Expected identical strings to match");
  }
  if (constantTimeEqual("secret-token-123", "secret-token-124")) {
    throw new Error("Expected differing strings to fail");
  }
  if (constantTimeEqual("short", "longer-string")) {
    throw new Error("Expected different-length strings to fail");
  }
  if (!isValidSha512Hex("a".repeat(128))) {
    throw new Error("Expected 128-char hex string to be valid SHA-512");
  }
  if (isValidSha512Hex("a".repeat(127)) || isValidSha512Hex("z".repeat(128))) {
    throw new Error("Expected invalid SHA-512 formats to fail");
  }
});

Deno.test("decimal-safe amount parsing and comparison reject mismatches and invalid values", () => {
  if (parseDecimalToMinorUnits("1500000.00") !== 150000000n) {
    throw new Error("Expected 1500000.00 -> 150000000n");
  }
  if (!amountsMatch(1500000, "1500000.00")) {
    throw new Error("Expected 1500000 and '1500000.00' to match");
  }
  if (amountsMatch(1500000, "1499999.99")) {
    throw new Error("Expected 1 cent underpayment to be rejected");
  }
  if (amountsMatch(1500000, "1500000.01")) {
    throw new Error("Expected 1 cent overpayment to be rejected");
  }
  if (amountsMatch(1500000, "0.00") || amountsMatch(1500000, "-1500000")) {
    throw new Error("Expected zero and negative amounts to be rejected");
  }
  if (amountsMatch(1500000, "1.5e6") || amountsMatch(1500000, NaN)) {
    throw new Error("Expected non-canonical/NaN amounts to be rejected");
  }
});

Deno.test("normalizePaymentRelation handles object, array, empty array, and null safely", () => {
  const fromObj = normalizePaymentRelation({ property_id: "prop-1", status: "unpaid" });
  if (!fromObj || fromObj.property_id !== "prop-1") {
    throw new Error("Object relation should normalize");
  }

  const fromArr = normalizePaymentRelation([{ property_id: "prop-2", status: "unpaid" }]);
  if (!fromArr || fromArr.property_id !== "prop-2") {
    throw new Error("Array relation should normalize");
  }

  if (normalizePaymentRelation([]) !== null) {
    throw new Error("Empty array relation must return null");
  }
  if (normalizePaymentRelation(null) !== null) {
    throw new Error("Null relation must return null");
  }
  if (normalizePaymentRelation({ property_id: "" }) !== null) {
    throw new Error("Blank property_id must return null");
  }
});

Deno.test("buildCorsHeaders uses allowlist and never emits wildcard *", () => {
  const env = (k: string) =>
    k === "ALLOWED_ORIGINS" ? "https://kosmanage.vercel.app,http://localhost:5173" : undefined;

  const allowedReq = new Request("https://example.com", {
    headers: { Origin: "https://kosmanage.vercel.app" },
  });
  const allowedHeaders = buildCorsHeaders(allowedReq, env);
  if (allowedHeaders["Access-Control-Allow-Origin"] !== "https://kosmanage.vercel.app") {
    throw new Error("Allowed origin must be echoed");
  }

  const evilReq = new Request("https://example.com", {
    headers: { Origin: "https://evil.example.com" },
  });
  const evilHeaders = buildCorsHeaders(evilReq, env);
  if ("Access-Control-Allow-Origin" in evilHeaders) {
    throw new Error("Disallowed origin must NOT receive Access-Control-Allow-Origin");
  }
});

Deno.test("whatsapp-billing config_status rejects Tenant with 403 and allows Owner", async () => {
  const store = makeStore();
  const provider = new MockWhatsAppCloudProvider();

  const tenantRes = await handleBillingOperation(store, provider, {
    actorUserId: "tenant-user-1",
    action: "config_status",
  });
  if (tenantRes.ok || tenantRes.status !== 403) {
    throw new Error(`Expected Tenant config_status to be 403, got ${tenantRes.status}`);
  }

  const ownerRes = await handleBillingOperation(store, provider, {
    actorUserId: "owner-1",
    action: "config_status",
    propertyId: "prop-1",
  });
  if (!ownerRes.ok || ownerRes.status !== 200) {
    throw new Error(`Expected Owner config_status to be 200, got ${ownerRes.status}`);
  }

  const crossOwnerRes = await handleBillingOperation(store, provider, {
    actorUserId: "owner-1",
    action: "config_status",
    propertyId: "prop-2",
  });
  if (crossOwnerRes.ok || crossOwnerRes.status !== 403) {
    throw new Error(`Expected cross-property Owner config_status to be 403, got ${crossOwnerRes.status}`);
  }
});

Deno.test("consent opt_in enforces strict Owner vs Self-Tenant authorization and phone protection", async () => {
  const store = makeStore();

  // 1. Tenant CANNOT claim signed_lease_agreement
  const forgedLease = await handleConsentOperation(store, {
    actorUserId: "tenant-user-1",
    action: "opt_in",
    tenantId: "ten-1",
    consentSource: "signed_lease_agreement",
    notes: "Attempted tenant forge of lease agreement",
  });
  if (forgedLease.ok || forgedLease.status !== 403 || forgedLease.code !== "OWNER_ONLY_CONSENT_SOURCE") {
    throw new Error(`Expected 403 OWNER_ONLY_CONSENT_SOURCE, got ${forgedLease.status} ${forgedLease.code}`);
  }

  // 2. Tenant CANNOT change another tenant's consent or phone
  const otherTenant = await handleConsentOperation(store, {
    actorUserId: "tenant-user-1",
    action: "opt_in",
    tenantId: "ten-2",
    consentSource: "tenant_app_opt_in",
    phoneNumber: "081200001111",
  });
  if (otherTenant.ok || otherTenant.status !== 403) {
    throw new Error(`Expected 403 FORBIDDEN on other tenant, got ${otherTenant.status}`);
  }

  // 3. Tenant CANNOT change own registered phone via consent opt_in
  const phoneChange = await handleConsentOperation(store, {
    actorUserId: "tenant-user-1",
    action: "opt_in",
    tenantId: "ten-1",
    consentSource: "tenant_app_opt_in",
    phoneNumber: "081299990000",
  });
  if (phoneChange.ok || phoneChange.status !== 403 || phoneChange.code !== "PHONE_CHANGE_NOT_ALLOWED") {
    throw new Error(`Expected 403 PHONE_CHANGE_NOT_ALLOWED, got ${phoneChange.status} ${phoneChange.code}`);
  }

  // 4. Tenant CAN opt-in via tenant_app_opt_in using their registered phone
  const selfOptIn = await handleConsentOperation(store, {
    actorUserId: "tenant-user-1",
    action: "opt_in",
    tenantId: "ten-1",
    consentSource: "tenant_app_opt_in",
  });
  if (!selfOptIn.ok || selfOptIn.data?.consent_source !== "tenant_app_opt_in") {
    throw new Error("Expected self-tenant opt-in with tenant_app_opt_in to succeed");
  }

  // 5. Tenant CAN opt-out
  const selfOptOut = await handleConsentOperation(store, {
    actorUserId: "tenant-user-1",
    action: "opt_out",
    tenantId: "ten-1",
    optOutReason: "Stop notifications",
  });
  if (!selfOptOut.ok || selfOptOut.data?.consent_status !== "opted_out") {
    throw new Error("Expected self-tenant opt-out to succeed");
  }

  // 6. Owner CAN record signed_lease_agreement with evidence and update phone
  const ownerOptIn = await handleConsentOperation(store, {
    actorUserId: "owner-1",
    action: "opt_in",
    tenantId: "ten-1",
    consentSource: "signed_lease_agreement",
    phoneNumber: "081234567891",
    notes: "Klausul Kontrak Sewa No. 12/2026 ditandatangani",
  });
  if (!ownerOptIn.ok || store.tenants[0].phone !== "6281234567891") {
    throw new Error("Expected Owner opt-in with signed_lease_agreement to succeed");
  }
});
