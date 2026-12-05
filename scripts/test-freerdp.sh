#!/bin/bash
# Test fonctionnel de FreeRDP, appelé par smoke-test.sh (paquets déjà installés) :
#
#   scripts/test-freerdp.sh <client> [...]     ex. : scripts/test-freerdp.sh xfreerdp3 xfreerdp2
#
# Serveur : freerdp-shadow-cli (FreeRDP 3) qui partage un écran Xvfb, sans authentification ;
# il active les canaux audio rdpsnd (son) et audin (micro) demandés par le client.
# Audio : PulseAudio factice (sortie null) ; ALSA est redirigé vers lui (son, micro et volume).
#
# Pour chaque client :
#  1. codecs audio FFmpeg (AAC, MP3, GSM…) compilés et liés : sinon, pas de son (cas de FreeRDP 2
#     avec FFmpeg 7) ;
#  2. session avec les arguments des raccourcis (gen-xfreerdp-desktop.sh, toutes les options à la
#     fois, et /video du script d'exclusion USB), son et micro par ALSA ;
#  3. même session, son et micro par PulseAudio.
# Réussite d'une session : elle tient DUREE secondes (arrêtée par timeout), sans erreur de connexion
# ni option refusée, et les canaux rdpsnd et audin sont chargés sans erreur.
set -eu

DUREE=20
PORT=3389
fail() { echo "::error::ÉCHEC $*" >&2; exit 1; }
ok()   { echo "OK   $*"; }

# --- audio factice : PulseAudio (sortie null) et ALSA par PulseAudio
export PULSE_SERVER=unix:/tmp/pulse.sock
pulseaudio --daemonize=yes --exit-idle-time=-1 --disallow-exit --system=false -n \
  --load="module-native-protocol-unix auth-anonymous=1 socket=/tmp/pulse.sock" \
  --load="module-null-sink sink_name=nul" --load="module-always-sink" > /tmp/pulse.log 2>&1 \
  || { cat /tmp/pulse.log; fail "PulseAudio factice ne démarre pas"; }
pactl set-default-source nul.monitor 2> /dev/null || true
printf 'pcm.!default { type pulse }\nctl.!default { type pulse }\n' > /etc/asound.conf
ok "audio factice : PulseAudio (sortie null), ALSA redirigé vers PulseAudio"

Xvfb :1 -screen 0 1280x800x24 -nolisten tcp > /tmp/xvfb1.log 2>&1 &
Xvfb :2 -screen 0 1920x1080x24 +extension RANDR -nolisten tcp > /tmp/xvfb2.log 2>&1 &
sleep 2

# pcscd pour /smartcard
if command -v pcscd > /dev/null && [ ! -S /run/pcscd/pcscd.comm ]; then
  mkdir -p /run/pcscd
  pcscd --foreground > /tmp/pcscd-test.log 2>&1 &
  sleep 1
fi

SHADOW=$(command -v freerdp-shadow-cli || command -v freerdp-shadow-cli3) || fail "freerdp-shadow-cli introuvable"
# Un serveur neuf pour chaque session, sur un port neuf : une session terminée par timeout n'est pas
# toujours libérée, et le port précédent peut rester occupé quelques instants
shadow_start() {
  local essai
  for essai in 1 2 3; do
    pkill -f freerdp-shadow-cli 2> /dev/null || true
    sleep 1
    PORT=$((PORT + 1))
    DISPLAY=:1 "$SHADOW" /bind-address:127.0.0.1 /port:$PORT -auth > /tmp/shadow.log 2>&1 &
    for i in $(seq 1 30); do
      (exec 3<> /dev/tcp/127.0.0.1/$PORT) 2> /dev/null && return 0
      sleep 1
    done
    echo "serveur freerdp-shadow-cli absent sur le port $PORT (essai $essai) :"; tail -5 /tmp/shadow.log
  done
  fail "le serveur freerdp-shadow-cli ne répond pas"
}
shadow_start
ok "serveur RDP de test (freerdp-shadow-cli) sur 127.0.0.1:$PORT"

