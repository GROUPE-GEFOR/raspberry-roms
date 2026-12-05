#!/bin/bash
# Distributions Debian qui ne sont plus maintenues : leurs paquets (sécurité comprise) sont sur
# archive.debian.org. À sourcer avant le premier « apt-get update » dans un conteneur debian:<dist>.
#   . scripts/apt-archive.sh <distribution>
case ${1:?distribution} in
  jessie|stretch|buster|bullseye)
    rm -f /etc/apt/sources.list.d/debian.sources
    {
      echo "deb http://archive.debian.org/debian $1 main"
      echo "deb http://archive.debian.org/debian-security $1-security main"
      echo "deb http://archive.debian.org/debian-security $1/updates main"
      [ "$1" = jessie ] || echo "deb http://archive.debian.org/debian $1-updates main"
      # backports : outils de compilation plus récents (meson…), seulement à la demande (-t)
      echo "deb http://archive.debian.org/debian $1-backports main"
    } > /etc/apt/sources.list
    # jessie et stretch : le suffixe -security n'existe pas (dist/updates), buster et bullseye : l'inverse
    case $1 in
      jessie|stretch) sed -i "/$1-security/d" /etc/apt/sources.list ;;
      *) sed -i "\#$1/updates#d" /etc/apt/sources.list ;;
    esac
    # fichiers Release figés : date de validité dépassée
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99archive
    echo "Dépôts de $1 : archive.debian.org"
    ;;
esac
