# Panduan Menyiapkan & Mendaftarkan `api-service` ke `api-gateway` (Developer & Pemilik Layanan OPD)

Dokumen ini ditujukan bagi **Developer / Pemilik Layanan OPD** yang membangun layanan API internal baru (misalnya layanan kepegawaian, anggaran, perizinan, dll.) dan ingin mendaftarkannya ke **`api-gateway`** Pemkab Landak agar dapat diakses secara aman oleh aplikasi konsumen melalui jaringan internal `api-net` (`http://api-gateway`).

---

## 1. Bagaimana `api-gateway` Bekerja dengan Layanan Anda

Semua permintaan dari aplikasi konsumen masuk ke `api-gateway` terlebih dahulu, **bukan** langsung ke container layanan Anda:

```text
[ Aplikasi Konsumen ]
         │  HTTP + Header: X-API-Key
         ▼
[ http://api-gateway ]  (Nginx: validasi key, paket, & rate limit)
         │  HTTP + Header: X-Gateway-Secret & X-Consumer-Custom-Id
         │  (Header X-API-Key dihapus oleh gateway)
         ▼
[ http://api-<nama-service>-web:80 ]  (Container Nginx layanan Anda di api-net)
         │  FastCGI -> app-local:9000
         ▼
[ Container App Layanan Anda ]
```

Konsekuensinya:
1. Layanan Anda **tidak perlu** mengurus validasi API Key konsumen maupun rate limiting—semuanya ditangani `api-gateway`.
2. Layanan Anda **wajib** memverifikasi bahwa request benar-benar berasal dari `api-gateway` (memakai `X-Gateway-Secret`) dan membaca identitas pemanggil dari `X-Consumer-Custom-Id`.

---

## 2. Syarat Teknis di Repositori `api-service` Anda

Sebelum mengajukan pendaftaran ke Admin GitOps Diskominfo, pastikan repositori Anda memenuhi 4 syarat berikut:

### A. Konfigurasi `compose.yaml` & Jaringan Docker (`api-net`)
1. Container runtime (`app`) **hanya** masuk ke jaringan `internal` dengan alias `app-local` agar hostname `app` tidak bentrok dengan layanan lain di `api-net`.
2. Container web (`web` / Nginx) terhubung ke `internal` dan `api-net` dengan **alias unik** berpola `api-<nama-service>-web`.
3. Jangan membuka port publik (`ports:`) di container `web` karena seluruh trafik wajib melewati `api-gateway`.

Contoh pola `compose.yaml`:
```yaml
services:
  app:
    image: ghcr.io/diskominfo-landak/api-<nama-service>:${IMAGE_TAG:-development}
    restart: unless-stopped
    env_file: .env
    networks:
      internal:
        aliases:
          - app-local
    healthcheck:
      test: ["CMD-SHELL", "pidof php-fpm > /dev/null || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 30s

  web:
    image: nginx:1.27-alpine
    restart: unless-stopped
    depends_on:
      app:
        condition: service_healthy
    volumes:
      - ./docker/nginx.conf:/etc/nginx/conf.d/default.conf:ro
      - app-public:/var/www/html/public:ro
      - app-storage:/var/www/storage:ro
    networks:
      internal:
      api-net:
        aliases:
          - api-<nama-service>-web
    healthcheck:
      test: ["CMD-SHELL", "wget -q --spider http://127.0.0.1/up || exit 1"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 20s

networks:
  internal:
  api-net:
    name: api-net
    external: true
```

> [!NOTE]
> Jika layanan Anda berbasis **Node.js / Go / Python** tanpa container Nginx terpisah, container aplikasi tersebut langsung bergabung ke `api-net` dengan alias `api-<nama-service>-web` dan listen di port `80` (atau informasikan port internalnya ke Admin GitOps).

### B. `docker/nginx.conf` Memakai `app-local:9000`
Untuk layanan PHP (Laravel / CodeIgniter), pastikan `fastcgi_pass` mengarah ke `app-local:9000`, **bukan** `app:9000`:
```nginx
location ~ \.php$ {
    fastcgi_pass app-local:9000;
    # ... parameter fastcgi standar lainnya
}
```

### C. Validasi Header Gateway (`X-Gateway-Secret` & `X-Consumer-Custom-Id`)
Setiap request yang diteruskan oleh `api-gateway` selalu menyertakan 2 header internal berikut:
* **`X-Gateway-Secret`**: String rahasia bersama yang nilainya harus cocok dengan `GATEWAY_SHARED_SECRET` di `.env` server.
* **`X-Consumer-Custom-Id`**: Nama aplikasi konsumen dalam huruf kecil (misalnya `penink`, `bpbd`, `sso-landak`).

**Aturan wajib di middleware layanan Anda:**
1. Ambil `GATEWAY_SHARED_SECRET` dari environment/config. Jika kosong, kembalikan `503 Service Unavailable`.
2. Bandingkan header `X-Gateway-Secret` menggunakan perbandingan constant-time (`hash_equals` di PHP / `crypto.timingSafeEqual` di Node.js). Jika tidak cocok, tolak dengan `401 Unauthorized`.
3. Periksa header `X-Consumer-Custom-Id`. Jika kosong, tolak dengan `401 Unauthorized`.
4. *(Opsional / Disarankan untuk data sensitif)* Cocokkan `X-Consumer-Custom-Id` ke tabel `api_clients` di database layanan Anda untuk membatasi hak akses per unit kerja atau data PII.

