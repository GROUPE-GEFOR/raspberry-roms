# raspberry-roms

Compilation automatique des composants des postes de connexion RDP (Raspberry Pi et PC) pour **Debian 9 à 13** (rien pour Debian 8, voir plus bas), en **i386, amd64, armhf et arm64** : FreeRDP 2 et FreeRDP 3 installables côte à côte, Remmina, OpenH264, pcsc-lite, ccid, pcsc-tools et libusb. Les paquets sont testés, puis publiés dans un dépôt APT signé :

**https://groupe-gefor.github.io/raspberry-roms/**

Raspberry Pi OS utilise les mêmes paquets : armhf pour les Pi 3 et 4 en 32 bits, arm64 pour les Pi 3, 4 et 5 en 64 bits.

FreeRDP 2 n'est pas compilé pour Debian 13 : la version 2.11 ne gère pas l'audio de FFmpeg 7, et sans son elle ne sert à rien. Sur Debian 9, seul FreeRDP 2 est compilé (FreeRDP 3 demande des bibliothèques plus récentes).

## Versions par distribution

Pour les distributions anciennes, chaque composant est à la version la plus récente qui compile et passe les tests (plafond dans [`targets.conf`](targets.conf)). Liste exacte des paquets publiés : [paquets.txt](https://groupe-gefor.github.io/raspberry-roms/paquets.txt).

| Composant | trixie (13) | bookworm (12) | bullseye (11) | buster (10) | stretch (9) |
|---|---|---|---|---|---|
| libusb | 1.0.30 | 1.0.30 | 1.0.30 | 1.0.30 | 1.0.30 |
| pcsc-lite | 2.5.4 | 2.5.4 | 2.5.4 | 2.4.1 ¹ | 2.4.1 ¹ |
| ccid | 1.8.4 | 1.8.4 | 1.8.4 | 1.7.1 ² | 1.7.1 ² |
| pcsc-tools | 1.7.5 | 1.7.5 | 1.7.5 | 1.7.5 | 1.7.5 |
| OpenH264 | 2.7.0 | 2.7.0 | 2.7.0 | 2.7.0 | 2.7.0 |
| FreeRDP 2 | — ³ | 2.11.8 | 2.11.8 | 2.11.8 | 2.11.8 |
| FreeRDP 3 | 3.34.1 | 3.34.1 | 3.34.1 | 3.34.1 ⁴ | — ⁵ |
| Remmina | 1.4.44 | 1.4.44 | 1.4.44 | 1.4.44 | — ⁶ |
| usb-redirector | 3.13 | 3.13 | 3.13 | 3.13 | 3.13 |
| Architectures | amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 |

1. Dernière version compilable sans meson récent (packaging Debian 1.9.9, autotools) ; sans contrôle d'accès polkit (polkit 0.105 < 0.111 demandé), comme le pcsc-lite d'origine de ces distributions.
2. Compilée par autotools (packaging Debian 1.5.2) : mêmes sources que la compilation meson, version annoncée corrigée.
3. FreeRDP 2.11 ne gère pas l'audio de FFmpeg 7.
4. H.264 par OpenH264 seulement (FFmpeg 4.1 trop ancien pour le décodage H.264 de FreeRDP 3 ; les codecs audio FFmpeg restent), sans canal WebAuthn (libcbor trop ancienne), cJSON à la place de json-c, CMake des backports.
5. FreeRDP 3 seulement à partir de Debian 10 (bibliothèques trop anciennes) ; sur stretch, FreeRDP 2 est seul et fournit aussi `winpr-utils` et `freerdp2-shadow-x11`.
6. Remmina 1.4.33 (version minimale retenue) et suivantes demandent GLib ≥ 2.58 et CMake ≥ 3.10 (stretch : GLib 2.50, CMake 3.7 ; le CMake des backports demande une libarchive plus récente).

**Debian 8 jessie : aucun composant.** Toutes les signatures de l'archive de jessie (archive.debian.org) sont faites par des clés expirées : les paquets nécessaires à la compilation ne peuvent pas être authentifiés, et compiler avec des paquets non vérifiés n'a pas été retenu.

## Compiler

Onglet **Actions** → **Compilation raspberry-roms** → **Run workflow** :

| Paramètre | Exemple | Rôle |
|---|---|---|
| `distributions` | `trixie` | distributions, séparées par des virgules |
| `architectures` | `amd64,arm64` | architectures, séparées par des virgules |
| `composants` | *(vide)* | composants, séparés par des espaces ; vide = tous ceux de [`targets.conf`](targets.conf) |
| `roms_rev` | `1` | révision roms ; à augmenter pour recompiler une version déjà publiée |
| `publish` | coché | crée la Release GitHub et met à jour le dépôt APT |
| `reprise` | *(vide)* | numéro d'un run précédent : publie ses paquets (déjà compilés et testés) sans recompiler |

amd64 et i386 sont compilés sur les runners x86 de GitHub, arm64 sur ses runners ARM. Ces derniers n'exécutent pas le 32 bits ARM : armhf passe par l'émulation QEMU, environ une heure pour tous les composants au lieu de quelques minutes.

```bash
gh workflow run build.yml -R GROUPE-GEFOR/raspberry-roms -f distributions=trixie -f architectures=amd64
```

Versions produites : `[époque:]<upstream>-roms<révision>+deb<N>`, par exemple `3.34.1-roms1+deb13`. Elles sont supérieures aux versions Debian de même upstream, et `+deb13` est supérieur à `+deb12` (mise à niveau de la distribution).

## Veille automatique des versions

L'action **Veille des versions** ([`veille.yml`](.github/workflows/veille.yml), [`scripts/veille.sh`](scripts/veille.sh)) tourne **chaque dimanche à 07h00 UTC** :
- pour chaque ligne de [`targets.conf`](targets.conf), si upstream a publié une version plus récente, `targets.conf` est mis à jour et la compilation de ce composant pour cette distribution est lancée (toutes ses architectures, tests et publication) ; les compilations passent l'une après l'autre ;
- en cas d'échec, la ligne revient à la version précédente, qui reste la version maximale du composant sur cette distribution, et un ticket « Échec de compilation de … » est ouvert ; la veille ne retente pas cette version tant que le ticket est ouvert ;
- les tickets mentionnent le compte de la variable de dépôt `VEILLE_MENTION` (e-mail de GitHub).

Essai à blanc : `gh workflow run veille.yml -R GROUPE-GEFOR/raspberry-roms -f dry_run=true`.

## Composants

[`targets.conf`](targets.conf) donne, pour chaque composant et chaque distribution :
- le **donneur** : le paquet source Debian dont on reprend le répertoire `debian/` (deb.debian.org, sinon snapshot.debian.org) ;
- la **version upstream** compilée : la plus récente qui compile sur la distribution, ou `-` pour celle du donneur.

Les composants sont compilés dans l'ordre du fichier : un composant déjà compilé sert aux suivants (libusb et pcsc-lite pour FreeRDP, FreeRDP 3 pour Remmina).

Les adaptations roms sont dans `composants/<composant>/hook.sh` :

| Composant | Adaptation |
|---|---|
| freerdp3 | barre flottante désactivée par défaut (vérifié à chaque compilation) ; clients `xfreerdp3`, `wlfreerdp3`, `sdl-freerdp3` et `/usr/bin/freerdp3` ; `freerdp`, `xfreerdp`, `wlfreerdp` par `update-alternatives` (priorité 30) ; OpenH264 en plus de FFmpeg ; pas de nom d'utilisateur local par défaut |
| freerdp2 | pas sur Debian 13 (arrêt si FFmpeg ≥ 7) ; barre flottante désactivée par défaut ; clients `xfreerdp2`, `wlfreerdp2` et `/usr/bin/freerdp2` ; mêmes alternatives (priorité 20) ; OpenH264 ; pas de nom d'utilisateur local par défaut ; `winpr-utils` et `freerdp2-shadow-x11` non produits quand FreeRDP 3 l'est (fichiers communs) ; `libusbrdr-client.a` dans `freerdp2-dev` |
| openh264 | `libopenh264-cisco8` non produit : comme Debian, on distribue notre compilation |
| ccid | `ifdDriverOptions` à `0x0037` |
| pcsc-lite | `pcscd` sans arrêt automatique (`--auto-exit`) ; compte sysusers compatible avec systemd < 256 |
| usb-redirector | packaging propre (`composants/usb-redirector/debian`) : `usb-redirector` (programmes d'Incentives Pro, `usbsrvd` en mode serveur, port 32032, partage manuel) et `tusbd-dkms` (module compilé par DKMS, adapté aux noyaux sans `usb_driver.drvwrap`) ; le canal `usbrdr` (Apache 2.0) est intégré à FreeRDP 2 |

## Ce que fait l'action

1. **Compilation** ([`scripts/build.sh`](scripts/build.sh)), dans un conteneur `debian:<distribution>` de l'architecture visée (runners ARM de GitHub pour armhf et arm64) :
   - téléchargement du packaging Debian donneur, puis du tarball upstream s'il est plus récent, contrôlé par sa signature (clé fournie par Debian dans `debian/upstream/signing-key.asc`) ou, à défaut, par sa somme SHA-256 ;
   - les patches Debian déjà intégrés dans la version upstream sont retirés ; un patch qui ne s'applique plus arrête la compilation ;
   - adaptations roms, puis `dpkg-buildpackage -b` (tests désactivés : `nocheck`).
2. **Test** ([`scripts/smoke-test.sh`](scripts/smoke-test.sh)), dans un conteneur neuf ; **la publication n'a lieu que si tous les tests sont réussis** :
   - installation depuis un dépôt local prioritaire, bibliothèques toutes résolues, lien avec OpenH264 ;
   - **test fonctionnel de FreeRDP** ([`scripts/test-freerdp.sh`](scripts/test-freerdp.sh)) : vrai serveur RDP dans le conteneur (`freerdp-shadow-cli` sur un écran Xvfb), PulseAudio factice ; pour FreeRDP 3 et FreeRDP 2, codecs audio FFmpeg compilés et liés, puis sessions avec **toutes les options des raccourcis des postes** (`gen-xfreerdp-desktop.sh`, `/video`), son et micro par ALSA puis par PulseAudio (canaux rdpsnd et audin chargés sans erreur) ; canal `usbrdr` de FreeRDP 2. En cas d'échec, un diagnostic ajoute les options une à une pour trouver celle qui bloque. Seule exception : `/multitransport` avec FreeRDP 2 est vérifié hors session, le serveur de test de FreeRDP 3 ne permettant pas l'activation dans ce cas ;
   - bascule `update-alternatives` dans les deux sens et désinstallation de FreeRDP 2 ;
   - `pcscd` (démarrage, sans `--auto-exit`), réglage de ccid, `remmina --version` ;
   - usb-redirector installé ; scripts de `tusbd-dkms` complets (plus de `@VERSION@`) ; `tusbd` compilé **et installé** par DKMS, par le postinst du paquet, pour le noyau Debian de la distribution.
3. **Publication** ([`scripts/publish-apt.sh`](scripts/publish-apt.sh), [`scripts/apt-index.py`](scripts/apt-index.py)) : Release GitHub avec tous les paquets, et dépôt APT signé sur la branche `gh-pages`, composant `main`. Le dépôt APT garde les **3 dernières versions** de chaque paquet source par distribution ; les plus anciennes restent dans les Releases. Un composant retiré de `targets.conf` pour une distribution est retiré du dépôt APT à la publication suivante. (Le reprepro de Debian 13 ne sait garder qu'une version par paquet : les index sont faits par `apt-index.py` et `apt-ftparchive`.)

## Installer sur un poste

Les commandes sont sur la [page du dépôt](https://groupe-gefor.github.io/raspberry-roms/), avec un bouton pour les copier. Choix de FreeRDP :

```bash
update-alternatives --display freerdp                 # version utilisée
update-alternatives --set freerdp /usr/bin/freerdp2   # passer à FreeRDP 2
update-alternatives --auto freerdp                    # revenir à FreeRDP 3 (par défaut)
```

## Revenir à une version précédente

Les 3 dernières versions de chaque composant restent dans le dépôt ([paquets.txt](https://groupe-gefor.github.io/raspberry-roms/paquets.txt)). Pour fixer une version, par exemple FreeRDP 3.33.1, sur un poste ou sur tout le parc :

```bash
cat > /etc/apt/preferences.d/raspberry-roms-freerdp3 <<EOF
Package: src:freerdp3
Pin: version 3.33.1-roms*
Pin-Priority: 1002
EOF
apt update && apt upgrade
```

Tous les paquets de FreeRDP 3 redescendent ensemble. Pour revenir à la dernière version : `rm /etc/apt/preferences.d/raspberry-roms-freerdp3 && apt update && apt upgrade`.
