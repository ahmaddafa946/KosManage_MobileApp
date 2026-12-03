/**
 * Edge Function: /payment-status
 * Syncs transaction status from Midtrans to Supabase on demand.
 *
 * Request: POST { order_id: string }
 * Security: Requires authenticated user (tenant or owner).
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createAdminClient,
  getAuthenticatedUser,
} from "../_shared/supabase-admin.ts";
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
import { normalizePaymentRelation } from "../_shared/security-utils.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse(req);

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) return errorResponse("Unauthorized", 401, "UNAUTHORIZED", req);

    const body = await req.json().catch(() => ({}));
    const orderId = typeof body.order_id === "string"
      ? body.order_id.trim()
      : "";

    if (!orderId) {
      return errorResponse("order_id is required.", 400, "MISSING_ORDER_ID", req);
    }

    const admin = createAdminClient();

    // 1. Find transaction and check access (avoid leaking details on unauthorized)
    const { data: tx, error: txError } = await admin
      .from("payment_transactions")
      .select("id, order_id, payment_id, tenant_id, status, payments(property_id)")
      .eq("order_id", orderId)
      .single();

    if (txError || !tx) {
      return errorResponse("Forbidden", 403, "FORBIDDEN", req);
    }

    // Safely normalize embedded PostgREST relation (object or array)
    const paymentRel = normalizePaymentRelation(tx.payments);
    if (!paymentRel) {
      return errorResponse("Forbidden", 403, "FORBIDDEN", req);
    }

    // Verify access: user must be the linked tenant or the property owner
    let hasAccess = false;

    const { data: tenant } = await admin
      .from("tenants")
      .select("profile_id")
      .eq("id", tx.tenant_id)
      .single();

    if (tenant?.profile_id === user.id) {
      hasAccess = true;
    } else {
      const { data: prop } = await admin
        .from("properties")
        .select("owner_id")
        .eq("id", paymentRel.property_id)
        .single();
      if (prop?.owner_id === user.id) {
        hasAccess = true;
      }
    }

    if (!hasAccess) {
      return errorResponse("Forbidden", 403, "FORBIDDEN", req);
    }

    // 2. Fetch status from Midtrans
    const gateway = getPaymentGateway();
    let statusResult;
    try {
      statusResult = await gateway.getTransactionStatus(orderId);
    } catch (e) {
      if (e instanceof MidtransConfigurationError) {
        return errorResponse(
          "Payment gateway is not configured.",
          503,
          e.code,
          req,
        );
      }
      console.error("Gateway error:", e);
      return errorResponse(
        "Failed to fetch status from gateway",
        502,
        "GATEWAY_ERROR",
        req,
      );
    }

    // Verify gateway returned matching order_id
    if (statusResult.orderId && statusResult.orderId !== orderId) {
      return errorResponse(
        "Gateway order_id mismatch.",
        422,
        "ORDER_ID_MISMATCH",
        req,
      );
    }

    // 3. Map status and trigger atomic settlement if changed
    const mapGatewayStatus = (
      s: string,
    ): "success" | "pending" | "failed" | "expired" | "cancelled" | "created" => {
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
    };

    const newStatus = mapGatewayStatus(statusResult.transactionStatus);

    if (newStatus !== tx.status && tx.status !== "success") {
      await processPaymentSettlement(
        admin,
        orderId,
        statusResult.transactionId || orderId,
        newStatus,
        {
          verifiedGrossAmount: statusResult.rawGrossAmount,
          requireAmountMatch: newStatus === "success",
        },
      );
    }

    return jsonResponse(
      {
        order_id: orderId,
        transaction_status: statusResult.transactionStatus,
        mapped_status: newStatus,
        changed: newStatus !== tx.status,
      },
      200,
      req,
    );
  } catch (err) {
    if (err instanceof MidtransConfigurationError) {
      return errorResponse(
        "Payment gateway is not configured.",
        503,
        err.code,
        req,
      );
    }
    if (err instanceof SettlementValidationError) {
      return errorResponse(err.message, err.httpStatus, err.code, req);
    }
    console.error("payment-status error:", err);
    return errorResponse(
      err instanceof Error ? err.message : "Internal server error",
      500,
      "INTERNAL_ERROR",
      req,
    );
  }
});
