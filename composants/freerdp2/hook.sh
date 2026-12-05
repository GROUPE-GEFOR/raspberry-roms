# FreeRDP 2 (packaging Debian 12), installable à côté de FreeRDP 3
#
# - Sans /u:, xfreerdp ne prend pas le nom de la session locale (les raccourcis donnent /u:"").
# - OpenH264 en plus de FFmpeg pour le H.264.
# - Clients suffixés : xfreerdp2, wlfreerdp2, et /usr/bin/freerdp2 ; /usr/bin/freerdp, xfreerdp
#   et wlfreerdp sont gérés par update-alternatives (groupe « freerdp », priorité 20 < FreeRDP 3).
# - winpr-utils et freerdp2-shadow-x11 ne sont pas produits : mêmes fichiers que ceux de FreeRDP 3.

sed_once client/X11/xf_client.c \
  's/^([[:space:]]*if \(!settings->Username && !settings->CredentialsFromStdin && !settings->SmartcardLogon)\)$/\1 \&\& 0)/'

add_relation source Build-Depends "libopenh264-dev"
printf '\n# raspberry-roms : OpenH264 en plus de FFmpeg\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_OPENH264=ON\n' >> debian/rules
# GCC 14 (Debian 13) : ces avertissements sont devenus des erreurs, le code de FreeRDP 2 les déclenche
printf '\n# raspberry-roms : FreeRDP 2 avec GCC 14 et suivants\nCFLAGS += -Wno-error=incompatible-pointer-types -Wno-error=int-conversion\n' >> debian/rules

# FFmpeg 7 et suivants (Debian 13) : l'API audio utilisée par dsp_ffmpeg.c de FreeRDP 2 n'existe plus.
# Codecs audio par FFmpeg désactivés ; le H.264 par FFmpeg et OpenH264 reste actif.
avc=$(apt-cache policy libavcodec-dev | awk '/Candidate:/ {print $2}')
if [ -n "$avc" ] && dpkg --compare-versions "$avc" ge 7:7; then
  echo "::notice::freerdp2 : FFmpeg $avc, codecs audio FFmpeg désactivés (WITH_DSP_FFMPEG=OFF)"
  printf '\n# raspberry-roms : FFmpeg >= 7\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_DSP_FFMPEG=OFF\n' >> debian/rules
fi

drop_package winpr-utils
drop_package freerdp2-shadow-x11
del_relation freerdp2-dev winpr-utils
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
