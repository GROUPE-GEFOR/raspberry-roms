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

# Packaging autotools (pcsc-lite 2.4.1 et avant) : seul meson remplace @requires_polkit@ dans
# pcscd.service ; laissé brut, la ligne (sans « = ») empêche systemd 241 (buster) de charger le service
if [ -f etc/Makefile.am ] && ! grep -q meson debian/control \
   && grep -q '^@requires_polkit@$' etc/pcscd.service.in && ! grep -q requires_polkit etc/Makefile.am; then
  if grep -q -- '--disable-polkit' debian/rules; then
    echo "::notice::pcscd.service : @requires_polkit@ retiré (sans polkit)"
    sed_once etc/pcscd.service.in '/^@requires_polkit@$/d'
  else
    echo "::notice::pcscd.service : @requires_polkit@ remplacé par Requires=polkit.service"
    sed_once etc/pcscd.service.in 's/^@requires_polkit@$/Requires=polkit.service/'
  fi
fi

# pcsc-lite 2.x : libpcsclite.so.1 n'est qu'un relais qui charge (dlopen) libpcsclite_real.so.1,
# absente du libpcsclite1.install d'un donneur 1.x (dh_missing, niveau < 13, ne fait que la signaler) :
# sans elle, aucun programme client ne joint pcscd
if [ -f debian/libpcsclite1.install ] && grep -qs libpcsclite_real src/Makefile.am meson.build \
   && ! grep -q libpcsclite_real debian/libpcsclite1.install; then
  real=$(sed -n -E 's/libpcsclite\.so\.1\*?$/libpcsclite_real.so.1*/p' debian/libpcsclite1.install | head -1)
  [ -n "$real" ] || die "debian/libpcsclite1.install : ligne libpcsclite.so.1 introuvable"
  echo "::notice::libpcsclite1 : $real ajouté (donneur 1.x)"
  echo "$real" >> debian/libpcsclite1.install
fi

# systemd sans le groupe @system-service (présent dans 241, buster ; absent de 232, stretch, et de 215,
# jessie) : le groupe inconnu est ignoré, la liste d'appels autorisés de pcscd.service reste vide et
# pcscd est tué par seccomp (SIGSYS) dès son démarrage. Filtre d'appels retiré, comme les pcscd de
# ces distributions, qui n'en ont pas.
sd=$(apt-cache policy systemd | awk '/Candidate:/ {print $2}')
if [ -n "$sd" ] && [ "$sd" != "(none)" ] && dpkg --compare-versions "$sd" lt 241 \
   && grep -q '^SystemCallFilter=@system-service' etc/pcscd.service.in; then
  echo "::notice::systemd $sd sur $DIST : sans @system-service, filtre d'appels retiré de pcscd.service"
  sed_once etc/pcscd.service.in '/^SystemCallFilter=/d'
fi

# polkit avec GLib 2.64 à 2.75 (bullseye, bookworm) : GLib crée les threads de ses pools avec
# sched_setattr (ordonnancement hérité du thread parent), appel du groupe @resources que pcscd.service
# interdit : pcscd est tué par seccomp (SIGSYS, appel 380 sur armhf) dès qu'il consulte polkit.
# GLib 2.76 ne fait plus cet appel (trixie). Seul sched_setattr est réautorisé.
glib=$(apt-cache policy libglib2.0-dev 2> /dev/null | awk '/Candidate:/ {print $2}')
if grep -q '^SystemCallFilter=~.*@resources' etc/pcscd.service.in \
   && grep -q libpolkit-gobject-1-dev debian/control && ! grep -q -- '--disable-polkit' debian/rules \
   && [ -n "$glib" ] && [ "$glib" != "(none)" ] \
   && dpkg --compare-versions "$glib" ge 2.64 && dpkg --compare-versions "$glib" lt 2.76; then
  echo "::notice::GLib $glib sur $DIST : sched_setattr autorisé dans pcscd.service"
  sed_once etc/pcscd.service.in '/^SystemCallFilter=~.*@resources/a\
# GLib < 2.76 (polkit) : threads créés avec sched_setattr (raspberry-roms)\
SystemCallFilter=sched_setattr'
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

# Donneur 1.x (jessie à buster) : pcscd 2.x tourne sous le compte pcscd (User= de pcscd.service,
# SocketUser= de pcscd.socket), que ce packaging ne crée pas (dh_installsysusers n'existe pas avant
# debhelper 13) : sans lui, pcscd.socket ne démarre pas (« Failed to resolve user pcscd »).
# Fichier sysusers.d installé, compte créé par le postinst, avant le démarrage du socket (#DEBHELPER#).
if grep -q '^User=pcscd' etc/pcscd.service.in && [ -f etc/pcscd-sysusers.conf ] \
   && ! grep -qs sysusers debian/rules debian/pcscd.install debian/pcscd.postinst; then
  [ ! -f debian/pcscd.postinst ] || die "debian/pcscd.postinst du donneur : création du compte pcscd à revoir"
  echo "::notice::pcscd : compte système pcscd créé par le postinst (donneur sans sysusers)"
  mkdir -p debian/roms-sysusers
  cp etc/pcscd-sysusers.conf debian/roms-sysusers/pcscd.conf
  echo "debian/roms-sysusers/pcscd.conf usr/lib/sysusers.d" >> debian/pcscd.install
  cat > debian/pcscd.postinst << 'EOF'
#!/bin/sh
set -e
# compte système pcscd (User= de pcscd.service, SocketUser= de pcscd.socket) (raspberry-roms)
if [ "$1" = configure ] && ! getent passwd pcscd > /dev/null; then
  if command -v systemd-sysusers > /dev/null; then
    systemd-sysusers pcscd.conf
  elif command -v adduser > /dev/null; then
    adduser --quiet --system --group --no-create-home --home /nonexistent --gecos "PC/SC Smart Card Daemon" pcscd
  fi
fi
#DEBHELPER#
EOF
fi
