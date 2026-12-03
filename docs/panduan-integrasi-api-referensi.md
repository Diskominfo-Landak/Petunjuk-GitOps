# Panduan Integrasi API Master Data Pemkab Landak (Untuk Developer)

Dokumen ini ditujukan bagi **Software Engineer / Web Developer** di lingkungan Pemerintah Kabupaten Landak. Panduan ini menjelaskan cara mengintegrasikan aplikasi Anda (Laravel, CodeIgniter 4, Node.js, dll.) dengan **API Gateway & Layanan Data Referensi Sentral** untuk memanfaatkan data master resmi (Unit Kerja/OPD dan Wilayah Administratif).

---

## 1. Filosofi & Mengapa Menggunakan Master Data Terpusat?

Sebelum adanya standardisasi GitOps dan API Gateway:
* Setiap aplikasi membuat tabel OPD dan tabel Wilayah sendiri-sendiri secara statis.
* Ketika ada perombakan birokrasi / nomenklatur dinas (reorganisasi), nama OPD di tiap aplikasi menjadi berbeda-beda dan tidak seragam.
* Terjadi redundansi data dan inkonsistensi pelaporan antar-aplikasi daerah.

**Standar Baru Pemkab Landak:**
Seluruh aplikasi wajib mengonsumsi **Single Source of Truth** dari layanan `api-referensi` melalui **API Gateway**. Aplikasi Anda cukup menyimpan referensi ID/kode unit kerja, sedangkan metadata (nama resmi, nama pendek, tipe, logo, dll.) diperoleh langsung dari API terpusat.

---

## 2. Karakteristik & Ketentuan Akses API

1. **Format Data:** Seluruh request dan response menggunakan format standar **JSON**.
2. **Otentikasi:** Setiap request wajib menyertakan header:
   * `X-API-Key: <KUNCI_APLIKASI_ANDA>`
   * `Accept: application/json`
3. **Batas Permintaan (Rate Limit):**
   * Aplikasi berpaket **`reader`** memiliki kuota **300 request / menit**.
   * *Wajib Caching:* Karena data Unit Kerja dan Wilayah sangat jarang berubah, aplikasi pengembang **wajib menerapkan caching lokal** (misal 1 hari s/d 1 minggu) agar tidak menghabiskan kuota rate limit.

---

## 3. Alur Mendapatkan API Key (Bagi Developer)

Developer tidak perlu membuat key sendiri. API Key diterbitkan oleh Tim GitOps:

1. Saat Anda meminta inisialisasi repositori baru ke **GitOps Administrator** (melalui tiket / grup koordinasi), sampaikan kebutuhan akses data master:
   > *"Aplikasi [nama-aplikasi] memerlukan akses API Master Data (Unit Kerja & Wilayah) dengan hak akses reader."*
2. GitOps Administrator akan:
   - Mendaftarkan nama aplikasi Anda di gateway (`conf/10-consumers.conf`).
   - Menerbitkan **API Key Rahasia** untuk lingkungan Development & Production.
3. Simpan API Key tersebut di file `.env` aplikasi Anda (jangan pernah di-commit ke Git!).

---

## 4. Standar `compose.yaml`: 100% Siap Pakai untuk Semua Environment

Sering muncul pertanyaan dari developer:
> *"Apakah ada perbedaan file `compose.yaml` antara di laptop lokal, di server VM Development, dan di server VM Production?"*

Jawabannya adalah **TIDAK ADA PERBEDAAN SAMA SEKALI**.

File `compose.yaml` yang disediakan pada template GitOps (`template/laravel`, `template/codeigniter`, `template/nodejs`, `template/php-native`) bersifat **Universal / Environment-Agnostic**:
1. **Dilarang Mengubah `compose.yaml` Saat Rilis:** Anda **tidak perlu dan tidak boleh** mengubah isi `compose.yaml` saat membuat Pull Request (PR) dari branch `development` ke `main`.
2. **Bagaimana Versi Image Diatur?**
   Di `compose.yaml` tertulis:
   ```yaml
   image: ghcr.io/diskominfo-landak/nama-aplikasi:${IMAGE_TAG:-development}
   ```
   * Di lokal dan VM Dev: Otomatis memakai tag `:development`.
   * Di VM Prod: Tag rilis SemVer (misal `:1.0.3`) disuntikkan secara otomatis oleh skrip `release.sh` melalui variabel `IMAGE_TAG`.
3. **Bagaimana Jaringan `api-net` Bekerja?**
   Service `app` pada template sudah otomatis didaftarkan ke network `internal` (dengan alias `app-local` untuk koneksi PHP-FPM dari Nginx) dan `api-net` (untuk memanggil API Gateway). Karena `docker/nginx.conf` template mengunci `fastcgi_pass app-local:9000;` di jaringan `internal`, aplikasi tetap terisolasi dan tidak akan bentrok dengan kontainer `app` aplikasi lain di `api-net`.
