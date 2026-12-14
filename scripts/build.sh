#!/bin/bash
# Compile les composants raspberry-roms pour une distribution, dans l'architecture du conteneur.
# À lancer en root dans un conteneur debian:<distribution> propre, depuis la racine du dépôt :
#
#   scripts/build.sh <distribution> <révision roms> [composant ...]
#   ex. : scripts/build.sh trixie 1                    # tous les composants, dans l'ordre de targets.conf
#         scripts/build.sh trixie 1 freerdp3 remmina   # seulement ceux-là (toujours dans l'ordre de targets.conf)
#
# Pour chaque composant : packaging Debian « donneur » (targets.conf) + version upstream la plus
# récente qui compile sur la distribution, puis les adaptations roms (composants/<nom>/hook.sh).
# Les composants déjà compilés servent aux suivants (dépôt local prioritaire).
#
# Résultat : out/<distribution>-<architecture>/*.deb, *.changes, *.buildinfo et build-info.txt
set -euo pipefail

DIST=${1:?distribution}
REV=${2:?révision roms}
shift 2
ROOT=$(pwd)

case $DIST in
  jessie)   DEBN=8 ;;
  stretch)  DEBN=9 ;;
  buster)   DEBN=10 ;;
  bullseye) DEBN=11 ;;
  bookworm) DEBN=12 ;;
  trixie)   DEBN=13 ;;
  forky)    DEBN=14 ;;
  *) echo "distribution inconnue : $DIST" >&2; exit 1 ;;
esac
[[ $REV =~ ^[0-9]+$ ]] || { echo "révision roms invalide : $REV" >&2; exit 1; }

log() { echo; echo "===== $* ====="; }
die() { echo "::error::$*" >&2; exit 1; }

