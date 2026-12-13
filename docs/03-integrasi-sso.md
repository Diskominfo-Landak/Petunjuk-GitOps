# Panduan Integrasi Single Sign-On (SSO) Pemkab Landak

Dokumen ini menjelaskan strategi, arsitektur, dan kebijakan integrasi autentikasi terpusat (Single Sign-On / OIDC) di lingkungan Pemerintah Kabupaten Landak.

---

## 1. Arsitektur SSO Pemkab Landak

Layanan SSO Pemkab Landak memisahkan ruang lingkup pengguna ke dalam dua ranah (*realm*) terpisah demi keamanan dan kepatuhan hukum:

1. **Ranah ASN (Aparatur Sipil Negara / Pegawai)**:
   - **Identifier Utama**: **NIP (Nomor Induk Pegawai)**.
   - **Sumber Data**: Sinkronisasi data kepegawaian resmi BKPSDM.
   - **Peruntukan**: Khusus aplikasi internal kedinasan (seperti E-Kinerja, Presensi, SIMPEG, Tata Naskah Dinas, dsb.).
2. **Ranah Publik (Masyarakat Umum)**:
   - **Identifier Utama**: **Email / Akun Terverifikasi + OTP**.
   - **Peruntukan**: Layanan publik / perizinan / pengaduan masyarakat.
   - **Kepatuhan UU PDP**: Sesuai UU Perlindungan Data Pribadi, NIK tidak dijadikan kunci password, melainkan dilindungi sebagai data profil terenkripsi di dalam server SSO.

---

## 2. Lingkungan SSO: Development vs Production

Untuk menjaga keamanan data riil kepegawaian, Pemkab Landak menyediakan dua endpoint server SSO:

| Lingkungan | Domain Endpoint | Kapan Digunakan? |
|---|---|---|
| **Development** | `https://sso-dev.landakkab.go.id` | Digunakan saat developer koding di komputer lokal (`localhost`) dan server uji VM Development. Aman untuk simulasi akun dummy dan pengujian role. |
| **Production** | `https://sso.landakkab.go.id` | Digunakan saat aplikasi resmi rilis di VM Production dengan data akun ASN nyata. |

> **Best Practice Pengembang:**
> Aplikasi cukup membaca URL SSO dari variabel environment (`SSO_BASE_URL` di file `.env`). Saat berpindah dari dev ke production, Anda **tidak perlu mengubah kodingan**, cukup ubah nilai variabel di file `.env` server fisik.

---

## 3. Batas Integrasi: Kapan Pakai SSO vs Kapan Pakai API Key?

- **Gunakan SSO (OpenID Connect / OIDC)**:
  - Khusus untuk **interaksi manusia (Human-facing applications)** saat pengguna login melalui browser web atau aplikasi mobile.
- **Gunakan API Key / Gateway Token**:
  - Khusus untuk **pertukaran data mesin ke mesin (Machine-to-Machine)** antar aplikasi/OPD (misal: Aplikasi Perizinan mengambil data referensi unit kerja dari `api-referensi` via `api-gateway`).

---

## 4. Panduan Teknis Implementasi Berdasarkan Framework

Pilih panduan teknis langkah-demi-langkah sesuai dengan teknologi framework yang Anda gunakan:

- 👉 **[Panduan Integrasi SSO untuk Laravel](panduan-sso-laravel.md)** (Menggunakan Laravel Socialite).
- 👉 **[Panduan Integrasi SSO untuk CodeIgniter](panduan-sso-codeigniter.md)** (Menggunakan CodeIgniter 4 OIDC Client).

---

## 5. Standar Silent SSO Lintas Aplikasi (`?sso_realm=` + `prompt=none`)

Agar pengguna yang sudah masuk di **Portal BARAGE** (`barage.landakkab.go.id`) tidak perlu menekan tombol **Masuk** lagi saat membuka aplikasi terintegrasi (seperti **Akun BARAGE** atau **PENINK**), ekosistem BARAGE menerapkan protokol **OIDC Silent SSO**:

1. **Portal BARAGE** menambahkan parameter query `?sso_realm={asn|publik}` pada URL tujuan ketika pengguna yang sedang login membuka aplikasi berstatus **Terintegrasi SSO** (`is_sso = true`).
2. **Aplikasi Tujuan** memeriksa parameter `sso_realm` pada rute beranda (`GET /`):
   - Jika pengguna **sudah login** di aplikasi tujuan → langsung arahkan ke dasbor/portal pengguna.
   - Jika pengguna **belum login** di aplikasi tujuan → arahkan ke inisiasi OIDC (`/auth/sso/{realm}?prompt=none`) dengan menyimpan penanda `oidc_silent = true` di session.
3. **Keycloak** merespons ke `/auth/sso/{realm}/callback`:
   - Jika sesi SSO di Keycloak **aktif** → Keycloak langsung mengirim `code` tanpa layar login, aplikasi menukar token, dan pengguna langsung masuk ke dasbor.
   - Jika sesi SSO di Keycloak **tidak aktif** → Keycloak mengembalikan `error=login_required`. Karena `oidc_silent = true`, callback cukup mengarahkan kembali ke beranda (`GET /`) **tanpa** parameter `?sso_realm=` dan **tanpa** pesan error sehingga tombol **Masuk / Daftar** tampil normal.

> **Penting (CSP `form-action`):**
> Jika aplikasi Anda menerapkan header `Content-Security-Policy` dengan `form-action 'self'`, tambahkan URL asal Keycloak (`https://sso.landakkab.go.id` / `https://sso-dev.landakkab.go.id`) ke `form-action` agar form `POST /logout` yang melakukan redirect `302` ke endpoint *RP-Initiated Logout* Keycloak tidak diblokir browser pada klik pertama.
