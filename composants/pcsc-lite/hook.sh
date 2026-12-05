# pcscd reste lancé (pas d'arrêt automatique après 60 s d'inactivité) : les lecteurs de cartes
# sont disponibles dans les sessions RDP dès leur branchement.
sed_once etc/pcscd.service.in 's/ --auto-exit//'
