/**
 * Edge Function: /consent
 * Manages tenant WhatsApp communication opt-in and opt-out consent.
 * Enforces:
 * - Authentic consent source evidence (signed_lease_agreement, tenant_app_opt_in, whatsapp_inbound_keyword, written_onboarding_form)
 * - Validated E.164 phone number
 * - Opt-out recording with timestamp
 * - Property ownership / self-tenant authorization
 */
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import {
  createAdminClient,
  getAuthenticatedUser,
} from "../_shared/supabase-admin.ts";
import {
  corsPreflightResponse,
  errorResponse,
  jsonResponse,
} from "../_shared/response-helper.ts";
import {
  MIN_CONSENT_EVIDENCE_NOTES_LENGTH,
  TENANT_SELF_CONSENT_SOURCE,
  VALID_CONSENT_SOURCES,
} from "../_shared/whatsapp-billing-service.ts";
import { normalizeWhatsAppPhone } from "../_shared/whatsapp-template.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return corsPreflightResponse();

  try {
    const user = await getAuthenticatedUser(req);
    if (!user) return errorResponse("Unauthorized", 401, "UNAUTHORIZED");

    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "get_status").trim();
    const tenantId = String(body.tenant_id ?? "").trim();

    if (!tenantId) {
      return errorResponse("tenant_id is required.", 400, "MISSING_TENANT_ID");
    }

    const admin = createAdminClient();

    const { data: tenant, error: tenantErr } = await admin
      .from("tenants")
      .select("id, property_id, profile_id, name, phone")
      .eq("id", tenantId)
      .single();

    if (tenantErr || !tenant) {
      return errorResponse(
        "Data penghuni tidak ditemukan.",
        404,
        "TENANT_NOT_FOUND",
      );
    }

    const { data: prop } = await admin
      .from("properties")
      .select("id, owner_id")
      .eq("id", tenant.property_id)
      .single();

    const isOwner = Boolean(prop && prop.owner_id === user.id);
    const isSelfTenant = Boolean(
      tenant.profile_id && tenant.profile_id === user.id,
    );

    if (!isOwner && !isSelfTenant) {
      return errorResponse("Forbidden", 403, "FORBIDDEN");
    }

    const { data: existing } = await admin
      .from("whatsapp_consents")
      .select("*")
      .eq("tenant_id", tenant.id)
      .maybeSingle();

    if (action === "get_status") {
      return jsonResponse({
        consent: existing ?? {
          tenant_id: tenant.id,
          property_id: tenant.property_id,
          phone_number: tenant.phone ?? "",
          consent_status: "pending",
        },
      });
    }

    const now = new Date().toISOString();

    if (action === "opt_in") {
      const consentSource = String(body.consent_source ?? "").trim();
      const notes = body.notes ? String(body.notes).trim() : "";

      if (isOwner) {
        if (!VALID_CONSENT_SOURCES.has(consentSource)) {
          return errorResponse(
            "Owner wajib mencantumkan sumber bukti persetujuan penghuni yang sah (signed_lease_agreement, written_onboarding_form, atau whatsapp_inbound_keyword).",
            400,
            "INVALID_CONSENT_SOURCE",
            req,
          );
        }
        if (notes.length < MIN_CONSENT_EVIDENCE_NOTES_LENGTH) {
          return errorResponse(
            "Owner wajib mencantumkan referensi bukti persetujuan penghuni (minimal 10 karakter, contoh: Klausul Kontrak Sewa No. 12/2026).",
            400,
            "CONSENT_EVIDENCE_REQUIRED",
            req,
          );
        }
      } else {
        // Self-tenant opt-in cannot claim owner-verified contract documents
        if (consentSource !== TENANT_SELF_CONSENT_SOURCE) {
          return errorResponse(
            "Penghuni hanya dapat memberikan persetujuan mandiri melalui 'tenant_app_opt_in', bukan sumber kontrak yang diverifikasi pemilik.",
            403,
            "OWNER_ONLY_CONSENT_SOURCE",
            req,
          );
        }
      }

      const rawPhone = body.phone_number
        ? String(body.phone_number).trim()
        : String(tenant.phone ?? "");
      const normalizedPhone = normalizeWhatsAppPhone(rawPhone);
      if (!normalizedPhone) {
        return errorResponse(
          "Nomor WhatsApp penghuni tidak valid. Gunakan nomor WhatsApp aktif (contoh: 0812xxxx atau 62812xxxx).",
          400,
          "INVALID_PHONE_NUMBER",
          req,
        );
      }

      // Only Owner may update tenants.phone via consent endpoint;
      // self-tenant opt-in cannot mutate tenants.phone to another number.
      if (isOwner) {
        if (tenant.phone !== normalizedPhone) {
          await admin
            .from("tenants")
            .update({ phone: normalizedPhone, updated_at: now })
            .eq("id", tenant.id);
        }
      } else {
        const currentTenantPhone = normalizeWhatsAppPhone(
          String(tenant.phone ?? ""),
        );
        if (currentTenantPhone && currentTenantPhone !== normalizedPhone) {
          return errorResponse(
            "Perubahan nomor telepon penghuni harus dilakukan melalui profil resmi atau diverifikasi pemilik kos.",
            403,
            "PHONE_CHANGE_NOT_ALLOWED",
            req,
          );
        }
      }

      const effectiveNotes = isOwner
        ? notes
        : (notes.length >= MIN_CONSENT_EVIDENCE_NOTES_LENGTH
          ? notes
          : "Persetujuan eksplisit penghuni melalui aplikasi KosManage");

      const { data: upserted, error: upsertErr } = await admin
        .from("whatsapp_consents")
        .upsert(
          {
            property_id: tenant.property_id,
            tenant_id: tenant.id,
            phone_number: normalizedPhone,
            consent_status: "opted_in",
            consent_source: consentSource,
            consented_at: now,
            opted_out_at: null,
            opt_out_reason: null,
            recorded_by: user.id,
            notes: effectiveNotes,
            updated_at: now,
          },
          { onConflict: "tenant_id" },
        )
        .select("*")
        .single();

      if (upsertErr) throw upsertErr;

      return jsonResponse({ consent: upserted }, 200, req);
    }

    if (action === "opt_out") {
      const optOutReason = body.opt_out_reason
        ? String(body.opt_out_reason).trim()
        : "Penghuni meminta berhenti menerima notifikasi WhatsApp";
      const fallbackPhone =
        normalizeWhatsAppPhone(tenant.phone) ||
        String(existing?.phone_number ?? tenant.phone ?? "-");

      const { data: upserted, error: upsertErr } = await admin
        .from("whatsapp_consents")
        .upsert(
          {
            property_id: tenant.property_id,
            tenant_id: tenant.id,
            phone_number: fallbackPhone,
            consent_status: "opted_out",
            opted_out_at: now,
            opt_out_reason: optOutReason,
            recorded_by: user.id,
            updated_at: now,
          },
          { onConflict: "tenant_id" },
        )
        .select("*")
        .single();

      if (upsertErr) throw upsertErr;

      return jsonResponse({ consent: upserted });
    }

    return errorResponse("Invalid consent action.", 400, "INVALID_ACTION");
  } catch (err) {
    console.error("consent error:", err);
    return errorResponse(
      err instanceof Error ? err.message : "Internal server error",
      500,
      "INTERNAL_ERROR",
    );
  }
});
