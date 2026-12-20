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

# CMake < 3.15 (Debian 10 : 3.13) : FreeRDP 3 utilise list(PREPEND), CMake des backports
cm=$(apt-cache policy cmake | awk '/Candidate:/ {print $2}')
if dpkg --compare-versions "$cm" lt 3.15; then
  echo "::notice::freerdp3 : CMake $cm sur $DIST (3.15 demandé), CMake des backports"
  apt-get install -y -q --no-install-recommends -t "$DIST-backports" cmake \
    || die "freerdp3 : CMake >= 3.15 introuvable pour $DIST"
fi

# Dépendances du packaging unstable absentes des distributions plus anciennes
drop_builddep_if_missing libsso-mib-dev -DWITH_SSO_MIB=OFF
# SDL3 (Debian 13 et suivants) : sans lui, pas de client sdl-freerdp (xfreerdp reste le client utilisé)
if [ -z "$(apt-cache policy libsdl3-dev 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}')" ]; then
  for p in libsdl3-dev libsdl3-image-dev libsdl3-ttf-dev; do drop_builddep_if_missing "$p"; done
  printf '\n# raspberry-roms : pas de SDL3 sur %s\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_CLIENT_SDL=OFF -DWITH_CLIENT_SDL3=OFF\n' "$DIST" >> debian/rules
  drop_package freerdp3-sdl
  drop_package freerdp-sdl
fi
# libcbor trop ancienne (Debian 12 : 0.8) : pas de canal WebAuthn (rdpewa, clés FIDO2 dans la session)
cbor=$(apt-cache policy libcbor-dev | awk '/Candidate:/ {print $2}')
if [ -z "$cbor" ] || [ "$cbor" = "(none)" ] || dpkg --compare-versions "$cbor" lt 0.10; then
  echo "::notice::libcbor ${cbor:-absente} sur $DIST : canal WebAuthn (rdpewa) désactivé"
  del_relation source libcbor-dev
  del_relation source libfido2-dev
  printf '\n# raspberry-roms : libcbor trop ancienne sur %s\nDEB_CMAKE_EXTRA_FLAGS += -DCHANNEL_RDPEWA=OFF -DCHANNEL_RDPEWA_CLIENT=OFF\n' "$DIST" >> debian/rules
fi
# FFmpeg 4 (Debian 11) : décodage H.264 par FFmpeg impossible (SWScale >= 6.4.100 requis) ; le H.264
# passe par OpenH264, les codecs audio FFmpeg (AAC, MP3…) restent.
# FreeRDP >= 3.35 n'utilise plus swscale pour le H.264 : rien à adapter.
sws=$(apt-cache policy libswscale-dev | awk '/Candidate:/ {print $2}')
if [ -n "$sws" ] && dpkg --compare-versions "$sws" lt 7:6.4 \
  && grep -qx '#error "Need SWScale >= 6.4.100"' libfreerdp/codec/h264_ffmpeg.c; then
  # sws_scale_frame n'existe pas : sws_scale à la place (chemin du décodage matériel seulement,
  # indisponible avec ce FFmpeg ; FFmpeg reste utilisé pour l'audio et le H.264 logiciel)
  echo "::notice::libswscale $sws sur $DIST : sws_scale à la place de sws_scale_frame"
  sed_once libfreerdp/codec/h264_ffmpeg.c \
    's|^#error "Need SWScale >= 6.4.100"$|status = sws_scale(sys->swsctx, (const uint8_t* const*)target->data, target->linesize, 0, target->height, sys->videoFrame->data, sys->videoFrame->linesize);|'
fi
# FFmpeg < 4.3 (Debian 10) : formats de pixels absents (AV_PIX_FMT_YUVA422P12…) : pas de décodage
# H.264 par FFmpeg, le H.264 passe par OpenH264 ; les codecs audio FFmpeg restent (WITH_DSP_FFMPEG)
avc=$(apt-cache policy libavcodec-dev | awk '/Candidate:/ {print $2}')
if [ -n "$avc" ] && dpkg --compare-versions "$avc" lt 7:4.3; then
  echo "::notice::FFmpeg $avc sur $DIST : H.264 par OpenH264 seulement (WITH_VIDEO_FFMPEG=OFF)"
  printf '\n# raspberry-roms : FFmpeg trop ancien pour le H.264 sur %s\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_VIDEO_FFMPEG=OFF\n' "$DIST" >> debian/rules
fi
# json-c < 0.16 (Debian 11) : cJSON à la place
jsonc=$(apt-cache policy libjson-c-dev | awk '/Candidate:/ {print $2}')
if [ -n "$jsonc" ] && dpkg --compare-versions "$jsonc" lt 0.16; then
  echo "::notice::json-c $jsonc sur $DIST : cJSON à la place"
  del_relation source libjson-c-dev
  add_relation source Build-Depends libcjson-dev
  printf '\n# raspberry-roms : json-c trop ancienne sur %s\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_JSONC_REQUIRED=OFF -DWITH_CJSON_REQUIRED=ON\n' "$DIST" >> debian/rules
fi
# dpkg-dev >= 1.22.5 demandé par le packaging unstable : la version de la distribution suffit
dpkgdev=$(apt-cache policy dpkg-dev | awk '/Candidate:/ {print $2}')
if dpkg --compare-versions "$dpkgdev" lt 1.22.5; then
  echo "::notice::dpkg-dev $dpkgdev sur $DIST : contrainte >= 1.22.5 retirée"
  del_relation source dpkg-dev
  add_relation source Build-Depends dpkg-dev
fi

# tests unitaires non lancés (nocheck) : pas compilés (ils ne compilent pas avec les GCC anciens)
printf '\n# raspberry-roms : tests unitaires non compilés\nDEB_CMAKE_EXTRA_FLAGS += -DBUILD_TESTING=OFF\n' >> debian/rules

add_relation source Build-Depends "libopenh264-dev"
printf '\n# raspberry-roms : OpenH264 en plus de FFmpeg\nDEB_CMAKE_EXTRA_FLAGS += -DWITH_OPENH264=ON\n' >> debian/rules

rules_target execute_before_dh_link \
  'for p in x11 wayland sdl; do for b in xfreerdp wlfreerdp sdl-freerdp; do f=debian/freerdp-$$p/usr/bin/$$b; if [ -e $$f ]; then mv $$f $${f}3; fi; done; done'

# Les paquets de transition freerdp3-* ne fournissent plus les liens des programmes
# clients présents (freerdp-sdl retiré sans SDL3)
CLIENTS=$(for p in x11 wayland sdl; do if grep -qx "Package: freerdp-$p" debian/control; then echo "$p"; fi; done)
for p in $CLIENTS; do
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
for p in $CLIENTS; do add_maintscript "freerdp-$p" postinst "$ALT"; done
add_maintscript freerdp-x11 prerm 'if [ "$1" = remove ] || [ "$1" = deconfigure ]; then
	update-alternatives --remove freerdp /usr/bin/freerdp3
fi'
