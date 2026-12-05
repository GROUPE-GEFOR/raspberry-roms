#!/bin/sh
# tusbd-prebuild.sh <répertoire des en-têtes du noyau> : lancé par DKMS avant la compilation.
# Noyaux sans usb_driver.drvwrap (6.8 et suivants, mais aussi des noyaux plus anciens qui ont reçu
# ce changement, comme le 6.1 de Debian 12) : le code de tusbd choisit selon le numéro de version,
# il faut alors utiliser .driver directement.
# Debian répartit les en-têtes : .../build (architecture) et .../source (commun, avec include/linux).
k=$1
r=$(readlink -f "$k")
for h in "$k/include/linux/usb.h" "$k/../source/include/linux/usb.h" \
         "${r%-*}-common/include/linux/usb.h" "${r%-*-*}-common/include/linux/usb.h"; do
	[ -f "$h" ] || continue
	if ! grep -q 'drvwrap' "$h"; then
		sed -i 's/\.drvwrap\.driver/.driver/g' tusbd/*.c
		echo "tusbd : noyau sans usb_driver.drvwrap ($h), .drvwrap.driver remplacé par .driver"
	fi
	exit 0
done
echo "tusbd : include/linux/usb.h introuvable sous $k, source inchangée"
exit 0
