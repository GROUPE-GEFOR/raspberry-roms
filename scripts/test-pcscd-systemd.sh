#!/bin/bash
# Teste le service pcscd sous un vrai systemd (PID 1 d'un conteneur), comme sur un poste : chargement
# de l'unité (un marqueur @...@ resté brut la rend inchargeable avec systemd 241), puis démarrage par le
# socket et connexion d'un client avec le bac à sable de pcscd.service (SystemCallFilter : un appel
# interdit tue pcscd par SIGSYS), avec D-Bus et polkit.
#
#   bash scripts/test-pcscd-systemd.sh <distribution> <plateforme docker> <image>   (sur l'hôte)
#
# Limites : sous QEMU (armhf), seccomp n'est pas émulé, le filtre d'appels n'est donc pas vérifié, et
# systemd 257 (trixie) n'y crée pas les espaces de noms du service (statut 226) et polkit 126 y refuse
# le client : test refait sans isolation de montage, puis sans polkit (avertissements) ;
# systemd de jessie et stretch (215, 232) ne démarre pas dans un conteneur sur un hôte en cgroup v2 :
# avertissement seulement pour ces cas.
set -eu

ok()   { echo "OK   $*"; }
fail() { echo "::error::ÉCHEC $*" >&2; exit 1; }

case ${1:-} in
--prepare)   # dans le conteneur de préparation : dépôt local prioritaire, systemd, D-Bus, polkit, pcscd
  DIST=$2
  ARCH=$(dpkg --print-architecture)
  OUT=/src/out/$DIST-$ARCH
  export DEBIAN_FRONTEND=noninteractive
  . /src/scripts/apt-archive.sh "$DIST"
  apt_update_retry
  apt-get install -y -q --no-install-recommends dpkg-dev > /dev/null
  (cd "$OUT" && dpkg-scanpackages --multiversion . > Packages 2> /dev/null)
  echo "deb [trusted=yes] file:$OUT ./" > /etc/apt/sources.list.d/local.list
  printf 'Package: *\nPin: origin ""\nPin-Priority: 1001\n' > /etc/apt/preferences.d/local
  apt-get update -q > /dev/null
  # polkitd depuis Debian 12, policykit-1 avant
  pk=policykit-1
  if apt-cache policy polkitd 2> /dev/null | grep -q 'Candidate: [0-9]'; then pk=polkitd; fi
  apt-get install -y -q systemd dbus "$pk" pcscd pcsc-tools procps
  dpkg-query -W -f '${Version}' pcscd | grep -q -- '-roms' || fail "pcscd ne vient pas de raspberry-roms"
  # unités inutiles (voire bloquantes) dans un conteneur
  for u in getty.target console-getty.service systemd-remount-fs.service systemd-udevd.service \
           systemd-udev-trigger.service systemd-logind.service; do
    ln -sf /dev/null "/etc/systemd/system/$u"
  done
  exit 0
  ;;

