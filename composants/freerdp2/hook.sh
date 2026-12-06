# FreeRDP 2 (packaging Debian 12), installable à côté de FreeRDP 3
#
# - Barre flottante (floatbar) désactivée par défaut, vérifié à chaque compilation.
# - Canal usbrdr d'USB Redirector (/vc:usbrdr), comme les anciennes compilations du script.
# - Sans /u:, xfreerdp ne prend pas le nom de la session locale (les raccourcis donnent /u:"").
# - OpenH264 en plus de FFmpeg pour le H.264.
# - Clients suffixés : xfreerdp2, wlfreerdp2, et /usr/bin/freerdp2 ; /usr/bin/freerdp, xfreerdp
#   et wlfreerdp sont gérés par update-alternatives (groupe « freerdp », priorité 20 < FreeRDP 3).
# - winpr-utils et freerdp2-shadow-x11 ne sont pas produits quand FreeRDP 3 l'est (mêmes fichiers).

# FFmpeg 7 et suivants (Debian 13) : l'API audio utilisée par FreeRDP 2 n'existe plus. Sans son,
# FreeRDP 2 ne sert à rien : pas de FreeRDP 2 sur ces distributions (retiré de targets.conf).
avc=$(apt-cache policy libavcodec-dev | awk '/Candidate:/ {print $2}')
if [ -n "$avc" ] && dpkg --compare-versions "$avc" ge 7:7; then
  die "freerdp2 : FFmpeg $avc sur $DIST, FreeRDP 2 n'y aurait pas de son (à retirer de targets.conf)"
fi

# jessie : libav 11 au lieu de FFmpeg et OpenSSL 1.0.1 : FFmpeg 3.2 et OpenSSL 1.0.2 de
# jessie-backports, installés avant les dépendances de compilation (qui s'en contentent)
if [ "$DIST" = jessie ]; then
  apt-get install -y -q --no-install-recommends -t jessie-backports \
    libavcodec-dev libavutil-dev libswresample-dev libswscale-dev libssl-dev
  echo "::notice::freerdp2 : FFmpeg et OpenSSL de jessie-backports"
fi

freerdp_floatbar_off
sed_once client/X11/xf_client.c \
  's/^([[:space:]]*if \(!settings->Username && !settings->CredentialsFromStdin && !settings->SmartcardLogon)\)$/\1 \&\& 0)/'

add_relation source Build-Depends "libopenh264-dev"
printf '\n# raspberry-roms : OpenH264 en plus de FFmpeg\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_OPENH264=ON\n' >> debian/rules

# Canal usbrdr d'USB Redirector (Incentives Pro, licence Apache 2.0) : /vc:usbrdr des raccourcis
curl -fsSL --retry 4 -o "$W/usbrdr.tgz" https://www.incentivespro.com/downloads/usb-redirector-linux-x86_64.tar.gz \
  || die "freerdp2 : archive USB Redirector introuvable (canal usbrdr)"
tar -xzf "$W/usbrdr.tgz" -C channels --strip-components=4 --wildcards '*/rdp/FreeRDP-2.0.0-patch/channels/usbrdr'
[ -f channels/usbrdr/CMakeLists.txt ] || die "freerdp2 : canal usbrdr absent de l'archive USB Redirector"
# canal intégré au client (BUILTIN_CHANNELS) : sa bibliothèque statique va dans freerdp2-dev, la
# configuration CMake de FreeRDP 2 (FreeRDPTargets.cmake) la référence (Remmina lié à FreeRDP 2)
echo 'usr/lib/*/freerdp2/libusbrdr-client.a' >> debian/freerdp2-dev.install
echo "freerdp2 : canal usbrdr ajouté (USB Redirector, $(sed -n 's/.*Copyright \(.*\)/\1/p' channels/usbrdr/client/usbrdr_main.c | head -1))"

if awk -v d="$DIST" '!/^[ 	]*#/ && $1 == "freerdp3" && $2 == d' "$ROOT/targets.conf" | grep -q .; then
  drop_package winpr-utils
  drop_package freerdp2-shadow-x11
  del_relation freerdp2-dev winpr-utils
else
  # FreeRDP 2 seul (Debian 8 et 9) : outils et serveur shadow gardés (serveur du test de connexion)
  echo "::notice::freerdp2 : pas de FreeRDP 3 sur $DIST, winpr-utils et freerdp2-shadow-x11 gardés"
fi
# freerdp-x11 était le paquet de FreeRDP 1 ; c'est maintenant celui de FreeRDP 3 (packaging unstable)
del_relation freerdp2-x11 freerdp-x11

rules_target execute_before_dh_link \
  'for b in xfreerdp wlfreerdp; do for p in x11 wayland; do d=debian/freerdp2-$$p; if [ -e $$d/usr/bin/$$b ]; then mv $$d/usr/bin/$$b $$d/usr/bin/$${b}2; fi; for m in $$d/usr/share/man/man1/$$b.1*; do if [ -e $$m ]; then mv $$m $$d/usr/share/man/man1/$${b}2$${m##*/$$b}; fi; done; done; done'
echo 'usr/bin/xfreerdp2 usr/bin/freerdp2' >> debian/freerdp2-x11.links

ALT='if [ "$1" = configure ] && [ -e /usr/bin/freerdp2 ]; then
	update-alternatives --install /usr/bin/freerdp freerdp /usr/bin/freerdp2 20 \
		--slave /usr/bin/xfreerdp xfreerdp /usr/bin/xfreerdp2 \
		--slave /usr/bin/wlfreerdp wlfreerdp /usr/bin/wlfreerdp2
fi'
for p in x11 wayland; do add_maintscript "freerdp2-$p" postinst "$ALT"; done
add_maintscript freerdp2-x11 prerm 'if [ "$1" = remove ] || [ "$1" = deconfigure ]; then
	update-alternatives --remove freerdp /usr/bin/freerdp2
fi'

# jessie : Wayland 1.6, trop ancien pour uwac (client Wayland de FreeRDP 2.11) : pas de client
# Wayland (freerdp2-wayland, libuwac0-*), le client X11 seul (celui des raccourcis des postes)
if [ "$DIST" = jessie ]; then
  printf '\n# raspberry-roms : pas de client Wayland sur %s (Wayland trop ancien)\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_WAYLAND=OFF\n' "$DIST" >> debian/rules
  for p in freerdp2-wayland libuwac0-0 libuwac0-dev; do
    if grep -q "^Package: $p\$" debian/control; then
      for q in $(sed -n 's/^Package: //p' debian/control); do del_relation "$q" "$p" > /dev/null 2>&1 || true; done
      drop_package "$p"
    fi
  done
  echo "::notice::freerdp2 : sans client Wayland sur $DIST"
fi
