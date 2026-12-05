#!/bin/bash
# Ajoute les paquets compilés au dépôt APT signé (contenu de la branche gh-pages).
#
#   APT_GPG_PRIVATE_KEY=... scripts/publish-apt.sh <dossier gh-pages> <dossier des artefacts debs-*>
#
# Artefacts : debs-<distribution>-<architecture>/. Un seul composant APT, main.
# reprepro refuse de republier une version déjà présente avec un contenu différent :
# dans ce cas, relancer la compilation avec une révision roms supérieure.
set -euo pipefail

SITE=$(realpath "${1:?dossier gh-pages}")
DL=$(realpath "${2:?dossier des artefacts}")
ROOT=$(pwd)

[ -n "${APT_GPG_PRIVATE_KEY:-}" ] || { echo "::error::secret APT_GPG_PRIVATE_KEY absent" >&2; exit 1; }
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
echo "$APT_GPG_PRIVATE_KEY" | gpg --batch --quiet --import
KEYID=$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr/ {print $10; exit}')
echo "Clé de signature : $KEYID"

REPREPRO=(reprepro --basedir "$SITE/.reprepro" --outdir "$SITE")
mkdir -p "$SITE/.reprepro/conf"
sed "s/@KEYID@/$KEYID/" "$ROOT/apt/distributions" > "$SITE/.reprepro/conf/distributions"

ALL_SEEN=()
for dir in "$DL"/debs-*; do
  name=${dir##*/debs-}
  dist=${name%-*}
  arch=${name##*-}
  grep -q "^Codename: $dist\$" "$ROOT/apt/distributions" \
    || { echo "::error::distribution $dist absente de apt/distributions" >&2; exit 1; }
  # Paquets « all » : compilés sur chaque architecture, à l'octet près différents. Un seul
  # exemplaire par version : celui déjà dans le dépôt, sinon le premier rencontré.
  debs=()
  for deb in "$dir"/*.deb; do
    f=${deb##*/}
    case $f in *-dbgsym_*) continue ;; esac
    if [[ $f == *_all.deb ]]; then
      if [ -n "$(find "$SITE/pool" -name "$f" -print -quit 2> /dev/null)" ] || printf '%s\n' "${ALL_SEEN[@]:-}" | grep -qxF "$dist/$f"; then
        continue
      fi
      ALL_SEEN+=("$dist/$f")
    fi
    debs+=("$deb")
  done
  echo "--- $dist / $arch : ${#debs[@]} paquets"
  [ ${#debs[@]} -gt 0 ] || continue
  "${REPREPRO[@]}" -C main includedeb "$dist" "${debs[@]}"
done
# Composant retiré de targets.conf pour une distribution (ex. freerdp2 sur trixie) : ses paquets
# sont retirés du dépôt APT (ils restent dans les Releases)
for dist in $(awk '/^Codename:/ {print $2}' "$ROOT/apt/distributions"); do
  allowed=$(awk -v d="$dist" '!/^[[:space:]]*#/ && NF && $2 == d {print $1}' "$ROOT/targets.conf" \
            | while read -r c; do (SRC=""; . "$ROOT/composants/$c/conf"; echo "$SRC"); done)
  for src in $("${REPREPRO[@]}" --list-format '${$source}\n' list "$dist" | sort -u); do
    if ! printf '%s\n' "$allowed" | grep -qxF "$src"; then
      echo "--- $dist : paquet source $src retiré du dépôt (absent de targets.conf)"
      "${REPREPRO[@]}" removesrc "$dist" "$src"
    fi
  done
done
"${REPREPRO[@]}" export

gpg --export-options export-minimal --export "$KEYID" > "$SITE/raspberry-roms.gpg"
gpg --export-options export-minimal --armor --export "$KEYID" > "$SITE/raspberry-roms.asc"
# apt de Debian 13 (sqv) refuse une clé liée par une signature SHA-1 (digest algo 2)
if gpg --list-packets "$SITE/raspberry-roms.gpg" | grep -q 'digest algo 2,'; then
  echo "::error::clé APT liée par une signature SHA-1 : refusée par Debian 13, à re-signer en SHA-512" >&2
  exit 1
fi
cp "$ROOT/apt/index.html" "$SITE/index.html"
touch "$SITE/.nojekyll"
{
  for dist in $(awk '/^Codename:/ {print $2}' "$ROOT/apt/distributions"); do
    echo "== $dist"
    "${REPREPRO[@]}" list "$dist" || true
  done
} > "$SITE/paquets.txt"
cat "$SITE/paquets.txt"
