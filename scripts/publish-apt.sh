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

for dir in "$DL"/debs-*; do
  name=${dir##*/debs-}
  dist=${name%-*}
  arch=${name##*-}
  grep -q "^Codename: $dist\$" "$ROOT/apt/distributions" \
    || { echo "::error::distribution $dist absente de apt/distributions" >&2; exit 1; }
  mapfile -t debs < <(ls "$dir"/*.deb | grep -v -- '-dbgsym_')
  echo "--- $dist / $arch : ${#debs[@]} paquets"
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

gpg --export "$KEYID" > "$SITE/raspberry-roms.gpg"
gpg --armor --export "$KEYID" > "$SITE/raspberry-roms.asc"
cp "$ROOT/apt/index.html" "$SITE/index.html"
touch "$SITE/.nojekyll"
{
  for dist in $(awk '/^Codename:/ {print $2}' "$ROOT/apt/distributions"); do
    echo "== $dist"
    "${REPREPRO[@]}" list "$dist" || true
  done
} > "$SITE/paquets.txt"
cat "$SITE/paquets.txt"
