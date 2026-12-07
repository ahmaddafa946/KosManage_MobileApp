import { createDemoSendHandler } from "../whatsapp-demo-send/handler.ts";
import { getWhatsAppProvider } from "./whatsapp-provider.ts";

function assertEquals<T>(actual: T, expected: T, msg?: string) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(
      `${msg ?? "Assertion failed"}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

function createMockAdmin(role: "owner" | "tenant" = "owner") {
  const logs: Array<Record<string, unknown>> = [];
  return {
    logs,
    from(table: string) {
      if (table === "profiles") {
        return {
          select: () => ({
            eq: () => ({
              single: async () => ({ data: { role }, error: null }),
            }),
          }),
        };
      }
      if (table === "whatsapp_message_logs") {
        return {
          insert: async (row: Record<string, unknown>) => {
            logs.push(row);
            return { error: null };
          },
        };
      }
      throw new Error("Unexpected table: " + table);
    },
  };
}

function baseDemoEnv(overrides: Record<string, string | undefined> = {}) {
  const map: Record<string, string | undefined> = {
    WHATSAPP_DEMO_MODE: "true",
    WHATSAPP_DEMO_RECIPIENT: "6282268626764",
    WHATSAPP_DEMO_ACCESS_TOKEN: "EAAG_demo_only_token_never_logged",
    WHATSAPP_DEMO_PHONE_NUMBER_ID: "1511473895382469",
    WHATSAPP_GRAPH_API_VERSION: "v26.0",
    WHATSAPP_ALLOW_MOCK: "true",
    ...overrides,
  };
  return (k: string) => map[k];
}

Deno.test("1. Demo uses dedicated WHATSAPP_DEMO_* credentials and status reports meta_test_account", async () => {
  const admin = createMockAdmin("owner");
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv(),
  });

  const statusRes = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "status" }),
    }),
  );
  assertEquals(statusRes.status, 200);
  const statusJson = await statusRes.json();
  assertEquals(statusJson, {
    demoMode: true,
    credentialsReady: true,
    providerMode: "meta_test_account",
  });
});

Deno.test("2. Demo does NOT fall back to shared WHATSAPP_ACCESS_TOKEN / WHATSAPP_PHONE_NUMBER_ID", async () => {
  const admin = createMockAdmin("owner");
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv({
      WHATSAPP_DEMO_ACCESS_TOKEN: "",
      WHATSAPP_DEMO_PHONE_NUMBER_ID: "",
      WHATSAPP_ACCESS_TOKEN: "shared_billing_token_should_not_be_used",
      WHATSAPP_PHONE_NUMBER_ID: "9999999999",
    }),
  });

  const statusRes = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "status" }),
    }),
  );
  const statusJson = await statusRes.json();
  assertEquals(statusJson.credentialsReady, false);

  const sendRes = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send" }),
    }),
  );
  assertEquals(sendRes.status, 503);
  const sendJson = await sendRes.json();
  assertEquals(sendJson.code, "WHATSAPP_DEMO_CREDENTIALS_MISSING");
});

Deno.test("3. Billing getWhatsAppProvider remains mock_sandbox even when WHATSAPP_DEMO_* is configured", () => {
  const billingProvider = getWhatsAppProvider(baseDemoEnv());
  assertEquals(billingProvider.getConfigStatus().mode, "mock_sandbox");
});

Deno.test("4. Demo mode false is rejected with HTTP 403 DEMO_MODE_DISABLED", async () => {
  const admin = createMockAdmin("owner");
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv({ WHATSAPP_DEMO_MODE: "false" }),
  });

  const res = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send" }),
    }),
  );
  assertEquals(res.status, 403);
  const body = await res.json();
  assertEquals(body.code, "DEMO_MODE_DISABLED");
});

Deno.test("5 & 9. Owner sends hello_world using demo credentials and logs wamid without token", async () => {
  const admin = createMockAdmin("owner");
  let capturedUrl = "";
  let capturedAuth = "";
  let capturedBody: Record<string, unknown> = {};

  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv(),
    fetcher: async (input: string | URL | Request, init?: RequestInit) => {
      capturedUrl = String(input);
      capturedAuth = String((init?.headers as Record<string, string>)?.Authorization ?? "");
      capturedBody = JSON.parse(String(init?.body ?? "{}"));
      return new Response(
        JSON.stringify({
          messaging_product: "whatsapp",
          messages: [{ id: "wamid.HBgNNjI4MjI2ODYyNjc2NBUIAERgSQTEyMzQ1" }],
        }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    },
  });

  const res = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send" }),
    }),
  );

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.status, "sent");
  assertEquals(json.wamid, "wamid.HBgNNjI4MjI2ODYyNjc2NBUIAERgSQTEyMzQ1");
  assertEquals(capturedUrl, "https://graph.facebook.com/v26.0/1511473895382469/messages");
  assertEquals(capturedAuth, "Bearer EAAG_demo_only_token_never_logged");
  assertEquals(capturedBody, {
    messaging_product: "whatsapp",
    to: "6282268626764",
    type: "template",
    template: { name: "hello_world", language: { code: "en_US" } },
  });
  assertEquals(admin.logs.length, 1);
  assertEquals(admin.logs[0].wamid, "wamid.HBgNNjI4MjI2ODYyNjc2NBUIAERgSQTEyMzQ1");
  assertEquals(admin.logs[0].direction, "outbound_api");
  assertEquals(admin.logs[0].delivery_status, "sent");
  assertEquals(admin.logs[0].recipient_phone, "6282268626764");
  assertEquals(JSON.stringify(admin.logs[0]).includes("EAAG_demo_only_token"), false);
});

Deno.test("6. Tenant is rejected with HTTP 403", async () => {
  const admin = createMockAdmin("tenant");
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "tenant-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv(),
  });

  const res = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send" }),
    }),
  );
  assertEquals(res.status, 403);
  assertEquals(admin.logs.length, 0);
});

Deno.test("7. Frontend cannot manipulate recipient phone number", async () => {
  const admin = createMockAdmin("owner");
  let sentTo = "";
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv(),
    fetcher: async (_url: string | URL | Request, init?: RequestInit) => {
      const b = JSON.parse(String(init?.body ?? "{}"));
      sentTo = b.to;
      return new Response(JSON.stringify({ messages: [{ id: "wamid.fixed.1" }] }), { status: 200 });
    },
  });

  const res = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send", to: "6281111111111", recipient: "6282222222222" }),
    }),
  );
  assertEquals(res.status, 200);
  assertEquals(sentTo, "6282268626764");
});

Deno.test("8. Graph API failure logs failed status and returns error without leaking token", async () => {
  const admin = createMockAdmin("owner");
  const handler = createDemoSendHandler({
    getAuthUser: async () => ({ id: "owner-1" }),
    createAdmin: () => admin as never,
    getEnv: baseDemoEnv(),
    fetcher: async () =>
      new Response(
        JSON.stringify({ error: { message: "Recipient phone number not in allowed list", code: 131030 } }),
        { status: 400, headers: { "Content-Type": "application/json" } },
      ),
  });

  const res = await handler(
    new Request("https://example.com/whatsapp-demo-send", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: "Bearer jwt" },
      body: JSON.stringify({ action: "send" }),
    }),
  );
  assertEquals(res.status, 502);
  const body = await res.json();
  assertEquals(body.code, "META_API_ERROR");
  assertEquals(admin.logs.length, 1);
  assertEquals(admin.logs[0].delivery_status, "failed");
  assertEquals(admin.logs[0].error_code, "131030");
  assertEquals(admin.logs[0].recipient_phone, "6282268626764");
});
