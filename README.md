# KosManage Mobile

Flutter mobile client untuk KosManage dengan Supabase yang sama dengan aplikasi web/desktop.

## Foundation

Repository ini sekarang memiliki:

- PRD mobile
- dokumen knowledge domain pengelolaan rumah kos
- arsitektur feature-oriented
- Flutter application shell
- Material 3 light/dark theme
- Riverpod state management
- GoRouter routing
- Supabase Auth + profile/role routing
- owner-only navigation shell; tenant workspace is not exposed in mobile
- konfigurasi Supabase terkunci ke satu proyek Staging kanonis yang sama dengan KosManage Web
- unit + widget test foundation
- GitHub Actions CI
- struktur untuk Android/iOS/web; application ID Android menggunakan prefix provisional `id.kosmanage` saat platform folders digenerate

## Fitur Aplikasi

Daftar berikut merangkum fitur yang sudah tersedia pada kode aplikasi saat ini. Kelengkapan alur tetap perlu divalidasi melalui pengujian di perangkat dan koneksi Supabase.

### Autentikasi dan tampilan umum
- Login email/kata sandi untuk Owner dan Tenant melalui Supabase Auth. Pendaftaran mandiri Tenant tersedia melalui Web; Mobile tetap khusus Owner.
- Akun berperan tenant ditolak dari workspace mobile; tidak ada pilihan login tenant.
- Pengelolaan sesi dan logout.
- Navigasi mobile menggunakan bottom navigation.
- Tema Material 3 dengan pilihan mode terang, gelap, atau mengikuti sistem.
- Halaman profil dan pengaturan akun.

### Fitur pemilik kos (Owner)
- **Dashboard kos:** ringkasan dan informasi operasional kos.
- **Manajemen kamar:** melihat daftar kamar, mencari dan memfilter kamar, menambah/mengubah data kamar, serta menghapus kamar dengan pemeriksaan penghuni aktif.
- **Manajemen penghuni:** melihat, mencari, memfilter, menambah, mengubah, menonaktifkan/checkout, dan menghapus data penghuni.
- **Pembayaran:** melihat catatan pembayaran, mencari berdasarkan nama penghuni/kamar, memfilter periode/status/metode, serta menambah, mengubah, dan menghapus catatan pembayaran.
- **Laporan operasional:** ringkasan kondisi operasional dan laporan maintenance, termasuk rekomendasi klasifikasi kategori dengan Naive Bayes dan SVM.
- **Laporan keuangan:** ringkasan tagihan, pembayaran, dan tunggakan sesuai data yang tersedia.
- **Pemrosesan laporan maintenance:** memperbarui status melalui tahapan diajukan, diproses, selesai, dan ditutup; pemilik dapat mengoreksi kategori laporan secara manual.
- **Smart Maintenance Classification (prototype):** menampilkan rekomendasi kategori dari Naive Bayes dan linear SVM berdasarkan judul serta deskripsi laporan. Prediksi tidak mengubah data secara otomatis dan tetap perlu diverifikasi pemilik.
- **Format dan tampilan data:** komponen antarmuka mobile, indikator loading/error, konfirmasi tindakan penting, serta penyegaran daftar.

### Modul tenant lama (tidak ditampilkan di aplikasi mobile)

Kode modul tenant lama masih berada di repository, tetapi rute dan aksesnya tidak ditawarkan oleh aplikasi mobile yang sekarang khusus untuk pemilik kos.
- **Beranda penghuni:** ringkasan informasi pribadi terkait kos.
- **Kamar saya:** akses informasi kamar yang terkait dengan akun penghuni.
- **Tagihan dan riwayat pembayaran:** melihat informasi pembayaran milik penghuni serta alur pembayaran simulasi.
- **Bantuan dan laporan:** akses fitur bantuan/laporan maintenance dari area penghuni.
- **Profil dan pengaturan:** melihat profil akun, memilih tema, dan logout.

### Integrasi dan fondasi teknis
- Supabase digunakan sebagai sumber data utama untuk autentikasi dan data aplikasi.
- Repository terpisah untuk akses data kamar, penghuni, pembayaran, laporan, profil, dan dashboard.
- State management menggunakan Riverpod dan navigasi menggunakan GoRouter.
- Konfigurasi URL dan publishable key Supabase terpusat pada `lib/core/config/app_config.dart`.
- Fondasi unit/widget test serta GitHub Actions untuk pemeriksaan dan build.
- Workflow GitHub Actions disiapkan untuk membangun APK Android.

