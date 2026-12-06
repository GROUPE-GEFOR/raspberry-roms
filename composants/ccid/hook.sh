# ccid : ifdDriverOptions 0x0037 (réglage des Raspberry roms depuis l'origine) : échanges CCID
# autorisés, lecteurs sans affichage ni clavier, vitesse des lecteurs série automatique.
sed_once src/Info.plist.src '/<key>ifdDriverOptions<\/key>/{n;s/0x0000/0x0037/}'

# ccid 1.6 et suivants (meson) avec un packaging autotools (donneur ancien, distributions sans meson
# assez récent) : configure.ac est resté à la version 1.5.5 dans les sources ; les sources compilées
# sont les mêmes que celles de meson.build, seule la version annoncée est corrigée
if [ -f configure.ac ] && [ -f meson.build ] && ! grep -q meson debian/control; then
  old=$(sed -n 's/^AC_INIT(\[ccid\], *\[\([0-9.]*\)\]).*/\1/p' configure.ac)
  if [ -n "$old" ] && [ "$old" != "$up" ]; then
    echo "::notice::ccid : configure.ac annonce $old, corrigé en $up (compilation autotools)"
    sed_once configure.ac "s/^AC_INIT\(\[ccid\], *\[$old\]\)/AC_INIT([ccid],[$up])/"
  fi
fi
# ccid récent : zlib nécessaire (outil parse), absente des dépendances d'un donneur ancien (jessie :
# pas amenée par les autres dépendances)
if [ -f configure.ac ] && grep -q 'zlib' configure.ac && ! grep -q 'zlib1g-dev' debian/control; then
  add_relation source Build-Depends "zlib1g-dev"
  echo "::notice::ccid : zlib1g-dev ajouté aux dépendances de compilation"
fi
# zlib < 1.2.9 (Debian 8 et 9) : pas de gzfwrite (outil de développement parse)
zl=$(apt-cache policy zlib1g-dev | awk '/Candidate:/ {print $2}')
if [ -n "$zl" ] && dpkg --compare-versions "$zl" lt 1:1.2.9 && grep -q 'gzfwrite(buff, s, 1, zfd)' src/parse.c; then
  echo "::notice::ccid : zlib $zl sur $DIST, gzwrite à la place de gzfwrite"
  sed_once src/parse.c 's/gzfwrite\(buff, s, 1, zfd\)/gzwrite(zfd, buff, s)/'
fi
