# SUPABASE_MIGRATION_GOVERNANCE.md — KosManage

Single Source of Truth (SSOT) governance untuk SQL migrations, Supabase CLI compatibility, Edge Functions, dan Staging Readiness KosManage.

## 1. Repository Canonical

- **Canonical Repository:** `KosManage_MobileApp/supabase/`
  - `supabase/config.toml` — konfigurasi lokal & JWT verification per Edge Function (`project_id = "default"`, tidak terhubung ke remote)
  - `supabase/functions/` — seluruh 8 Supabase Edge Functions & `_shared/`
  - `supabase/migrations/` — katalog aktif **26 migration SQL yang terlacak di repository** (seluruhnya 14-digit unik, 0 duplikasi)
  - `supabase/tests/` — suite uji keamanan SQL (`database_security_and_settlement_test.sql`)
- **Repository Web (`KosManage/supabase/migrations/`):** File migration lama tetap dipertahankan di repo Web agar static test Web (`rlsIsolation.test.ts`, `securityHardening.test.ts`, `storagePolicies.test.ts`) tetap lulus, namun seluruh migration baru hanya ditambahkan di canonical `KosManage_MobileApp/supabase/migrations/`.
- **`supabase/migrations_proposed/` (5 file):** Arsip proposal desain lama — **bukan** bagian dari katalog aktif dan tidak dipromosikan otomatis.

## 2. Normalisasi Version Migration (Phase 10 — Diterapkan Lokal)

### Penyebab Duplicate Version
Pada Phase 9, pengujian empiris dengan **Supabase CLI v2.121.0** membuktikan bahwa 3 file legacy berbagi version prefix 8-digit `20261005`, menyebabkan `MigrationApplyError (SQLSTATE 23505): duplicate key value violates unique constraint "schema_migrations_pkey"`. Selain itu, `20261008_payment_billing_system.sql` (8-digit) berisiko terbalik terhadap `20261008100000_payment_reliability_hardening.sql` (14-digit) pada sorter ASCII mentah.

### Pemetaan Enam Migration yang Dinormalisasi (Isi SQL 100% Identik — SHA-256 Terverifikasi)

| Nama Lama (8-digit) | Nama Baru (14-digit) | SHA-256 (Identik Sebelum & Sesudah) |
|---|---|---|
| `20261005_handle_new_auth_user.sql` | `20261005000000_handle_new_auth_user.sql` | `DDE06243F4BA009920EADA037913FA3ED22D8631F6D6923F576E405D71890338` |
| `20261005_link_tenant_profile.sql` | `20261005000100_link_tenant_profile.sql` | `B37E37293F4531037ACD05A68BE97EA79E2B0C54CD57A707EE7E1E379BABA3EB` |
| `20261005_pin_function_search_path.sql` | `20261005000200_pin_function_search_path.sql` | `D5F1FE2CC127F14E54EAD3D07184573B01383B264222CE5DA6F3DAC84F825A5C` |
| `20261007_tenant_isolation_hardening.sql` | `20261007000000_tenant_isolation_hardening.sql` | `86CA29FDD318DA73F117DC29B21B7451AF73FCA725D9ECED88F3636388683A97` |
| `20261008_payment_billing_system.sql` | `20261008000000_payment_billing_system.sql` | `9165E70809CA4F6BAF0B59BB9B3B4FDC19781A77DAF769A56BB014E3ADD0B70D` |
| `20261129_whatsapp_billing_bot.sql` | `20261129000000_whatsapp_billing_bot.sql` | `BAC7722EF832361591BD264AF53D5AB707A27FFAC3264D837C6F7DDC98FCAD33` |

> **PERINGATAN PRODUCTION & REMOTE HISTORY:**
> Rename 6 file di atas **BELUM BOLEH diterapkan langsung ke production** atau database remote yang sudah memiliki histori 8-digit di `supabase_migrations.schema_migrations` tanpa audit read-only terlebih dahulu. Backup ke-6 file asli dan governance tersimpan lokal di direktori backup Phase 10.

## 3. Urutan Dependency 26 Migration Aktif yang Terlacak (Seluruhnya 14-Digit Unik)

