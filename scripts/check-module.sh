#!/bin/bash
# Contrôle d'un module tusbd précompilé, sans le charger (le noyau du conteneur n'est pas le noyau visé) :
#
#   scripts/check-module.sh <tusbd.ko> <version du noyau> <en-têtes du noyau (…/build)>
#
# - vermagic : version du noyau visé ; si ce noyau est installé, vermagic identique à celui de ses
#   propres modules (SMP, preempt, mod_unload, modversions…) ;
# - symboles : chaque symbole utilisé par le module est exporté par le noyau (Module.symvers) ;
# - modversions : la somme (CRC) de chaque symbole est celle du noyau, sans quoi le noyau refuse
#   le module (« disagrees about version of symbol »).
# Utilisé par composants/tusbd-modules/build.sh (compilation) et scripts/smoke-test.sh (tests).
set -eu

ko=${1:?module} kver=${2:?version du noyau} kdir=${3:?en-têtes}
fail() { echo "::error::ÉCHEC module tusbd $kver : $*" >&2; exit 1; }
[ -f "$ko" ] || fail "$ko absent"

vm=$(modinfo -F vermagic "$ko")
[ "${vm%% *}" = "$kver" ] || fail "vermagic « $vm » : noyau différent de $kver"
ref=$(find "/lib/modules/$kver/kernel" -name '*.ko*' 2> /dev/null | head -1)
if [ -n "$ref" ]; then
  rvm=$(modinfo -F vermagic "$ref")
  [ "$(echo $vm)" = "$(echo $rvm)" ] || fail "vermagic « $vm » différent de celui du noyau installé « $rvm »"
  echo "OK   vermagic identique à celui des modules du noyau installé : $vm"
else
  echo "OK   vermagic : $vm"
fi
[ "$(modinfo -F name "$ko")" = tusbd ] || fail "nom du module différent de tusbd"

sv=$kdir/Module.symvers
[ -f "$sv" ] || fail "$sv absent"
undef=$(nm -u "$ko" | awk '{print $NF}' | sort -u)
[ -n "$undef" ] || fail "aucun symbole importé (module vide ?)"
missing=$(comm -23 <(echo "$undef") <(awk '{print $2}' "$sv" | sort -u))
[ -z "$missing" ] || fail "symboles non exportés par le noyau :
$missing"
echo "OK   $(echo "$undef" | wc -l) symboles importés, tous exportés par le noyau (Module.symvers)"

dump=$(modprobe --dump-modversions "$ko" 2> /dev/null || true)
if [ -n "$dump" ]; then
  bad=$(echo "$dump" | awk 'NR == FNR {crc[$2] = tolower($1); next}
         { s = $2; c = tolower($1); if (!(s in crc)) print s " : absent de Module.symvers"; else if (crc[s] != c) print s " : " c " (module) / " crc[s] " (noyau)" }' "$sv" -)
  [ -z "$bad" ] || fail "sommes de symboles (modversions) différentes du noyau :
$bad"
  echo "OK   modversions : $(echo "$dump" | wc -l) sommes identiques à celles du noyau"
elif grep -qs '^CONFIG_MODVERSIONS=y' "$kdir/.config" "$kdir/include/config/auto.conf"; then
  echo "::warning::$kver : modversions du module non lisibles par modprobe (format étendu ?), sommes non comparées"
else
  echo "OK   noyau sans modversions"
fi
