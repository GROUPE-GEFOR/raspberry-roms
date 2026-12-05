# pcscd reste lancé (pas d'arrêt automatique après 60 s d'inactivité) : les lecteurs de cartes
# sont disponibles dans les sessions RDP dès leur branchement.
sed_once etc/pcscd.service.in 's/ --auto-exit//'

# polkitd n'existe que depuis Debian 12 : avant, policykit-1
if grep -qE '(^|[ ,])polkitd([ ,(]|$)' debian/control \
   && [ -z "$(apt-cache policy polkitd 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}')" ]; then
  echo "::notice::polkitd absent de $DIST : policykit-1 accepté"
  sed -i -E 's/(^|[ ,])polkitd([ ,(]|$)/\1polkitd | policykit-1\2/' debian/control
fi

# Packaging autotools (donneur ancien) : pcsc-lite récent active polkit par défaut et demande
# polkit >= 0.111, absent avant Debian 12 (0.105) : contrôle d'accès polkit désactivé, comme
# dans les pcsc-lite de ces distributions
pk=$(apt-cache policy libpolkit-gobject-1-dev 2> /dev/null | awk '/Candidate:/ {print $2}')
if [ -f configure.ac ] && grep -q 'polkit-gobject-1' configure.ac && ! grep -q meson debian/control \
   && { [ -z "$pk" ] || [ "$pk" = "(none)" ] || dpkg --compare-versions "$pk" lt 0.111; }; then
  echo "::notice::polkit ${pk:-absent} sur $DIST (0.111 demandé) : pcsc-lite sans polkit"
  sed_once debian/rules 's/(dh_auto_configure +--)/\1 --disable-polkit/'
  if grep -q libpolkit-gobject-1-dev debian/control; then
    python3 "$CONTROL" unrelation source libpolkit-gobject-1-dev
  fi
  for f in debian/*.install; do
    if [ -f "$f" ]; then sed -i '/polkit-1/d' "$f"; fi
  done
fi

# Donneur ancien : documents qu'un pcsc-lite récent n'installe plus (ex. install_spy.sh) retirés
for f in debian/*.docs; do
  [ -f "$f" ] || continue
  for d in $(grep -oE '^(debian/tmp/)?usr/share/doc/pcsc-lite/[^[:space:]]+' "$f" || true); do
    n=${d##*/}
    if ! grep -rqsF --include=Makefile.am --include=meson.build --exclude-dir=debian "$n" .; then
      echo "::notice::$f : $n n'est plus installé par pcsc-lite $up, retiré"
      sed -i "\#^$d\$#d" "$f"
    fi
  done
done

# Donneur 1.x : la bibliothèque d'espionnage libpcscspy (paquet -dev, préchargée par pcsc-spy, aucun
# programme n'est lié à elle) n'exporte plus ces variables et fonctions depuis pcsc-lite 2.0
if [ -f debian/libpcsclite-dev.symbols ] && dpkg --compare-versions "$up" ge 2; then
  sed -i -E '/ (g_rgSCard(Raw|T0|T1)Pci|pcsc_stringify_error)@Base/d' debian/libpcsclite-dev.symbols
fi

# Compte pcscd : « u! » (compte verrouillé) n'est compris que par systemd-sysusers 256 et suivants
sd=$(apt-cache policy systemd | awk '/Candidate:/ {print $2}')
if [ -n "$sd" ] && dpkg --compare-versions "$sd" lt 256 && grep -q '^u!' etc/pcscd-sysusers.conf; then
  echo "::notice::systemd $sd sur $DIST : « u! » remplacé par « u » dans pcscd-sysusers.conf"
  sed -i 's/^u!/u/' etc/pcscd-sysusers.conf
fi
