#!/bin/bash
# Test de connexion réelle de FreeRDP avec les arguments des raccourcis des postes, appelé par
# smoke-test.sh (paquets déjà installés) :
#
#   scripts/test-freerdp.sh <client> [...]     ex. : scripts/test-freerdp.sh xfreerdp3 xfreerdp2
#
# Serveur : freerdp-shadow-cli (FreeRDP 3) qui partage un écran Xvfb, sans authentification.
# Client : sur un second écran Xvfb, avec les options de gen-xfreerdp-desktop.sh (toutes à la fois)
# et celle du script d'exclusion USB (/video). Réussite : la session tient DUREE secondes
# (arrêtée par timeout), sans erreur de connexion ni option refusée.
set -eu

DUREE=20
PORT=3389
fail() { echo "::error::ÉCHEC $*" >&2; exit 1; }
ok()   { echo "OK   $*"; }

# Son et micro sur le périphérique ALSA « null » (pas de carte son dans le conteneur)
printf 'pcm.!default { type null }\n' > /etc/asound.conf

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
DISPLAY=:1 "$SHADOW" /bind-address:127.0.0.1 /port:$PORT -auth > /tmp/shadow.log 2>&1 &
for i in $(seq 1 30); do
  (exec 3<> /dev/tcp/127.0.0.1/$PORT) 2> /dev/null && break
  sleep 1
done
(exec 3<> /dev/tcp/127.0.0.1/$PORT) 2> /dev/null || { cat /tmp/shadow.log; fail "le serveur freerdp-shadow-cli ne répond pas"; }
ok "serveur RDP de test (freerdp-shadow-cli) sur 127.0.0.1:$PORT"

# Arguments des raccourcis (gen-xfreerdp-desktop.sh, freerdp_fix, exclusion USB) : /u:"" /p:"" des
# fichiers .desktop deviennent /u: /p: une fois les guillemets retirés
ARGS=(/f /sec:rdp /d:RASPBERRY-ROMS /u: /p: /sound:sys:alsa,format:1,quality:high /rfx /multitransport
      /gdi:hw +fonts +auto-reconnect /usb:auto /scale:140 /scale-device:140 /scale-desktop:120
      /smartcard /multimon:force /client-build-number:2600 /microphone:sys:alsa,format:1,quality:high
      /video)

for client in "$@"; do
  log=/tmp/test-$client.log
  echo "--- $client ${ARGS[*]} /v:127.0.0.1:$PORT /cert:ignore"
  set +e
  DISPLAY=:2 timeout $DUREE "$client" "${ARGS[@]}" /v:127.0.0.1:$PORT /cert:ignore /log-level:INFO > "$log" 2>&1
  rc=$?
  set -e
  if [ $rc -ne 124 ] || grep -qE 'ERRCONNECT|Unexpected keyword|unknown option|Failed to parse' "$log"; then
    echo "--- journal de $client (code $rc)"; tail -40 "$log"
    echo "--- journal du serveur"; tail -20 /tmp/shadow.log
    fail "$client : la connexion RDP avec les arguments des raccourcis ne tient pas (code $rc)"
  fi
  ok "$client : connexion RDP tenue $DUREE s avec les arguments des raccourcis"
done

kill %1 %2 %3 2> /dev/null || true
pkill -f freerdp-shadow-cli 2> /dev/null || true
pkill pcscd 2> /dev/null || true
