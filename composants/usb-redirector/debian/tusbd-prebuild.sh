#!/bin/sh
# tusbd-prebuild.sh <répertoire des en-têtes du noyau> : lancé par DKMS avant la compilation.
# Noyaux sans usb_driver.drvwrap (6.8 et suivants, mais aussi des noyaux plus anciens qui ont reçu
# ce changement, comme le 6.1 de Debian 12) : le code de tusbd choisit selon le numéro de version,
# il faut alors utiliser .driver directement.
k=$1
if [ -f "$k/include/linux/usb.h" ] && ! grep -q 'drvwrap' "$k/include/linux/usb.h"; then
	sed -i 's/\.drvwrap\.driver/.driver/g' tusbd/*.c
	echo "tusbd : noyau sans usb_driver.drvwrap, .drvwrap.driver remplacé par .driver"
fi
exit 0
