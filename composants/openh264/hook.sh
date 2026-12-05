# OpenH264 : libopenh264-cisco8 (téléchargement du binaire de Cisco à l'installation, sommes de
# contrôle propres à une version) n'est pas produit ; comme Debian, on distribue notre compilation.
sed_once debian/rules '/libopenh264-cisco8\.prerm/d'
drop_package libopenh264-cisco8
