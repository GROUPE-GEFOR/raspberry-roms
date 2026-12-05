#!/bin/bash
# Distributions Debian qui ne sont plus maintenues : leurs paquets (sécurité comprise) sont sur
# archive.debian.org. À sourcer avant le premier « apt-get update » dans un conteneur debian:<dist>.
#   . scripts/apt-archive.sh <distribution>
# Définit aussi apt_update_retry : apt-get update réessayé (pannes DNS passagères des runners).

# Téléchargements des paquets réessayés (coupures passagères d'archive.debian.org, surtout sous QEMU)
echo 'Acquire::Retries "5";' > /etc/apt/apt.conf.d/80retries

# armhf sous QEMU, Debian 10 et plus ancien : les liens par empreinte de /etc/ssl/certs ne sont pas
# créés (lecture du répertoire en 32 bits sur le système de fichiers du runner), curl ne trouve
# alors aucune autorité : il utilise directement le fichier des autorités (même contenu)
case ${1:-} in
  stretch|buster)
    if [ "$(dpkg --print-architecture)" = armhf ]; then
      export CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
    fi
    ;;
esac

apt_update_retry() {
  local i
  for i in 1 2 3 4 5; do
    if apt-get update -q > /tmp/apt-update.log 2>&1 && ! grep -qE '^(Err|W: Failed|E: )' /tmp/apt-update.log; then
      cat /tmp/apt-update.log
      return 0
    fi
    echo "apt-get update : échec passager, nouvel essai dans 15 s ($i/5)"
    grep -E '^(Err|W: Failed|E: )' /tmp/apt-update.log | head -3
    sleep 15
  done
  cat /tmp/apt-update.log
  return 1
}

case ${1:?distribution} in
  jessie|stretch|buster|bullseye)
    rm -f /etc/apt/sources.list.d/debian.sources
    {
      echo "deb http://archive.debian.org/debian $1 main"
      echo "deb http://archive.debian.org/debian-security $1-security main"
      echo "deb http://archive.debian.org/debian-security $1/updates main"
      # pas de <dist>-updates archivé pour jessie et stretch
      case $1 in jessie|stretch) ;; *) echo "deb http://archive.debian.org/debian $1-updates main" ;; esac
      # backports : outils de compilation plus récents (meson…), seulement à la demande (-t)
      echo "deb http://archive.debian.org/debian $1-backports main"
    } > /etc/apt/sources.list
    # jusqu'à buster : sécurité en dist/updates ; depuis bullseye : dist-security
    case $1 in
      jessie|stretch|buster) sed -i "/$1-security/d" /etc/apt/sources.list ;;
      *) sed -i "\#$1/updates#d" /etc/apt/sources.list ;;
    esac
    # fichiers Release figés : date de validité dépassée
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99archive
    echo "Dépôts de $1 : archive.debian.org"
    ;;
esac
