# FreeRDP 3 (packaging Debian unstable : clients freerdp-x11, freerdp-wayland, freerdp-sdl)
#
# - Barre flottante (floatbar) désactivée par défaut, vérifié à chaque compilation.
# - Sans /u:, xfreerdp ne prend pas le nom de la session locale (les raccourcis donnent /u:"").
# - OpenH264 en plus de FFmpeg pour le H.264.
# - Clients suffixés : xfreerdp3, wlfreerdp3, sdl-freerdp3, et /usr/bin/freerdp3.
#   /usr/bin/freerdp, xfreerdp, wlfreerdp et sdl-freerdp sont gérés par update-alternatives
#   (groupe « freerdp ») : FreeRDP 3 priorité 30, FreeRDP 2 priorité 20 (FreeRDP 3 par défaut).

freerdp_floatbar_off
sed_once client/X11/xf_client.c \
  's/^([[:space:]]*!freerdp_settings_get_bool\(settings, FreeRDP_SmartcardLogon\))\)$/\1 \&\& 0)/'

# Dépendances du packaging unstable absentes des distributions plus anciennes
drop_builddep_if_missing libsso-mib-dev -DWITH_SSO_MIB=OFF

add_relation source Build-Depends "libopenh264-dev"
printf '\n# raspberry-roms : OpenH264 en plus de FFmpeg\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_OPENH264=ON\n' >> debian/rules

rules_target execute_before_dh_link \
  'for p in x11 wayland sdl; do for b in xfreerdp wlfreerdp sdl-freerdp; do f=debian/freerdp-$$p/usr/bin/$$b; if [ -e $$f ]; then mv $$f $${f}3; fi; done; done'

# Les paquets de transition freerdp3-* ne fournissent plus les liens des programmes
for p in x11 wayland sdl; do
  [ -f "debian/freerdp3-$p.links" ] && sed -i '/^usr\/bin\//d' "debian/freerdp3-$p.links"
  # xfreerdp3 (etc.) appartenait à freerdp3-x11 dans Debian 13
  add_relation "freerdp-$p" Breaks "freerdp3-$p (<< \${source:Version}~)"
  add_relation "freerdp-$p" Replaces "freerdp3-$p (<< \${source:Version}~)"
done
echo 'usr/bin/xfreerdp3 usr/bin/freerdp3' >> debian/freerdp-x11.links

ALT='if [ "$1" = configure ] && [ -e /usr/bin/freerdp3 ]; then
	update-alternatives --install /usr/bin/freerdp freerdp /usr/bin/freerdp3 30 \
		--slave /usr/bin/xfreerdp xfreerdp /usr/bin/xfreerdp3 \
		--slave /usr/bin/wlfreerdp wlfreerdp /usr/bin/wlfreerdp3 \
		--slave /usr/bin/sdl-freerdp sdl-freerdp /usr/bin/sdl-freerdp3
fi'
for p in x11 wayland sdl; do add_maintscript "freerdp-$p" postinst "$ALT"; done
add_maintscript freerdp-x11 prerm 'if [ "$1" = remove ] || [ "$1" = deconfigure ]; then
	update-alternatives --remove freerdp /usr/bin/freerdp3
fi'
