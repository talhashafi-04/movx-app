#!/bin/sh
# Nightly backup: database dump plus the frames. Run from this folder, e.g. from cron:
#   0 3 * * * cd /opt/movx/deploy && ./backup.sh /opt/movx/backups
set -eu
out=${1:-./backups}
stamp=$(date +%Y%m%d-%H%M%S)
mkdir -p "$out"
docker compose exec -T db pg_dump -U movx -Fc movx > "$out/movx-db-$stamp.dump"
docker compose exec -T api tar -C /data -czf - media > "$out/movx-media-$stamp.tar.gz"
# Keep two weeks.
find "$out" -name 'movx-*' -mtime +14 -delete
echo "backup written to $out ($stamp)"
