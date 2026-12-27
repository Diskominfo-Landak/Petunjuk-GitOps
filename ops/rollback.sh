#!/bin/bash
# ==============================================================================
# rollback.sh: Rollback Manual Darurat untuk VM PRODUCTION
# ==============================================================================
# Mengembalikan container service di VM Production ke image SHA tertentu
# dari ghcr.io, lalu menulis fail marker yang sama dengan update-prod.sh
# (/tmp/update-prod-failed-<app>) agar cron menahan deploy sampai ada commit
# atau PR perbaikan baru di branch `main`.
#
# Database TIDAK di-restore otomatis. Di akhir skrip, daftar backup pre-release
# terbaru dan perintah restore siap salin akan ditampilkan.
#
# Contoh pemakaian:
#   bash /opt/apps/ops/rollback.sh finda app a1b2c3d http://127.0.0.1:7010/up
#   bash /opt/apps/ops/rollback.sh api-referensi app sha-a1b2c3d
# ==============================================================================

set -u
unset IMAGE_TAG

APPS_DIR="${APPS_DIR:-/opt/apps}"
BACKUP_DIR="${BACKUP_DIR:-/opt/backups/pre-release}"
LOGFILE="${LOGFILE:-$APPS_DIR/update-prod.log}"
HEALTH_TRIES="${HEALTH_TRIES:-36}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-5}"

usage() {
  echo "Pemakaian: bash rollback.sh <folder-di-opt-apps> <service-utama> <sha-commit> [health-url]"
  echo "Contoh:    bash rollback.sh finda app a1b2c3d http://127.0.0.1:7010/up"
  exit 2
}

[ "$#" -ge 3 ] || usage

NAME="$1"
SVC="$2"
RAW_SHA="$3"
HEALTH_URL="${4:-}"

DIR="$APPS_DIR/$NAME"
FAIL_MARKER="/tmp/update-prod-failed-$NAME"

log() {
  local line
  line="$(date '+%F %T') $*"
  echo "$line"
  [ -d "$(dirname "$LOGFILE")" ] && echo "$line" >> "$LOGFILE"
}

healthy() {
  local url="$1"
  local i=0
  while [ "$i" -lt "$HEALTH_TRIES" ]; do
    if curl -fsS -o /dev/null "$url" 2>/dev/null; then
      return 0
    fi
    i=$((i + 1))
    sleep "$HEALTH_INTERVAL"
  done
  return 1
}

print_backup_hint() {
  echo ""
  echo "--- Backup Database Pre-Release Terbaru ($NAME) ---"
  if ls -1t "$BACKUP_DIR/${NAME}_"*.sql.gz >/dev/null 2>&1; then
    ls -1t "$BACKUP_DIR/${NAME}_"*.sql.gz | head -n 5
    local latest
    latest=$(ls -1t "$BACKUP_DIR/${NAME}_"*.sql.gz | head -n 1)
    echo ""
    echo "Database TIDAK di-restore otomatis. Jika skema DB perlu dikembalikan, jalankan manual:"
    echo "  cd $DIR"
    echo "  gunzip -c $latest | docker compose exec -T db sh -c 'mysql -u root -p\"\$MYSQL_ROOT_PASSWORD\" \"\$MYSQL_DATABASE\"'"
  else
    echo "Belum ada file backup pre-release di $BACKUP_DIR untuk $NAME."
  fi
}

# Validasi dan normalisasi SHA ke format tag ci.yml (sha-<7char>)
CLEAN_SHA="${RAW_SHA#sha-}"
CLEAN_SHA="$(echo "$CLEAN_SHA" | tr '[:upper:]' '[:lower:]')"
if ! echo "$CLEAN_SHA" | grep -qE '^[0-9a-f]{7,40}$'; then
  echo "GAGAL: SHA tidak valid: '$RAW_SHA'. Gunakan 7-40 karakter heksadesimal (contoh: a1b2c3d atau sha-a1b2c3d)."
  exit 2
fi
TARGET_TAG="sha-${CLEAN_SHA:0:7}"

if [ ! -d "$DIR" ]; then
  echo "GAGAL: Folder $DIR tidak ditemukan."
  exit 1
fi

cd "$DIR" || exit 1

IMG_REF=$(docker compose config --images "$SVC" 2>/dev/null | head -n1 || echo "")
if [ -z "$IMG_REF" ]; then
  echo "GAGAL: Tidak bisa membaca referensi image untuk service '$SVC' di $DIR."
  exit 1
fi

# Pisahkan nama image tanpa tag (aman untuk registry dengan port)
IMG_REPO="${IMG_REF%:*}"
TARGET_IMG="${IMG_REPO}:${TARGET_TAG}"

# Ambil commit origin/main saat ini untuk fail marker (menahan cron update-prod.sh)
git fetch origin main --quiet 2>/dev/null || true
REMOTE_COMMIT=$(git rev-parse origin/main 2>/dev/null || git rev-parse HEAD 2>/dev/null || echo "")

log "ROLLBACK-MANUAL ($NAME): menarik image target $TARGET_IMG ..."
if ! docker pull "$TARGET_IMG"; then
  echo "GAGAL: Image $TARGET_IMG tidak bisa ditarik dari ghcr.io."
  echo "Pastikan tag $TARGET_TAG ada di ghcr.io dan VM sudah login (docker login ghcr.io)."
  exit 1
fi

# Simpan fail marker lebih dulu agar cron tidak menimpa saat proses berlangsung
if [ -n "$REMOTE_COMMIT" ]; then
  echo "$REMOTE_COMMIT" > "$FAIL_MARKER"
  log "ROLLBACK-MANUAL ($NAME): fail marker diset ke $REMOTE_COMMIT ($FAIL_MARKER)."
fi

# Tag image target ke tag aktif di compose (misal :main) lalu nyalakan ulang service
if ! docker tag "$TARGET_IMG" "$IMG_REF"; then
  log "GAGAL ($NAME): docker tag $TARGET_IMG $IMG_REF gagal."
  exit 1
fi

if ! docker compose up -d --remove-orphans "$SVC"; then
  log "GAGAL ($NAME): docker compose up -d $SVC gagal."
  exit 1
fi

if [ -n "$HEALTH_URL" ]; then
  log "ROLLBACK-MANUAL ($NAME): memeriksa kesehatan $HEALTH_URL ..."
  if healthy "$HEALTH_URL"; then
    log "SUKSES ($NAME): rollback manual ke $TARGET_TAG aktif dan sehat ($HEALTH_URL)."
  else
    log "PERINGATAN ($NAME): rollback ke $TARGET_TAG selesai, tetapi healthcheck ($HEALTH_URL) gagal. Periksa log: docker compose logs -f --tail=100 $SVC"
    print_backup_hint
    exit 1
  fi
else
  log "SUKSES ($NAME): rollback manual ke $TARGET_TAG selesai (tanpa URL healthcheck)."
fi

echo ""
echo "Penting:"
echo "- Cron update-prod.sh menahan deploy commit $REMOTE_COMMIT sampai ada PR/commit baru di branch main."
echo "- Segera buat PR 'git revert' ke branch main agar kode sumber sinkron dengan image $TARGET_TAG."
print_backup_hint
exit 0
