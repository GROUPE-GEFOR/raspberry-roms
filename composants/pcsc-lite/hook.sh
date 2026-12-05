# pcscd reste lancé (pas d'arrêt automatique après 60 s d'inactivité) : les lecteurs de cartes
# sont disponibles dans les sessions RDP dès leur branchement.
sed_once etc/pcscd.service.in 's/ --auto-exit//'

# Compte pcscd : « u! » (compte verrouillé) n'est compris que par systemd-sysusers 256 et suivants
sd=$(apt-cache policy systemd | awk '/Candidate:/ {print $2}')
if [ -n "$sd" ] && dpkg --compare-versions "$sd" lt 256 && grep -q '^u!' etc/pcscd-sysusers.conf; then
  echo "::notice::systemd $sd sur $DIST : « u! » remplacé par « u » dans pcscd-sysusers.conf"
  sed -i 's/^u!/u/' etc/pcscd-sysusers.conf
fi