# Arguments des raccourcis : /u:"" /p:"" des fichiers .desktop deviennent /u: /p: sans les guillemets
BASE=(/f /sec:rdp /d:RASPBERRY-ROMS /u: /p: /rfx /multitransport /gdi:hw +fonts +auto-reconnect
      /usb:auto /scale:140 /scale-device:140 /scale-desktop:120 /smartcard /multimon:force
      /client-build-number:2600 /video)
# Journal des canaux audio, pour vérifier leur chargement
LOGS=(/log-level:INFO "/log-filters:com.freerdp.channels.rdpsnd*:DEBUG,com.freerdp.channels.audin*:DEBUG")

# Diagnostic d'un échec : session minimale, puis arguments ajoutés un par un ; affiche le premier
# argument qui fait échouer la session (10 s par essai)
tient() {   # $1 = client, reste = arguments ; vrai si la session tient 10 s
  local client=$1 rc; shift
  shadow_start
  set +e
  DISPLAY=:2 timeout 10 "$client" "$@" /v:127.0.0.1:$PORT /cert:ignore > /tmp/diag.log 2>&1
  rc=$?
  set -e
  [ $rc -eq 124 ]
}
diagnostic() {   # $1 = client, reste = arguments audio de la session en échec
  local client=$1 a; shift
  local args=(/u: /p:)
  echo "--- diagnostic de $client"
  if ! tient "$client" "${args[@]}"; then
    echo "DIAG $client : même une session minimale (/u: /p:) échoue"; tail -15 /tmp/diag.log; return 0
  fi
  echo "DIAG $client : session minimale OK"
  for a in "${BASE[@]}" "$@"; do
    case $a in /u:|/p:) continue ;; esac
    if tient "$client" "${args[@]}" "$a"; then
      args+=("$a")
    else
      echo "DIAG $client : échec en ajoutant « $a » (seul : $(tient "$client" /u: /p: "$a" && echo OK || echo échec))"
    fi
  done
  echo "DIAG $client : arguments acceptés ensemble : ${args[*]}"
}

# Arguments que le serveur de test ne permet pas de vérifier en session pour un client donné :
# FreeRDP 2 + /multitransport n'atteint jamais l'activation face au serveur shadow de FreeRDP 3
# (négociation du transport UDP), alors qu'il fonctionne face aux serveurs Windows des postes.
# Ces arguments sont vérifiés à part : ils doivent être reconnus par le client.
hors_session() { case $1 in xfreerdp2) echo "/multitransport" ;; esac; }

option_reconnue() {   # $1 = client, $2 = argument : analysé sans erreur (connexion vers un port fermé)
  DISPLAY=:2 timeout 15 "$1" /u: /p: "$2" /v:127.0.0.1:1 /cert:ignore > /tmp/option.log 2>&1 || true
  ! grep -qiE 'Unexpected keyword|unknown option|Failed to parse|Unknown argument|invalid argument' /tmp/option.log
}