4. **Semua Perbedaan Diisolasi di File `.env`:**
   Perbedaan konfigurasi (URL gateway, API key, password database) murni diatur melalui file **`.env`** di masing-masing mesin, bukan di `compose.yaml`.

---

## 5. Panduan Alur Pengujian 3 Tahap (Lokal → VM Dev → VM Prod)

Berikut adalah siklus hidup lengkap bagaimana Anda menguji integrasi API dari laptop hingga tayang resmi di server produksi:

```
[TAHAP 1: Komputer Lokal]
Laragon / Docker Lokal  ───> https://api-dev.landakkab.go.id (Internet / Domain Uji)
     │
     │  git push origin development
     ▼
[TAHAP 2: VM Development]
Docker Container VM     ───> http://api-gateway:80 (Jaringan Docker api-net internal)
     │
     │  Pull Request (PR) ke main & Tag SemVer (v1.0.0)
     ▼
[TAHAP 3: VM Production]
Docker Container VM     ───> http://api-gateway:80 (Jaringan Docker api-net internal)
```

---

### TAHAP 1: Pengujian di Komputer Lokal Pengembang (Laptop / PC)

Developer **TIDAK PERLU** menginstal atau menyalakan container `api-gateway` dan `api-referensi` di laptop masing-masing (menghemat beban RAM dan CPU). Cukup manfaatkan server uji Pemkab Landak.

#### Pilihan A: Menggunakan Laragon / XAMPP Native (Tanpa Docker)
Jika Anda mengembangkan aplikasi secara native di Laragon:
1. Buka file `.env` aplikasi Anda di folder lokal (`src/.env`).
2. Masukkan URL domain gateway uji publik dan API Key Development:
   ```env
   LANDAK_API_GATEWAY_URL=https://api-dev.landakkab.go.id
   LANDAK_API_GATEWAY_KEY=kunci_dev_dari_admin_gitops
   ```
3. Pastikan laptop Anda terhubung ke internet / jaringan Pemkab Landak.
4. Buka aplikasi di browser (misal `http://nama-aplikasi.test`) $\to$ Pastikan dropdown OPD/Wilayah berhasil menampilkan data.

#### Pilihan B: Menggunakan Docker Compose Lokal di Komputer Developer
Jika Anda menguji aplikasi menggunakan Docker di laptop (Docker Desktop / WSL 2):
1. Buat Docker network `api-net` di laptop Anda (cukup dijalankan **1 kali saja** seumur hidup):
   * *Linux / macOS / WSL 2:* `docker network create api-net`
   * *Windows PowerShell:* `docker network create api-net`
2. Siapkan file `.env` di root proyek laptop (salin dari `.env.docker.example`):
   ```env
   LANDAK_API_GATEWAY_URL=https://api-dev.landakkab.go.id
   LANDAK_API_GATEWAY_KEY=kunci_dev_dari_admin_gitops
   ```
3. Nyalakan container lokal dengan file override build:
   ```bash
   docker compose -f compose.yaml -f compose.build.yaml up -d --build
   ```
4. Buka browser: `http://localhost:8081` $\to$ Cek log dengan `docker compose logs -f app` untuk memastikan data terambil tanpa error.

---

### TAHAP 2: Pengujian di Server VM Development (Server Uji Otomatis)

Setelah fitur teruji di komputer lokal, saatnya menerbitkan ke server pengujian bersama:

1. **Push Kode ke GitHub:**
   Pastikan file `.env` tidak ikut ter-commit, lalu push ke branch `development`:
   ```bash
   git add src/
   git commit -m "feat: integrasi dropdown unit kerja dari api gateway"
   git push origin development
   ```
2. **Otomasi Build & Deploy:**
   * GitHub Actions otomatis mem-build image `ghcr.io/diskominfo-landak/<nama-repo>:development`.
   * Server VM Development secara otomatis menarik image baru tersebut maksimal dalam 5 menit.
3. **Konfigurasi Server VM Development (Oleh GitOps Admin):**
   Pada server VM Dev (`/opt/apps/<nama-repo>/.env`), GitOps Administrator mengatur variabel mengarah ke container internal:
   ```env
   # Di VM Dev: Panggil gateway secara internal (sangat cepat, 0 ms latency, aman)
   LANDAK_API_GATEWAY_URL=http://api-gateway:80
   LANDAK_API_GATEWAY_KEY=kunci_dev_dari_admin_gitops
   ```
4. **Verifikasi Hasil:**
   Buka alamat subdomain uji: `https://<nama-repo>-dev.landakkab.go.id`. Fitur dropdown OPD Anda kini terhubung ke API Gateway internal VM.

---

### TAHAP 3: Peluncuran ke Server VM Production (Rilis Stabil Resmi)

