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
  jessie|stretch|buster)
    if [ "$(dpkg --print-architecture)" = armhf ]; then
      export CURL_CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
    fi
    ;;
esac
APT_DIST=${1:-}

# Debian 8 jessie : toutes les signatures de son archive (archive.debian.org) sont faites par des clés
# aujourd'hui expirées, qu'apt refuse. Contournement autorisé par l'utilisateur, qui garde la
# vérification d'intégrité : les sources de jessie sont déclarées [trusted=yes], puis chaque fichier
# Release téléchargé par apt est vérifié ici comme à la date de sa signature (gpgv ne sait pas simuler
# une date : même contrôle fait à la main) :
#  - signature cryptographiquement valide (VALIDSIG) d'une clé du trousseau debian-archive-keyring
#    de l'image jessie, aucune signature invalide (BADSIG) ;
#  - clé non expirée à la date de la signature, signature pas dans le futur ;
#  - Release de la bonne distribution (Codename jessie…).
# Sinon : index effacés et arrêt. Ensuite, apt contrôle les index Packages par les sommes du Release
# (vérifié) et chaque paquet par les sommes des index, comme pour une source signée.
jessie_verify() {
  local kr=/usr/share/keyrings/debian-archive-keyring.gpg rel sig url n=0 ok fpr ts exp tag x
  [ -f "$kr" ] || { echo "::error::$kr absent : vérification de jessie impossible"; return 1; }
  command -v gpg > /dev/null || { echo "::error::gpg absent : vérification de jessie impossible"; return 1; }
  local home
  home=$(mktemp -d)
  # fin de validité de chaque clé et sous-clé du trousseau (0 = sans fin)
  GNUPGHOME=$home gpg --batch --no-default-keyring --keyring "$kr" --fixed-list-mode --with-colons \
    --with-fingerprint --with-fingerprint --list-keys 2> /dev/null \
    | awk -F: '$1 == "pub" || $1 == "sub" {e = ($7 == "" ? 0 : $7)} $1 == "fpr" {print $10, e}' > "$home/expiry"
  [ -s "$home/expiry" ] || { echo "::error::trousseau $kr illisible"; rm -rf "$home"; return 1; }
  # InRelease (signature incluse) ou Release + Release.gpg (signature séparée), selon la source
  for rel in /var/lib/apt/lists/*_InRelease /var/lib/apt/lists/*_Release; do
    [ -f "$rel" ] || continue
    sig=$rel.gpg
    case $rel in *_InRelease) sig="" ;; esac
    if [ -n "$sig" ] && [ ! -s "$sig" ]; then
      # signature absente des listes d'apt : téléchargée (apt-helper, sinon HTTP brut)
      url="$(basename "$rel" | sed 's|_|/|g').gpg"
      if ! /usr/lib/apt/apt-helper download-file "http://$url" "$sig" > /dev/null 2>&1; then
        local line
        exec 3<> "/dev/tcp/${url%%/*}/80"
        printf 'GET /%s HTTP/1.0\r\nHost: %s\r\n\r\n' "${url#*/}" "${url%%/*}" >&3
        IFS= read -r line <&3
        case $line in *" 200 "*) ;; *) echo "::error::signature http://$url : $line"; exec 3>&-; rm -rf "$home"; return 1 ;; esac
        while IFS= read -r line <&3; do [ "$line" = $'\r' ] && break; done
        cat <&3 > "$sig"
        exec 3>&-
      fi
    fi
    grep -qE '^Codename: jessie' "$rel" || { echo "::error::$rel n'est pas un Release de jessie"; rm -rf "$home"; return 1; }
    # shellcheck disable=SC2086
    gpgv --status-fd 1 --keyring "$kr" $sig "$rel" > "$home/status" 2> /dev/null || true
    if grep -q '^\[GNUPG:\] BADSIG' "$home/status"; then
      echo "::error::$rel : signature invalide (BADSIG)"; rm -rf "$home"; return 1
    fi
    ok=no
    while read -r x tag fpr x ts x; do
      [ "$tag" = VALIDSIG ] || continue
      exp=$(awk -v f="$fpr" '$1 == f {print $2; exit}' "$home/expiry")
      [ -n "$exp" ] || continue
      if [ "$ts" -le "$(date +%s)" ] && { [ "$exp" = 0 ] || [ "$ts" -lt "$exp" ]; }; then
        echo "jessie : $(basename "$rel") signé le $(date -u -d "@$ts" +%F) par $fpr, clé valide à cette date (fin : $([ "$exp" = 0 ] && echo aucune || date -u -d "@$exp" +%F))"
        ok=yes
      fi
    done < "$home/status"
    if [ $ok != yes ]; then
      cat "$home/status"
      echo "::error::$rel : aucune signature valide à sa date par une clé de l'archive Debian"
      rm -rf /var/lib/apt/lists/*Release* /var/lib/apt/lists/*_Packages* "$home"
      return 1
    fi
    n=$((n + 1))
  done
  rm -rf "$home"
  # un fichier Release vérifié par source de /etc/apt/sources.list (archive.debian.org)
  local want
  want=$(grep -c '^deb ' /etc/apt/sources.list)
  [ "$n" -ge "$want" ] || { echo "::error::$n fichiers Release vérifiés pour $want sources de jessie"; rm -rf /var/lib/apt/lists/*Release* /var/lib/apt/lists/*_Packages*; return 1; }
  echo "jessie : $n fichiers Release vérifiés à la date de leur signature"
}

apt_update_retry() {
  local i
  for i in 1 2 3 4 5; do
    if apt-get update -q > /tmp/apt-update.log 2>&1 && ! grep -qE '^(Err|W: Failed|E: )' /tmp/apt-update.log; then
      cat /tmp/apt-update.log
      if [ "$APT_DIST" = jessie ]; then jessie_verify || return 1; fi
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
    if [ "$1" = jessie ]; then
      # clés de signature expirées : sources [trusted=yes], chaque Release vérifié par jessie_verify
      # après « apt-get update » (apt_update_retry) ; pas de sécurité arm64 dans jessie
      sed -i 's|^deb http|deb [trusted=yes] http|' /etc/apt/sources.list
      if [ "$(dpkg --print-architecture)" = arm64 ]; then sed -i '\#debian-security#d' /etc/apt/sources.list; fi
    fi
    # fichiers Release figés : date de validité dépassée
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99archive
    echo "Dépôts de $1 : archive.debian.org"
    ;;
esac
