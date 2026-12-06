# Modules tusbd précompilés (USB Redirector), sourcé par scripts/build.sh à la place de la compilation
# Debian habituelle. Variables de build.sh : c, upstream, DIST, DEBN, REV, ARCH, OUT, WORK, URL, ROOT.
#
# Pour chaque saveur de noyau de composants/tusbd-modules/saveurs (distribution et architecture du
# conteneur), comme les paquets linux-image de Debian :
#  - tusbd-modules-<version du noyau> (ex. tusbd-modules-6.12.57+deb13-amd64) : le module, dans
#    /lib/modules/<version>/updates/raspberry-roms/, Depends: linux-image-<version>, Provides:
#    tusbd-modules ; un fichier depmod.d lui donne la priorité sur le module de tusbd-dkms s'il existe ;
#  - tusbd-modules-<saveur> (ex. tusbd-modules-rpi-v8) : méta-paquet qui suit le dernier noyau de la
#    saveur (Depends: tusbd-modules-<version> de même version).
# Version : <USB Redirector>+<version du paquet d'en-têtes>-roms<révision>+deb<N>, par exemple
# 3.13+6.18.65.1+rpt1-roms1+deb13 : elle augmente avec le noyau.
# Paquet source (champ Source) : tusbd-modules-<saveur>, un par saveur (rétention du dépôt par saveur).
# Contrôles avant empaquetage : modpost sans avertissement, puis scripts/check-module.sh (vermagic,
# symboles et modversions du noyau visé).

local W="$WORK/$c" s origin fl kmeta hver kver kdir ksan pv mods depd usbh name pkg
rm -rf "$W"; mkdir -p "$W"; cd "$W"

mapfile -t SAVEURS < <(awk -v d="$DIST" -v a="$ARCH" '!/^[[:space:]]*#/ && $1 == d && $2 == a {print $3, $4}' \
                       "$ROOT/composants/$c/saveurs")