### Batasan yang perlu diketahui
- Pembayaran dari sisi penghuni masih **simulasi**, bukan transaksi QRIS/payment gateway sungguhan.
- Status build APK dan keberhasilan seluruh alur fitur harus dikonfirmasi melalui hasil workflow dan pengujian pada perangkat.
- Fitur yang masih berupa rancangan, placeholder, atau belum lolos pengujian end-to-end tidak dianggap sebagai fitur produksi yang sudah terverifikasi.

## Stack

- Flutter stable 3.47.5
- Dart 3.13+
- supabase_flutter
- flutter_riverpod
- go_router
- image_picker
- intl
- shared_preferences

Versi dependency foundation dipilih berdasarkan versi stabil yang tersedia saat bootstrap. go_router 18.0.2 membutuhkan Dart 3.12+, dan flutter_riverpod 3.4.3 juga menargetkan Dart 3.12+.

## Setup Windows

Install Flutter SDK dan Git terlebih dahulu, lalu pastikan perintah flutter dan dart tersedia di terminal.

Periksa:

    flutter --version
    dart --version
    flutter doctor

Untuk target Android, pastikan Android SDK Command-line Tools (latest), Platform-Tools, dan Build-Tools terpasang melalui Android Studio → SDK Manager. Setelah itu validasi dengan:

    flutter doctor

Buat platform folders dari root repository satu kali:

    flutter create --platforms=android,ios,web --org id.kosmanage .

## Supabase configuration

Web dan Mobile sekarang memakai satu backend aktif yang sama: proyek **KosManage-Staging** (`dwtczpljhjdqtpfhdmte`). Konfigurasi URL dan publishable key ditetapkan pada `lib/core/config/app_config.dart`, sehingga nilai `--dart-define` lama atau secret GitHub Actions yang tertinggal tidak akan mengarahkan APK ke database berbeda.

Jalankan aplikasi tanpa konfigurasi tambahan:

    flutter run -d chrome

atau target Android:

    flutter run -d <device-id>

Publishable key memang digunakan pada aplikasi client. Jangan pernah memasukkan service-role key, bot token, webhook secret, atau secret server-side ke aplikasi mobile.

## Pendaftaran Tenant melalui Web\n\nTenant memilih jenis akun Penghuni pada halaman Daftar Web dan menggunakan alamat email yang sama dengan yang sudah dicatat Owner pada data penghuni aktif. Database membuat profil ber-role `tenant`; setelah email diverifikasi, Edge Function `tenant-account-claim` memeriksa role, status verifikasi, dan kecocokan email lalu menghubungkan `tenants.profile_id` secara server-side. Role tidak diterima sebagai input client, fungsi claim memerlukan JWT dan service-role hanya berada di Edge Function. Jika email belum dicatat, tidak cocok, dipakai pada beberapa data penghuni aktif, atau sudah terhubung ke akun lain, proses ditolak.\n\nMigration canonical: `20261209110000_tenant_self_registration_claim.sql`. Edge Function: `tenant-account-claim` (`verify_jwt = true`).\n\n## Google Sign-In (Owner Mobile)

Login Google pada aplikasi Mobile menggunakan `google_sign_in` dan Supabase Auth `signInWithIdToken`. Aplikasi tetap khusus Owner; akun Tenant akan ditolak setelah profil diverifikasi.

Konfigurasi eksternal yang wajib disiapkan sebelum login Google dapat dipakai:

1. Di Google Cloud Console, buat OAuth Client ID untuk **Web application** dan **Android**. Untuk Android, daftarkan package/application ID `id.kosmanage` serta SHA-1 dari sertifikat yang menandatangani APK. Android menggunakan Web Client ID sebagai `serverClientId`; dokumentasi plugin juga mengizinkan konfigurasi ini tanpa `google-services.json`, asalkan `serverClientId` diberikan.
2. Aktifkan provider Google pada Supabase Dashboard → Authentication → Sign In / Providers → Google. Masukkan Web Client ID dan Client Secret dari Google Cloud. Authorized redirect URI pada Google Cloud adalah callback Supabase: `https://dwtczpljhjdqtpfhdmte.supabase.co/auth/v1/callback`.
3. Untuk iOS, buat OAuth Client ID tipe iOS, tambahkan client ID ke `Info.plist` sebagai `GIDClientID`, dan tambahkan reversed client ID sebagai URL scheme callback. Sediakan client ID tersebut saat build sebagai `GOOGLE_IOS_CLIENT_ID`.
4. Tambahkan Web Client ID sebagai GitHub Actions repository variable bernama `GOOGLE_WEB_CLIENT_ID`. Workflow PR dan workflow release APK dari `main` sama-sama meneruskannya sebagai Dart define. Untuk menjalankan lokal Android, berikan nilai saat build/run:

       flutter run -d <device-id> --dart-define="GOOGLE_WEB_CLIENT_ID=<web-client-id>"

   Untuk iOS, sertakan juga `--dart-define="GOOGLE_IOS_CLIENT_ID=<ios-client-id>`.

