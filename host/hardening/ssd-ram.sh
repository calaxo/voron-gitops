#!/usr/bin/env bash
# =============================================================================
# Écritures du SSD déplacées en RAM — idempotent, en root.
# Appelé par harden.sh ; peut aussi se relancer seul :
#   sudo ./host/hardening/ssd-ram.sh
# Pourquoi : l'hôte est souvent coupé au secteur sans arrêt propre. Moins il y a
# d'écritures en cours, moins une coupure peut abîmer des fichiers (et moins le
# SSD s'use). La machine a largement assez de RAM.
#   1. /tmp en tmpfs ;
#   2. pas de fichier swap ; zram (swap compressé en RAM) en filet de sécurité ;
#   3. /var/log en RAM avec log2ram (recopie sur disque toutes les heures et à
#      l'arrêt propre).
# Prend effet au prochain redémarrage. Ne contient AUCUNE valeur propre à la machine.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" -eq 0 ] || { echo "À lancer en root (sudo)." >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
LOG2RAM_VERSION=1.7.2

echo "==> /tmp en tmpfs"
if [ ! -e /etc/systemd/system/tmp.mount ]; then
  for src in /usr/share/systemd/tmp.mount /usr/lib/systemd/system/tmp.mount; do
    [ -f "$src" ] && { cp "$src" /etc/systemd/system/tmp.mount; break; }
  done
fi
systemctl daemon-reload
systemctl enable tmp.mount

echo "==> Swap : fichier supprimé, zram à la place"
swapoff -a || true
sed -i -E '/^[^#].*\sswap\s/ s/^/# (ssd-ram.sh) /' /etc/fstab
rm -f /swap.img /swapfile
apt-get install -y -q systemd-zram-generator
install -m 0644 "$HERE/zram/zram-generator.conf" /etc/systemd/zram-generator.conf
systemctl daemon-reload

echo "==> /var/log en RAM (log2ram $LOG2RAM_VERSION)"
if ! command -v log2ram >/dev/null 2>&1; then
  apt-get install -y -q rsync
  tmp="$(mktemp -d)"
  curl -fsSL "https://github.com/azlux/log2ram/archive/refs/tags/${LOG2RAM_VERSION}.tar.gz" | tar xz -C "$tmp"
  (cd "$tmp/log2ram-${LOG2RAM_VERSION}" && bash ./install.sh)
  rm -rf "$tmp"
fi
# Taille de la RAM réservée aux logs ; journald borné en dessous (journald/50-voron.conf).
sed -i -E 's/^SIZE=.*/SIZE=512M/; s/^USE_RSYNC=.*/USE_RSYNC=true/; s/^MAIL=.*/MAIL=false/' /etc/log2ram.conf
# Recopie sur disque toutes les heures au lieu d'une fois par jour.
install -d /etc/systemd/system/log2ram-daily.timer.d
install -m 0644 "$HERE/log2ram/horaire.conf" /etc/systemd/system/log2ram-daily.timer.d/
systemctl daemon-reload
systemctl enable log2ram log2ram-daily.timer

echo "OK. Redémarrer pour activer : sudo reboot"
echo "Après le redémarrage, vérifier :"
echo "   findmnt /tmp /var/log      # tmpfs et log2ram"
echo "   swapon --show              # /dev/zram0 seulement"