--check)   # dans le conteneur dont systemd est le PID 1
  st() { systemctl show -p "$1" pcscd.service | cut -d= -f2-; }
  journal() { journalctl -b --no-pager -u pcscd.service -u pcscd.socket 2> /dev/null | tail -40 || true; }
  systemctl --version | head -1
  systemctl daemon-reload
  load=$(st LoadState)
  [ "$load" = loaded ] || { systemctl status --no-pager pcscd.service || true; journalctl -b --no-pager | grep -i pcscd | tail -20; fail "pcscd.service non chargé par systemd (LoadState=$load)"; }
  ok "pcscd.service chargé par systemd"
  systemctl stop pcscd.service > /dev/null 2>&1 || true
  systemctl restart pcscd.socket || { journal; fail "pcscd.socket ne démarre pas"; }
  # client pcsc_scan : -r (liste les lecteurs et s'arrête) n'existe pas avant pcsc-tools 1.5 (stretch :
  # 1.4.27), qui attend alors un lecteur jusqu'au délai
  scan() {
    if pcsc_scan -h 2>&1 | grep -qE '(^|[[:space:]])-r([[:space:]]|$)'; then
      timeout 20 pcsc_scan -r > /tmp/pcsc_scan.log 2>&1 || true
    else
      timeout 5 pcsc_scan > /tmp/pcsc_scan.log 2>&1 || true
    fi
  }
  # deux clients (aucun lecteur dans le conteneur) ; échec si pcscd ne reste pas actif
  clients() {
    local i
    for i in 1 2; do
      scan
      sleep 2
      [ "$(st ActiveState)" = active ] || return 1
    done
  }
  restart_socket() {
    systemctl stop pcscd.service > /dev/null 2>&1 || true
    systemctl reset-failed pcscd.service pcscd.socket > /dev/null 2>&1 || true
    systemctl restart pcscd.socket
  }
  restart_socket || { journal; fail "pcscd.socket ne démarre pas"; }
  arret() {
    cat /tmp/pcsc_scan.log; journal; systemctl status --no-pager pcscd.service || true
    fail "pcscd.service arrêté après la connexion d'un client$1 (Result=$(st Result), code $(st ExecMainCode), statut $(st ExecMainStatus) ; 31 = SIGSYS : appel système interdit par SystemCallFilter ; 226 : espaces de noms)"
  }
  # activation par le socket
  if ! clients; then
    # QEMU (armhf) : systemd 257 (trixie) n'y crée pas les espaces de noms du bac à sable (ProtectSystem,
    # PrivateTmp…), pcscd ne démarre pas (statut 226, EXIT_NAMESPACE), alors que la même unité passe
    # en natif (amd64, arm64) : test refait sans isolation de montage, le reste est vérifié
    if [ "$(st ExecMainStatus)" = 226 ] && [ "$(dpkg --print-architecture)" = armhf ]; then
      echo "::warning::QEMU : espaces de noms de pcscd.service non créés (statut 226), test refait sans isolation de montage"
      d=/run/systemd/system/pcscd.service.d
      mkdir -p "$d"
      printf '%s\n' '[Service]' PrivateTmp=no PrivateDevices=no PrivateUsers=no PrivateNetwork=no PrivateIPC=no \
        PrivateMounts=no ProtectSystem=no ProtectHome=no ProtectKernelTunables=no ProtectKernelModules=no \
        ProtectKernelLogs=no ProtectControlGroups=no ProtectClock=no ProtectHostname=no ProtectProc=default \
        ProcSubset=all ReadWritePaths= ReadOnlyPaths= InaccessiblePaths= NoExecPaths= ExecPaths= \
        > "$d/qemu-sans-namespace.conf"
      systemctl daemon-reload
      restart_socket || { journal; fail "pcscd.socket ne démarre pas"; }
      clients || arret " (sans isolation de montage)"
    else
      arret ""
    fi
  fi
  cat /tmp/pcsc_scan.log
  # QEMU (armhf) : polkit 126 (trixie) y refuse le client (« Access denied »), alors que la même unité
  # l'accepte en natif (amd64, arm64) : état de polkit affiché, test refait avec pcscd --disable-polkit
  if grep -q 'Access denied' /tmp/pcsc_scan.log && [ "$(dpkg --print-architecture)" = armhf ]; then
    echo "::warning::QEMU : polkit refuse le client de pcscd, test refait sans polkit"
    systemctl status --no-pager polkit.service 2> /dev/null | tail -15 || true
    journalctl -b --no-pager 2> /dev/null | grep -iE 'polkit|pcscd' | tail -20 || true
    exe=$(grep -m1 '^ExecStart=' "$(st FragmentPath)" | cut -d= -f2-)
    d=/run/systemd/system/pcscd.service.d
    mkdir -p "$d"
    printf '[Service]\nExecStart=\nExecStart=%s --disable-polkit\n' "$exe" > "$d/qemu-sans-polkit.conf"
    systemctl daemon-reload
    restart_socket || { journal; fail "pcscd.socket ne démarre pas"; }
    clients || arret " (sans polkit)"
    cat /tmp/pcsc_scan.log
  fi
  # réponse selon la version de pcsc-tools : « Scanning present readers », « No reader found »…
  ! grep -q 'SCardEstablishContext' /tmp/pcsc_scan.log && grep -qi 'reader' /tmp/pcsc_scan.log \
    || { journal; fail "pcsc_scan -r : pas de réponse de pcscd sous systemd"; }
  ok "pcscd.service démarré par le socket, toujours actif après deux clients (PID $(st MainPID))"
  if journalctl -b --no-pager 2> /dev/null | grep -qE 'pcscd.*(SIGSYS|status=31/SYS)|comm="pcscd".*sig=31'; then
    journal; fail "pcscd : appel système interdit dans le journal"
  fi
  systemctl restart pcscd.service
  sleep 2
  [ "$(st ActiveState)" = active ] || { journal; fail "pcscd.service ne redémarre pas"; }
  ok "pcscd.service redémarre"

  # Contre-épreuve (GLib < 2.76) : sched_setattr de nouveau interdit par un drop-in, pcscd doit être
  # tué par SIGSYS ; sinon le test ne reproduit plus la panne qu'il surveille (avertissement)
  frag=$(st FragmentPath)
  if grep -q '^SystemCallFilter=sched_setattr' "$frag"; then
    if [ "$(dpkg --print-architecture)" = armhf ]; then
      echo "::notice::contre-épreuve sched_setattr non faite (QEMU : seccomp non émulé)"
    else
      d=/run/systemd/system/pcscd.service.d
      mkdir -p "$d"
      printf '[Service]\nSystemCallFilter=~sched_setattr\n' > "$d/contre-epreuve.conf"
      systemctl daemon-reload
      restart_socket
      if clients; then
        echo "::warning::contre-épreuve : pcscd reste actif avec sched_setattr interdit, le test ne reproduit pas la panne de seccomp"
      elif [ "$(st ExecMainStatus)" = 31 ]; then
        ok "contre-épreuve : sched_setattr interdit → pcscd tué par SIGSYS (panne reproduite, la correction est nécessaire)"
      else
        echo "::warning::contre-épreuve : pcscd arrêté sans SIGSYS (Result=$(st Result), statut $(st ExecMainStatus))"
      fi
      rm -f "$d/contre-epreuve.conf"
      systemctl daemon-reload
      restart_socket
    fi
  fi
  exit 0
  ;;
