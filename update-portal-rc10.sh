#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
CTID=146
IP=192.168.0.230
HOST=esplundia.local
OLD=913ec21d4953110949888cb04e6b654b42e44f51ab729b926a5ef718d4f7edd8
NEW=dc319997db51193d1cbf3a215112e65cb2a5cd31043943aa762997cc4ba51dc8
URL=https://raw.githubusercontent.com/tuffysan/esplundia-ai-downloads/02af36e72f0d1a924b31618d142c89307d10e9d9/portal-index-rc10.html
[[ $EUID -eq 0 ]] || { echo "Kör som root på Proxmox."; exit 1; }
[[ "$(pct status "$CTID")" == 'status: running' ]] || { echo 'CT 146 är inte igång.'; exit 1; }
pct config "$CTID" | grep -Eq '(^net0:.*ip=192\.168\.0\.230/24([, ]|$))' || { echo 'CT 146 har inte förväntad IP.'; exit 1; }
work=$(mktemp -d)
remote=''
cleanup() { rm -f -- "$work/index.html"; rmdir -- "$work"; if [[ -n "$remote" ]]; then pct exec "$CTID" -- rm -f -- "$remote" >/dev/null 2>&1 || true; fi; }
trap cleanup EXIT
curl -fsSL --retry 2 -o "$work/index.html" "$URL"
printf '%s  %s\n' "$NEW" "$work/index.html" | sha256sum -c -
remote=$(pct exec "$CTID" -- mktemp /var/tmp/esplundia-index.XXXXXX)
[[ "$remote" == /var/tmp/esplundia-index.* ]] || { echo 'Oväntad temporär sökväg'; exit 1; }
pct push "$CTID" "$work/index.html" "$remote"
pct exec "$CTID" -- bash -s -- "$remote" "$OLD" "$NEW" "$HOST" <<'CT'
set -Eeuo pipefail
umask 077
src=$1; old=$2; new=$3; host=$4
root=/srv/esplundia-portal
index=$root/index.html
[[ -f "$index" && ! -L "$index" && -d "$root/downloads" ]] || { echo 'Förväntad RC10-portal saknas.'; exit 1; }
printf '%s  %s\n' "$new" "$src" | sha256sum -c -
(cd "$root/downloads"; sha256sum -c SHA256SUMS.txt)
before=$(sha256sum "$index" | cut -d' ' -f1)
if [[ "$before" != "$old" && "$before" != "$new" ]]; then
  echo 'Startsidan har andra ändringar. Inget skrivs över.'; exit 1
fi
nginx -t
systemctl is-active --quiet nginx
verify() {
  local actual
  actual=$(curl -fsS --cacert /etc/esplundia-portal/tls/ca.crt --resolve "$host:443:127.0.0.1" "https://$host/" | sha256sum | cut -d' ' -f1)
  [[ "$actual" == "$new" ]] && (cd "$root/downloads"; sha256sum -c SHA256SUMS.txt)
}
if [[ "$before" == "$new" ]]; then verify; echo 'Portalen är redan uppdaterad.'; exit 0; fi
backup=$(mktemp /root/esplundia-index-rc10-backup.XXXXXX.html)
cp -p -- "$index" "$backup"
stage=$(mktemp "$root/.index-update.XXXXXX")
changed=0
rollback() {
  rc=$?
  trap - EXIT
  if [[ "$rc" -ne 0 && "$changed" == 1 ]]; then
    install -m 0644 -- "$backup" "$stage" && mv -fT -- "$stage" "$index"
    echo "Verifieringen misslyckades; återställning försökt från $backup."
  fi
  rm -f -- "$stage"
  exit "$rc"
}
trap rollback EXIT
install -m 0644 -- "$src" "$stage"
changed=1
mv -fT -- "$stage" "$index"
verify
changed=0
echo "KLART. Säkerhetskopia: $backup"
CT
echo "Öppna https://$IP/ och välj Servervyer."
