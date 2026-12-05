# Remmina (packaging Debian unstable), lié à notre FreeRDP 3.
# libsso-mib-dev n'est demandé que pour la configuration CMake d'un FreeRDP 3 compilé avec SSO MIB :
# absent de la distribution, notre FreeRDP 3 est compilé sans (voir composants/freerdp3/hook.sh).
drop_builddep_if_missing libsso-mib-dev

# libsoup 3 et webkit2gtk-4.1 absents (Debian 11) : libsoup 2.4 et webkit2gtk-4.0
if [ -z "$(apt-cache policy libsoup-3.0-dev 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}')" ]; then
  echo "::notice::remmina : libsoup 3 absente de $DIST, libsoup 2.4 et webkit2gtk-4.0"
  del_relation source libsoup-3.0-dev
  add_relation source Build-Depends libsoup2.4-dev
  if grep -q 'libwebkit2gtk-4.1-dev' debian/control; then
    del_relation source libwebkit2gtk-4.1-dev
    add_relation source Build-Depends libwebkit2gtk-4.0-dev
  fi
fi