esac

# --- sur l'hôte
DIST=${1:?distribution} PLATFORM=${2:?plateforme} IMAGE=${3:?image}
ARCH=$(docker run --rm --platform "$PLATFORM" "$IMAGE" dpkg --print-architecture)
best_effort=no
case $DIST in jessie|stretch) best_effort=yes ;; esac
[ "$ARCH" != armhf ] || echo "::notice::$DIST armhf (QEMU) : seccomp non émulé, filtre d'appels de pcscd.service non vérifié"

name=roms-pcscd-$DIST-$ARCH-$$
cleanup() { docker rm -f "$name" "$name-prep" > /dev/null 2>&1 || true; docker rmi "$name:img" > /dev/null 2>&1 || true; }
trap cleanup EXIT

echo "--- préparation ($IMAGE, $PLATFORM)"
# shellcheck disable=SC2086
docker run --name "$name-prep" --platform "$PLATFORM" ${DOCKER_SECCOMP:-} -v "$PWD:/src" -w /src "$IMAGE" \
  bash /src/scripts/test-pcscd-systemd.sh --prepare "$DIST"
docker commit "$name-prep" "$name:img" > /dev/null
docker rm "$name-prep" > /dev/null

echo "--- systemd en PID 1"
docker run -d --name "$name" --platform "$PLATFORM" --privileged --cgroupns=private \
  --tmpfs /run --tmpfs /run/lock -e container=docker -v "$PWD:/src:ro" \
  "$name:img" /lib/systemd/systemd > /dev/null
state=""
for i in $(seq 1 90); do
  state=$(docker exec "$name" systemctl is-system-running 2> /dev/null || true)
  case $state in running|degraded) break ;; esac
  [ "$(docker inspect -f '{{.State.Running}}' "$name" 2> /dev/null)" = true ] || break
  sleep 2
done
case $state in
  running|degraded) ok "systemd démarré ($state)" ;;
  *)
    docker logs "$name" 2>&1 | tail -30
    if [ $best_effort = yes ] || [ "$ARCH" = armhf ]; then
      echo "::warning::$DIST $ARCH : systemd ne démarre pas dans le conteneur (état « $state »), service pcscd non testé sous systemd"
      exit 0
    fi
    fail "systemd ne démarre pas dans le conteneur (état « $state »)"
    ;;
esac
docker exec "$name" bash /src/scripts/test-pcscd-systemd.sh --check
echo "Service pcscd testé sous systemd ($DIST, $ARCH)."
