# USB Redirector : l'archive d'Incentives Pro est toujours la dernière version, sans numéro dans son
# nom. La version de targets.conf doit être celle de l'archive (readme), sinon arrêt : la veille met
# targets.conf à jour quand une nouvelle version sort.
v=$(sed -n 's/.*USB Redirector for Linux v\([0-9.]*\).*/\1/p' readme | head -1)
[ "$v" = "$upstream" ] || die "usb-redirector : l'archive est en version ${v:-inconnue}, targets.conf indique $upstream"
echo "usb-redirector $v (archive $(basename "$URL"))"
