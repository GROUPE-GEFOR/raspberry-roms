#!/bin/bash
# Veille hebdomadaire des versions upstream des composants (lancée par .github/workflows/veille.yml).
#
# Pour chaque ligne de targets.conf (composant, distribution) dont upstream a publié une version plus
# récente que celle compilée :
#  - targets.conf est mis à jour (colonne upstream) et poussé ;
#  - la compilation de ce composant pour cette distribution est lancée (toutes ses architectures),
#    avec tests et publication, puis attendue (une compilation à la fois : la publication n'en
#    accepte qu'une en attente) ;
#  - en cas d'échec, la ligne revient à la version précédente, qui reste la version maximale de ce
#    composant sur cette distribution, et un ticket est ouvert (une seule fois tant qu'il est ouvert) ;
#    la veille ne retente pas cette version tant que le ticket est ouvert.
# Le packaging Debian donneur n'est pas changé automatiquement.
#
# Variables : GH_TOKEN, GITHUB_REPOSITORY, VEILLE_MENTION (ex. « @compte », notifié par e-mail),
# DRY_RUN=true pour un essai à blanc (rien n'est compilé, poussé ni signalé).
set -euo pipefail

REPO=${GITHUB_REPOSITORY:?}
MENTION=${VEILLE_MENTION:-}
DRY_RUN=${DRY_RUN:-false}
ROOT=$(pwd)

# --- dernière version upstream de chaque composant (sans préfixe « v »)
gh_latest() {   # $1 = dépôt GitHub, $2 = motif de version (regex), tags des Releases non préliminaires
  gh api "repos/$1/releases?per_page=50" --jq '.[] | select(.prerelease | not) | .tag_name' \
    | sed -E 's/^(v|pcsc-|ccid-)//' | grep -E "^$2\$" | sort -V | tail -1
}
latest() {
  case $1 in
    freerdp3)   gh_latest FreeRDP/FreeRDP '3\.[0-9]+\.[0-9]+' ;;
    freerdp2)   gh api 'repos/FreeRDP/FreeRDP/git/matching-refs/tags/2.11.' --jq '.[].ref' \
                  | sed 's|refs/tags/||' | grep -E '^2\.11\.[0-9]+$' | sort -V | tail -1 ;;
    remmina)    curl -fsS 'https://gitlab.com/api/v4/projects/Remmina%2FRemmina/repository/tags?per_page=50' \
                  | grep -oE '"name":"v[0-9]+\.[0-9]+\.[0-9]+"' | grep -oE '[0-9.]+' | sort -V | tail -1 ;;
    openh264)   gh_latest cisco/openh264 '[0-9]+\.[0-9]+\.[0-9]+' ;;
    libusb)     gh_latest libusb/libusb '1\.[0-9]+\.[0-9]+' ;;
    pcsc-lite)  gh_latest LudovicRousseau/PCSC '[0-9]+\.[0-9]+\.[0-9]+' ;;
    ccid)       gh_latest LudovicRousseau/CCID '[0-9]+\.[0-9]+\.[0-9]+' ;;
    pcsc-tools) gh_latest LudovicRousseau/pcsc-tools '[0-9]+\.[0-9]+\.[0-9]+' ;;
    usb-redirector) curl -fsSL https://www.incentivespro.com/downloads/usb-redirector-linux-x86_64.tar.gz \
                  | tar -xzO --wildcards '*/readme' | sed -n 's/.*USB Redirector for Linux v\([0-9.]*\).*/\1/p' | head -1 ;;
    *) echo "" ;;
  esac
}
archs() { case $1 in trixie) echo "amd64,armhf,arm64" ;; *) echo "i386,amd64,armhf,arm64" ;; esac; }

