# Standar Operasional Prosedur (SOP) GitOps Pemkab Landak

Dokumen ini memuat standar penamaan, pengelolaan branch, alur rilis otomatis berbasis branch `main`, serta kebijakan pengelolaan kredensial/rahasia di lingkungan Diskominfo Kabupaten Landak. Dokumen ini dapat diadaptasi sebagai lampiran teknis Keputusan Bupati (KepBup) atau SOP Layanan SPBE.

---

## 1. Kebijakan Repositori & Penamaan Subdomain

Sesuai dengan *Juknis Pedoman Pembangunan dan Pengembangan Aplikasi Pemkab Landak*:

1. **Organisasi GitHub Terpusat**: Seluruh repositori resmi wajib berada di bawah organisasi GitHub resmi Diskominfo Landak (`github.com/diskominfo-landak`).
2. **Standar Penamaan Repositori**: 
   - Wajib menggunakan huruf kecil dan tanda hubung (`-`).
   - **Nama repositori diselaraskan langsung dengan nama subdomain produksi aplikasi**.
   - *Contoh*: Jika aplikasi beralamat di `https://simpeg.landakkab.go.id`, maka nama repositorinya wajib **`simpeg`** (atau `simpeg-app`).
3. **Pemberian Domain Lingkungan Uji (Development)**:
   - GitOps Administrator / Network Administrator secara otomatis akan menetapkan domain development dengan format:
     `https://<nama-subdomain>-dev.landakkab.go.id` (contoh: `https://simpeg-dev.landakkab.go.id`).
4. **Nama Image Container (GHCR)**:
   - Format: `ghcr.io/diskominfo-landak/<nama-repo>:<tag>`

---

## 2. Kebijakan Percabangan (Branching Strategy) & Inisialisasi Repositori

### A. Prosedur Inisialisasi Repositori oleh GitOps Administrator:
Sebelum repositori diserahkan kepada programmer/developer:
1. **Pembuatan Repositori**: Buat repositori baru di bawah organisasi `github.com/diskominfo-landak/<nama-repo>`.
2. **Baseline Awal (`main`)**: Masukkan berkas template GitOps awal ke branch **`main`**.
3. **Pencabangan (`development`)**: Buat branch **`development`** dari branch `main`.
4. **Proteksi & Default Branch**:
   - **Jika Repositori Public**: Pasang *Branch Protection Rule* pada branch `main` (centang *Require a pull request before merging* dan *Require status checks to pass*).
   - **Jika Repositori Private (Tier GitHub Free)**: Masuk ke menu **Settings** $\to$ **General** $\to$ **Default branch** $\to$ ubah Default Branch dari `main` menjadi **`development`**. Dengan cara ini, saat developer melakukan `git clone`, laptop mereka otomatis mengarah ke `development` dan meminimalkan salah dorong ke `main`.
5. **Undang Developer**: Masukkan akun GitHub developer ke repositori dengan hak akses **Write**, lalu serahkan URL repositori.

### B. Dua Cabang Utama Sistem GitOps:

1. **`development` (Lingkungan Uji / Development)**:
   - Cabang integrasi aktif harian bagi pengembang.
   - Seluruh pekerjaan harian, penambahan fitur, dan perbaikan bug **hanya di-push ke cabang ini**.
   - Setiap `git push` ke cabang ini otomatis memicu build container di GitHub Actions dan mengunggah image dengan tag `development` serta tag hash singkat (`sha-xxxxxxx`).
   - VM Development menarik image ini secara otomatis melalui cron tiap 5 menit.
2. **`main` (Lingkungan Produksi / Stable)**:
   - Cabang kode sumber yang stabil dan siap rilis ke masyarakat.
   - **DILARANG KERAS melakukan push langsung ke `main`**. Penggabungan kode ke `main` **hanya boleh dilakukan melalui Pull Request (PR)** oleh GitOps Administrator setelah pengujian di VM development dinyatakan tuntas.
   - Setiap merge PR ke `main` otomatis memicu GitHub Actions mem-build dan mengunggah image container bertag `main` (dan `sha-<commit>`) ke `ghcr.io`.
   - VM Production menarik pembaruan dari branch `main` dan image `:main` secara otomatis melalui `ops/update-prod.sh` (cron 5 menit), lengkap dengan backup DB pre-release, healthcheck, dan auto-rollback.

---

## 3. Kebijakan Keamanan Kredensial & Secrets

1. **Larangan Menanam Rahasia di Image**:
   - Dilarang keras menggunakan `--build-arg` untuk menanam password database, API key, atau token ke dalam image Docker.
2. **Penyimpanan Kredensial di Server**:
   - Seluruh rahasia runtime wajib disimpan dalam file `.env` di server target (`/opt/apps/<proyek>/.env`).
   - Hak akses file `.env` diatur secara ketat (`chmod 600 .env`) dan dimiliki oleh pengguna non-root/administrator.
3. **Penyimpanan Token CI/CD**:
   - Runner GitHub Actions hanya menggunakan token bawaan `${{ secrets.GITHUB_TOKEN }}` untuk otentikasi ke GitHub Container Registry (`ghcr.io`). Tidak diperlukan token eksternal.

---

## 4. Matriks Tanggung Jawab (RACI)

Tatanan tata kelola GitOps Pemkab Landak dibagi ke dalam **3 Peran Utama**:
1. **Developer (Pengembang Aplikasi)**
2. **GitOps Administrator (Pengelola Repositori GitHub & VM Development)**
3. **Network Administrator (Pengelola Infrastruktur Jaringan, Server Fisik, & VM Production)**

### Definisi Tingkat Peran (RACI):
- **Responsible (R)**: Pihak yang bertugas mengeksekusi dan menyelesaikan pekerjaan teknis secara langsung.
- **Accountable (A)**: Pihak yang memegang tanggung jawab akhir, berhak mengambil keputusan/persetujuan (*approval*), dan memastikan pekerjaan tuntas. Hanya ada 1 pihak Accountable per aktivitas.
- **Consulted (C)**: Pihak yang dimintai masukan, pendapat, atau koordinasi dua arah sebelum keputusan/tindakan diambil.
- **Informed (I)**: Pihak yang mendapatkan pemberitahuan atau laporan satu arah mengenai progres atau hasil pekerjaan.

### Matriks Aktivitas:

| Aktivitas | Developer | GitOps Administrator | Network Administrator |
|---|---|---|---|
| Penulisan Kode, Migrasi DB, & Unit Test | **R**esponsible | **A**ccountable | **I**nformed |
| Pembuatan Repositori & Template | **C**onsulted | **R**esponsible / **A**ccountable | **I**nformed |
| Inisialisasi Aplikasi di VM Dev (`.env`, port, cron) | **I**nformed | **R**esponsible / **A**ccountable | **C**onsulted |
| Review & Merge PR ke Branch `main` (Auto-Publish) | **R**esponsible | **A**ccountable | **I**nformed |
| Penyediaan VM, Firewall, & Reverse Proxy SSL Awal | **I**nformed | **C**onsulted | **R**esponsible / **A**ccountable |
| Pemeliharaan Cron Auto-Update & Rollback Produksi | **I**nformed | **R**esponsible / **A**ccountable | **I**nformed |
| Pemantauan Log, Resource, & Backup Server | **C**onsulted | **C**onsulted | **R**esponsible / **A**ccountable |

### Rujukan Panduan Praktis Developer:
- Bagi **Developer**: Ikuti tutorial lengkap pembuatan aplikasi, pengujian lokal, dan Git remote di [`docs/02-panduan-developer.md`](02-panduan-developer.md).