Setelah aplikasi dinyatakan stabil dan siap digunakan oleh pengguna akhir / OPD:

1. **Developer Membuat Pull Request (PR):**
   * Di GitHub, buat PR dari branch `development` menuju branch `main`.
   * Beri judul jelas (misal: `Rilis Integrasi Master Data v1.0.0`).
   * **Catatan:** Jangan mengubah file `compose.yaml`!
2. **Review & Tagging oleh GitOps Administrator:**
   * GitOps Admin memeriksa perubahan kode dan melakukan *Merge PR*.
   * GitOps Admin menerbitkan Tag Rilis SemVer resmi di GitHub (misal: `v1.0.0`).
3. **Pemasangan di Server Produksi (Oleh Network Administrator):**
   * Network Admin memasang rilis terkontrol menggunakan skrip:
     ```bash
     cd /opt/apps/ops
     bash release.sh <nama-repo>=1.0.0
     ```
   * File `.env` di VM Production (`/opt/apps/<nama-repo>/.env`) menggunakan kredensial produksi resmi:
     ```env
     LANDAK_API_GATEWAY_URL=http://api-gateway:80
     LANDAK_API_GATEWAY_KEY=kunci_produksi_rahasia_landak
     ```

---

## 6. Ringkasan Endpoint & Struktur Respon

Base URL: `${LANDAK_API_GATEWAY_URL}`

### A. Endpoint Unit Kerja / Organisasi Perangkat Daerah (OPD)

| Method | Endpoint | Deskripsi | Parameter Query Populer |
|---|---|---|---|
| `GET` | `/api/v1/unit-kerja` | Daftar seluruh OPD aktif | `per_page=100`, `q=Kesehatan`, `tipe=DINAS`, `status=ACTIVE` |
| `GET` | `/api/v1/unit-kerja/tree` | Struktur hierarki pohon OPD | `parent_id=<uuid>` (kosong = root/pimpinan) |
| `GET` | `/api/v1/unit-kerja-tipe` | Daftar referensi tipe OPD | - |
| `GET` | `/api/v1/unit-kerja/{id}` | Detail satu OPD spesifik | `{id}` = UUID unit kerja |

**Contoh Payload Respon `/api/v1/unit-kerja`:**
```json
{
  "data": [
    {
      "id": "070b796e-b7f2-4b93-9366-d6ab4c435225",
      "kode_unit": "BKPSDM-LANDAK",
      "nama_unit": "BADAN KEPEGAWAIAN DAN PENGEMBANGAN SUMBER DAYA MANUSIA KABUPATEN LANDAK",
      "nama_pendek": "BKPSDM",
      "tipe": {
        "kode": "BADAN",
        "nama": "Badan"
      },
      "parent": {
        "id": "562d4b82-1625-40f5-9233-f450070edbaf",
        "kode_unit": "PEMKAB-LANDAK",
        "nama_unit": "PEMERINTAH KABUPATEN LANDAK"
      },
      "email": "bkpsdm@landakkab.go.id",
      "website": "https://bkpsdm.landakkab.go.id",
      "telepon": null,
      "logo_url": null,
      "status_unit": "AKTIF",
      "status": "ACTIVE"
    }
  ],
  "meta": {
    "current_page": 1,
    "total": 59
  }
}
```

### B. Endpoint Wilayah Administratif

| Method | Endpoint | Deskripsi |
|---|---|---|
| `GET` | `/api/v1/wilayah/provinsi` | Daftar seluruh provinsi Indonesia |
| `GET` | `/api/v1/wilayah/provinsi/{kode}/kabupaten` | Daftar kabupaten/kota (Kalbar = `61`) |
| `GET` | `/api/v1/wilayah/kabupaten/{kode}/kecamatan` | Daftar kecamatan (Kabupaten Landak = `6108`) |
| `GET` | `/api/v1/wilayah/kecamatan/{kode}/desa` | Daftar desa di kecamatan tertentu |

---

## 7. Contoh Implementasi Kodingan di Framework

### A. Implementasi di Laravel (10 / 11 / 12)

#### 1. Daftarkan di `config/services.php`:
```php
'gateway' => [
    'url' => env('LANDAK_API_GATEWAY_URL', 'http://api-gateway:80'),
    'key' => env('LANDAK_API_GATEWAY_KEY', ''),
],
```

