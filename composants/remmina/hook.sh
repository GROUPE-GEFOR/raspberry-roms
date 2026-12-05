# Remmina (packaging Debian unstable), lié à notre FreeRDP 3 (à notre FreeRDP 2 sur Debian 8 et 9).

# cmake_opt <OPTION>=<valeur> : option CMake de dh_auto_configure, remplacée ou ajoutée
cmake_opt() {
  local k=${1%%=*}
  if grep -q -- "-D$k=" debian/rules; then
    sed -i -E "s/-D$k=[^[:space:]]+/-D$1/" debian/rules
  else
    sed_once debian/rules "s/(dh_auto_configure +--)/\1 -D$1/"
  fi
}
candidate() { apt-cache policy "$1" 2> /dev/null | awk '/Candidate:/ && $2 != "(none)" {print $2}'; }

# libsso-mib-dev n'est demandé que pour la configuration CMake d'un FreeRDP 3 compilé avec SSO MIB :
# absent de la distribution, notre FreeRDP 3 est compilé sans (voir composants/freerdp3/hook.sh).
drop_builddep_if_missing libsso-mib-dev

# Pas de FreeRDP 3 sur la distribution (Debian 8 et 9) : Remmina lié à FreeRDP 2
if ! awk -v d="$DIST" '!/^[ 	]*#/ && $1 == "freerdp3" && $2 == d' "$ROOT/targets.conf" | grep -q .; then
  echo "::notice::remmina : pas de FreeRDP 3 sur $DIST, Remmina lié à FreeRDP 2"
  del_relation source freerdp3-dev
  add_relation source Build-Depends "freerdp2-dev"
  cmake_opt WITH_FREERDP3=OFF
  cmake_opt WITH_RDP_AUTH_AAD=OFF
  cmake_opt WITH_SSO_MIB=OFF
fi

# libsoup 3 et webkit2gtk-4.1 absents (Debian 11) : libsoup 2.4 et webkit2gtk-4.0
if [ -z "$(candidate libsoup-3.0-dev)" ]; then
  echo "::notice::remmina : libsoup 3 absente de $DIST, libsoup 2.4 et webkit2gtk-4.0"
  del_relation source libsoup-3.0-dev
  add_relation source Build-Depends libsoup2.4-dev
  if grep -q 'libwebkit2gtk-4.1-dev' debian/control; then
    del_relation source libwebkit2gtk-4.1-dev
    add_relation source Build-Depends libwebkit2gtk-4.0-dev
  fi
fi

# Ayatana AppIndicator absent (avant Debian 10) : AppIndicator d'Ubuntu, sinon sans icône de zone
if grep -q libayatana-appindicator3-dev debian/control && [ -z "$(candidate libayatana-appindicator3-dev)" ]; then
  del_relation source libayatana-appindicator3-dev
  if [ -n "$(candidate libappindicator3-dev)" ]; then
    echo "::notice::remmina : libayatana-appindicator3 absente de $DIST, libappindicator3"
    add_relation source Build-Depends libappindicator3-dev
  else
    echo "::notice::remmina : pas d'AppIndicator sur $DIST"
  fi
fi

# libssh < 0.8.1 (Debian 8 et 9) : greffon SSH et tunnels SSH non compilés
v=$(candidate libssh-dev)
if grep -q 'libssh-dev' debian/control && { [ -z "$v" ] || dpkg --compare-versions "$v" lt 0.8.1; }; then
  echo "::notice::remmina : libssh ${v:-absente} sur $DIST (0.8.1 demandé), sans SSH"
  del_relation source libssh-dev
  cmake_opt WITH_LIBSSH=OFF
fi

# CMake < 3.10 (Debian 9 : 3.7 ; celui des backports demande une libarchive plus recente) :
# Remmina essaye avec la version de la distribution, sans le greffon Python (FindPython3 de CMake 3.12)
cm=$(candidate cmake)
if [ -n "$cm" ] && dpkg --compare-versions "$cm" lt 3.10; then
  cmv=$(echo "$cm" | grep -oE '^[0-9]+\.[0-9]+')
  echo "::notice::remmina : CMake $cm sur $DIST, cmake_minimum_required ramene a $cmv, sans greffon Python"
  sed_once CMakeLists.txt "s/^cmake_minimum_required\(VERSION [0-9.]+\)/cmake_minimum_required(VERSION $cmv)/"
  cmake_opt WITH_PYTHONLIBS=OFF
  if grep -q 'python3-dev' debian/control; then del_relation source python3-dev; fi
  # project(DESCRIPTION …) : CMake 3.9 et suivants
  if dpkg --compare-versions "$cm" lt 3.9; then sed_once CMakeLists.txt '/^ *DESCRIPTION "[^"]*" *$/d'; fi
  # add_compile_definitions : CMake 3.12 et suivants (add_definitions avant)
  for f in $(grep -rlE --include=CMakeLists.txt --include='*.cmake' 'add_compile_definitions\(' . || true); do
    sed_once "$f" 's/add_compile_definitions\(([^)]*)\)/add_definitions(-D\1)/'
  done
fi