# --- composants demandés, dans l'ordre de targets.conf (ordre de compilation)
mapfile -t ALL < <(awk -v d="$DIST" '!/^[ 	]*#/ && NF && $2 == d {print $1}' "$ROOT/targets.conf")
[ ${#ALL[@]} -gt 0 ] || die "aucun composant pour $DIST dans targets.conf"
for w in "$@"; do
  printf '%s\n' "${ALL[@]}" | grep -qxF "$w" || die "composant $w absent de targets.conf pour $DIST"
done
COMPS=()
for c in "${ALL[@]}"; do
  if [ $# -eq 0 ] || printf '%s\n' "$@" | grep -qxF "$c"; then COMPS+=("$c"); fi
done

log "Préparation d'APT"
export DEBIAN_FRONTEND=noninteractive
. "$ROOT/scripts/apt-archive.sh" "$DIST"
apt_update_retry
# paquet gpg seulement depuis Debian 10 (avant : gnupg ; celui des backports de stretch est incompatible)
GPG=gpg; [ "$DEBN" -ge 10 ] || GPG=gnupg
apt-get install -y -q --no-install-recommends \
  build-essential devscripts quilt curl ca-certificates "$GPG" gpgv jq xz-utils bzip2 python3 dpkg-dev
ARCH=$(dpkg --print-architecture)
OUT="$ROOT/out/$DIST-$ARCH"
mkdir -p "$OUT"
touch "$OUT/build-info.txt"
echo "$DIST-$ARCH" > "$OUT/cible"

# Dépôt local prioritaire : les paquets déjà compilés remplacent ceux de Debian
echo "deb [trusted=yes] file:$OUT ./" > /etc/apt/sources.list.d/local.list
printf 'Package: *\nPin: origin ""\nPin-Priority: 1001\n' > /etc/apt/preferences.d/local
refresh_local_repo() {
  (cd "$OUT" && dpkg-scanpackages --multiversion . > Packages 2> /dev/null)
  apt-get update -q
}
# Une partie seulement des composants : les autres (dépendances, comme openh264 pour FreeRDP) viennent
# du dépôt publié. Marque « depot-publie » : le test d'installation (smoke-test.sh) fait de même.
if [ ${#COMPS[@]} -lt ${#ALL[@]} ]; then
  . "$ROOT/scripts/depot-roms.sh" "$DIST"
  echo "${COMPS[*]}" > "$OUT/depot-publie"
fi
refresh_local_repo

WORK=$(mktemp -d /tmp/raspberry-roms.XXXXXX)
export DEBEMAIL="raspberry-roms@users.noreply.github.com" DEBFULLNAME="raspberry-roms CI"
export QUILT_PATCHES=debian/patches
export QUILT_REFRESH_ARGS="-p ab --no-timestamps --no-index"
CONTROL="$ROOT/scripts/control.py"

# --- téléchargement d'un fichier du paquet source Debian : archive, sécurité, puis snapshot.debian.org
pool_dir() { case $1 in lib*) echo "${1:0:4}/$1" ;; *) echo "${1:0:1}/$1" ;; esac; }
fetch_debian() {   # $1 = paquet source, $2 = version (avec époque), $3 = fichier
  local url
  for url in "https://deb.debian.org/debian/pool/main/$(pool_dir "$1")/$3" \
             "https://deb.debian.org/debian-security/pool/updates/main/$(pool_dir "$1")/$3"; do
    if curl -fsSL --retry 3 -o "$3" "$url" 2> /dev/null; then return 0; fi
  done
  echo "$3 absent de deb.debian.org : recherche sur snapshot.debian.org"
  local hash
  hash=$(curl -fsSL --retry 3 "https://snapshot.debian.org/mr/package/$1/$2/srcfiles?fileinfo=1" \
         | jq -r --arg n "$3" '.fileinfo | to_entries[] | select([.value[] | select(.name == $n)] | length > 0) | .key' | head -1)
  [ -n "$hash" ] || die "$3 introuvable sur snapshot.debian.org"
  curl -fsSL --retry 3 -o "$3" "https://snapshot.debian.org/file/$hash"
}

# --- outils pour les hooks (composants/<nom>/hook.sh, exécutés dans le répertoire des sources)
# sed_once <fichier> <expression sed> : la modification doit changer le fichier, sinon arrêt
sed_once() {
  local f=$1 e=$2 before
  before=$(md5sum < "$f")
  sed -i -E "$e" "$f"
  [ "$(md5sum < "$f")" != "$before" ] || die "$f : « $e » ne s'applique plus (à revoir dans le hook)"
}
# drop_package <paquet> : le paquet binaire n'est pas produit (fichiers déclarés non installés)
drop_package() {
  local p=$1 f
  python3 "$CONTROL" drop "$p"
  if [ -f "debian/$p.install" ]; then
    awk '!/^#/ && NF {print $1}' "debian/$p.install" >> debian/not-installed
  fi
  for f in debian/"$p".*; do [ -e "$f" ] && rm -f "$f"; done
  echo "paquet $p retiré"
}
# add_relation <paquet|source> <champ> <valeur>
add_relation() { python3 "$CONTROL" relation "$@"; }
# del_relation <paquet|source> <nom> : retire toutes les relations du paquet sur <nom>
# (Depends, Conflicts, Breaks, Replaces, Provides…)
del_relation() { python3 "$CONTROL" unrelation "$@"; }
# drop_builddep_if_missing <paquet> <option cmake> : dépendance de compilation absente de la
# distribution → retirée, et la fonction correspondante désactivée (option ajoutée à DEB_CMAKE_EXTRA_FLAGS)
drop_builddep_if_missing() {
  if [ -z "$(apt-cache policy "$1" 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}')" ]; then
    echo "::notice::$1 absent de $DIST : retiré ${2:-}"
    python3 "$CONTROL" unrelation source "$1"
    if [ -n "${2:-}" ]; then
      printf '\n# raspberry-roms : %s absent de %s\nDEB_CMAKE_EXTRA_FLAGS += %s\n' "$1" "$DIST" "$2" >> debian/rules
    fi
  fi
}
# add_maintscript <paquet> <postinst|prerm|…> <texte> : ajouté avant #DEBHELPER# (fichier créé au besoin)
add_maintscript() {
  local f="debian/$1.$2"
  if [ ! -f "$f" ]; then
    printf '#!/bin/sh\nset -e\n\n#DEBHELPER#\n\nexit 0\n' > "$f"
  fi
  grep -q '^#DEBHELPER#' "$f" || die "$f sans ligne #DEBHELPER#"
  printf '%s\n' "$3" > "$WORK/snippet"
  python3 - "$f" "$WORK/snippet" <<'EOF'
import sys
f, snip = sys.argv[1], open(sys.argv[2], encoding="utf-8").read().rstrip("\n")
text = open(f, encoding="utf-8").read()
text = text.replace("#DEBHELPER#", snip + "\n\n#DEBHELPER#", 1)
open(f, "w", encoding="utf-8").write(text)
EOF
  chmod 0755 "$f"
}
# freerdp_floatbar_off : barre flottante de FreeRDP jamais activée par défaut (sources FreeRDP 2 ou 3).
# Les versions anciennes l'activaient : elle est alors désactivée ; dans tous les cas, une activation
# par défaut restante arrête la compilation.
freerdp_floatbar_off() {
  sed -i -E 's/(\{ *"floatbar", *COMMAND_LINE_VALUE_BOOL, *NULL, *)BoolValueTrue/\1BoolValueFalse/' client/common/cmdline.h
  sed -i -E 's/(settings->Floatbar *= *)TRUE/\1FALSE/' libfreerdp/core/settings.c
  if grep -qE '"floatbar", *COMMAND_LINE_VALUE_BOOL, *NULL, *BoolValueTrue' client/common/cmdline.h \
     || grep -qE 'settings->Floatbar *= *(TRUE|[1-9]|0x0*[1-9a-fA-F])' libfreerdp/core/settings.c \
     || grep -qE 'FreeRDP_Floatbar, *(TRUE|[1-9]|0x0*[1-9a-fA-F])' libfreerdp/core/settings.c; then
    die "FreeRDP : barre flottante activée par défaut dans ces sources (à désactiver dans le hook)"
  fi
  echo "FreeRDP : barre flottante désactivée par défaut (vérifié)"
}
# rules_target <cible> <commandes…> : ajoute une cible à debian/rules (refusée si elle existe déjà)
rules_target() {
  local t=$1; shift
  grep -qE "^$t:" debian/rules && die "debian/rules définit déjà $t : adapter le hook"
  { echo; echo "$t:"; printf '\t%s\n' "$@"; } >> debian/rules
}
# Avant debhelper 12.8 (Debian 8 à 10), les cibles execute_before_dh_* / execute_after_dh_* ne
# sont pas appelées : elles deviennent override_dh_* (la commande debhelper avant ou après).
rules_execute_to_override() {
  local t
  for t in $(grep -oE '^execute_(before|after)_dh_[a-z_]+(-arch|-indep)?:' debian/rules | tr -d :); do
    local o=override_${t#execute_*_}
    grep -qE "^$o:" debian/rules && die "$c : debian/rules définit $t et $o (debhelper $DH_VERSION) : adapter le hook"
    echo "::notice::$c : debhelper $DH_VERSION, $t devient $o"
  done
  awk '
    function flush() { if (cible != "") { if (avant) print recette "\t" cmd; else print "\t" cmd "\n" recette; cible = "" } }
    cible != "" && /^\t/ { recette = recette $0 "\n"; next }
    { flush() }
    match($0, /^execute_(before|after)_dh_[a-z_]+(-arch|-indep)?:/) {
      t = substr($0, 1, RLENGTH - 1); avant = (t ~ /^execute_before_/)
      sub(/^execute_(before|after)_/, "", t); cmd = t; sub(/-(arch|indep)$/, "", cmd)
      print "override_" t ":" substr($0, RLENGTH + 1); cible = t; recette = ""; next
    }
    { print }
    END { flush() }' debian/rules > debian/rules.new
  cat debian/rules.new > debian/rules && rm -f debian/rules.new
}

build_component() {
  local c=$1 donor upstream
  read -r _ _ donor upstream < <(awk -v c="$c" -v d="$DIST" '!/^[ 	]*#/ && $1 == c && $2 == d' "$ROOT/targets.conf")
  [ -f "$ROOT/composants/$c/conf" ] || die "composants/$c/conf absent"
  local SRC="" SOURCES="" URL="" URL2="" SIG="" SUM="" ARCHES=""
  # shellcheck source=/dev/null
  . "$ROOT/composants/$c/conf"
  [ -n "$SRC" ] || die "composants/$c/conf : SRC vide"
  # URL propre à l'architecture : ARCHES="amd64:x86_64 i386:x86 …" remplace @ARCH@
  if [[ $URL == *@ARCH@* ]]; then
    local ua
    ua=$(printf '%s\n' $ARCHES | awk -F: -v a="$ARCH" '$1 == a {print $2}')
    [ -n "$ua" ] || die "$c : pas d'archive upstream pour $ARCH (ARCHES de composants/$c/conf)"
    URL=${URL//@ARCH@/$ua}
  fi

  # Compilation propre au composant (composants/<nom>/build.sh), ex. modules tusbd précompilés
  if [ -f "$ROOT/composants/$c/build.sh" ]; then
    # shellcheck source=/dev/null
    . "$ROOT/composants/$c/build.sh"
    cd "$ROOT"
    rm -rf "$WORK/$c"
    refresh_local_repo
    return 0
  fi

  local epoch="" dv=$donor
  case $donor in *:*) epoch="${donor%%:*}:"; dv=${donor#*:} ;; esac
  local donor_up=${dv%-*}
  local up=$upstream
  [ "$up" = "-" ] && up=$(echo "$donor_up" | sed -E 's/[+~](dfsg|ds|repack)[0-9]*$//')
  # « deb:<version Debian> » : archive orig de cette version Debian (snapshot.debian.org), utile quand
  # le site upstream ne garde plus les anciennes versions
  local origdeb=""
  case $upstream in deb:*)
    origdeb=${upstream#deb:}
    up=$(echo "${origdeb%-*}" | sed -E 's/[+~](dfsg|ds|repack)[0-9]*$//')
    ;;
  esac
  local newv="${epoch}${up}-roms${REV}+deb${DEBN}"

  local W="$WORK/$c"
  rm -rf "$W"; mkdir -p "$W"; cd "$W"

  if [ "$donor" = "-" ]; then
    # packaging propre au dépôt (composants/<nom>/debian), sans paquet Debian donneur
    newv="${upstream}-roms${REV}+deb${DEBN}"
    log "$c : $SRC $upstream → $newv (packaging composants/$c/debian)"
    local tarball
    tarball=$(basename "${URL//@V@/$upstream}")
    curl -fsSL --retry 4 --retry-delay 10 -o "$tarball" "${URL//@V@/$upstream}" || die "téléchargement de $URL impossible"
    mkdir src
    tar -xf "$tarball" -C src --strip-components=1
    cp -a "$ROOT/composants/$c/debian" src/debian
    cd src
  else
  log "$c : $SRC $up → $newv (packaging Debian $donor)"
  local dsc="${SRC}_${dv}.dsc"
  fetch_debian "$SRC" "$donor" "$dsc"

  if [ "$upstream" = "-" ]; then
    # version upstream de Debian : paquet source complet
    local sha size f
    while read -r sha size f; do
      fetch_debian "$SRC" "$donor" "$f"
      echo "$sha  $f" | sha256sum -c --quiet -
    done < <(awk '/^Checksums-Sha256:/{s=1;next} /^[^ ]/{s=0} s && NF == 3 {print}' "$dsc")
    dpkg-source -x "$dsc" src
    cd src
  else
    # version upstream plus récente : debian/ du donneur sur le tarball upstream
    local debsha debtar
    read -r debsha debtar < <(awk '/^Checksums-Sha256:/{s=1;next} /^[^ ]/{s=0} s && $3 ~ /\.debian\.tar\./ {print $1, $3}' "$dsc")
    [ -n "${debtar:-}" ] || die "pas de debian.tar.* dans $dsc"
    fetch_debian "$SRC" "$donor" "$debtar"
    echo "$debsha  $debtar" | sha256sum -c --quiet -

    local url=${URL//@V@/$up} tarball
    tarball=$(basename "$url")
    if [ -n "$origdeb" ]; then
      # archive orig de la version Debian indiquée, contrôlée par la somme de son .dsc
      local odsc="${SRC}_${origdeb}.dsc" osha orig
      fetch_debian "$SRC" "$origdeb" "$odsc"
      read -r osha orig < <(awk '/^Checksums-Sha256:/{s=1;next} /^[^ ]/{s=0} s && $3 ~ /\.orig\.tar\./ {print $1, $3}' "$odsc")
      [ -n "${orig:-}" ] || die "pas d'archive orig dans $odsc"
      fetch_debian "$SRC" "$origdeb" "$orig"
      echo "$osha  $orig" | sha256sum -c --quiet - || die "somme de $orig incorrecte"
      echo "$c : archive $orig (Debian $origdeb)"
      tarball=$orig; SIG=""; SUM=""
    elif ! curl -fsSL --retry 4 --retry-delay 10 -o "$tarball" "$url"; then
      # version ancienne retirée du site : archive du tag (URL2 de composants/<nom>/conf), sans signature
      [ -n "${URL2:-}" ] || die "téléchargement de $url impossible"
      echo "::notice::$c : $url absent, archive du tag ${URL2//@V@/$up}"
      url=${URL2//@V@/$up}; tarball=$(basename "$url"); SIG=""; SUM=""
      curl -fsSL --retry 4 --retry-delay 10 -o "$tarball" "$url" || die "téléchargement de $url impossible"
      mkdir -p src/m4   # dossier créé par les archives officielles, absent du dépôt git (autoreconf)
    fi
    mkdir -p src
    tar -xf "$tarball" -C src --strip-components=1
    tar -xf "$debtar" -C src

    # contrôle du tarball : signature (clé fournie par Debian dans debian/upstream/), sinon somme SHA-256
    local verified=no
    if [ -n "$SIG" ] && [ -f src/debian/upstream/signing-key.asc ]; then
      local sigurl=${SIG//@URL@/$url}
      if curl -fsSL --retry 3 -o "$tarball.sig" "$sigurl"; then
        gpg --dearmor < src/debian/upstream/signing-key.asc > key.gpg
        gpgv --status-fd 1 --keyring ./key.gpg "$tarball.sig" "$tarball" > gpgv.status 2>&1 || true
        grep -q '^\[GNUPG:\] VALIDSIG ' gpgv.status || { cat gpgv.status; die "signature de $tarball invalide"; }
        echo "signature de $tarball valide ($(awk '/VALIDSIG/ {print $NF; exit}' gpgv.status))"
        verified=yes
      else
        echo "::warning::$c : signature $sigurl indisponible"
      fi
    fi
    if [ $verified = no ] && [ -n "$SUM" ]; then
      local sumurl=${SUM//@URL@/$url}
      curl -fsSL --retry 3 -o "$tarball.sha256" "$sumurl" || die "somme $sumurl indisponible"
      echo "$(awk '{print $1; exit}' "$tarball.sha256")  $tarball" | sha256sum -c - || die "somme SHA-256 de $tarball incorrecte"
      verified=yes
    fi
    [ $verified = yes ] || echo "::warning::$c : $tarball non vérifié (ni signature ni somme)"

    cd src
    # patches Debian : ceux déjà intégrés dans upstream sont retirés
    while p=$(quilt next 2> /dev/null); do
      p=${p#debian/patches/}
      if quilt push -q > "$W/quilt.log" 2>&1; then continue; fi
      if patch -p1 -R --dry-run -s -f < "debian/patches/$p" > /dev/null 2>&1; then
        echo "::notice::$c : patch Debian $p déjà intégré dans $up, retiré"
        sed -i "s|^${p}\$|#${p}  # déjà intégré dans $up (raspberry-roms)|" debian/patches/series
      else
        cat "$W/quilt.log"
        die "$c : le patch Debian $p ne s'applique pas sur $up (choisir un autre donneur ou une autre version dans targets.conf)"
      fi
    done
  fi
  fi   # packaging donneur

  # Niveau de compatibilité debhelper du donneur (ex. 14 en unstable) absent de la distribution :
  # le plus haut disponible
  local want max
  want=$(grep -oE 'debhelper-compat \(= *[0-9]+\)' debian/control | grep -oE '[0-9]+' | head -1 || true)
  # version candidate seulement (les backports, à la demande, ne comptent pas)
  max=$(apt-cache show "debhelper=$(apt-cache policy debhelper | awk '/Candidate:/ {print $2}')" | grep -oE 'debhelper-compat \(= *[0-9]+\)' | grep -oE '[0-9]+' | sort -n | tail -1 || true)
  if [ -n "$want" ] && [ -n "$max" ] && [ "$want" -gt "$max" ]; then
    echo "::notice::$c : debhelper-compat $want ramené à $max (debhelper de $DIST)"
    sed -i -E "s/debhelper-compat \(= *$want\)/debhelper-compat (= $max)/" debian/control
  fi
  # debhelper sans paquet virtuel debhelper-compat (avant 11.1.5 : Debian 8 et 9) : niveau dans
  # debian/compat, au plus 9 (debhelper 9) ou 10 (debhelper 10)
  if [ -n "$want" ] && [ -z "$max" ]; then
    local dhv lvl=$want
    dhv=$(apt-cache policy debhelper | awk '/Candidate:/ {print $2}')
    if dpkg --compare-versions "$dhv" lt 10; then max=9; else max=10; fi
    [ "$lvl" -le "$max" ] || lvl=$max
    echo "::notice::$c : debhelper $dhv sans debhelper-compat, niveau $lvl dans debian/compat (au lieu de $want)"
    python3 "$CONTROL" unrelation source debhelper-compat
    python3 "$CONTROL" relation source Build-Depends "debhelper (>= 9)"
    echo "$lvl" > debian/compat
    # niveau 9 (debhelper 9, jessie) : autoreconf et systemd ne sont pas faits d'office par dh
    if [ "$lvl" -lt 10 ]; then
      if [ -f configure.ac ] && ! grep -qE 'with[= ][^ ]*autoreconf' debian/rules; then
        python3 "$CONTROL" relation source Build-Depends "dh-autoreconf"
        sed -i -E 's/^(\tdh \$@)/\1 --with autoreconf/' debian/rules
        echo "::notice::$c : niveau debhelper 9, dh --with autoreconf"
      fi
      if ls debian/*.service debian/*.socket > /dev/null 2>&1 || grep -q 'systemdsystemunitdir' debian/rules; then
        python3 "$CONTROL" relation source Build-Depends "dh-systemd"
        sed -i -E 's/^(\tdh \$@)/\1 --with systemd/' debian/rules
        echo "::notice::$c : niveau debhelper 9, dh --with systemd"
      fi
    fi
    # niveau <= 10 : dh_installdocs, dh_installexamples, dh_installman ne cherchent pas dans debian/tmp
    local f
    for f in debian/*.docs debian/*.examples debian/*.manpages; do
      [ -f "$f" ] || continue
      if grep -qE '^usr/' "$f"; then
        sed -i -E 's#^usr/#debian/tmp/usr/#' "$f"
        echo "::notice::$c : $f, chemins en debian/tmp (niveau debhelper $lvl)"
      fi
    done
  fi
  DH_VERSION=$(apt-cache policy debhelper | awk '/Candidate:/ {print $2}')

  # systemd-dev (Debian 13 et suivants) : avant, systemd.pc est dans le paquet systemd et udev.pc dans udev
  if grep -qE '(^|[[:space:],:])systemd-dev([[:space:],(]|$)' debian/control \
     && [ -z "$(apt-cache policy systemd-dev 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}')" ]; then
    echo "::notice::$c : systemd-dev absent de $DIST, remplacé par systemd et udev"
    python3 "$CONTROL" unrelation source systemd-dev
    python3 "$CONTROL" relation source Build-Depends "systemd, udev"
  fi

  # Module single-binary de debhelper absent (debhelper < 13.11) : sans lui, dh_auto_install va dans
  # debian/tmp ; les packagings concernés (ccid) installent eux-mêmes dans debian/<paquet>
  if grep -qE -- '--with[= ]single-binary' debian/rules \
     && [ ! -f /usr/share/perl5/Debian/Debhelper/Sequence/single_binary.pm ]; then
    echo "::notice::$c : module single-binary de debhelper absent de $DIST, option retirée"
    sed -i -E 's/ *--with[= ]single-binary//' debian/rules
  fi

  # Séquences debhelper optionnelles absentes de la distribution (ex. dh-sequence-runit avant
  # Debian 12) : retirées, seule l'intégration correspondante manque
  local seq
  for seq in $(grep -oE 'dh-sequence-[a-z0-9-]+' debian/control | sort -u); do
    if ! apt-get -s -q install "$seq" > /dev/null 2>&1; then
      echo "::notice::$c : $seq absent de $DIST, retiré"
      python3 "$CONTROL" unrelation source "$seq"
    fi
  done

  # Avant Debian 13, systemd.pc et udev.pc placent les unités et règles dans /lib (pas /usr/lib)
  if [ "$DEBN" -lt 13 ]; then
    local f
    for f in debian/rules debian/*.install debian/*.links debian/*.dirs debian/not-installed; do
      [ -f "$f" ] || continue
      if grep -qE 'usr/lib/(systemd|udev)/' "$f"; then
        sed -i -E 's#usr/lib/(systemd|udev)/#lib/\1/#g' "$f"
        echo "::notice::$c : $f, chemins systemd/udev en /lib ($DIST)"
      fi
    done
  fi

  # Le donneur peut être plus ancien que la version compilée : nouveaux symboles acceptés,
  # disparition de symbole (rupture d'ABI) toujours refusée
  sed -i -E 's/^(export[[:space:]]+DPKG_GENSYMBOLS_CHECK_LEVEL[[:space:]]*\??=).*/\1 1/' debian/rules

  if [ -f "$ROOT/composants/$c/hook.sh" ]; then
    log "$c : adaptations roms"
    # shellcheck source=/dev/null
    . "$ROOT/composants/$c/hook.sh"
  fi
  if dpkg --compare-versions "$DH_VERSION" lt 12.8 && grep -qE '^execute_(before|after)_dh_' debian/rules; then
    rules_execute_to_override
  fi
  # Avant debhelper 13, pas de substitution ${DEB_HOST_MULTIARCH} (etc.) dans les fichiers debian/*
  if dpkg --compare-versions "$DH_VERSION" lt 13; then
    local f v
    for f in debian/*.install debian/*.links debian/*.dirs debian/*.docs debian/*.manpages \
             debian/*.examples debian/not-installed; do
      [ -f "$f" ] && grep -qE '\$\{DEB_[A-Z_]+\}' "$f" || continue
      for v in $(grep -oE '\$\{DEB_[A-Z_]+\}' "$f" | sort -u | tr -d '${}'); do
        sed -i "s#\${$v}#$(dpkg-architecture -q"$v")#g" "$f"
      done
      echo "::notice::$c : $f, variables \${DEB_…} remplacées (debhelper $DH_VERSION)"
    done
  fi

  dch --preserve --newversion "$newv" --distribution "$DIST" --force-distribution --force-bad-version \
    "raspberry-roms : $SRC $up, packaging Debian $donor (révision $REV)."

  log "$c : dépendances de compilation"
  if dpkg --compare-versions "$(dpkg-query -W -f '${Version}' apt)" ge 1.1; then
    apt-get build-dep -y -q ./
  else
    # apt < 1.1 (jessie) : pas de « build-dep ./ », paquet factice de mk-build-deps (equivs)
    apt-get install -y -q --no-install-recommends equivs
    mk-build-deps -i -r -t "apt-get -y -q --no-install-recommends" debian/control
    rm -f ./*-build-deps_*.deb
  fi
  # Distributions anciennes : meson des backports si le projet en demande un plus récent
  if grep -q 'meson' debian/control && [ -f meson.build ]; then
    local mreq mhave
    mreq=$(grep -oE "meson_version *: *'>= *[0-9.]+" meson.build | grep -oE '[0-9.]+$' | head -1)
    mhave=$(dpkg-query -W -f '${Version}' meson 2> /dev/null | sed 's/-.*//')
    if [ -n "$mreq" ] && [ -n "$mhave" ] && dpkg --compare-versions "$mhave" lt "$mreq"; then
      echo "::notice::$c : meson $mhave < $mreq demandé, meson des backports de $DIST"
      apt-get install -y -q -t "$DIST-backports" meson || die "$c : meson >= $mreq introuvable pour $DIST"
    fi
  fi

  # Distributions anciennes : CMake des backports si le projet en demande un plus récent
  if [ -f CMakeLists.txt ] && grep -q cmake debian/control; then
    local creq chave
    creq=$(grep -ioE 'cmake_minimum_required *\( *VERSION +[0-9.]+' CMakeLists.txt | grep -oE '[0-9.]+$' | head -1)
    chave=$(dpkg-query -W -f '${Version}' cmake 2> /dev/null | sed 's/-.*//')
    if [ -n "$creq" ] && [ -n "$chave" ] && dpkg --compare-versions "$chave" lt "$creq"; then
      echo "::notice::$c : CMake $chave < $creq demandé, CMake des backports de $DIST"
      apt-get install -y -q --no-install-recommends -t "$DIST-backports" cmake || die "$c : CMake >= $creq introuvable pour $DIST"
    fi
  fi

  # Debian 8 (GCC 4.9, dpkg 1.17) : C en gnu89 par défaut (C99 et C11 attendus par les sources
  # récentes : gnu11, défaut de GCC 5 et suivants) ; « hardening=+all » ajoute -pie à LDFLAGS,
  # ce qui casse l'édition de liens des bibliothèques partagées (PIE par défaut seulement depuis
  # Debian 9, par GCC lui-même)
  if [ "$DEBN" -le 8 ]; then
    export DEB_CFLAGS_APPEND="-std=gnu11"
    if grep -qE 'hardening=\+all' debian/rules && ! grep -qE 'hardening=\+all,-pie' debian/rules; then
      sed -i -E 's/hardening=\+all/hardening=+all,-pie/' debian/rules
      echo "::notice::$c : hardening=+all sans pie ($DIST)"
    fi
  fi

  log "$c : compilation ($(nproc) processeurs)"
  export DEB_BUILD_OPTIONS="nocheck noautodbgsym parallel=$(nproc)"
  export DPKG_GENSYMBOLS_CHECK_LEVEL=1
  local start
  start=$(date +%s)
  dpkg-buildpackage -b -us -uc
  echo "$c compilé en $(( ($(date +%s) - start) / 60 )) min"

  mv "$W"/*.deb "$OUT/"
  # pas de .buildinfo avant dpkg 1.18.11 (jessie)
  for f in "$W"/*.changes "$W"/*.buildinfo; do
    if [ -e "$f" ]; then mv "$f" "$OUT/"; fi
  done
  printf '%-14s %-32s donneur %s\n' "$c" "$newv" "$donor" >> "$OUT/build-info.txt"
  cd "$ROOT"
  rm -rf "$W"
  refresh_local_repo
}

for c in "${COMPS[@]}"; do
  build_component "$c"
done

log "Résultat ($DIST, $ARCH)"
cat "$OUT/build-info.txt"
ls -la "$OUT"
