import {
  MidtransConfigurationError,
  MidtransPaymentProvider,
  parseMidtransChargeResponse,
} from "./midtrans-provider.ts";

async function sha512Hex(input: string): Promise<string> {
  const buf = await crypto.subtle.digest(
    "SHA-512",
    new TextEncoder().encode(input),
  );
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

Deno.test("parses the QRIS charge response with typed actions", () => {
  const response = parseMidtransChargeResponse({
    status_code: "201",
    transaction_id: "trx-qris-001",
    transaction_status: "pending",
    expiry_time: "2026-10-08 01:30:00",
    qr_string: "000201...",
    actions: [
      {
        name: "generate-qr-code",
        method: "GET",
        url: "https://api.midtrans.com/v2/qris/trx-qris-001/qr-code",
      },
    ],
  });

  const qrAction = response.actions?.find(
    (action) => action.name === "generate-qr-code",
  );

  if (response.transaction_id !== "trx-qris-001") {
    throw new Error("transaction_id was not parsed");
  }
  if (response.qr_string !== "000201...") {
    throw new Error("qr_string was not parsed");
  }
  if (!qrAction?.url?.endsWith("/qr-code")) {
    throw new Error("QR action URL was not parsed");
  }
});

Deno.test("parses bank transfer VA response with typed VA numbers", () => {
  const response = parseMidtransChargeResponse({
    status_code: "201",
    transaction_id: "trx-va-001",
    transaction_status: "pending",
    expiry_time: "2026-10-09 01:30:00",
    va_numbers: [
      {
        bank: "bca",
        va_number: "1234567890",
      },
    ],
  });

  const vaNumber = response.va_numbers?.[0]?.va_number;

  if (vaNumber !== "1234567890") {
    throw new Error("VA number was not parsed");
  }
});

Deno.test("rejects a malformed Midtrans charge response", () => {
  try {
    parseMidtransChargeResponse({
      transaction_id: 12345,
      actions: "not-an-array",
    });
    throw new Error("malformed response was accepted");
  } catch (error) {
    if (
      !(error instanceof Error) ||
      error.message !== "Invalid Midtrans charge response"
    ) {
      throw error;
    }
  }
});

Deno.test("verifyWebhook fails closed with MidtransConfigurationError when signatureSecretKey is empty (even if serverKey is set)", async () => {
  const provider = new MidtransPaymentProvider({
    serverKey: "SB-Mid-server-OnlyServerKey",
    signatureSecretKey: "",
  });
  const forgedSig = await sha512Hex("KM-ORDER-12001500000.00SB-Mid-server-OnlyServerKey");

  let threwConfigError = false;
  try {
    await provider.verifyWebhook({
      order_id: "KM-ORDER-1",
      status_code: "200",
      gross_amount: "1500000.00",
      transaction_status: "settlement",
      signature_key: forgedSig,
    });
  } catch (err) {
    if (err instanceof MidtransConfigurationError) {
      threwConfigError = true;
    } else {
      throw err;
    }
  }
  if (!threwConfigError) {
    throw new Error("Expected MidtransConfigurationError when signatureSecretKey is empty");
  }
});

Deno.test("verifyWebhook fails closed with MidtransConfigurationError when MIDTRANS_SIGNATURE_SECRET_KEY is undefined", async () => {
  const prevSig = Deno.env.get("MIDTRANS_SIGNATURE_SECRET_KEY");
  const prevSrv = Deno.env.get("MIDTRANS_SERVER_KEY");
  Deno.env.delete("MIDTRANS_SIGNATURE_SECRET_KEY");
  Deno.env.set("MIDTRANS_SERVER_KEY", "SB-Mid-server-ShouldNotFallback");
  try {
    const provider = new MidtransPaymentProvider();
    let threwConfigError = false;
    try {
      await provider.verifyWebhook({
        order_id: "KM-ORDER-2",
        status_code: "200",
        gross_amount: "1500000.00",
        transaction_status: "settlement",
        signature_key: "a".repeat(128),
      });
    } catch (err) {
      if (err instanceof MidtransConfigurationError) {
        threwConfigError = true;
      } else {
        throw err;
      }
    }
    if (!threwConfigError) {
      throw new Error("Expected MidtransConfigurationError when MIDTRANS_SIGNATURE_SECRET_KEY is undefined");
    }
  } finally {
    if (prevSig !== undefined) Deno.env.set("MIDTRANS_SIGNATURE_SECRET_KEY", prevSig);
    else Deno.env.delete("MIDTRANS_SIGNATURE_SECRET_KEY");
    if (prevSrv !== undefined) Deno.env.set("MIDTRANS_SERVER_KEY", prevSrv);
    else Deno.env.delete("MIDTRANS_SERVER_KEY");
  }
});

Deno.test("verifyWebhook accepts valid SHA-512 using signatureSecretKey and rejects signature signed with serverKey", async () => {
  const serverKey = "SB-Mid-server-ApiKeyOnly";
  const sigSecret = "SB-Mid-sig-SignatureSecretKeyOnly";
  const provider = new MidtransPaymentProvider({
    serverKey,
    signatureSecretKey: sigSecret,
  });

  const validSig = await sha512Hex(`KM-ORDER-32001500000.00${sigSecret}`);
  const result = await provider.verifyWebhook({
    order_id: "KM-ORDER-3",
    status_code: "200",
    gross_amount: "1500000.00",
    transaction_id: "trx-123",
    transaction_status: "settlement",
    payment_type: "qris",
    signature_key: validSig,
  });

  if (!result.isValid) {
    throw new Error("Expected valid Midtrans webhook signature to pass");
  }
  if (result.rawGrossAmount !== "1500000.00") {
    throw new Error(`Expected rawGrossAmount '1500000.00', got '${result.rawGrossAmount}'`);
  }

  // Signature computed with serverKey instead of signatureSecretKey MUST be rejected
  const serverKeySig = await sha512Hex(`KM-ORDER-32001500000.00${serverKey}`);
  const wrongKeyResult = await provider.verifyWebhook({
    order_id: "KM-ORDER-3",
    status_code: "200",
    gross_amount: "1500000.00",
    transaction_id: "trx-123",
    transaction_status: "settlement",
    payment_type: "qris",
    signature_key: serverKeySig,
  });
  if (wrongKeyResult.isValid) {
    throw new Error("Signature signed with serverKey must NOT be accepted");
  }
});

Deno.test("verifyWebhook rejects wrong signature, malformed signature format, and incomplete payload", async () => {
  const sigSecret = "SB-Mid-sig-SignatureSecretKeyOnly";
  const provider = new MidtransPaymentProvider({ signatureSecretKey: sigSecret });

  const wrongSigResult = await provider.verifyWebhook({
    order_id: "KM-ORDER-4",
    status_code: "200",
    gross_amount: "1500000.00",
    transaction_status: "settlement",
    signature_key: "f".repeat(128),
  });
  if (wrongSigResult.isValid) {
    throw new Error("Wrong signature must be rejected");
  }

  const badFormatResult = await provider.verifyWebhook({
    order_id: "KM-ORDER-4",
    status_code: "200",
    gross_amount: "1500000.00",
    transaction_status: "settlement",
    signature_key: "not-a-valid-sha512",
  });
  if (badFormatResult.isValid) {
    throw new Error("Malformed signature format must be rejected");
  }

  const incompleteResult = await provider.verifyWebhook({
    order_id: "KM-ORDER-4",
    status_code: "200",
    transaction_status: "settlement",
    signature_key: "a".repeat(128),
  });
  if (incompleteResult.isValid) {
    throw new Error("Incomplete payload must be rejected");
  }
});