session() {   # $1 = client, $2 = libellé, reste = arguments audio
  local client=$1 label=$2 log="/tmp/test-$1-$2.log" rc a skip args=()
  shift 2
  skip=$(hors_session "$client")
  for a in "${BASE[@]}"; do
    if [ -n "$skip" ] && printf '%s\n' $skip | grep -qxF -- "$a"; then continue; fi
    args+=("$a")
  done
  for a in $skip; do
    option_reconnue "$client" "$a" || { cat /tmp/option.log; fail "$client : option $a refusée"; }
    ok "$client : option $a reconnue (vérifiée hors session, voir hors_session)"
  done
  shadow_start
  echo "--- $client ($label) : ${args[*]} $* /v:127.0.0.1:$PORT /cert:ignore"
  # FreeRDP 2 n'applique pas les filtres de journal avec joker : tout le journal en DEBUG
  local logs=("${LOGS[@]}")
  if [ "$client" = xfreerdp2 ]; then logs=(/log-level:DEBUG); fi
  set +e
  DISPLAY=:2 timeout $DUREE "$client" "${args[@]}" "$@" /v:127.0.0.1:$PORT /cert:ignore "${logs[@]}" > "$log" 2>&1
  rc=$?
  set -e
  local why=""
  # Lignes attendues, retirées avant les contrôles :
  #  - ERRCONNECT_CONNECT_CANCELLED : arrêt de la session par timeout (signal TERM) ;
  #  - audin « invalid format index » : le serveur de test (freerdp-shadow-cli) choisit le format du
  #    micro dans sa propre liste et non dans celle du client, limitée à PCM par format:1 ; un serveur
  #    Windows choisit dans la liste du client.
  grep -vE 'ERRCONNECT_CONNECT_CANCELLED|channels.audin.client].*invalid format index' "$log" > "$log.filtre"
  if [ $rc -ne 124 ]; then why="la session s'est arrêtée (code $rc)"
  elif grep -qE 'ERRCONNECT|Unexpected keyword|unknown option|Failed to parse' "$log.filtre"; then why="erreur de connexion ou option refusée"
  elif grep -qE '\[(ERROR|FATAL)\]\[com\.freerdp\.channels\.(rdpsnd|audin)' "$log.filtre"; then why="erreur d'un canal audio"
  elif ! grep -q 'com.freerdp.channels.rdpsnd' "$log"; then why="canal son (rdpsnd) non chargé"
  elif ! grep -q 'com.freerdp.channels.audin' "$log"; then why="canal micro (audin) non chargé"
  fi
  if [ -n "$why" ]; then
    echo "--- journal de $client ($label)"; tail -60 "$log"; echo "--- lignes audio de $client ($label)"; grep -iE "rdpsnd|audin|sound" "$log" | head -30
    echo "--- journal du serveur"; tail -20 /tmp/shadow.log
    diagnostic "$client" "$@"
    fail "$client ($label) : $why"
  fi
  ok "$client ($label) : session tenue $DUREE s, son (rdpsnd) et micro (audin) chargés"
}

for client in "$@"; do
  # 1. codecs audio FFmpeg
  bin=$(readlink -f "$(command -v "$client")")
  # FreeRDP 2 ouvre l'affichage même pour /buildconfig
  DISPLAY=:2 "$client" /buildconfig > "/tmp/buildconfig-$client.txt" 2>&1 || true
  grep -qE 'WITH_DSP_FFMPEG[=:]ON' "/tmp/buildconfig-$client.txt" \
    || { head -20 "/tmp/buildconfig-$client.txt"; fail "$client : codecs audio FFmpeg non compilés (WITH_DSP_FFMPEG)"; }
  ldd "$bin" /usr/lib/*/libfreerdp[23].so.[23] 2> /dev/null | grep -q libavcodec \
    || fail "$client : FreeRDP n'est pas lié à libavcodec (pas de codecs audio FFmpeg)"
  ok "$client : codecs audio FFmpeg compilés et liés (libavcodec)"

  # canal usbrdr d'USB Redirector (FreeRDP 2) : chargé sans erreur
  if [ "$client" = xfreerdp2 ]; then
    DISPLAY=:2 timeout 15 "$client" /u: /p: /vc:usbrdr /v:127.0.0.1:1 /cert:ignore /log-level:DEBUG > /tmp/usbrdr.log 2>&1 || true
    if grep -iE 'usbrdr' /tmp/usbrdr.log | grep -qiE 'fail|not found|unable|error'; then
      grep -i usbrdr /tmp/usbrdr.log | head; fail "$client : canal usbrdr (/vc:usbrdr) non chargé"
    fi
    ok "$client : canal usbrdr (/vc:usbrdr) chargé"
  fi

  # 2. et 3. sessions, son et micro par ALSA (comme les raccourcis) puis par PulseAudio
  session "$client" alsa /sound:sys:alsa,format:1,quality:high /microphone:sys:alsa,format:1,quality:high
  session "$client" pulse /sound:sys:pulse /microphone:sys:pulse
done

kill %1 %2 %3 2> /dev/null || true
pkill -f freerdp-shadow-cli 2> /dev/null || true
pkill pcscd 2> /dev/null || true
pulseaudio --kill 2> /dev/null || true
