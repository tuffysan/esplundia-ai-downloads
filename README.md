# Esplundia AI – nedladdningar

RC10 (1.0.0-rc.10) – installationsportal för Proxmox med Windows Setup EXE och dokumentation. Huvudprojektet är separat.

## Installera från Proxmox Shell (root)

```bash
(
 set -euo pipefail
 WORK=$(mktemp -d /root/esplundia-portal.XXXXXX)
 cd "$WORK"
 FILE=Esplundia-AI-Proxmox-Portal-RC10.tar.gz
 curl -fL --retry 2 -o "$FILE" "https://raw.githubusercontent.com/tuffysan/esplundia-ai-downloads/main/$FILE"
 echo "ec6585a7c364ec68b51021339e85aaf4989bea59d1b9ff9aaa4f09ed23de4165  $FILE" | sha256sum -c -
 tar -xzf "$FILE"
 cd Esplundia-AI-Proxmox-Portal
 bash install-proxmox.sh
)
```

Installationen skapar en ny LXC med Nginx, dokumentation och nedladdningar. Befintliga containrar skrivs inte över. Installationsportalen är privat som standard. Windows-installationsfilen är osignerad. Release candidate: fysisk Proxmox- och Windows-installation är ännu inte verifierad.

## Fast IPv4 för CT 146

`install-proxmox-static.sh` väljer `esplundia-local`, vmbr0 och nästa ARP-lediga kandidat i ett av användaren angivet DHCP-undantaget IPv4-intervall. Kräver iputils-arping. Ändrar inte DHCP eller DNS. Publikt läge kräver uttryckligt godkännande. Skriptet avbryter om CT 146 finns.

Den fasta IPv4-installationen använder 2 GiB disk och 512 MiB RAM. RC10-originalet är bevarat; diskändringen sker i en verifierad lokal kopia. Publik portal är förvald och bekräftas innan skapande.