1. `20260326000000_init_kosmanage.sql` — Schema inti, triggers, RLS dasar
2. `20260327000000_identity_role_foundation.sql` — Role `owner`/`tenant`, `tenants.profile_id`
3. `20260328000000_private_rls_helpers.sql` — Schema `private` & helper RLS anti-rekursi
4. `20260329000000_harden_slice1_triggers.sql` — Hardening trigger slice 1
5. `20260330000000_facilities_master.sql` — Master `facilities` & `room_facilities`
6. `20260331000000_correct_legacy_room_facilities_backfill.sql` — Backfill fasilitas kamar
7. `20260929190000_maintenance_reports.sql` — Tabel `maintenance_reports` & RLS
8. `20260929190100_maintenance_reports_grants_hardening.sql` — Grant hardening maintenance
9. `20260929192000_maintenance_reports_storage.sql` — Bucket & policy `maintenance-reports`
10. `20260929193000_maintenance_reports_storage_policy_fix.sql` — Policy path 3-segmen storage
11. `20260929200000_payment_expansion.sql` — Ekspansi pembayaran & RPC legacy `start_simulated_payment`
12. `20261005000000_handle_new_auth_user.sql` — Trigger `on_auth_user_created`
13. `20261005000100_link_tenant_profile.sql` — No-op (`SELECT 1`) catatan linking
14. `20261005000200_pin_function_search_path.sql` — Pin `search_path` fungsi bisnis v1
15. `20261007000000_tenant_isolation_hardening.sql` — Policy `rooms_select_own_tenant` & legacy `prevent_role_escalation`
16. `20261008000000_payment_billing_system.sql` — `payment_transactions`, `payment_webhook_events`, `rental_renewals`, `notifications`, `device_tokens`, `apply_rental_renewal`
17. `20261008100000_payment_reliability_hardening.sql` — Partial unique active tx, `CHECK` status, `search_path=''`, `REVOKE` RPC (bergantung pada #16)
18. `20261118093549_owner_insert_realtime_and_maintenance_transition_guard.sql` — Guard transisi maintenance + `supabase_realtime`
19. `20261129000000_whatsapp_billing_bot.sql` — `whatsapp_consents`, `billing_notifications`, `whatsapp_message_logs`, RPC draft & reminder
20. `20261201000000_tenant_room_property_rls_and_hardening.sql` — Hardening `rooms`/`properties` tenant read RLS, `profiles_guard_role_change`
21. `20261203000000_harden_properties_insert_and_revoke_simulated_payment.sql` — `private.is_owner_profile()` + cabut `start_simulated_payment`
22. `20261203120000_atomic_payment_settlement_and_renewal_idempotency.sql` — `UNIQUE(payment_id)` pada `rental_renewals` + `tenant_app_opt_in` + `settle_payment_transaction()`
23. `20261203130000_reconcile_profile_role_guard_triggers.sql` — Cabut trigger legacy `prevent_role_escalation`, pertahankan `profiles_guard_role_change`
24. `20261203140000_grant_table_privileges_for_roles.sql` — Grant privilege tabel per role untuk akses terkontrol.
25. `20261207150000_remove_whatsapp_and_add_telegram.sql` — Penghapusan objek WhatsApp lama dan fondasi integrasi Telegram.
26. `20261209090000_notification_center_maintenance_events.sql` — Notifikasi in-app maintenance untuk Owner/Tenant dan publikasi Realtime.

## 4. Perbedaan Migration Catalog vs Remote History

- **Repository canonical:** Saat ini ada 26 file SQL di `supabase/migrations/`; hanya file-file yang terdaftar pada Bagian 3 yang merupakan katalog source yang dapat direview dan direplikasi dari repository.
- **KosManage-Staging:** Audit read-only pada `supabase_migrations.schema_migrations` menunjukkan 28 versi telah diterapkan. Dua entry remote berikut belum memiliki file SQL yang cocok di katalog canonical:
  - `20261204142917 / monthly_property_billing_batch`
  - `20261204144218 / monthly_billing_no_automatic_lease_renewal`
- **Tindakan atas dua entry remote-only:** Pertahankan history Staging apa adanya. Jangan membuat ulang isi SQL berdasarkan tebakan dan jangan menambahkan placeholder ke katalog. Pulihkan sumber migration asli dari arsip/backup proyek sebelum menjadikannya source yang dapat direplikasi. Sampai sumber asli ditemukan, dokumentasikan keduanya sebagai migration history remote yang belum terlacak.
- Audit juga harus memperhatikan version 8-digit legacy (`20261005`, `20261007`, `20261008`, `20261129`) pada project existing. Selalu jalankan query read-only `SELECT version, name FROM supabase_migrations.schema_migrations ORDER BY version;` sebelum `supabase db push` pada database existing.

## 5. Staging Readiness Checklist

- [ ] Supabase project staging terpisah + backup penuh sebelum perubahan.
- [ ] Audit `supabase_migrations.schema_migrations` (tentukan Staging Baru vs Staging Existing).
- [ ] Audit duplikat `public.rental_renewals` (`GROUP BY payment_id HAVING COUNT(*) > 1`) = 0 baris.
- [ ] Extensions (`pgcrypto`, opsional `pg_cron`/`pg_net`), roles, RLS, triggers, dan grants terverifikasi.
- [ ] Deploy seluruh 8 Edge Functions beserta secrets (`MIDTRANS_SERVER_KEY`, `MIDTRANS_IS_PRODUCTION=false`, `ALLOWED_ORIGINS`, `WHATSAPP_*`).
- [ ] Uji E2E live staging dengan akun Owner A/B dan Tenant A/B + dokumen rollback plan.
