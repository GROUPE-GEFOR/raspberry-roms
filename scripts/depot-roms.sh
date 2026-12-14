#!/bin/bash
# Ajoute le dépôt raspberry-roms publié (gh-pages) dans un conteneur debian:<distribution>, quand
# une partie seulement des composants est compilée (veille, relance d'un composant) : les paquets
# roms dont ils dépendent sans être recompilés (libopenh264-dev pour FreeRDP, absent de Debian
# avant bookworm…) viennent alors de ce dépôt. À sourcer, puis « apt-get update » :
#   . scripts/depot-roms.sh <distribution>
# Priorité 990 : au-dessus de Debian (comme sur les postes), sous le dépôt local des paquets
# compilés dans le run (1001), qui reste prioritaire.
_roms_apt=$(dpkg-query -W -f '${Version}' apt)
_roms_pkgs="curl ca-certificates"
# HTTPS intégré à apt seulement depuis la 1.5 (stretch et avant : apt-transport-https)
dpkg --compare-versions "$_roms_apt" ge 1.5 || _roms_pkgs="$_roms_pkgs apt-transport-https"
# shellcheck disable=SC2086
apt-get install -y -q --no-install-recommends $_roms_pkgs > /dev/null
if dpkg --compare-versions "$_roms_apt" ge 1.1; then
  install -d /etc/apt/keyrings
  _roms_key=/etc/apt/keyrings/raspberry-roms.gpg
  _roms_opt="[signed-by=$_roms_key] "
else   # apt 1.0 (jessie) : pas de signed-by
  _roms_key=/etc/apt/trusted.gpg.d/raspberry-roms.gpg
  _roms_opt=""
fi
curl -fsSL --retry 3 -o "$_roms_key" https://groupe-gefor.github.io/raspberry-roms/raspberry-roms.gpg
chmod 0644 "$_roms_key"
echo "deb ${_roms_opt}https://groupe-gefor.github.io/raspberry-roms ${1:?distribution} main" \
  > /etc/apt/sources.list.d/raspberry-roms.list
printf 'Package: *\nPin: origin groupe-gefor.github.io\nPin-Priority: 990\n' > /etc/apt/preferences.d/raspberry-roms
echo "Dépôt raspberry-roms publié ajouté ($1, priorité 990)"
unset _roms_apt _roms_pkgs _roms_key _roms_opt
