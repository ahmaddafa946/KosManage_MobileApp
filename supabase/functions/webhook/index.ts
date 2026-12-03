/**
 * Edge Function: /webhook
 * Dedicated official Meta WhatsApp Business Cloud API Webhook endpoint.
 * Strictly separated from /payment-webhook (Midtrans).
 *
 * - GET: Meta Webhook Subscription Verification (hub.mode, hub.verify_token, hub.challenge)
 * - POST: Meta Message Status & Inbound Message Callback with HMAC-SHA256 verification (X-Hub-Signature-256),
 *         idempotency guard, out-of-order status protection, and strict isolation from payment.status.
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient } from "../_shared/supabase-admin.ts";
import { createWebhookHandler } from "./handler.ts";

const handler = createWebhookHandler({
  createAdmin: createAdminClient,
});

Deno.serve(handler);
