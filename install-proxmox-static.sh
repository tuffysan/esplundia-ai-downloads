#!/usr/bin/env bash
# Esplundia AI RC10 portal: fixed IPv4 selection on a user-reserved LAN range.
set -Eeuo pipefail
umask 077
[[ $EUID -eq 0 ]] || { echo 'Kör som root på Proxmox.' >&2; exit 1; }
for cmd in pvesh pvesm pct ip python3 curl tar sha256sum arping; do
  command -v "$cmd" >/dev/null || { echo "Saknar $cmd. För arping: apt-get install iputils-arping" >&2; exit 1; }
done
arping -V 2>&1 | grep -qi iputils || { echo 'Installera iputils-arping (inte arping från annat paket).' >&2; exit 1; }
BRIDGE=vmbr0
STORAGE=esplundia-local
CTID=146
HOST=esplundia.local
pvesm status --content rootdir | awk -v s="$STORAGE" '$1==s && $3=="active" && $6>=2097152 {f=1} END{exit !f}' || { echo "Lagringen $STORAGE saknas eller har mindre än 2 GiB ledigt." >&2; exit 1; }
CLUSTER=$(pvesh get /cluster/resources --type vm --output-format json)
OCCUPIED=$(python3 -c 'import json,sys; print("yes" if any(str(x.get("vmid"))==sys.argv[1] for x in json.load(sys.stdin)) else "no")' "$CTID" <<< "$CLUSTER")
if [[ "$OCCUPIED" == yes ]]; then
  echo "CT/VM $CTID finns redan. Inget ändras."; exit 1