#### 2. Buat Service Class `app/Services/LandakReferensiService.php`:
```php
<?php

namespace App\Services;

use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;

class LandakReferensiService
{
    protected string $baseUrl;
    protected string $apiKey;

    public function __construct()
    {
        $this->baseUrl = rtrim(config('services.gateway.url'), '/');
        $this->apiKey  = (string) config('services.gateway.key');
    }

    /**
     * Ambil seluruh Unit Kerja aktif (dengan Cache 24 Jam)
     */
    public function getUnitKerjas(bool $forceRefresh = false): array
    {
        $cacheKey = 'landak_master_unit_kerja';

        if ($forceRefresh) {
            Cache::forget($cacheKey);
        }

        return Cache::remember($cacheKey, now()->addDay(), function () {
            try {
                $response = Http::withHeaders([
                    'X-API-Key' => $this->apiKey,
                    'Accept'    => 'application/json',
                ])->timeout(5)->get("{$this->baseUrl}/api/v1/unit-kerja", [
                    'status'   => 'ACTIVE',
                    'per_page' => 100,
                ]);

                if ($response->successful()) {
                    return $response->json('data', []);
                }

                Log::error('Gagal mengambil data unit kerja dari gateway', [
                    'status' => $response->status(),
                    'body'   => $response->body(),
                ]);

                return [];
            } catch (\Throwable $e) {
                Log::error('Exception koneksi gateway: ' . $e->getMessage());
                return [];
            }
        });
    }

    /**
     * Ambil daftar kecamatan di Kabupaten Landak (Kode 6108)
     */
    public function getKecamatanLandak(): array
    {
        return Cache::remember('landak_master_kecamatan', now()->addWeek(), function () {
            try {
                $response = Http::withHeaders([
                    'X-API-Key' => $this->apiKey,
                    'Accept'    => 'application/json',
                ])->timeout(5)->get("{$this->baseUrl}/api/v1/wilayah/kabupaten/6108/kecamatan");

                return $response->successful() ? $response->json('data', []) : [];
            } catch (\Throwable $e) {
                Log::error('Exception wilayah kecamatan: ' . $e->getMessage());
                return [];
            }
        });
    }
}
```

#### 3. Contoh Pemakaian di Controller:
```php
<?php

namespace App\Http\Controllers;

use App\Services\LandakReferensiService;
use Illuminate\Http\Request;

class DokumenController extends Controller
{
    public function create(LandakReferensiService $referensi)
    {
        // Data diambil instan dari cache lokal aplikasi
        $daftarOpd = $referensi->getUnitKerjas();

        return view('dokumen.create', compact('daftarOpd'));
    }
}
```

---

### B. Implementasi di CodeIgniter 4

#### 1. Buat Library `app/Libraries/LandakReferensi.php`:
```php
<?php

namespace App\Libraries;

use Config\Services;

class LandakReferensi
{
    protected string $baseUrl;
    protected string $apiKey;

    public function __construct()
    {
        $this->baseUrl = rtrim((string) env('LANDAK_API_GATEWAY_URL', 'http://api-gateway:80'), '/');
        $this->apiKey  = (string) env('LANDAK_API_GATEWAY_KEY', '');
    }

    public function getUnitKerja(): array
    {
        $cache = Services::cache();
        $cacheKey = 'landak_unit_kerja';

        if ($data = $cache->get($cacheKey)) {
            return $data;
        }

        $client = Services::curlrequest([
            'base_uri' => $this->baseUrl,
            'timeout'  => 5,
            'headers'  => [
                'X-API-Key' => $this->apiKey,
                'Accept'    => 'application/json',
            ],
            'http_errors' => false,
        ]);

        try {
            $response = $client->get('/api/v1/unit-kerja?status=ACTIVE&per_page=100');
            if ($response->getStatusCode() === 200) {
                $json = json_decode($response->getBody(), true);
                $hasil = $json['data'] ?? [];
                
                // Simpan cache selama 24 jam (86400 detik)
                $cache->save($cacheKey, $hasil, 86400);
                return $hasil;
            }
        } catch (\Exception $e) {
            log_message('error', 'Gagal memanggil Landak API Gateway: ' . $e->getMessage());
        }

        return [];
    }
}
```

---

## 8. Hal yang Wajib & Dilarang (Do's and Don'ts)

| Kategori | Wajib Dilakukan (Do) | Dilarang Keras (Don't) |
|---|---|---|
| **Penyimpanan Kunci** | Simpan di file `.env` server dan lokal. | ❌ Jangan men-commit API Key ke repositori Git / GitHub. |
| **Pola Konsumsi** | Gunakan mekanisme **Caching** (Cache 1 hari s/d 1 minggu). | ❌ Jangan menembak endpoint API di setiap kali user me-refresh halaman. |
| **Penanganan Error** | Selalu bungkus pemanggilan dalam blok `try-catch` dengan fallback data kosong jika jaringan timeout. | ❌ Jangan biarkan halaman web pengguna crash/error 500 saat gateway sedang proses update/restart. |
| **ID Relasi** | Simpan nilai kolom `id` (UUID) atau `kode_unit` ke tabel database aplikasi Anda sebagai foreign key referensi. | ❌ Jangan menyimpan hardcode teks nama dinas karena nama dinas dapat mengalami penyesuaian ejaan. |
