# ccid : ifdDriverOptions 0x0037 (réglage des Raspberry roms depuis l'origine) : échanges CCID
# autorisés, lecteurs sans affichage ni clavier, vitesse des lecteurs série automatique.
sed_once src/Info.plist.src '/<key>ifdDriverOptions<\/key>/{n;s/0x0000/0x0037/}'