ensure_issue() {   # $1 titre, $2 corps
  if [ -n "$(gh issue list -R "$REPO" --state open --search "in:title \"$1\"" --json number --jq '.[].number')" ]; then
    echo "ticket déjà ouvert : $1"
  elif [ "$DRY_RUN" = true ]; then
    echo "[essai à blanc] ticket : $1"
  else
    gh issue create -R "$REPO" --title "$1" --body "$2" > /dev/null && echo "ticket créé : $1"
  fi
}
issue_open() { [ -n "$(gh issue list -R "$REPO" --state open --search "in:title \"$1\"" --json number --jq '.[].number')" ]; }

set_upstream() {   # $1 composant, $2 distribution, $3 version upstream (ou -) : colonne 4 de targets.conf
  awk -v c="$1" -v d="$2" -v u="$3" '
    !/^[[:space:]]*#/ && $1 == c && $2 == d { printf "%-13s %-13s %-27s %s\n", $1, $2, $3, u; next } { print }
  ' targets.conf > targets.conf.new && mv targets.conf.new targets.conf
}
push_targets() {   # $1 message
  git add targets.conf
  git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -m "$1"
  git pull -q --rebase && git push -q
}

declare -A LATEST
mapfile -t LINES < <(awk '!/^[[:space:]]*#/ && NF >= 4 {print $1, $2, $3, $4}' targets.conf)
for line in "${LINES[@]}"; do
  read -r comp dist donor upstream <<< "$line"
  [ -n "${LATEST[$comp]+x}" ] || LATEST[$comp]=$(latest "$comp" || true)
  new=${LATEST[$comp]}
  if [ -z "$new" ]; then echo "::warning::$comp : version upstream introuvable"; continue; fi
  current=$upstream
  case $current in deb:*) current=${current#deb:}; current=${current%-*} ;; esac
  if [ "$current" = "-" ]; then
    current=${donor#*:}; current=${current%-*}; current=$(echo "$current" | sed -E 's/[+~](dfsg|ds|repack)[0-9]*$//')
  fi
  if ! dpkg --compare-versions "$new" gt "$current"; then
    echo "à jour     $comp $dist : $current"
    continue
  fi
  title="Échec de compilation de $comp $new sur $dist"
  if issue_open "$title"; then
    echo "en échec   $comp $dist : $new (ticket ouvert), reste en $current"
    continue
  fi
  echo "nouvelle   $comp $dist : $current → $new"
  [ "$DRY_RUN" = true ] && continue

  set_upstream "$comp" "$dist" "$new"
  push_targets "Veille : $comp $new sur $dist"
  before=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  gh workflow run build.yml -R "$REPO" -f distributions="$dist" -f architectures="$(archs "$dist")" \
    -f composants="$comp" -f roms_rev=1 -f publish=true
  id=""
  for i in $(seq 1 30); do
    sleep 10
    id=$(gh run list -R "$REPO" --workflow build.yml -L 5 --json databaseId,createdAt,displayTitle \
         --jq ".[] | select(.createdAt >= \"$before\") | select(.displayTitle | contains(\"$comp\")) | .databaseId" | tail -1)
    [ -n "$id" ] && break
  done
  [ -n "$id" ] || { echo "::error::compilation de $comp $new sur $dist introuvable"; exit 1; }
  url="https://github.com/$REPO/actions/runs/$id"
  echo "compilation $url"
  gh run watch "$id" -R "$REPO" --interval 60 > /dev/null 2>&1 || true
  concl=$(gh run view "$id" -R "$REPO" --json conclusion --jq .conclusion)
  if [ "$concl" = success ]; then
    echo "publié     $comp $new sur $dist"
  else
    echo "échec      $comp $new sur $dist ($concl) : retour à $upstream"
    set_upstream "$comp" "$dist" "$upstream"
    push_targets "Veille : $comp $new ne passe pas sur $dist, retour à $current"
    ensure_issue "$title" \
"${MENTION:+$MENTION }La compilation automatique de **$comp $new** pour **$dist** a échoué (compilation ou tests) : $url

\`targets.conf\` est revenu à la version précédente (**$current**), qui reste la version maximale de $comp sur $dist. La veille ne retente pas $new tant que ce ticket est ouvert.

Pour adopter $new : corriger (hook du composant, donneur dans \`targets.conf\`…), mettre $new dans \`targets.conf\`, relancer **Compilation raspberry-roms** à la main, puis fermer ce ticket."
  fi
done