Web Flutter memakai Supabase OAuth redirect, bukan `GoogleSignIn.authenticate()`; Web React juga memakai redirect Supabase. Web Client ID bukan Client Secret. Jangan memasukkan Google Client Secret ke APK, source code, GitHub Actions variable, atau chat; simpan hanya pada konfigurasi Google provider di Supabase. APK tetap dapat dibangun tanpa variabel tersebut, tetapi tombol Google akan menampilkan pesan konfigurasi saat ditekan.

## Tests

    flutter pub get
    dart format --output=none --set-exit-if-changed .
    flutter analyze
    flutter test

## Architecture and Domain

Dokumen pengembangan terkait:

- [Knowledge Domain — Pengelolaan Rumah Kos](docs/KNOWLEDGE-DOMAIN.md)
- [PRD Mobile](PRD.md)
- [Architecture](ARCHITECTURE.md)

Struktur utama:

    lib/
    ├── app/
    ├── core/
    ├── data/
    ├── domain/
    ├── features/
    └── shared/

Screen tidak melakukan raw Supabase query. Query akan masuk melalui repository.

## Development order

Foundation yang sudah disiapkan:

1. App shell
2. Configuration
3. Theme
4. Authentication foundation
5. Role routing
6. Owner/tenant navigation
7. Test foundation

Berikutnya implementasi bertahap mengikuti PRD:

1. Auth penuh
2. Owner dashboard
3. Rooms
4. Tenants
5. Payments
6. Reports
7. Tenant experience
8. Maintenance + photo
9. QA/RLS verification
10. Android release

## Android release

    flutter build apk --release
    flutter build appbundle --release

iOS release membutuhkan macOS/Xcode.

## Notes

Repository ini tetap menggunakan single source of truth Supabase. Mobile tidak membuat database/API backend kedua.


### Download APK dari GitHub

Workflow **Build Android APK** otomatis berjalan saat ada push ke branch `main`, dan dapat dijalankan manual dari tab **Actions**. File APK tersedia di bagian **Artifacts** pada hasil workflow.

Konfigurasi Supabase tidak lagi perlu diatur melalui GitHub Actions Variables/Secrets; APK menggunakan konfigurasi Staging kanonis dari source code.

**Cara download APK:**
1. Buka tab **Actions** pada repository.
2. Pilih workflow **Build Android APK** lalu buka run yang berstatus sukses.
3. Di bagian **Artifacts**, download `KosManage-Android-APK` (file ZIP).
4. Ekstrak ZIP untuk memperoleh `KosManage.apk`, lalu buka APK di Android untuk memasangnya. Jika diminta, izinkan pemasangan aplikasi dari sumber tersebut.

Untuk membuat halaman **Releases** berisi APK yang bisa diunduh langsung, buat dan push tag versi, misalnya `v0.1.0`. Jika workflow sukses, APK akan dilampirkan ke GitHub Release. APK dari workflow ini belum ditandatangani dengan kunci rilis pribadi; sebelum distribusi produksi, siapkan signing key Android yang aman.


### Download APK langsung

Setelah workflow build Android berhasil, APK terbaru dapat diunduh langsung melalui tautan permanen berikut:

**[Download KosManage.apk](https://github.com/ahmaddafa946/KosManage_MobileApp/releases/latest/download/KosManage.apk)**

Tautan ini mengarah ke APK pada GitHub Release terbaru. Jika tautan belum tersedia, jalankan workflow **Build Android APK** dari tab Actions dan pastikan build berhasil. APK tersebut terhubung ke proyek Staging kanonis yang sama dengan Web.


### Batasan klasifikasi maintenance
Model klasifikasi menggunakan starter examples buatan untuk pengembangan, bukan dataset laporan pengguna yang telah divalidasi. Hasil Naive Bayes dan SVM adalah rekomendasi, bukan keputusan otomatis. Pemilik harus memeriksa hasil dan dapat mengubah kategori laporan secara manual. Lihat [panduan Smart Maintenance Classification](docs/MAINTENANCE-CLASSIFICATION.md) sebelum mengklaim akurasi model.