#### Contoh Rujukan Middleware di Laravel (`app/Http/Middleware/AuthenticateGateway.php`):
```php
<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

class AuthenticateGateway
{
    public function handle(Request $request, Closure $next): Response
    {
        $secret = (string) config('gateway.shared_secret');

        if ($secret === '') {
            return response()->json(['message' => 'Layanan gateway belum dikonfigurasi.'], 503);
        }

        $given = (string) $request->header('X-Gateway-Secret', '');

        if (!hash_equals($secret, $given)) {
            return response()->json(['message' => 'Akses ditolak: hanya diperbolehkan melalui gateway.'], 401);
        }

        $consumer = trim((string) $request->header('X-Consumer-Custom-Id', ''));

        if ($consumer === '') {
            return response()->json(['message' => 'Identitas konsumen tidak ditemukan.'], 401);
        }

        // Simpan identitas konsumen ke request / cek ke tabel api_clients jika perlu
        $request->attributes->set('api_consumer', $consumer);

        return $next($request);
    }
}
```
Pastikan `.env.example` Anda juga mencantumkan variabel:
```dotenv
GATEWAY_SHARED_SECRET=
```

### D. Endpoint Healthcheck `/up`
Pastikan `GET /up` pada layanan Anda mengembalikan status **`200 OK`** tanpa memerlukan header `X-Gateway-Secret`, agar Docker healthcheck (`http://127.0.0.1/up`) berjalan normal.

---

## 3. Data yang Harus Diserahkan ke Admin GitOps Diskominfo

Setelah repositori `api-service` siap dan lolos build CI/CD di GitHub, kirimkan formulir/daftar informasi berikut kepada **Admin GitOps Diskominfo** agar layanan Anda dapat didaftarkan di `api-gateway`:

1. **Identitas Layanan & Image:**
   - Nama repositori & alamat image GHCR (contoh: `ghcr.io/diskominfo-landak/api-kepegawaian`).
   - Alias container di `api-net` (contoh: `api-kepegawaian-web`, port `80`).
2. **Prefix URI Utama:**
   - Prefix URL yang dimiliki layanan Anda (contoh: `/api/v1/pegawai`, `/api/v1/sso`).
   - Pastikan prefix tidak bentrok dengan layanan yang sudah ada (`/api/v1/wilayah`, `/api/v1/unit-kerja`, `/api/v1/pegawai`, `/api/v1/sso`, `/api/v1/gaji`).
3. **Daftar Lengkap Endpoint (`HTTP Method + Path`):**
   - Wajib dirinci satu per satu karena `api-gateway` menerapkan **whitelist ketat** (endpoint yang tidak terdaftar otomatis diblokir `404 Not Found`).
   - Contoh format penyerahan:
     - `GET /api/v1/<prefix>` — Daftar data (publik internal / paket `reader`)
     - `GET /api/v1/<prefix>/{id}` — Detail data (paket `reader`)
     - `POST /api/v1/<prefix>` — Tambah data (paket `admin` / paket khusus)
     - `PUT /api/v1/<prefix>/{id}` — Ubah data (paket `editor` / `admin`)
4. **Klasifikasi Paket Akses & Kebutuhan Rate Limit (Untuk `conf/20-packages.conf`):**
   - Tentukan endpoint mana saja yang boleh diakses paket yang sudah ada (`reader`, `editor`, `admin`), atau ajukan **nama paket baru** beserta perkiraan batas request per menit (misal `300 req/menit`).
   > [!IMPORTANT]
   > **Bedakan Paket Gateway vs Role Internal Layanan:**
   > * **Paket Akses (`api-gateway`)** **wajib** disetor ke Admin untuk dikonfigurasi di `conf/20-packages.conf` (Nginx hanya memfilter `Method + Path` berdasarkan paket dan **tidak** meneruskan nama paket ke backend).
   > * **Role/Scope Internal (`api-service`)** **bebas** Anda tentukan sendiri (misal `SCOPED`/`ADMIN`, `operator`/`verifikator`, atau tanpa tabel role). Satu-satunya nilai yang wajib sama persis antara gateway dan backend adalah **nama konsumen (`X-Consumer-Custom-Id`)**.
   > * Jika Admin GitOps di VM yang bertugas mendaftarkan konsumen baru ke database layanan Anda, sertakan juga **perintah/CLI pendaftaran client** beserta opsi role internalnya (contoh: `php artisan api:client:create <nama-konsumen> "<Deskripsi>" --role=SCOPED`).
5. **Daftar Aplikasi Konsumen Awal:**
   - Sebutkan aplikasi mana saja yang sudah boleh mengakses layanan Anda saat rilis awal beserta paketnya.
6. **Kebutuhan Rute Non-API Publik (Jika Ada):**
   - Apakah layanan Anda memiliki file publik (`/storage/...`) atau dokumentasi (`/docs/...`) yang perlu diekspos melalui gateway.

---

## 4. Checklist Sebelum Pengajuan

- [ ] `compose.yaml` sudah memakai `app-local` di jaringan `internal` dan `api-<nama-service>-web` di jaringan `api-net`.
- [ ] `docker/nginx.conf` (jika memakai Nginx+PHP-FPM) sudah memakai `fastcgi_pass app-local:9000;`.
- [ ] Middleware validasi `X-Gateway-Secret` dan `X-Consumer-Custom-Id` sudah terpasang pada seluruh route `/api/...`.
- [ ] Endpoint `GET /up` membalas `200 OK` tanpa auth.
- [ ] Seluruh daftar `Method + Path`, prefix URI, dan klasifikasi paket akses sudah siap diserahkan ke Admin GitOps Diskominfo.
