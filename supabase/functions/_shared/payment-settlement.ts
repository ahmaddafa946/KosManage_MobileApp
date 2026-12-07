import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  amountsMatch,
  formatMinorUnitsToDecimal,
  parseDecimalToMinorUnits,
} from "./security-utils.ts";
import { createTelegramTransport, getTelegramConfig } from "./telegram-client.ts";
import { dispatchTelegramNotification } from "./telegram-service.ts";
import { SupabaseTelegramStore } from "./telegram-supabase-store.ts";

export type SettlementStatus =
  | "created"
  | "pending"
  | "waiting_confirmation"
  | "success"
  | "failed"
  | "expired"
  | "cancelled"
  | "rejected";

export class SettlementValidationError extends Error {
  readonly code: string;
  readonly httpStatus: number;

  constructor(code: string, message: string, httpStatus = 422) {
    super(message);
    this.name = "SettlementValidationError";
    this.code = code;
    this.httpStatus = httpStatus;
  }
}

export interface SettlementOptions {
  /**
   * Raw decimal gross amount returned by the payment gateway (e.g. "1500000.00").
   * Required when `requireAmountMatch` is true.
   */
  verifiedGrossAmount?: string | number | null;
  /**
   * When true (Midtrans webhook & payment-status sync), settlement MUST verify
   * that `verifiedGrossAmount` strictly equals `payment_transactions.gross_amount`
   * using exact decimal minor-unit comparison (and again in PostgreSQL NUMERIC).
   */
  requireAmountMatch?: boolean;
}

export interface SettlementResult {
  applied: boolean;
  alreadyPaid: boolean;
  renewalApplied: boolean;
  paymentId: string;
  tenantId: string;
  propertyId?: string;
  billingPeriod?: string;
  amountDue?: number;
  status: string;
}

/**
 * Authoritative server-side payment settlement orchestrator.
 *
 * 1. Validates order_id and (for gateway flows) exact decimal gross_amount
 *    against `payment_transactions.gross_amount`.
 * 2. Delegates the actual state transition (`payment_transactions` + `payments`
 *    + `apply_rental_renewal`) to the single atomic PostgreSQL RPC
 *    `public.settle_payment_transaction(...)` so any failure rolls back all
 *    changes cleanly.
 * 3. Sends non-critical notifications only when settlement actually transitioned.
 */
