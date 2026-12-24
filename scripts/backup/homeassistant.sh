#!/bin/bash
set -euo pipefail

CT_ID=103
HA_BACKUPS="/root/docker/appdata/homeassistant/config/backups"
DST="/mnt/backups/app-data/homeassistant"
RETENTION_DAYS=1
SETTLE_MINUTES=3
MAX_AGE_MINUTES=1800 # 30 uur: ouder betekent dat Home Assistant geen backup meer maakt

source /etc/default/backup-scripts
HC_URL="${HC_HOMEASSISTANT:-}"

hc_ping() {
    local suffix="${1:-}"
    [[ -z "$HC_URL" ]] && return 0
    curl -fsS --retry 3 "${HC_URL}${suffix}" > /dev/null 2>&1 || true
}

fail() {
    logger -p user.err -t backup-homeassistant "ERROR: $*"
    hc_ping "/fail"
    exit 1
}

hc_ping "/start"

# Home Assistant schrijft minuten lang aan een backup. Neem daarom de nieuwste die al
# SETTLE_MINUTES niet meer verandert, kopieer naar een tijdelijke naam en controleer of de
# kopie tot het einde leesbaar is. Pas daarna krijgt hij zijn echte naam en gaan oude weg.
FILENAME=$(pct exec "$CT_ID" -- bash -s -- "$HA_BACKUPS" "$DST" "$RETENTION_DAYS" "$SETTLE_MINUTES" "$MAX_AGE_MINUTES" <<'EOF'
set -euo pipefail
src=$1 dst=$2 retention=$3 settle=$4 max_age=$5

latest=$(find "$src" -maxdepth 1 -type f -name '*.tar' -mmin "+$settle" -mmin "-$max_age" -printf '%T@ %f\n' \
    | sort -n | tail -n 1 | cut -d' ' -f2-)
if [[ -z "$latest" ]]; then
    echo "geen voltooide HA backup van de laatste $((max_age / 60)) uur in $src" >&2
    exit 1
fi

mkdir -p "$dst"
part="$dst/.$latest.part"
trap 'rm -f "$part"' EXIT
cp "$src/$latest" "$part"
tar -tf "$part" > /dev/null
mv "$part" "$dst/$latest"
find "$dst" -name '*.tar' -mtime "+$retention" -delete
echo "$latest"
EOF
) || fail "Kopiëren of controleren van de HA backup mislukt"

hc_ping
logger -t backup-homeassistant "Home Assistant backup completed: $FILENAME"
