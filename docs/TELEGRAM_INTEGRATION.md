# Integrasi Telegram Bot API — KosManage

KosManage menggunakan **Telegram Bot API** resmi sebagai sistem notifikasi eksternal untuk **Pemilik Kos (Owner)** dan **Penghuni (Tenant)** di KosManage Web dan KosManage Mobile.

Seluruh integrasi WhatsApp Cloud API sebelumnya telah dihapus dan digantikan sepenuhnya oleh arsitektur Telegram berikut:

```text
KosManage Web (React) ─┐
                       ├──▶ Supabase (Auth + PostgreSQL + RLS)
KosManage Mobile (Flutter) ─┘       │
                                    ▼
                        Supabase Edge Functions
                      (telegram-link, telegram-webhook,
                       telegram-notify, telegram-unlink,
                       telegram-test)
                                    │
                                    ▼
                           Telegram Bot API
                                    │
                                    ▼
                            Pengguna Telegram
```

> **Keamanan Wajib:** Token bot Telegram (`TELEGRAM_BOT_TOKEN`) hanya boleh disimpan di **Supabase Secrets**. Jangan pernah menaruh token bot di React, Flutter, source code, atau GitHub.

---

## 1. Membuat Bot Telegram melalui @BotFather

1. Buka aplikasi Telegram dan cari **@BotFather** (akun resmi bercentang biru).
2. Kirim perintah `/newbot`.
3. Masukkan nama tampilan bot, misalnya: `KosManage Notifikasi`.
4. Masukkan username bot (harus diakhiri `bot`), misalnya: `KosManageStagingBot`.
5. Simpan **HTTP API Token** yang diberikan oleh @BotFather secara rahasia (format: `123456789:ABCdef...`).

---

## 2. Mengatur Supabase Secrets (Staging: `dwtczpljhjdqtpfhdmte`)

Buat nilai acak yang kuat (minimal 32 karakter hex) untuk `TELEGRAM_WEBHOOK_SECRET`, lalu set tiga secret berikut pada proyek Supabase Staging:

```bash
npx supabase secrets set --project-ref dwtczpljhjdqtpfhdmte \
  TELEGRAM_BOT_TOKEN="<TOKEN_DARI_BOTFATHER>" \
  TELEGRAM_WEBHOOK_SECRET="<RANDOM_SECRET_MIN_32_CHAR>" \
  TELEGRAM_BOT_USERNAME="<USERNAME_BOT_TANPA_AT>"
```

Jangan pernah menggunakan token palsu atau placeholder sebagai token aktif di Staging/Production.

---

## 3. Deploy Edge Functions Telegram ke Staging

Dari direktori `KosManage_MobileApp`:

```bash
npx supabase functions deploy telegram-link --project-ref dwtczpljhjdqtpfhdmte
npx supabase functions deploy telegram-unlink --project-ref dwtczpljhjdqtpfhdmte
npx supabase functions deploy telegram-test --project-ref dwtczpljhjdqtpfhdmte
npx supabase functions deploy telegram-notify --project-ref dwtczpljhjdqtpfhdmte
npx supabase functions deploy telegram-webhook --no-verify-jwt --project-ref dwtczpljhjdqtpfhdmte
```

> `telegram-webhook` menggunakan `--no-verify-jwt` karena dipanggil langsung oleh server Telegram dan diverifikasi menggunakan header `X-Telegram-Bot-Api-Secret-Token` terhadap `TELEGRAM_WEBHOOK_SECRET`.

---

## 4. Mendaftarkan Telegram Webhook

Setelah secret terpasang dan `telegram-webhook` aktif, daftarkan webhook ke Telegram Bot API:

```bash
curl -X POST "https://api.telegram.org/bot<TOKEN_DARI_BOTFATHER>/setWebhook" \
  -H "Content-Type: application/json" \
  -d '{
    "url": "https://dwtczpljhjdqtpfhdmte.supabase.co/functions/v1/telegram-webhook",
    "secret_token": "<TELEGRAM_WEBHOOK_SECRET>",
    "allowed_updates": ["message", "my_chat_member"]
  }'
```

Verifikasi status webhook:

```bash
curl "https://api.telegram.org/bot<TOKEN_DARI_BOTFATHER>/getWebhookInfo"
```

---

## 5. Menghubungkan Akun Pengguna

1. Login ke KosManage Web atau KosManage Mobile.
2. Buka **Pengaturan** -> **Pengaturan Notifikasi Telegram** (untuk Tenant Web: menu **Profil**).
3. Klik **Hubungkan Telegram**. Backend membuat token acak (disimpan sebagai hash SHA-256, berlaku 10 menit, sekali pakai) dan mengembalikan deep link `https://t.me/<BOT_USERNAME>?start=<TOKEN>`.
4. Pengguna menekan **Start** pada bot Telegram.
5. Telegram mengirim update ke `telegram-webhook` -> Edge Function memverifikasi token -> menyimpan `telegram_chat_id` ke `user_telegram_connections` -> mengirim pesan konfirmasi ke Telegram.
6. Kembali ke aplikasi dan klik **Periksa Status**.

---

## 6. Menjalankan Edge Functions Secara Lokal & Lingkungan Docker

KosManage **tidak** memiliki container atau service Docker khusus WhatsApp maupun Telegram. Docker hanya digunakan apabila Anda menjalankan Supabase Local Development:

```bash
# Mulai stack lokal Supabase (memerlukan Docker Desktop)
npx supabase start

# Jalankan Edge Functions secara lokal dengan file secrets lokal (jangan di-commit)
npx supabase functions serve --env-file supabase/.env.local
```

---

## 7. Pengujian

### A. Supabase Edge Functions (Deno)
```bash
cd KosManage_MobileApp
deno test --allow-env supabase/functions/_shared
```
Untuk uji tanpa token bot asli, set `TELEGRAM_ALLOW_MOCK=true` hanya pada lingkungan uji lokal/automated test.

### B. KosManage Web
```bash
cd KosManage
npm run typecheck
npm test
npm run build
```

### C. KosManage Mobile (Flutter)
```bash
cd KosManage_MobileApp
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

### D. Menguji Notifikasi Percobaan
Setelah bot token & webhook terkonfigurasi dan akun terhubung, klik **Kirim Notifikasi Percobaan** pada menu Pengaturan Notifikasi Telegram (rate-limited maksimal 1 kali setiap 30 detik).

---

## 8. Rotasi Token Bot Jika Terjadi Kebocoran

1. Buka **@BotFather** di Telegram -> kirim `/mybots` -> pilih bot -> **API Token** -> **Revoke current token**.
2. Perbarui secret di Supabase:
   ```bash
   npx supabase secrets set --project-ref dwtczpljhjdqtpfhdmte \
     TELEGRAM_BOT_TOKEN="<TOKEN_BARU>" \
     TELEGRAM_WEBHOOK_SECRET="<SECRET_WEBHOOK_BARU>"
   ```
3. Daftarkan ulang webhook menggunakan `setWebhook` dengan token dan `secret_token` baru.
4. Pastikan tidak ada token lama yang tersisa pada log atau file `.env` lokal.