export async function processPaymentSettlement(
  admin: SupabaseClient,
  orderId: string,
  gatewayTransactionId: string,
  status: SettlementStatus,
  options: SettlementOptions = {},
): Promise<SettlementResult> {
  const cleanOrderId = orderId.trim();
  if (!cleanOrderId) {
    throw new SettlementValidationError(
      "INVALID_ORDER_ID",
      "order_id is required for settlement.",
      400,
    );
  }

  const requireAmountMatch = Boolean(options.requireAmountMatch);
  let canonicalVerifiedAmount: string | null = null;

  if (requireAmountMatch) {
    const parsedMinor = parseDecimalToMinorUnits(options.verifiedGrossAmount);
    if (parsedMinor === null || parsedMinor <= 0n) {
      throw new SettlementValidationError(
        "INVALID_AMOUNT",
        "Verified gateway gross_amount is missing or invalid.",
        422,
      );
    }
    canonicalVerifiedAmount = formatMinorUnitsToDecimal(parsedMinor);
  }

  // Pre-validate transaction existence, order_id identity, and gross_amount
  // before invoking the atomic PostgreSQL settlement RPC.
  const { data: tx, error: txError } = await admin
    .from("payment_transactions")
    .select("id, order_id, payment_id, tenant_id, gross_amount, status")
    .eq("order_id", cleanOrderId)
    .single();

  if (txError || !tx) {
    throw new SettlementValidationError(
      "TRANSACTION_NOT_FOUND",
      `Transaction not found for order: ${cleanOrderId}`,
      404,
    );
  }

  if (tx.order_id !== cleanOrderId) {
    throw new SettlementValidationError(
      "ORDER_ID_MISMATCH",
      "Transaction order_id does not match the requested order.",
      422,
    );
  }

  if (requireAmountMatch) {
    if (!amountsMatch(tx.gross_amount, canonicalVerifiedAmount)) {
      console.error(
        `Settlement rejected due to gross_amount mismatch for order ${cleanOrderId}.`,
      );
      throw new SettlementValidationError(
        "AMOUNT_MISMATCH",
        "Verified gateway gross_amount does not match transaction gross_amount.",
        422,
      );
    }
  }

  // Execute atomic PostgreSQL settlement (locks tx + invoice, updates both,
  // and applies rental renewal in a single transaction).
  const { data: rpcData, error: rpcError } = await admin.rpc(
    "settle_payment_transaction",
    {
      p_order_id: cleanOrderId,
      p_gateway_reference: gatewayTransactionId,
      p_status: status,
      p_verified_gross_amount: canonicalVerifiedAmount,
      p_require_amount_match: requireAmountMatch,
    },
  );

  if (rpcError) {
    const msg = rpcError.message ?? "Atomic settlement failed";
    if (msg.includes("AMOUNT_MISMATCH")) {
      throw new SettlementValidationError("AMOUNT_MISMATCH", msg, 422);
    }
    if (msg.includes("INVALID_AMOUNT")) {
      throw new SettlementValidationError("INVALID_AMOUNT", msg, 422);
    }
    if (msg.includes("TRANSACTION_NOT_FOUND")) {
      throw new SettlementValidationError("TRANSACTION_NOT_FOUND", msg, 404);
    }
    throw rpcError;
  }

  const raw = (rpcData && typeof rpcData === "object"
    ? rpcData
    : {}) as Record<string, unknown>;

  const result: SettlementResult = {
    applied: Boolean(raw.applied),
    alreadyPaid: Boolean(raw.already_paid),
    renewalApplied: Boolean(raw.renewal_applied),
    paymentId: String(raw.payment_id ?? tx.payment_id),
    tenantId: String(raw.tenant_id ?? tx.tenant_id),
    propertyId: raw.property_id ? String(raw.property_id) : undefined,
    billingPeriod: raw.billing_period ? String(raw.billing_period) : undefined,
    amountDue: raw.amount_due !== undefined ? Number(raw.amount_due) : undefined,
    status: String(raw.status ?? status),
  };

  // Post-commit notifications (idempotent: only sent when state actually applied)
  if (status === "success" && result.applied && !result.alreadyPaid) {
    const { data: tenantData } = await admin
      .from("tenants")
      .select("profile_id, name, room:rooms!tenants_room_id_fkey(room_number)")
      .eq("id", result.tenantId)
      .single();

    const tenantName = (tenantData as Record<string, unknown> | null)?.name as string | undefined;
    const roomObj = (tenantData as Record<string, unknown> | null)?.room as
      | { room_number?: string }
      | Array<{ room_number?: string }>
      | null
      | undefined;
    const roomNumber = Array.isArray(roomObj)
      ? roomObj[0]?.room_number
      : roomObj?.room_number;

    const tgConfig = getTelegramConfig();
    const tgTransport = createTelegramTransport(tgConfig);
    const tgStore = tgTransport.isConfigured ? new SupabaseTelegramStore(admin) : null;

    if (tenantData?.profile_id) {
      await admin.from("notifications").insert({
        profile_id: tenantData.profile_id,
        title: "Pembayaran Berhasil!",
        message: `Pembayaran sewa periode ${result.billingPeriod ?? "-"} telah berhasil dikonfirmasi.`,
        type: "payment_success",
        data: {
          payment_id: result.paymentId,
          billing_period: result.billingPeriod,
          amount: result.amountDue,
        },
      });

      if (tgStore) {
        try {
          await dispatchTelegramNotification(tgStore, tgTransport, {
            userId: String(tenantData.profile_id),
            eventType: "tenant_payment_success",
            dedupeKey: `payment_success:tenant:${cleanOrderId}`,
            data: {
              billing_period: result.billingPeriod ?? "-",
              room_number: roomNumber ?? "-",
              amount: result.amountDue ?? tx.gross_amount,
            },
          });
        } catch {
          // Best-effort: never fail settlement on external Telegram errors.
        }
      }
    }

    if (result.propertyId) {
      const { data: prop } = await admin
        .from("properties")
        .select("owner_id")
        .eq("id", result.propertyId)
        .single();

      if (prop?.owner_id) {
        await admin.from("notifications").insert({
          profile_id: prop.owner_id,
          title: "Pembayaran Diterima",
          message: `Tagihan periode ${result.billingPeriod ?? "-"} telah dibayar oleh penghuni.`,
          type: "payment_received",
          data: {
            payment_id: result.paymentId,
            billing_period: result.billingPeriod,
            amount: result.amountDue,
          },
        });

        if (tgStore) {
          try {
            await dispatchTelegramNotification(tgStore, tgTransport, {
              userId: String(prop.owner_id),
              eventType: "payment_success",
              dedupeKey: `payment_success:owner:${cleanOrderId}`,
              data: {
                tenant_name: tenantName ?? "Penghuni",
                room_number: roomNumber ?? "-",
                amount: result.amountDue ?? tx.gross_amount,
                status: "Berhasil",
              },
            });
          } catch {
            // Best-effort: never fail settlement on external Telegram errors.
          }
        }
      }
    }
  } else if (
    result.applied &&
    (status === "failed" || status === "expired")
  ) {
    const { data: tenantData } = await admin
      .from("tenants")
      .select("profile_id")
      .eq("id", result.tenantId)
      .single();

    if (tenantData?.profile_id) {
      await admin.from("notifications").insert({
        profile_id: tenantData.profile_id,
        title: status === "failed"
          ? "Pembayaran Gagal"
          : "Sesi Pembayaran Kedaluwarsa",
        message: status === "failed"
          ? "Pembayaran Anda tidak dapat diproses. Silakan coba kembali dengan metode lain."
          : "Waktu pembayaran telah habis. Silakan buat sesi pembayaran baru.",
        type: status === "failed" ? "payment_failed" : "payment_expired",
        data: { payment_id: result.paymentId },
      });

      const tgConfig = getTelegramConfig();
      const tgTransport = createTelegramTransport(tgConfig);
      if (tgTransport.isConfigured) {
        try {
          await dispatchTelegramNotification(
            new SupabaseTelegramStore(admin),
            tgTransport,
            {
              userId: String(tenantData.profile_id),
              eventType: "tenant_payment_status_changed",
              dedupeKey: `payment_status:${status}:tenant:${cleanOrderId}`,
              data: {
                billing_period: result.billingPeriod ?? "-",
                room_number: "-",
                status: status === "failed" ? "Gagal" : "Kedaluwarsa",
              },
            },
          );
        } catch {
          // Best-effort
        }
      }
    }
  }

  return result;
}
