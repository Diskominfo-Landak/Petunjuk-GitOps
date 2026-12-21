#!/bin/bash
# ==============================================================================
# update-prod.sh: Penarik Image Otomatis untuk VM PRODUCTION
# ==============================================================================
# Dijalankan secara berkala oleh cron (misal tiap 5 menit) di VM Production.
# Menarik commit branch `main` dan image `:main` dari ghcr.io untuk proyek
# yang terdaftar, melakukan backup DB otomatis sebelum update, memeriksa
# kesehatan (healthcheck), dan auto-rollback jika gagal.
#
# Pasang di crontab VM Production:
# */5 * * * * /bin/bash /opt/apps/ops/update-prod.sh
# ==============================================================================

set -u
unset IMAGE_TAG

APPS_DIR="${APPS_DIR:-/opt/apps}"
BACKUP_DIR="${BACKUP_DIR:-/opt/backups/pre-release}"
LOGFILE="${LOGFILE:-$APPS_DIR/update-prod.log}"
LOCKFILE="${LOCKFILE:-/tmp/api-update-prod.lock}"
HEALTH_TRIES="${HEALTH_TRIES:-36}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-5}"

log() {
  echo "$(date '+%F %T') $*" >> "$LOGFILE"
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

backup_db() {
  local name="$1"
  local db_cid
  db_cid=$(docker compose ps -q db 2>/dev/null | head -n1)
  [ -n "$db_cid" ] || return 0

  mkdir -p "$BACKUP_DIR"
  local outfile="$BACKUP_DIR/${name}_$(date +%F_%H%M%S).sql.gz"
  if docker compose exec -T db sh -c 'mysqldump -u root -p"$MYSQL_ROOT_PASSWORD" --single-transaction "$MYSQL_DATABASE"' 2>/dev/null | gzip > "${outfile}.part"; then
    mv "${outfile}.part" "$outfile"
    log "BACKUP ($name): tersimpan di $outfile"
    # Simpan 10 backup pre-release terbaru per aplikasi
    ls -1t "$BACKUP_DIR/${name}_"*.sql.gz 2>/dev/null | tail -n +11 | xargs -r rm -f
    return 0
  else
    rm -f "${outfile}.part"
    log "GAGAL ($name): backup database sebelum update gagal. Update dibatalkan."
    return 1
  fi
}

# $1 = nama folder di /opt/apps, $2 = nama service utama, $3 = URL healthcheck
update_project() {
  local name="$1"
  local svc="$2"
  local health_url="$3"
  local dir="$APPS_DIR/$name"
  local fail_marker="/tmp/update-prod-failed-$name"

  if [ ! -d "$dir" ]; then
    log "LEWAT: Folder $dir tidak ditemukan."
    return 0
  fi

  cd "$dir" || return 1

  local old_commit old_cid old_img_id img_ref
  old_commit=$(git rev-parse HEAD 2>/dev/null || echo "")
  old_cid=$(docker compose ps -q "$svc" 2>/dev/null | head -n1)
  old_img_id=""
  if [ -n "$old_cid" ]; then
    old_img_id=$(docker inspect -f '{{.Image}}' "$old_cid" 2>/dev/null || echo "")
  fi
  img_ref=$(docker compose config --images "$svc" 2>/dev/null | head -n1 || echo "")

  if ! git fetch origin main --quiet 2>/dev/null; then
    log "PERINGATAN ($name): git fetch origin main gagal."
    return 1
  fi

  local remote_commit
  remote_commit=$(git rev-parse origin/main 2>/dev/null || echo "")

  # Cegah loop rollback berulang jika commit gagal yang sama masih di origin/main
  if [ -f "$fail_marker" ] && [ "$(cat "$fail_marker" 2>/dev/null)" = "$remote_commit" ]; then
    return 0
  fi

  if ! git pull --ff-only origin main >/dev/null 2>&1; then
    log "GAGAL ($name): git pull --ff-only origin main gagal."
    return 1
  fi

  if ! docker compose pull "$svc" >/dev/null 2>&1; then
    log "GAGAL ($name): docker compose pull $svc gagal."
    return 1
  fi

  local new_commit new_img_id
  new_commit=$(git rev-parse HEAD 2>/dev/null || echo "")
  new_img_id=""
  if [ -n "$img_ref" ]; then
    new_img_id=$(docker image inspect -f '{{.Id}}' "$img_ref" 2>/dev/null || echo "")
  fi

  if [ "$new_commit" = "$old_commit" ] && [ "$new_img_id" = "$old_img_id" ] && [ -n "$old_cid" ]; then
    return 0
  fi

  log "UPDATE ($name): perubahan terdeteksi ($old_commit -> $new_commit). Memulai backup & deploy..."

  if ! backup_db "$name"; then
    git reset --hard "$old_commit" >/dev/null 2>&1
    return 1
  fi

  if ! docker compose up -d --remove-orphans >/dev/null 2>&1; then
    log "GAGAL ($name): docker compose up -d gagal. Mencoba rollback..."
    rollback_one "$name" "$old_commit" "$old_img_id" "$img_ref" "$remote_commit" "$fail_marker"
    return 1
  fi

  if healthy "$health_url"; then
    rm -f "$fail_marker"
    log "SUKSES ($name): rilis main ($new_commit) aktif dan sehat ($health_url)."
    return 0
  fi

  log "GAGAL ($name): healthcheck ($health_url) gagal. Memulai auto-rollback..."
  rollback_one "$name" "$old_commit" "$old_img_id" "$img_ref" "$remote_commit" "$fail_marker"
  return 1
}

rollback_one() {
  local name="$1" old_commit="$2" old_img_id="$3" img_ref="$4" failed_commit="$5" fail_marker="$6"
  echo "$failed_commit" > "$fail_marker"
  [ -n "$old_commit" ] && git reset --hard "$old_commit" >/dev/null 2>&1
  if [ -n "$old_img_id" ] && [ -n "$img_ref" ]; then
    docker tag "$old_img_id" "$img_ref" >/dev/null 2>&1
  fi
  docker compose up -d --remove-orphans >/dev/null 2>&1
  log "ROLLBACK ($name): dikembalikan ke commit $old_commit. Menunggu perbaikan PR di branch main."
}

main() {
  local fail=0

  exec 9>"$LOCKFILE"
  flock -n 9 || exit 0

  # ----------------------------------------------------------------------------
  # DAFTAR PROYEK PRODUCTION:
  # Format: update_project <folder-di-opt-apps> <service-utama> <health-url>
  # ----------------------------------------------------------------------------
  # update_project api-referensi app http://127.0.0.1:8080/up || fail=1
  # update_project api-gateway gateway http://127.0.0.1:8080/healthz || fail=1
  # update_project finda app http://127.0.0.1:7010/up || fail=1

  # Bersihkan image usang hanya jika semua proyek sehat (agar image rollback tetap ada saat gagal)
  if [ "$fail" -eq 0 ]; then
    docker image prune -f >/dev/null 2>&1
  fi

  if [ -f "$LOGFILE" ]; then
    tail -n 1000 "$LOGFILE" > "$LOGFILE.tmp" && mv "$LOGFILE.tmp" "$LOGFILE"
  fi

  exit "$fail"
}

main "$@"
exit 0
