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
# Ensuite, suivi des noyaux des modules tusbd précompilés (fin du fichier).
#
# Variables : GH_TOKEN, GITHUB_REPOSITORY, VEILLE_MENTION (ex. « @compte », notifié par e-mail),
# DRY_RUN=true pour un essai à blanc (rien n'est compilé, poussé ni signalé) ;
# avec DRY_RUN=true, TEST_LAUNCH=true lance quand même la première compilation détectée, SANS
# publication, vérifie que le run est bien créé et retrouvé, puis l'annule (essai du lancement).
set -euo pipefail

REPO=${GITHUB_REPOSITORY:?}
MENTION=${VEILLE_MENTION:-}
DRY_RUN=${DRY_RUN:-false}
TEST_LAUNCH=${TEST_LAUNCH:-false}
TEST_LAUNCHED=no
# Le job de la veille est limité à 350 min : pas de nouvelle compilation après 260 min (une
# compilation complète d'un composant dure au plus 1 h 30) ; le reste attend la semaine suivante.
# Sinon, le job pourrait être arrêté pendant une compilation, targets.conf resterait à la nouvelle
# version sans retour en arrière en cas d'échec.
START=$(date +%s)
time_left() {   # $1 : ce qui serait lancé
  if [ $(( $(date +%s) - START )) -gt $((260 * 60)) ]; then
    echo "reporté    $1 : durée de la veille dépassée, à la semaine prochaine"
    return 1
  fi
}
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
    usb-redirector|tusbd-modules) curl -fsSL https://www.incentivespro.com/downloads/usb-redirector-linux-x86_64.tar.gz \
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
  # Identité dans la config du dépôt (pas « git -c » sur le seul commit) : le « pull --rebase »
  # réécrit ce commit quand origin a avancé (README poussé par build.yml) et l'exige aussi.
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  git add targets.conf
  git commit -q -m "$1"
  git pull -q --rebase && git push -q
}
# run_build <distribution> <architectures> <composant> [essai] : lance build.yml (tests et publication),
# attend sa fin ; résultat dans RUN_URL et RUN_CONCL (success, failure…).
# « essai » : sans publication, run retrouvé puis annulé aussitôt (essai du lancement).
run_build() {
  local before id="" i publish=true
  [ "${4:-}" != essai ] || publish=false
  before=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  gh workflow run build.yml -R "$REPO" -f distributions="$1" -f architectures="$2" \
    -f composants="$3" -f roms_rev=1 -f publish=$publish
  for i in $(seq 1 30); do
    sleep 10
    id=$(gh run list -R "$REPO" --workflow build.yml -L 5 --json databaseId,createdAt,displayTitle \
         --jq ".[] | select(.createdAt >= \"$before\") | select(.displayTitle | contains(\"$1 / $2 $3 \")) | .databaseId" | tail -1)
    [ -n "$id" ] && break
  done
  [ -n "$id" ] || { echo "::error::compilation de $3 sur $1 ($2) introuvable"; exit 1; }
  RUN_URL="https://github.com/$REPO/actions/runs/$id"
  echo "compilation $RUN_URL"
  if [ $publish = false ]; then
    gh run cancel "$id" -R "$REPO" > /dev/null 2>&1 || true
    echo "[essai du lancement] run $id créé par la veille et retrouvé, puis annulé (sans publication)"
    RUN_CONCL=essai
    return 0
  fi
  gh run watch "$id" -R "$REPO" --interval 60 > /dev/null 2>&1 || true
  RUN_CONCL=$(gh run view "$id" -R "$REPO" --json conclusion --jq .conclusion)
}
# essai à blanc : avec TEST_LAUNCH=true, la première compilation détectée est réellement lancée
# (sans publication), retrouvée puis annulée
test_launch() {   # $1 distribution, $2 architectures, $3 composant
  if [ "$TEST_LAUNCH" = true ] && [ $TEST_LAUNCHED = no ]; then
    TEST_LAUNCHED=yes
    run_build "$1" "$2" "$3" essai
  fi
}

declare -A LATEST
mapfile -t LINES < <(awk '!/^[[:space:]]*#/ && NF >= 4 {print $1, $2, $3, $4}' targets.conf)
for line in "${LINES[@]}"; do
  read -r comp dist donor upstream <<< "$line"
  [ -n "${LATEST[$comp]+x}" ] || LATEST[$comp]=$(latest "$comp" || true)
  new=${LATEST[$comp]}
  if [ -z "$new" ]; then echo "::warning::$comp : version upstream introuvable"; continue; fi
  current=$upstream
  # « deb:<version> » : plafond choisi pour une distribution ancienne (les versions suivantes ne
  # compilent pas), pas de suivi automatique : sinon, nouvelle tentative vouée à l'échec chaque semaine
  case $current in deb:*)
    echo "plafond    $comp $dist : $upstream (non suivi ; $new disponible)"
    continue ;;
  esac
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
  if [ "$DRY_RUN" = true ]; then test_launch "$dist" "$(archs "$dist")" "$comp"; continue; fi
  time_left "$comp $new sur $dist" || continue

  set_upstream "$comp" "$dist" "$new"
  push_targets "Veille : $comp $new sur $dist"
  run_build "$dist" "$(archs "$dist")" "$comp"
  url=$RUN_URL concl=$RUN_CONCL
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

