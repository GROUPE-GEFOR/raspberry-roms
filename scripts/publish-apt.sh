#!/bin/bash
# Ajoute les paquets compilés au dépôt APT signé (contenu de la branche gh-pages).
#
#   APT_GPG_PRIVATE_KEY=... scripts/publish-apt.sh <dossier gh-pages> <dossier des artefacts debs-*>
#
# Artefacts : debs-<distribution>-<architecture>/. Un seul composant APT, main.
# Le dépôt garde les 3 dernières versions de chaque paquet source par distribution (retour
# arrière possible avec apt) ; les plus anciennes restent dans les Releases GitHub.
# Pool et index : scripts/apt-index.py. Release : apt-ftparchive, signé par gpg (InRelease, Release.gpg).
# Le reprepro de Debian 13 (5.3.2) ne sait garder qu'une version par paquet : il n'est plus utilisé.
set -euo pipefail

SITE=$(realpath "${1:?dossier gh-pages}")
DL=$(realpath "${2:?dossier des artefacts}")
ROOT=$(pwd)
KEEP=3

[ -n "${APT_GPG_PRIVATE_KEY:-}" ] || { echo "::error::secret APT_GPG_PRIVATE_KEY absent" >&2; exit 1; }
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'rm -rf "$GNUPGHOME"' EXIT
echo "$APT_GPG_PRIVATE_KEY" | gpg --batch --quiet --import
KEYID=$(gpg --list-secret-keys --with-colons | awk -F: '/^fpr/ {print $10; exit}')
echo "Clé de signature : $KEYID"

# Ancienne base reprepro : plus utilisée (le pool est conservé tel quel)
rm -rf "$SITE/.reprepro"

python3 "$ROOT/scripts/apt-index.py" "$SITE" "$DL" "$ROOT" "$KEEP"

# Release signé, par distribution (champs de apt/distributions)
for dist in $(awk '/^Codename:/ {print $2}' "$ROOT/apt/distributions"); do
  get() { awk -v RS= -v d="$dist" -v k="$1" '$0 ~ "Codename: " d "\n" {n = split($0, l, "\n"); for (i = 1; i <= n; i++) if (index(l[i], k ": ") == 1) print substr(l[i], length(k) + 3)}' "$ROOT/apt/distributions"; }
  rel="$SITE/dists/$dist"
  apt-ftparchive \
    -o APT::FTPArchive::Release::Origin="$(get Origin)" \
    -o APT::FTPArchive::Release::Label="$(get Label)" \
    -o APT::FTPArchive::Release::Suite="$(get Suite)" \
    -o APT::FTPArchive::Release::Codename="$dist" \
    -o APT::FTPArchive::Release::Architectures="$(get Architectures)" \
    -o APT::FTPArchive::Release::Components=main \
    -o APT::FTPArchive::Release::Description="$(get Description)" \
    release "$rel" > "$SITE/Release.tmp"
  mv "$SITE/Release.tmp" "$rel/Release"
  gpg --batch --yes --default-key "$KEYID" --digest-algo SHA512 --clearsign -o "$rel/InRelease" "$rel/Release"
  gpg --batch --yes --default-key "$KEYID" --digest-algo SHA512 -abs -o "$rel/Release.gpg" "$rel/Release"
done

gpg --export-options export-minimal --export "$KEYID" > "$SITE/raspberry-roms.gpg"
gpg --export-options export-minimal --armor --export "$KEYID" > "$SITE/raspberry-roms.asc"
# apt de Debian 13 (sqv) refuse une clé liée par une signature SHA-1 (digest algo 2)
if gpg --list-packets "$SITE/raspberry-roms.gpg" | grep -q 'digest algo 2,'; then
  echo "::error::clé APT liée par une signature SHA-1 : refusée par Debian 13, à re-signer en SHA-512" >&2
  exit 1
fi
cp "$ROOT/apt/index.html" "$SITE/index.html"
touch "$SITE/.nojekyll"
cat "$SITE/paquets.txt"
