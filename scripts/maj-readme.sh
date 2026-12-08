#!/bin/bash
# Met à jour le tableau des versions du README d'après les paquets publiés, puis le pousse.
#
#   scripts/maj-readme.sh <paquets.txt> [branche]
#
# À lancer dans un clone du dépôt dont « origin » accepte le push (checkout d'Actions avec
# contents: write). Repart de la dernière version de la branche (la veille peut avoir poussé
# targets.conf entre-temps) ; réessaie si le push est refusé.
set -euo pipefail

# Tout dans une fonction : bash lit le script en entier avant le checkout, qui peut le remplacer
main() {
  local paquets branche essai
  paquets=$(realpath "${1:?paquets.txt}")
  branche=${2:-master}

  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

  for essai in 1 2 3 4 5; do
    git fetch -q origin "$branche"
    git checkout -q -f -B "$branche" "origin/$branche"
    python3 scripts/readme-versions.py "$paquets" README.md
    if git diff --quiet README.md; then return 0; fi
    git diff README.md
    git commit -q -m "README : versions publiées" README.md
    if git push -q origin "$branche"; then return 0; fi
    echo "push refusé, nouvel essai ($essai)"; sleep 10
  done
  return 1
}
main "$@"; exit