fi
# Fail closed on ambiguous host network; never assume a /24 or router address.
NETINFO=$(python3 - "$BRIDGE" <<'PY'
import ipaddress,json,subprocess,sys
b=sys.argv[1]
def ip(*args): return json.loads(subprocess.check_output(['ip','-j','-4',*args]))
a=[ipaddress.IPv4Interface(f'{x["local"]}/{x["prefixlen"]}') for d in ip('addr','show','dev',b) for x in d.get('addr_info',[]) if x.get('scope')=='global']
g={r['gateway'] for r in ip('route','show','default','dev',b) if 'gateway' in r}
if len(a)!=1 or len(g)!=1: sys.exit('Kan inte entydigt avgöra IPv4 och gateway för vmbr0.')
i=a[0]; gw=ipaddress.IPv4Address(g.pop())
if gw not in i.network or i.network.prefixlen>30: sys.exit('Gateway/prefix passar inte bryggans nät.')
print(i.network,i.ip,gw)
PY
)
read -r NETWORK HOSTIP GATEWAY <<< "$NETINFO"
echo "LAN: $NETWORK | Proxmox: $HOSTIP | Gateway: $GATEWAY"
echo 'Ange ett intervall som du har undantagit från routerns DHCP-pool och som inte är reserverat för andra enheter.'
echo 'ARP kan hitta aktiva konflikter men inte avstängda enheter eller framtida DHCP-leasing.'
read -r -p 'Första IP i det reserverade intervallet: ' FIRST </dev/tty
read -r -p "Sista IP [$FIRST]: " LAST </dev/tty
LAST=${LAST:-$FIRST}
read -r -p 'Skriv RESERVERAT för att bekräfta att intervallet är tillgängligt för statiska IP: ' CONFIRM </dev/tty
[[ $CONFIRM == RESERVERAT ]] || { echo 'Avbrutet.'; exit 1; }
IP_MODE=$(python3 - "$BRIDGE" "$NETWORK" "$HOSTIP" "$GATEWAY" "$FIRST" "$LAST" <<'PY'
import glob,ipaddress,json,re,subprocess,sys
b,network,host,gw,first,last=sys.argv[1:]
n=ipaddress.IPv4Network(network); a=ipaddress.IPv4Address(first); z=ipaddress.IPv4Address(last)
if a not in n or z not in n or a>z or int(z)-int(a)>255:
    sys.exit('Ogiltigt intervall; ange högst 256 adresser i LAN.')
used={host,gw,str(n.network_address),str(n.broadcast_address)}
for p in glob.glob('/etc/pve/nodes/*/lxc/*.conf')+glob.glob('/etc/pve/nodes/*/qemu-server/*.conf'):
    with open(p) as f:
        for line in f:
            if re.match(r'^(net\d+|ipconfig\d+):',line):
                used.update(re.findall(r'(?:^|[\s,])ip=(\d+\.\d+\.\d+\.\d+)(?:/|,|\s|$)',line))
for d in json.loads(subprocess.check_output(['ip','-j','-4','addr','show'])):
    used.update(x['local'] for x in d.get('addr_info',[]) if 'local' in x)
for x in json.loads(subprocess.check_output(['ip','-j','-4','neigh','show','dev',b])):
    if x.get('lladdr'): used.add(x['dst'])
for k in range(int(a),int(z)+1):
    ip=str(ipaddress.IPv4Address(k))
    if ip in used: continue
    print('Kontrollerar '+ip+' ...',file=sys.stderr)
    r=subprocess.run(['arping','-D','-I',b,'-c','3','-w','4',ip],capture_output=True,text=True)
    if r.returncode==0:
        print(f'{ip}/{n.prefixlen}'); break
    if r.returncode!=1:
        sys.exit('ARP-kontroll misslyckades: '+r.stderr)
else: sys.exit('Ingen ledig kandidat i intervallet.')
PY
)
echo "Föreslagen fast IP: $IP_MODE, gateway $GATEWAY"
echo "Plan: CT $CTID, $STORAGE, 2 GiB, DNS $HOST, publik nedladdningsportal."
echo 'Inga DNS- eller routerinställningar ändras.'
read -r -p "Skriv SKAPA-$CTID för att godkänna den publika portalen på denna IP: " APPROVAL </dev/tty
[[ $APPROVAL == "SKAPA-$CTID" ]] || { echo 'Avbrutet.'; exit 1; }
WORK=$(mktemp -d /root/esplundia-static.XXXXXX)
cd "$WORK"
FILE=Esplundia-AI-Proxmox-Portal-RC10.tar.gz
curl -fsSL --retry 2 -o "$FILE" "https://raw.githubusercontent.com/tuffysan/esplundia-ai-downloads/4564cb8cf3a8cbb88abe90ca96dd7e4f3f6cc999/$FILE"
echo "ec6585a7c364ec68b51021339e85aaf4989bea59d1b9ff9aaa4f09ed23de4165  $FILE" | sha256sum -c -
tar -xzf "$FILE"
cd Esplundia-AI-Proxmox-Portal
# Verify the original RC10 payload first; patch only the staged installer disk size.
bash install-proxmox.sh --check
python3 - <<'DISKPATCH'
from pathlib import Path
import hashlib
p=Path('install-proxmox.sh')
m=Path('SHA256SUMS')
old=p.read_bytes()
oldhash=hashlib.sha256(old).hexdigest()
expected='f01976441f0aee3d19706834683181d98e24e2b0a4c2a96996a450ca8a3cd74a'
if oldhash!=expected: raise SystemExit('Installer version mismatch')
new=old
for a,b in [(b'4 GB disk',b'2 GB disk'),(b'$ROOT_STORAGE:4',b'$ROOT_STORAGE:2')]:
    if new.count(a)!=1: raise SystemExit('Unexpected installer layout')
    new=new.replace(a,b)
manifest=m.read_text()
entry=oldhash+'  ./install-proxmox.sh'
if manifest.count(entry)!=1: raise SystemExit('Installer manifest mismatch')
p.write_bytes(new)
m.write_text(manifest.replace(entry,hashlib.sha256(new).hexdigest()+'  ./install-proxmox.sh'))
DISKPATCH
bash -n install-proxmox.sh
bash install-proxmox.sh --check
# Recheck immediately before the installer consumes the static address.
arping -D -I "$BRIDGE" -c 3 -w 4 "${IP_MODE%/*}" >/dev/null || { echo 'Adressen är inte längre ledig eller ARP-kontrollen misslyckades.'; exit 1; }
printf '%s\n' "$CTID" "$STORAGE" local "$BRIDGE" "$HOST" "$IP_MODE" "$GATEWAY" public PUBLICERA "SKAPA-$CTID" | bash install-proxmox.sh
