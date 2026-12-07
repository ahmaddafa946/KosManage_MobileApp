import {
  processPaymentSettlement,
  SettlementValidationError,
} from "./payment-settlement.ts";

interface MockTableState {
  payment_transactions: Array<Record<string, unknown>>;
  payments: Array<Record<string, unknown>>;
  rental_renewals: Array<Record<string, unknown>>;
  tenants: Array<Record<string, unknown>>;
  properties: Array<Record<string, unknown>>;
  notifications: Array<Record<string, unknown>>;
  rpcCalls: Array<{ fn: string; args: Record<string, unknown> }>;
  failSettlementRpcWith?: string;
}

const STATUS_PRIORITY: Record<string, number> = {
  created: 0,
  pending: 1,
  waiting_confirmation: 1,
  failed: 2,
  expired: 2,
  cancelled: 2,
  rejected: 2,
  success: 3,
};

function createMockAdminClient(state: MockTableState) {
  function buildQuery(
    table: keyof Omit<MockTableState, "rpcCalls" | "failSettlementRpcWith">,
  ) {
    const filters: Array<(row: Record<string, unknown>) => boolean> = [];
    let pendingInsert: Record<string, unknown> | null = null;

    const execute = () => {
      if (pendingInsert) {
        const newRow = {
          id: `row-${state[table].length + 1}`,
          ...pendingInsert,
        };
        state[table].push(newRow);
        return { data: newRow, error: null };
      }
      const matched = state[table].filter((r) => filters.every((f) => f(r)));
      return {
        data: matched[0] ?? null,
        error: matched.length === 0 ? { message: "Not found" } : null,
      };
    };

    const builder = {
      select(_cols?: string) {
        return builder;
      },
      insert(payload: Record<string, unknown>) {
        pendingInsert = payload;
        return builder;
      },
      eq(col: string, val: unknown) {
        filters.push((row) => row[col] === val);
        return builder;
      },
      single() {
        return Promise.resolve(execute());
      },
      then(resolve: (value: { data: unknown; error: unknown }) => void) {
        resolve(execute());
      },
    };
    return builder;
  }

  return {
    from(
      table: keyof Omit<MockTableState, "rpcCalls" | "failSettlementRpcWith">,
    ) {
      return buildQuery(table);
    },
    rpc(fn: string, args: Record<string, unknown>) {
      state.rpcCalls.push({ fn, args });
      if (fn !== "settle_payment_transaction") {
        return Promise.resolve({ data: null, error: { message: `Unexpected RPC ${fn}` } });
      }

      // Simulate PostgreSQL atomic transaction (snapshot + rollback on error)
      const snapshot = {
        txs: structuredClone(state.payment_transactions),
        payments: structuredClone(state.payments),
        renewals: structuredClone(state.rental_renewals),
      };

      try {
        if (state.failSettlementRpcWith) {
          throw new Error(state.failSettlementRpcWith);
        }

        const orderId = String(args.p_order_id);
        const status = String(args.p_status);
        const requireAmountMatch = Boolean(args.p_require_amount_match);
        const verifiedAmount = args.p_verified_gross_amount;

        const tx = state.payment_transactions.find((t) => t.order_id === orderId);
        if (!tx) throw new Error(`TRANSACTION_NOT_FOUND: ${orderId}`);

        if (requireAmountMatch) {
          if (verifiedAmount === null || verifiedAmount === undefined || Number(verifiedAmount) <= 0) {
            throw new Error("INVALID_AMOUNT");
          }
          if (Number(tx.gross_amount).toFixed(2) !== Number(verifiedAmount).toFixed(2)) {
            throw new Error("AMOUNT_MISMATCH");
          }
        }

        const currPrio = STATUS_PRIORITY[String(tx.status)] ?? 0;
        const newPrio = STATUS_PRIORITY[status] ?? 0;

        if (tx.status === "success" && status !== "success") {
          return Promise.resolve({
            data: {
              applied: false,
              already_paid: true,
              renewal_applied: false,
              payment_id: tx.payment_id,
              tenant_id: tx.tenant_id,
              status: tx.status,
            },
            error: null,
          });
        }
        if (status !== "success" && newPrio < currPrio) {
          return Promise.resolve({
            data: {
              applied: false,
              already_paid: false,
              renewal_applied: false,
              payment_id: tx.payment_id,
              tenant_id: tx.tenant_id,
              status: tx.status,
            },
            error: null,
          });
        }

        const invoice = state.payments.find((p) => p.id === tx.payment_id);
        if (!invoice) throw new Error("INVOICE_NOT_FOUND");

        if (status === "success") {
          const wasAlreadyPaid = invoice.status === "paid";
          if (tx.status === "success" && wasAlreadyPaid) {
            return Promise.resolve({
              data: {
                applied: false,
                already_paid: true,
                renewal_applied: false,
                payment_id: tx.payment_id,
                tenant_id: tx.tenant_id,
                property_id: invoice.property_id,
                billing_period: invoice.billing_period,
                amount_due: invoice.amount_due,
                status: "success",
              },
              error: null,
            });
          }

          tx.status = "success";
          tx.gateway_reference = args.p_gateway_reference;

          if (!wasAlreadyPaid) {
            invoice.status = "paid";
            invoice.amount_paid = invoice.amount_due;
            invoice.payment_reference = orderId;
          }

          let renewalApplied = false;
          if (invoice.is_renewal && !invoice.renewal_applied_at) {
            const exists = state.rental_renewals.some(
              (r) => r.payment_id === invoice.id,
            );
            if (exists) {
              throw new Error("duplicate key value violates unique constraint uq_rental_renewals_payment_id");
            }
            invoice.renewal_applied_at = new Date().toISOString();
            state.rental_renewals.push({
              payment_id: invoice.id,
              tenant_id: tx.tenant_id,
            });
            renewalApplied = true;
          }

          return Promise.resolve({
            data: {
              applied: true,
              already_paid: wasAlreadyPaid,
              renewal_applied: renewalApplied,
              payment_id: tx.payment_id,
              tenant_id: tx.tenant_id,
              property_id: invoice.property_id,
              billing_period: invoice.billing_period,
              amount_due: invoice.amount_due,
              status: "success",
            },
            error: null,
          });
        }

        tx.status = status;
        return Promise.resolve({
          data: {
            applied: true,
            already_paid: false,
            renewal_applied: false,
            payment_id: tx.payment_id,
            tenant_id: tx.tenant_id,
            property_id: invoice.property_id,
            billing_period: invoice.billing_period,
            amount_due: invoice.amount_due,
            status,
          },
          error: null,
        });
      } catch (err) {
        // Atomic rollback
        state.payment_transactions = snapshot.txs;
        state.payments = snapshot.payments;
        state.rental_renewals = snapshot.renewals;
        return Promise.resolve({
          data: null,
          error: { message: err instanceof Error ? err.message : String(err) },
        });
      }
    },
  };
}

