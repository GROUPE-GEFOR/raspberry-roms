#!/bin/bash
# Teste les paquets compilés dans un conteneur debian:<distribution> neuf, de la même architecture :
#
#   docker run --rm -v "$PWD:/src" -w /src debian:<distribution> bash scripts/smoke-test.sh <distribution>
#
# Installation depuis un dépôt local prioritaire (comme le dépôt raspberry-roms sur les postes),
# bibliothèques toutes résolues, connexion RDP réelle avec les arguments des raccourcis
# (scripts/test-freerdp.sh), FreeRDP 2 et 3 côte à côte avec update-alternatives, OpenH264,
# pcscd, ccid et Remmina.
# Sans pipefail : « commande | grep -q » est jugé sur grep seul (grep -q s'arrête au premier
# résultat, la commande reçoit alors SIGPIPE).
set -eu

DIST=${1:?distribution}
ARCH=$(dpkg --print-architecture)
OUT=/src/out/$DIST-$ARCH

ok()   { echo "OK   $*"; }
fail() { echo "::error::ÉCHEC $*" >&2; exit 1; }
has()  { ls "$OUT"/"$1"_*.deb > /dev/null 2>&1; }

export DEBIAN_FRONTEND=noninteractive
. /src/scripts/apt-archive.sh "$DIST"
apt_update_retry
apt-get install -y -q --no-install-recommends dpkg-dev ca-certificates file

(cd "$OUT" && dpkg-scanpackages --multiversion . > Packages 2> /dev/null)
echo "deb [trusted=yes] file:$OUT ./" > /etc/apt/sources.list.d/local.list
printf 'Package: *\nPin: origin ""\nPin-Priority: 1001\n' > /etc/apt/preferences.d/local
apt-get update -q

PKGS=()
for p in freerdp-x11 freerdp-wayland freerdp2-x11 freerdp2-wayland remmina remmina-plugin-rdp \
         pcscd libccid pcsc-tools libusb-1.0-0 libopenh264-8 usb-redirector tusbd-dkms; do
  if has "$p"; then PKGS+=("$p"); fi
