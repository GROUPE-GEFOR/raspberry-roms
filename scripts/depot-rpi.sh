#!/bin/bash
# Ajoute le dépôt Raspberry Pi (archive.raspberrypi.com) dans un conteneur debian:<distribution>,
# pour les noyaux Raspberry Pi seulement. À sourcer, puis « apt-get update » :
#   . scripts/depot-rpi.sh <distribution>
# Clé : composants/tusbd-modules/raspberrypi-archive.asc, « Raspberry Pi Archive Signing Key »,
# empreinte CF8A 1AF5 02A2 AA2D 763B AE7E 82B1 2992 7FA3 303E, liée en SHA-512 (version du paquet
# raspberrypi-archive-keyring 2025.1+rpt1 ; l'ancienne liaison SHA-1 est refusée par apt de trixie).
# Priorité 100 : seuls les paquets absents de Debian (noyaux, en-têtes) viennent de ce dépôt ;
# rien de Debian n'est remplacé.
_rpi_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
install -d /etc/apt/keyrings
cp "$_rpi_root/composants/tusbd-modules/raspberrypi-archive.asc" /etc/apt/keyrings/raspberrypi-archive.asc
chmod 0644 /etc/apt/keyrings/raspberrypi-archive.asc
echo "deb [signed-by=/etc/apt/keyrings/raspberrypi-archive.asc] http://archive.raspberrypi.com/debian ${1:?distribution} main" \
  > /etc/apt/sources.list.d/raspberrypi.list
printf 'Package: *\nPin: origin archive.raspberrypi.com\nPin-Priority: 100\n' > /etc/apt/preferences.d/raspberrypi
echo "Dépôt Raspberry Pi ajouté ($1, priorité 100)"
unset _rpi_root