function makeBaseState(): MockTableState {
  return {
    payment_transactions: [
      {
        id: "tx-1",
        order_id: "KM-INV001-01",
        payment_id: "pay-1",
        tenant_id: "ten-1",
        payment_method: "qris",
        gross_amount: 1500000,
        status: "pending",
      },
    ],
    payments: [
      {
        id: "pay-1",
        tenant_id: "ten-1",
        property_id: "prop-1",
        amount_due: 1500000,
        amount_paid: 0,
        status: "unpaid",
        billing_period: "2026-11",
        is_renewal: true,
      },
    ],
    rental_renewals: [],
    tenants: [{ id: "ten-1", profile_id: "prof-tenant-1" }],
    properties: [{ id: "prop-1", owner_id: "prof-owner-1" }],
    notifications: [],
    rpcCalls: [],
  };
}

Deno.test("atomic settlement succeeds when gateway gross_amount matches exactly and applies renewal once", async () => {
  const state = makeBaseState();
  // deno-lint-ignore no-explicit-any
  const admin = createMockAdminClient(state) as any;

  const res = await processPaymentSettlement(
    admin,
    "KM-INV001-01",
    "TRX-GW-1",
    "success",
    { verifiedGrossAmount: "1500000.00", requireAmountMatch: true },
  );

  if (!res.applied || !res.renewalApplied) {
    throw new Error("Expected atomic settlement and renewal to apply");
  }
  if (state.payment_transactions[0].status !== "success") {
    throw new Error("Expected tx status 'success'");
  }
  if (state.payments[0].status !== "paid" || state.payments[0].amount_paid !== 1500000) {
    throw new Error("Expected payment settled as paid");
  }
  if (state.rental_renewals.length !== 1) {
    throw new Error("Expected exactly 1 rental renewal record");
  }
  if (state.notifications.length !== 2) {
    throw new Error("Expected 2 notifications (tenant + owner)");
  }

  // Duplicate webhook / duplicate settlement replay must be idempotent
  const replay = await processPaymentSettlement(
    admin,
    "KM-INV001-01",
    "TRX-GW-1",
    "success",
    { verifiedGrossAmount: "1500000.00", requireAmountMatch: true },
  );
  if (replay.applied || !replay.alreadyPaid || replay.renewalApplied) {
    throw new Error("Duplicate settlement must be idempotent and not re-apply renewal");
  }
  if (state.rental_renewals.length !== 1 || state.notifications.length !== 2) {
    throw new Error("Duplicate settlement must not duplicate renewals or notifications");
  }
});