done
# modules tusbd précompilés (composant tusbd-modules) : testés à la fin
MODS=$(ls "$OUT"/tusbd-modules-*.deb 2> /dev/null || true)
[ ${#PKGS[@]} -gt 0 ] || [ -n "$MODS" ] || fail "aucun paquet à tester dans $OUT"
if [ ${#PKGS[@]} -gt 0 ]; then
  apt-get install -y -q "${PKGS[@]}" xvfb xauth
fi

echo "--- paquets raspberry-roms installés"
dpkg-query -W -f '${Package} ${Version}\n' | grep -- '-roms' | sort | tee /tmp/roms.txt || true
for p in ${PKGS[@]+"${PKGS[@]}"}; do
  grep -q "^$p .*-roms" /tmp/roms.txt || fail "$p ne vient pas de raspberry-roms"
done
ok "${#PKGS[@]} paquets demandés, tous en version roms"

echo "--- bibliothèques"
missing=$(dpkg-query -W -f '${Package}\n' | while read -r p; do
  grep -q "^$p " /tmp/roms.txt || continue
  dpkg -L "$p" | while read -r f; do
    [ -f "$f" ] && file -b "$f" | grep -q '^ELF' || continue
    ldd "$f" 2> /dev/null | grep 'not found' | sed "s|^|$f :|"
  done
done)
[ -z "$missing" ] || fail "bibliothèques introuvables :
$missing"
ok "toutes les bibliothèques des paquets roms sont résolues"

if has freerdp-x11; then
  xfreerdp3 /version | tee /tmp/v3
  grep -q 'version 3\.' /tmp/v3 || fail "xfreerdp3 /version"
  ok "xfreerdp3 : $(head -1 /tmp/v3)"
  ldd "$(readlink -f /usr/bin/xfreerdp3)" /usr/lib/*/libfreerdp3.so.3 | grep -q libopenh264 \
    || fail "FreeRDP 3 n'est pas lié à OpenH264"
  ok "FreeRDP 3 lié à OpenH264"
fi
if has freerdp2-x11; then
  xvfb-run -a -s "-screen 0 1280x1024x24" xfreerdp2 /version 2>&1 | tee /tmp/v2
  grep -q 'version 2\.' /tmp/v2 || fail "xfreerdp2 /version"
  ok "xfreerdp2 : $(head -1 /tmp/v2)"
  [ ! -e /usr/bin/xfreerdp ] || [ -L /usr/bin/xfreerdp ] || fail "/usr/bin/xfreerdp n'est pas un lien"
fi

# Connexion RDP réelle avec les arguments des raccourcis (obligatoire avant toute publication)
if has freerdp-x11 || has freerdp2-x11; then
  echo "--- connexion RDP avec les arguments des raccourcis"
  # serveur de test : celui de FreeRDP 3, ou de FreeRDP 2 s'il est seul (Debian 8 et 9)
  if has freerdp-shadow-x11; then shadow=freerdp-shadow-x11
  elif has freerdp2-shadow-x11 && ! has freerdp-x11; then shadow=freerdp2-shadow-x11
  else fail "freerdp-shadow-x11 absent : pas de serveur pour le test de connexion"
  fi
  apt-get install -y -q "$shadow" procps pulseaudio pulseaudio-utils libasound2-plugins > /dev/null
  clients=()
  if has freerdp-x11; then clients+=(xfreerdp3); fi
  if has freerdp2-x11; then clients+=(xfreerdp2); fi
  bash /src/scripts/test-freerdp.sh "${clients[@]}"
fi

if has freerdp-x11 && has freerdp2-x11; then
  echo "--- update-alternatives"
  update-alternatives --display freerdp
  [ "$(readlink -f /usr/bin/xfreerdp)" = /usr/bin/xfreerdp3 ] || fail "xfreerdp ne pointe pas vers FreeRDP 3 par défaut"
  [ "$(readlink -f /usr/bin/freerdp)" = /usr/bin/xfreerdp3 ] || fail "freerdp ne pointe pas vers FreeRDP 3 par défaut"
  ok "par défaut : freerdp et xfreerdp → FreeRDP 3"
  update-alternatives --set freerdp /usr/bin/freerdp2
  [ "$(readlink -f /usr/bin/xfreerdp)" = /usr/bin/xfreerdp2 ] || fail "bascule vers FreeRDP 2"
  xvfb-run -a -s "-screen 0 1280x1024x24" xfreerdp /version 2>&1 | grep -q 'version 2\.' || fail "xfreerdp après bascule vers FreeRDP 2"
  [ "$(readlink -f /usr/bin/wlfreerdp)" = /usr/bin/wlfreerdp2 ] || fail "wlfreerdp après bascule vers FreeRDP 2"
  ok "bascule vers FreeRDP 2 (xfreerdp, wlfreerdp)"
  update-alternatives --auto freerdp
  xvfb-run -a -s "-screen 0 1280x1024x24" xfreerdp /version 2>&1 | grep -q 'version 3\.' || fail "retour automatique à FreeRDP 3"
  ok "retour automatique à FreeRDP 3"
  apt-get remove -y -q freerdp2-x11 freerdp2-wayland > /dev/null
  update-alternatives --display freerdp | grep -q freerdp2 && fail "FreeRDP 2 encore dans les alternatives après sa désinstallation"
  xvfb-run -a -s "-screen 0 1280x1024x24" xfreerdp /version 2>&1 | grep -q 'version 3\.' || fail "xfreerdp après désinstallation de FreeRDP 2"
  ok "désinstallation de FreeRDP 2 : FreeRDP 3 reste en place"
fi

if has pcscd; then
  pcscd --version | head -1
  # /usr/lib/systemd depuis Debian 13, /lib/systemd avant
  unit=$(ls /usr/lib/systemd/system/pcscd.service /lib/systemd/system/pcscd.service 2> /dev/null | head -1)
  [ -n "$unit" ] || fail "pcscd.service absent"
  ! grep -q -- '--auto-exit' "$unit" || fail "pcscd.service garde --auto-exit"
  ok "pcscd.service sans --auto-exit"
  # marqueur de configure/meson resté brut (ex. @requires_polkit@ : buster ne charge plus le service)
  for u in "$unit" "${unit%.service}.socket"; do
    ! grep -nE '@[A-Za-z_]+@' "$u" || fail "$u garde un marqueur @...@ non remplacé"
  done
  ok "pcscd.service et pcscd.socket sans marqueur @...@"
  # compte du service (User=, SocketUser=) créé à l'installation
  for usr in $(sed -n -E 's/^(User|SocketUser)=//p' "$unit" "${unit%.service}.socket" | sort -u); do
    getent passwd "$usr" > /dev/null || fail "compte $usr (pcscd.service, pcscd.socket) absent après l'installation"
    ok "compte $usr présent"
  done
  # libpcsclite.so.1 (pcsc-lite 2.x) n'est qu'un relais : la bibliothèque qu'il charge doit être installée
  lib=$(ls /usr/lib/*/libpcsclite.so.1 /lib/*/libpcsclite.so.1 2> /dev/null | head -1)
  [ -n "$lib" ] || fail "libpcsclite.so.1 absente"
  for real in $(grep -aoE 'libpcsclite_real\.so\.[0-9]+' "$(readlink -f "$lib")" | sort -u); do
    ldconfig -p | grep -q "^[[:space:]]*$real " || fail "$real (chargée par libpcsclite.so.1) absente"
    ok "$real installée"
  done
  mkdir -p /run/pcscd
  # sans bus D-Bus dans ce conteneur, polkit refuserait les clients (polkit et le service lui-même
  # sont testés sous systemd : scripts/test-pcscd-systemd.sh)
  nopk=""
  if pcscd --help 2>&1 | grep -q -- --disable-polkit; then nopk=--disable-polkit; fi
  pcscd --foreground $nopk > /tmp/pcscd.log 2>&1 &
  for i in $(seq 1 20); do [ -S /run/pcscd/pcscd.comm ] && break; sleep 0.5; done
  [ -S /run/pcscd/pcscd.comm ] || { cat /tmp/pcscd.log; fail "pcscd ne démarre pas"; }
  ok "pcscd démarre"
  if command -v pcsc_scan > /dev/null; then
    # client réel : libpcsclite charge sa bibliothèque et joint pcscd (aucun lecteur dans le conteneur)
    # -r n'existe pas avant pcsc-tools 1.5 (stretch : 1.4.27, qui attend alors un lecteur)
    if pcsc_scan -h 2>&1 | grep -qE '(^|[[:space:]])-r([[:space:]]|$)'; then
      timeout 20 pcsc_scan -r > /tmp/pcsc_scan.log 2>&1 || true
    else
      timeout 5 pcsc_scan > /tmp/pcsc_scan.log 2>&1 || true
    fi
    cat /tmp/pcsc_scan.log
    ! grep -qiE 'loading .*failed|libpcsclite_real' /tmp/pcsc_scan.log || fail "pcsc_scan : libpcsclite ne charge pas sa bibliothèque"
    # réponse selon la version de pcsc-tools : « Scanning present readers », « No reader found »…
    ! grep -q 'SCardEstablishContext' /tmp/pcsc_scan.log && grep -qiE 'reader' /tmp/pcsc_scan.log \
      || { cat /tmp/pcscd.log; fail "pcsc_scan -r : pas de réponse de pcscd"; }
    ok "pcsc_scan joint pcscd"
  fi
  kill %1 || true
fi
if has libccid; then
  grep -A1 ifdDriverOptions /etc/libccid_Info.plist | grep -q 0x0037 || fail "libccid : ifdDriverOptions différent de 0x0037"
  ok "libccid : ifdDriverOptions 0x0037"
fi

if has usb-redirector; then
  echo "--- usb-redirector"
  apt-get install -y -q usb-redirector tusbd-dkms > /dev/null
  [ "$(readlink -f /usr/sbin/usbsrvd)" = /usr/sbin/usbsrvd-srv ] || fail "usbsrvd ne pointe pas vers usbsrvd-srv (mode serveur)"
  [ -x /usr/sbin/usbsrv ] || fail "usbsrv absent"
  ok "usb-redirector : usbsrv, usbsrvd → usbsrvd-srv, unité usbsrvd.service"
  v=$(dpkg-query -W -f '${Version}' tusbd-dkms); v=${v%%-*}
  dkms status | grep -q "^tusbd/$v" || dkms status | grep -q "^tusbd, $v" || fail "tusbd $v absent de dkms"
  # scripts du paquet : version remplacée partout (un « @VERSION@ » restant empêche l'installation du module)
  for s in postinst prerm; do
    ! grep -q '@VERSION@' /var/lib/dpkg/info/tusbd-dkms.$s || fail "tusbd-dkms.$s contient encore @VERSION@"
  done
  [ -f /usr/src/tusbd-"$v"/dkms.conf ] && ! grep -q '@VERSION@' /usr/src/tusbd-"$v"/dkms.conf || fail "dkms.conf de tusbd incomplet"
  ok "tusbd-dkms : postinst, prerm et dkms.conf sans @VERSION@"
  # module compilé ET installé pour le noyau Debian de la distribution, par le postinst du paquet
  # (comme sur un poste : en-têtes du noyau présents, puis configuration de tusbd-dkms)
  case $ARCH in amd64) fl=amd64 ;; arm64) fl=arm64 ;; i386) fl=686-pae ;; armhf) fl=armmp ;; esac
  if [ "$DIST-$ARCH" = jessie-arm64 ]; then
    # en-têtes Debian du noyau 3.16 arm64 incomplets (arch/arm/include absent, asm/xen/interface.h) :
    # aucun module externe ne s'y compile, tusbd comme les autres
    echo "::warning::jessie arm64 : en-têtes du noyau Debian incomplets, compilation de tusbd non vérifiée"
  elif apt-get install -y -q "linux-headers-$fl" > /tmp/headers.log 2>&1; then
    kver=$(ls -d /usr/src/linux-headers-*-"$fl" | sort -V | tail -1); kver=${kver##*/linux-headers-}
    mkdir -p "/lib/modules/$kver"
    [ -e "/lib/modules/$kver/build" ] || ln -s "/usr/src/linux-headers-$kver" "/lib/modules/$kver/build"
    /var/lib/dpkg/info/tusbd-dkms.postinst configure > /tmp/dkms.log 2>&1 || true
    dkms status -m tusbd -v "$v" -k "$kver" | grep -q 'installed' \
      || { dkms status; tail -30 /tmp/dkms.log; cat /var/lib/dkms/tusbd/"$v"/build/make.log 2> /dev/null | tail -30; fail "tusbd $v non installé par le postinst pour le noyau $kver"; }
    ok "tusbd $v compilé et installé par DKMS (postinst du paquet) pour le noyau Debian $kver"
  else
    echo "::warning::linux-headers-$fl indisponible : compilation de tusbd non vérifiée"
  fi
fi

if has remmina; then
  xvfb-run -a -s "-screen 0 1280x1024x24" remmina --version 2>&1 | tee /tmp/remmina | grep -qi remmina || fail "remmina --version"
  ok "remmina : $(grep -i remmina /tmp/remmina | head -1)"
  # lié à FreeRDP 3 ; à FreeRDP 2 sur Debian 8 et 9 (pas de FreeRDP 3)
  if has freerdp-x11; then n=3; else n=2; fi
  ldd /usr/lib/*/remmina/plugins/remmina-plugin-rdp.so | grep -q "libfreerdp$n" || fail "Remmina n'est pas lié à FreeRDP $n"
  ok "greffon RDP de Remmina lié à FreeRDP $n"
fi

if has freerdp2-x11 && ! has freerdp-x11; then
  [ "$(readlink -f /usr/bin/xfreerdp)" = /usr/bin/xfreerdp2 ] || fail "FreeRDP 2 seul : xfreerdp ne pointe pas vers xfreerdp2"
  ok "FreeRDP 2 seul : freerdp et xfreerdp → FreeRDP 2"
fi

# Modules tusbd précompilés : chaque méta-paquet tusbd-modules-<saveur> installé comme sur un poste
# (il amène tusbd-modules-<noyau> et linux-image-<noyau>), module contrôlé sans être chargé (noyau du
# conteneur différent) : vermagic, symboles et modversions du noyau (scripts/check-module.sh), choix
# de modprobe. Puis coexistence avec tusbd-dkms : le précompilé reste prioritaire, et une fois retiré,
# modprobe se replie sur le module DKMS.
if [ -n "$MODS" ]; then
  echo "--- modules tusbd précompilés"
  # pas d'initramfs pour les noyaux installés dans le conteneur (inutile ici ; le crochet kmod
  # d'initramfs-tools échoue sous QEMU pour le noyau Raspberry Pi rpi-v7 de trixie) : réglage
  # après l'installation d'initramfs-tools (sinon question de dpkg sur son fichier de configuration)
  apt-get install -y -q --no-install-recommends kmod binutils initramfs-tools > /dev/null
  sed -i 's/^update_initramfs=.*/update_initramfs=no/' /etc/initramfs-tools/update-initramfs.conf
  # update_initramfs=no ne vaut que pour les mises à jour : la création à l'installation d'un noyau
  # passe par le crochet du noyau, rendu non exécutable (run-parts l'ignore)
  chmod -x /etc/kernel/postinst.d/initramfs-tools 2> /dev/null || true
  metas=""
  for f in $MODS; do
    p=$(dpkg-deb -f "$f" Package)
    case $p in tusbd-modules-[0-9]*.[0-9]*) ;; *) metas="$metas $p" ;; esac
  done
  [ -n "$metas" ] || fail "aucun méta-paquet tusbd-modules-<saveur> dans $OUT"
  rpi=no KVERS="" KPKGS=""
  for meta in $metas; do
    fl=${meta#tusbd-modules-}
    case $fl in rpi-*)
      if [ $rpi = no ]; then . /src/scripts/depot-rpi.sh "$DIST"; apt-get update -q > /tmp/upd.log 2>&1 || { cat /tmp/upd.log; fail "apt-get update (dépôt Raspberry Pi)"; }; rpi=yes; fi ;;
    esac
    kpkg=$(dpkg-deb -f "$(ls "$OUT/${meta}"_*.deb | head -1)" Depends | grep -oE 'tusbd-modules-[^ ,]+' | head -1)
    kver=${kpkg#tusbd-modules-}
    echo "--- $meta : noyau $kver"
    apt-get install -y -q --no-install-recommends "linux-headers-$kver" > /tmp/h.log 2>&1 \
      || { tail -30 /tmp/h.log; fail "installation de linux-headers-$kver"; }
    apt-get install -y -q --no-install-recommends "$meta" > /tmp/m.log 2>&1 \
      || { tail -40 /tmp/m.log; fail "installation de $meta"; }
    dpkg-query -W -f '${Status}' "linux-image-$kver" | grep -q 'ok installed' || fail "linux-image-$kver non installé avec $meta"
    dpkg-query -W -f '${Version}' "$kpkg" | grep -q -- '-roms' || fail "$kpkg non installé"
    ko=$(dpkg -L "$kpkg" | grep '/updates/raspberry-roms/tusbd.ko$' | head -1)
    [ -n "$ko" ] || fail "$kpkg sans tusbd.ko"
    bash /src/scripts/check-module.sh "$ko" "$kver" "/lib/modules/$kver/build"
    modprobe -S "$kver" --show-depends tusbd > /tmp/dep 2>&1 || { cat /tmp/dep; fail "modprobe ne trouve pas tusbd pour $kver"; }
    grep -q 'updates/raspberry-roms/tusbd.ko' /tmp/dep || { cat /tmp/dep; fail "modprobe ne choisit pas le module précompilé pour $kver"; }
    ok "$meta : $kpkg et linux-image-$kver installés, modprobe : $(cat /tmp/dep)"
    KVERS="$KVERS $kver" KPKGS="$KPKGS $kpkg"
  done

  echo "--- coexistence avec tusbd-dkms"
  if ! has tusbd-dkms; then
    # composant tusbd-modules compilé seul : tusbd-dkms du dépôt publié
    apt-get install -y -q --no-install-recommends curl apt-transport-https > /dev/null 2>&1 \
      || apt-get install -y -q --no-install-recommends curl > /dev/null
    install -d /etc/apt/keyrings
    curl -fsSL --retry 3 -o /etc/apt/keyrings/raspberry-roms.gpg https://groupe-gefor.github.io/raspberry-roms/raspberry-roms.gpg
    echo "deb [signed-by=/etc/apt/keyrings/raspberry-roms.gpg] https://groupe-gefor.github.io/raspberry-roms $DIST main" \
      > /etc/apt/sources.list.d/raspberry-roms.list
    apt-get update -q > /tmp/upd.log 2>&1 || { cat /tmp/upd.log; fail "apt-get update (dépôt raspberry-roms publié)"; }
  fi
  apt-get install -y -q --no-install-recommends tusbd-dkms > /tmp/dkms-inst.log 2>&1 \
    || { tail -40 /tmp/dkms-inst.log; fail "installation de tusbd-dkms"; }
  v=$(dpkg-query -W -f '${Version}' tusbd-dkms); v=${v%%-*}
  # un seul module tusbd pour le noyau, et c'est le précompilé
  single() {   # $1 noyau, $2 motif attendu dans le chemin du module (raspberry-roms ou autre)
    local n
    n=$(find "/lib/modules/$1" -name 'tusbd.ko*' | wc -l)
    [ "$n" -eq 1 ] || { find "/lib/modules/$1" -name 'tusbd.ko*'; dkms status; fail "$1 : $n modules tusbd (un seul attendu)"; }
    modprobe -S "$1" --show-depends tusbd > /tmp/dep 2>&1 || { cat /tmp/dep; fail "modprobe ne trouve pas tusbd pour $1"; }
  }
  for kver in $KVERS; do
    # le postinst de tusbd-dkms n'a rien compilé pour ce noyau ; DKMS lancé à nouveau sans --force,
    # comme à l'arrivée d'un noyau : toujours rien (BUILD_EXCLUSIVE des fichiers /etc/dkms du paquet)
    dkms install -m tusbd -v "$v" -k "$kver" > /tmp/dkms.log 2>&1 || true
    single "$kver"
    grep -q 'updates/raspberry-roms/tusbd.ko' /tmp/dep || { cat /tmp/dep /tmp/dkms.log; fail "$kver : le module n'est plus le précompilé avec tusbd-dkms installé"; }
    ok "$kver : tusbd-dkms installé, DKMS ne compile pas tusbd pour ce noyau, seul le module précompilé est en place"
  done
  # module précompilé retiré : le postrm compile et installe celui de tusbd-dkms (repli)
  # shellcheck disable=SC2086
  apt-get remove -y -q $metas $KPKGS > /tmp/rm.log 2>&1 || { cat /tmp/rm.log; fail "retrait des modules précompilés"; }
  KDKMS=""
  for kver in $KVERS; do
    if ! dkms status -m tusbd -v "$v" -k "$kver" | grep -q installed; then
      echo "::warning::tusbd-dkms $v ne s'installe pas pour $kver : pas de repli DKMS pour ce noyau"
      cat /tmp/rm.log; tail -30 /var/lib/dkms/tusbd/"$v"/build/make.log 2> /dev/null || true
      continue
    fi
    single "$kver"
    ! grep -q raspberry-roms /tmp/dep || fail "précompilé retiré : modprobe pointe encore vers lui pour $kver"
    ok "$kver : précompilé retiré, repli sur tusbd-dkms : $(grep tusbd /tmp/dep)"
    KDKMS="$KDKMS $kver"
  done
  # module de tusbd-dkms en place, puis module précompilé installé : celui de DKMS est désinstallé
  # shellcheck disable=SC2086
  apt-get install -y -q --no-install-recommends $metas > /tmp/m.log 2>&1 || { tail -30 /tmp/m.log; fail "réinstallation des modules précompilés"; }
  for kver in $KDKMS; do
    single "$kver"
    grep -q 'updates/raspberry-roms/tusbd.ko' /tmp/dep || { cat /tmp/dep; fail "$kver : précompilé réinstallé mais non choisi"; }
    ok "$kver : précompilé réinstallé, module de tusbd-dkms désinstallé"
  done
fi

echo
echo "Tous les tests sont passés ($DIST, $ARCH)."