if [ ${#SAVEURS[@]} -eq 0 ]; then
  echo "::notice::$c : aucune saveur de noyau pour $DIST/$ARCH"
  return 0
fi

log "$c : USB Redirector $upstream, module tusbd pour ${#SAVEURS[@]} saveur(s) de noyau"
curl -fsSL --retry 4 --retry-delay 10 -o usbredir.tar.gz "$URL" || die "téléchargement de $URL impossible"
mkdir src
tar -xf usbredir.tar.gz -C src --strip-components=1
v=$(sed -n 's/.*USB Redirector for Linux v\([0-9.]*\).*/\1/p' src/readme | head -1)
[ "$v" = "$upstream" ] || die "$c : l'archive est en version ${v:-inconnue}, targets.conf indique $upstream"

if printf '%s\n' "${SAVEURS[@]}" | grep -q '^rpi '; then
  . "$ROOT/scripts/depot-rpi.sh" "$DIST"
  # pas apt_update_retry : le dépôt local (file:) produit des lignes « Err » sans gravité avec apt 3
  apt-get update -q
fi
apt-get install -y -q --no-install-recommends kmod binutils

mods=/lib/modules; depd=/lib/depmod.d
if [ "$DEBN" -ge 13 ]; then mods=/usr/lib/modules; depd=/usr/lib/depmod.d; fi

for s in "${SAVEURS[@]}"; do
  read -r origin fl <<< "$s"
  kmeta=linux-headers-$fl
  hver=$(apt-cache policy "$kmeta" | awk '/Candidate:/ {print $2}')
  { [ -n "$hver" ] && [ "$hver" != "(none)" ]; } || die "$c : $kmeta introuvable pour $DIST/$ARCH ($origin)"
  kver=$(apt-cache show "$kmeta=$hver" | sed -n 's/^Depends: //p' | head -1 | grep -oE 'linux-headers-[^ ,]+' | head -1)
  kver=${kver#linux-headers-}
  [ -n "$kver" ] || die "$c : version du noyau introuvable dans les dépendances de $kmeta $hver"
  log "$c : saveur $fl ($origin), noyau $kver, en-têtes $hver"
  apt-get install -y -q --no-install-recommends "linux-headers-$kver"
  kdir=/lib/modules/$kver/build
  [ -f "$kdir/Makefile" ] || die "$c : $kdir/Makefile absent après installation de linux-headers-$kver"

  rm -rf "$W/$fl"; mkdir -p "$W/$fl"
  cp -a src/files/modules/src/tusbd src/files/modules/src/public "$W/$fl/"
  # Noyaux sans usb_driver.drvwrap (6.8 et suivants, et noyaux plus anciens ayant reçu ce changement) :
  # .driver directement (même adaptation que tusbd-prebuild.sh de tusbd-dkms). Les en-têtes Debian
  # sont répartis entre …/build (architecture) et un répertoire commun (include/linux).
  usbh=""
  for h in "$kdir/include/linux/usb.h" "/lib/modules/$kver/source/include/linux/usb.h" \
           $(grep -ohE '/usr/src/linux-headers-[^ )]+' "$kdir/Makefile" 2> /dev/null | sed 's|/*$|/include/linux/usb.h|'); do
    if [ -f "$h" ]; then usbh=$h; break; fi
  done
  [ -n "$usbh" ] || die "$c : include/linux/usb.h introuvable pour le noyau $kver"
  if ! grep -q drvwrap "$usbh"; then
    sed -i 's/\.drvwrap\.driver/.driver/g' "$W/$fl"/tusbd/*.c
    echo "tusbd : noyau sans usb_driver.drvwrap ($usbh), .drvwrap.driver remplacé par .driver"
  fi
  # même compilation que tusbd-dkms : mode serveur seul
  if ! make -C "$W/$fl/tusbd" KERNELDIR="$kdir" VHCI=n STUB=y CFLAGS= CXXFLAGS= > "$W/$fl.log" 2>&1; then
    tail -60 "$W/$fl.log"
    die "$c : compilation de tusbd impossible pour le noyau $kver"
  fi
  cat "$W/$fl.log"
  if grep -E '^WARNING:|warning: the compiler differs' "$W/$fl.log"; then
    die "$c : avertissements de modpost ou de compilateur pour le noyau $kver (voir ci-dessus)"
  fi
  ko=$W/$fl/tusbd/tusbd.ko
  strip --strip-debug "$ko"
  bash "$ROOT/scripts/check-module.sh" "$ko" "$kver" "$kdir"

  ksan=$(echo "${hver#*:}" | tr -- '-~:' '...')
  pv="${upstream}+${ksan}-roms${REV}+deb${DEBN}"

  # paquet du module pour ce noyau
  name=tusbd-modules-$kver
  pkg=$W/pkg-$name
  install -d "$pkg/DEBIAN" "$pkg$mods/$kver/updates/raspberry-roms" "$pkg$depd" "$pkg/usr/share/doc/$name"
  install -m 0644 "$ko" "$pkg$mods/$kver/updates/raspberry-roms/tusbd.ko"
  # la version du noyau d'une ligne override est une expression régulière : « + » et « . » protégés
  kre=$(printf '%s' "$kver" | sed 's/[.+]/\\&/g')
  kre="^$kre\$"
  printf '# tusbd précompilé (raspberry-roms) prioritaire sur celui de tusbd-dkms pour le noyau %s\noverride tusbd %s updates/raspberry-roms\n' \
    "$kver" "$kre" > "$pkg$depd/$name.conf"
  cat "$pkg$depd/$name.conf"
  cat > "$pkg/usr/share/doc/$name/copyright" <<EOF
Module noyau tusbd de USB Redirector for Linux $upstream (Incentives Pro / SimplyCore LLC),
compilé par raspberry-roms pour le noyau $kver (en-têtes $hver), mode serveur (VHCI=n STUB=y).
Licence : GPL-2, voir /usr/share/common-licenses/GPL-2.
Source : https://www.incentivespro.com/usb-redirector-linux.html (files/modules/src).
EOF
  # Pas de double module : tant que le module précompilé est en place, DKMS ne compile pas tusbd pour
  # ce noyau (BUILD_EXCLUSIVE_KERNEL qui ne correspond à rien, fichiers de surcharge de DKMS
  # /etc/dkms/<module>-<version>-<noyau>.conf, et <module>--<noyau>.conf pour DKMS >= 3.1 quelle que
  # soit la version de tusbd-dkms). Sinon DKMS met le module précompilé de côté (original_module)
  # et installe le sien. Fichiers ordinaires (pas des conffiles) : retirés avec le paquet.
  install -d "$pkg/etc/dkms"
  for f in "tusbd-$upstream-$kver.conf" "tusbd--$kver.conf"; do
    cat > "$pkg/etc/dkms/$f" <<EOF
# raspberry-roms ($name) : module tusbd précompilé pour le noyau $kver, DKMS ne compile pas le
# sien (pas de double module). Sans le module précompilé, DKMS reprend la main (repli).
if [ -e /lib/modules/$kver/updates/raspberry-roms/tusbd.ko ]; then
	BUILD_EXCLUSIVE_KERNEL='^module-tusbd-precompile-par-raspberry-roms\$'
fi
EOF
  done
  # postinst : un module de tusbd-dkms déjà compilé ou installé pour ce noyau (repli) est retiré de
  # DKMS pour ce noyau (« remove » et non « uninstall » : un module resté compilé serait installé
  # par un « dkms install » ultérieur sans repasser par BUILD_EXCLUSIVE)
  cat > "$pkg/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ] && [ -d /lib/modules/$kver/kernel ]; then
	if command -v dkms > /dev/null 2>&1; then
		for v in \$(dkms status -m tusbd -k $kver 2> /dev/null | grep -iE 'built|installed' | sed -n 's/^tusbd[,/] *\([0-9][0-9.]*\).*/\1/p' | sort -u); do
			if dkms remove -m tusbd -v "\$v" -k $kver > /dev/null 2>&1; then
				echo "tusbd : module de tusbd-dkms \$v retiré pour le noyau $kver (module précompilé à la place)"
			fi
		done
	fi
	depmod -a $kver
fi
exit 0
EOF
  # postrm : le module précompilé retiré, celui de tusbd-dkms est compilé et installé pour ce noyau
  # (repli), si tusbd-dkms et les en-têtes du noyau sont là
  cat > "$pkg/DEBIAN/postrm" <<EOF
#!/bin/sh
set -e
if { [ "\$1" = remove ] || [ "\$1" = purge ]; } && [ -d /lib/modules/$kver/kernel ]; then
	if command -v dkms > /dev/null 2>&1 && [ -e /lib/modules/$kver/build/Makefile ]; then
		# sources installées par tusbd-dkms (/usr/src/tusbd-<version>), ajoutées à DKMS au besoin
		# (« dkms remove » du dernier noyau retire le module de l'arbre DKMS)
		for d in /usr/src/tusbd-*/dkms.conf; do
			[ -e "\$d" ] || continue
			v=\${d%/dkms.conf}; v=\${v#/usr/src/tusbd-}
			dkms add -m tusbd -v "\$v" > /dev/null 2>&1 || true
			if dkms install -m tusbd -v "\$v" -k $kver --force > /dev/null 2>&1; then
				echo "tusbd : module de tusbd-dkms \$v remis en place pour le noyau $kver"
			fi
		done
	fi
	depmod -a $kver || true
fi
exit 0
EOF
  chmod 0755 "$pkg/DEBIAN/postinst" "$pkg/DEBIAN/postrm"
  cat > "$pkg/DEBIAN/control" <<EOF
Package: $name
Source: tusbd-modules-$fl
Version: $pv
Architecture: $ARCH
Maintainer: raspberry-roms CI <raspberry-roms@users.noreply.github.com>
Installed-Size: $(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
Depends: linux-image-$kver
Provides: tusbd-modules
Section: kernel
Priority: optional
Homepage: https://www.incentivespro.com/usb-redirector-linux.html
Description: module tusbd de USB Redirector pour Linux $kver
 Module noyau tusbd de USB Redirector for Linux $upstream, précompilé pour le
 noyau $kver (en-têtes $hver), en mode serveur. Tant qu'il est installé,
 tusbd-dkms ne compile pas tusbd pour ce noyau ; tusbd-dkms reste le repli
 pour les autres noyaux, et pour celui-ci si ce paquet est retiré.
EOF
  (cd "$pkg" && find . -type f ! -path './DEBIAN/*' -printf '%P\0' | sort -z | xargs -0 md5sum) > "$pkg/DEBIAN/md5sums"
  dpkg-deb -Zxz --build "$pkg" "$OUT/${name}_${pv}_${ARCH}.deb"

  # méta-paquet de la saveur : suit le dernier noyau
  name=tusbd-modules-$fl
  pkg=$W/pkg-$name
  install -d "$pkg/DEBIAN" "$pkg/usr/share/doc/$name"
  cp "$W/pkg-tusbd-modules-$kver/usr/share/doc/tusbd-modules-$kver/copyright" "$pkg/usr/share/doc/$name/copyright"
  cat > "$pkg/DEBIAN/control" <<EOF
Package: $name
Version: $pv
Architecture: $ARCH
Maintainer: raspberry-roms CI <raspberry-roms@users.noreply.github.com>
Installed-Size: $(du -sk --exclude=DEBIAN "$pkg" | cut -f1)
Depends: tusbd-modules-$kver (= $pv)
Section: kernel
Priority: optional
Homepage: https://www.incentivespro.com/usb-redirector-linux.html
Description: module tusbd de USB Redirector pour le dernier noyau $fl
 Méta-paquet : installe le module tusbd précompilé pour le dernier noyau
 $fl ($origin), actuellement $kver, et suit les noyaux suivants (comme
 linux-image-$fl).
EOF
  (cd "$pkg" && find . -type f ! -path './DEBIAN/*' -printf '%P\0' | sort -z | xargs -0 md5sum) > "$pkg/DEBIAN/md5sums"
  dpkg-deb -Zxz --build "$pkg" "$OUT/${name}_${pv}_${ARCH}.deb"

  printf '%-14s %-32s noyau %s (%s, en-têtes %s)\n' "$c" "$pv" "$kver" "$fl" "$hver" >> "$OUT/build-info.txt"
done

# le dépôt Raspberry Pi ne sert qu'ici
rm -f /etc/apt/sources.list.d/raspberrypi.list /etc/apt/preferences.d/raspberrypi
ls -la "$OUT"/tusbd-modules-*.deb