Deno.test("rejects gateway settlement when gross_amount is too small, too large, zero, invalid, or missing", async () => {
  const badAmounts: Array<{ label: string; value: string | number | null | undefined; expectedCode: string }> = [
    { label: "too small", value: "1499999.99", expectedCode: "AMOUNT_MISMATCH" },
    { label: "too large", value: "1500000.01", expectedCode: "AMOUNT_MISMATCH" },
    { label: "zero", value: "0.00", expectedCode: "INVALID_AMOUNT" },
    { label: "invalid string", value: "abc", expectedCode: "INVALID_AMOUNT" },
    { label: "missing", value: undefined, expectedCode: "INVALID_AMOUNT" },
  ];

  for (const tc of badAmounts) {
    const state = makeBaseState();
    // deno-lint-ignore no-explicit-any
    const admin = createMockAdminClient(state) as any;

    let caughtCode = "";
    try {
      await processPaymentSettlement(admin, "KM-INV001-01", "TRX-BAD", "success", {
        verifiedGrossAmount: tc.value,
        requireAmountMatch: true,
      });
    } catch (err) {
      if (err instanceof SettlementValidationError) {
        caughtCode = err.code;
      } else {
        throw err;
      }
    }

    if (caughtCode !== tc.expectedCode) {
      throw new Error(`Case '${tc.label}': expected ${tc.expectedCode}, got '${caughtCode}'`);
    }
    if (state.payments[0].status !== "unpaid") {
      throw new Error(`Case '${tc.label}': payment must remain unpaid`);
    }
    if (state.rental_renewals.length !== 0) {
      throw new Error(`Case '${tc.label}': rental renewal must not run`);
    }
    if (state.rpcCalls.length !== 0) {
      throw new Error(`Case '${tc.label}': settlement RPC must not be called`);
    }
  }
});

Deno.test("rejects settlement when order_id does not exist", async () => {
  const state = makeBaseState();
  // deno-lint-ignore no-explicit-any
  const admin = createMockAdminClient(state) as any;

  let caughtCode = "";
  try {
    await processPaymentSettlement(admin, "KM-UNKNOWN-999", "TRX-X", "success", {
      verifiedGrossAmount: "1500000.00",
      requireAmountMatch: true,
    });
  } catch (err) {
    if (err instanceof SettlementValidationError) {
      caughtCode = err.code;
    }
  }
  if (caughtCode !== "TRANSACTION_NOT_FOUND") {
    throw new Error(`Expected TRANSACTION_NOT_FOUND, got '${caughtCode}'`);
  }
});

Deno.test("rolls back atomically when PostgreSQL settlement RPC fails (no partial mutation, no notification)", async () => {
  const state = makeBaseState();
  state.failSettlementRpcWith = "simulated renewal constraint failure";
  // deno-lint-ignore no-explicit-any
  const admin = createMockAdminClient(state) as any;

  let threw = false;
  try {
    await processPaymentSettlement(admin, "KM-INV001-01", "TRX-ROLLBACK", "success", {
      verifiedGrossAmount: "1500000.00",
      requireAmountMatch: true,
    });
  } catch {
    threw = true;
  }

  if (!threw) throw new Error("Expected settlement RPC failure to propagate");
  if (state.payment_transactions[0].status !== "pending") {
    throw new Error("Transaction status must remain pending after rollback");
  }
  if (state.payments[0].status !== "unpaid") {
    throw new Error("Payment status must remain unpaid after rollback");
  }
  if (state.rental_renewals.length !== 0 || state.notifications.length !== 0) {
    throw new Error("No renewals or notifications may be written on rollback");
  }
});

Deno.test("prevents downgrade from success to failed or expired", async () => {
  const state = makeBaseState();
  state.payment_transactions[0].status = "success";
  state.payments[0].status = "paid";
  state.payments[0].amount_paid = 1500000;
  // deno-lint-ignore no-explicit-any
  const admin = createMockAdminClient(state) as any;

  const res = await processPaymentSettlement(
    admin,
    "KM-INV001-01",
    "TRX-LATE-EXPIRE",
    "expired",
  );

  if (res.applied) throw new Error("Downgrade must not be applied");
  if (state.payment_transactions[0].status !== "success") {
    throw new Error("Success transaction must not be downgraded to expired");
  }
  if (state.notifications.length !== 0) {
    throw new Error("No notification should be sent on ignored downgrade");
  }
});
