/**
 * Edge Function: /whatsapp-demo-send
 * Owner-only endpoint to dispatch Meta WhatsApp Cloud API `hello_world` demo message
 * strictly to WHATSAPP_DEMO_RECIPIENT when WHATSAPP_DEMO_MODE=true.
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createAdminClient, getAuthenticatedUser } from "../_shared/supabase-admin.ts";
import { createDemoSendHandler } from "./handler.ts";

const handler = createDemoSendHandler({
  getAuthUser: getAuthenticatedUser,
  createAdmin: createAdminClient,
});

Deno.serve(handler);
