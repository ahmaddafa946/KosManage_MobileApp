import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient } from "../_shared/supabase-admin.ts";
import {
  getPaymentGateway,
  MidtransConfigurationError,
} from "../_shared/midtrans-provider.ts";
import {
  corsPreflightResponse,
  errorResponse,
  jsonResponse,
} from "../_shared/response-helper.ts";
import {
  processPaymentSettlement,
  SettlementValidationError,
} from "../_shared/payment-settlement.ts";

type SettlementStatus =
  | "created"
  | "pending"
  | "success"
  | "failed"
  | "expired"
  | "cancelled";

function mapGatewayStatus(s: string): SettlementStatus {
  switch (s) {
    case "settlement":
    case "capture":
      return "success";
    case "pending":
      return "pending";
    case "deny":
    case "failure":
      return "failed";
    case "expire":
      return "expired";
    case "cancel":
      return "cancelled";
    default:
      return "created";
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);

  try {
    const rawBody = await req.json().catch(() => null);
    if (!rawBody || typeof rawBody !== "object" || Array.isArray(rawBody)) {
      return errorResponse("Invalid JSON payload", 400, "INVALID_PAYLOAD", req);
    }

    const gateway = getPaymentGateway();
    const verification = await gateway.verifyWebhook(
      rawBody as Record<string, unknown>,
    );

    if (!verification.isValid) {
      console.error(
        "Webhook signature verification FAILED for order:",
        verification.orderId || "(missing)",
      );
      return errorResponse("Invalid signature", 401, "INVALID_SIGNATURE", req);
    }

    const admin = createAdminClient();
    const { orderId, transactionId, transactionStatus, rawGrossAmount } =
      verification;
    const newStatus = mapGatewayStatus(transactionStatus);

    // Reconcile atomically via settle_payment_transaction RPC.
    // For gateway success settlements, require exact decimal gross_amount match
    // against payment_transactions.gross_amount before mutating payments/renewal.
    await processPaymentSettlement(
      admin,
      orderId,
      transactionId || orderId,
      newStatus,
      {
        verifiedGrossAmount: rawGrossAmount,
        requireAmountMatch: newStatus === "success",
      },
    );

    // Idempotency audit record. Concurrent duplicate webhooks are safe because
    // the unique constraint accepts only one event; settlement itself is
    // idempotent and can safely run before this insert.
    const { error: eventInsertError } = await admin
      .from("payment_webhook_events")
      .insert({
        order_id: orderId,
        event_type: `payment.${transactionStatus}`,
        transaction_status: transactionStatus,
        signature_key: String((rawBody as Record<string, unknown>).signature_key ?? ""),
        raw_payload: rawBody,
      });

    if (eventInsertError && eventInsertError.code !== "23505") {
      throw eventInsertError;
    }

    return jsonResponse({ status: "ok" }, 200, req);
  } catch (err) {
    if (err instanceof MidtransConfigurationError) {
      console.error("payment-webhook config error:", err.code);
      return errorResponse(
        "Payment gateway is not configured.",
        503,
        err.code,
        req,
      );
    }
    if (err instanceof SettlementValidationError) {
      console.error("payment-webhook validation error:", err.code);
      return errorResponse(err.message, err.httpStatus, err.code, req);
    }
    console.error("payment-webhook error:", err);
    return errorResponse(
      err instanceof Error ? err.message : "Internal Server Error",
      500,
      "INTERNAL_ERROR",
      req,
    );
  }
});