# --- Noyaux des modules tusbd précompilés (composant tusbd-modules, composants/tusbd-modules/saveurs).
# Pour chaque saveur, dernière version du paquet d'en-têtes linux-headers-<saveur> : Debian (sécurité
# et mises à jour comprises, sans backports ; distributions archivées figées, non suivies) ou Raspberry
# Pi (archive.raspberrypi.com). Si les modules de ce noyau ne sont pas publiés (paquets.txt de
# gh-pages), compilation de tusbd-modules pour cette distribution et les architectures concernées.
# En cas d'échec : un ticket par noyau, la veille ne retente pas ce noyau tant qu'il est ouvert.
ksan() { local v=${1#*:}; echo "$v" | tr -- '-~:' '...'; }
INDEX=$(mktemp -d)
packages_index() {   # $1 URL d'un index Packages(.xz|.gz) : fichier local (téléchargé une seule fois)
  local f
  f="$INDEX/$(echo "$1" | md5sum | cut -c1-16)"
  if [ ! -e "$f" ]; then
    case $1 in
      *.xz) curl -fsSL --retry 3 "$1" | xz -dc > "$f" 2> /dev/null || : > "$f" ;;
      *.gz) curl -fsSL --retry 3 "$1" | gzip -dc > "$f" 2> /dev/null || : > "$f" ;;
    esac
  fi
  echo "$f"
}
headers_version() {   # $1 distribution, $2 architecture, $3 origine (debian|rpi), $4 saveur
  local urls=() u v max=""
  case $3 in
    debian)
      case $1 in jessie|stretch|buster|bullseye) return 0 ;; esac   # archivée : noyau figé
      urls=("https://deb.debian.org/debian/dists/$1/main/binary-$2/Packages.xz"
            "https://deb.debian.org/debian/dists/$1-updates/main/binary-$2/Packages.xz"
            "https://deb.debian.org/debian-security/dists/$1-security/main/binary-$2/Packages.xz") ;;
    rpi)
      urls=("https://archive.raspberrypi.com/debian/dists/$1/main/binary-$2/Packages.gz") ;;
  esac
  for u in "${urls[@]}"; do
    while read -r v; do
      if [ -z "$max" ] || dpkg --compare-versions "$v" gt "$max"; then max=$v; fi
    done < <(awk -v p="linux-headers-$4" '$0 == "Package: " p {f = 1; next} /^Package:/ {f = 0} f && /^Version:/ {print $2}' \
             "$(packages_index "$u")")
  done
  echo "$max"
}

if git fetch -q origin gh-pages --depth 1; then git show FETCH_HEAD:paquets.txt > "$INDEX/paquets.txt"; else : > "$INDEX/paquets.txt"; fi
declare -A KARCHS KTITLES
while read -r dist arch origin fl; do
  up=$(awk -v d="$dist" '!/^[[:space:]]*#/ && $1 == "tusbd-modules" && $2 == d {print $4}' targets.conf)
  [ -n "$up" ] || continue   # tusbd-modules pas compilé pour cette distribution
  hver=$(headers_version "$dist" "$arch" "$origin" "$fl")
  if [ -z "$hver" ]; then
    case $origin-$dist in debian-jessie|debian-stretch|debian-buster|debian-bullseye) ;;
      *) echo "::warning::linux-headers-$fl introuvable ($dist $arch, $origin)" ;; esac
    continue
  fi
  prefix="$up+$(ksan "$hver")-roms"
  if awk -v d="$dist" -v a="$arch" -v p="tusbd-modules-$fl" -v v="$prefix" \
       '$1 == d && $2 == a && $3 == p && index($4, v) == 1 {found = 1} END {exit !found}' "$INDEX/paquets.txt"; then
    echo "à jour     tusbd-modules-$fl $dist $arch : noyau $hver"
    continue
  fi
  title="Échec de compilation des modules tusbd pour le noyau $fl $hver sur $dist"
  if issue_open "$title"; then
    echo "en échec   tusbd-modules-$fl $dist $arch : noyau $hver (ticket ouvert)"
    continue
  fi
  echo "nouveau    tusbd-modules-$fl $dist $arch : noyau $hver"
  KTITLES[$dist]="${KTITLES[$dist]:-}$title"$'\n'
  case ",${KARCHS[$dist]:-}," in *",$arch,"*) ;; *) KARCHS[$dist]="${KARCHS[$dist]:+${KARCHS[$dist]},}$arch" ;; esac
done < <(awk '!/^[[:space:]]*#/ && NF == 4' composants/tusbd-modules/saveurs)

for dist in "${!KARCHS[@]}"; do
  echo "noyaux     tusbd-modules $dist : compilation pour ${KARCHS[$dist]}"
  if [ "$DRY_RUN" = true ]; then test_launch "$dist" "${KARCHS[$dist]}" tusbd-modules; continue; fi
  time_left "tusbd-modules $dist" || continue
  run_build "$dist" "${KARCHS[$dist]}" tusbd-modules
  if [ "$RUN_CONCL" = success ]; then
    echo "publié     tusbd-modules $dist (${KARCHS[$dist]})"
    continue
  fi
  echo "échec      tusbd-modules $dist (${KARCHS[$dist]}) : $RUN_CONCL"
  while read -r title; do
    [ -n "$title" ] || continue
    ensure_issue "$title" \
"${MENTION:+$MENTION }La compilation automatique des modules tusbd précompilés pour **$dist** (${KARCHS[$dist]}) a échoué (compilation ou tests) : $RUN_URL

Noyau concerné : ${title#Échec de compilation des modules tusbd pour le }. Les postes gardent tusbd-dkms (repli) pour ce noyau. La veille ne retente pas ce noyau tant que ce ticket est ouvert.

Pour corriger : adapter \`composants/tusbd-modules/build.sh\` (ou les tests), relancer **Compilation raspberry-roms** à la main (composant \`tusbd-modules\`), puis fermer ce ticket."
  done <<< "${KTITLES[$dist]}"
done
rm -rf "$INDEX"
