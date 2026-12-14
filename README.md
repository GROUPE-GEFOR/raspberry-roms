# raspberry-roms

Compilation automatique des composants des postes de connexion RDP (Raspberry Pi et PC) pour **Debian 8 à 13**, en **i386, amd64, armhf et arm64** : FreeRDP 2 et FreeRDP 3 installables côte à côte, Remmina, OpenH264, pcsc-lite, ccid, pcsc-tools, libusb, USB Redirector et son module noyau `tusbd` (DKMS ou précompilé). Les paquets sont testés, puis publiés dans un dépôt APT signé :

**https://groupe-gefor.github.io/raspberry-roms/**

Raspberry Pi OS utilise les mêmes paquets : armhf pour les Pi 3 et 4 en 32 bits, arm64 pour les Pi 3, 4 et 5 en 64 bits.

FreeRDP 2 n'est pas compilé pour Debian 13 : la version 2.11 ne gère pas l'audio de FFmpeg 7, et sans son elle ne sert à rien. Sur Debian 8 et 9, seul FreeRDP 2 est compilé (FreeRDP 3 demande des bibliothèques plus récentes).

## Versions par distribution

Pour les distributions anciennes, chaque composant est à la version la plus récente qui compile et passe les tests (plafond dans [`targets.conf`](targets.conf)). Liste exacte des paquets publiés : [paquets.txt](https://groupe-gefor.github.io/raspberry-roms/paquets.txt).

Le tableau est mis à jour automatiquement à chaque publication, d'après les paquets réellement publiés ([`scripts/readme-versions.py`](scripts/readme-versions.py)) ; à la demande : action **Versions du README**.

| Composant | trixie (13) | bookworm (12) | bullseye (11) | buster (10) | stretch (9) | jessie (8) ⁷ |
|---|---|---|---|---|---|---|
| libusb | 1.0.30 | 1.0.30 | 1.0.30 | 1.0.30 | 1.0.30 | 1.0.30 |
| pcsc-lite | 2.5.5 | 2.5.5 | 2.5.5 | 2.4.1 ¹ | 2.4.1 ¹ | 2.4.1 ¹ |
| ccid | 1.8.4 | 1.8.4 | 1.8.4 | 1.7.1 ² | 1.7.1 ² | 1.7.1 ² |
| pcsc-tools | 1.7.5 | 1.7.5 | 1.7.5 | 1.7.5 | 1.7.5 | 1.7.5 |
| OpenH264 | 2.7.0 | 2.7.0 | 2.7.0 | 2.7.0 | 2.7.0 | 2.7.0 |
| FreeRDP 2 | — ³ | 2.11.8 | 2.11.8 | 2.11.8 | 2.11.8 | 2.11.8 ⁸ |
| FreeRDP 3 | 3.34.2 | 3.34.2 | 3.34.2 | 3.34.2 ⁴ | — ⁵ | — ⁵ |
| Remmina | 1.4.44 | 1.4.44 | 1.4.44 | 1.4.44 | — ⁶ | — ⁶ |
| usb-redirector | 3.13 | 3.13 | 3.13 | 3.13 | 3.13 | 3.13 |
| tusbd précompilé | Debian, Pi | Debian, Pi | Debian | Debian | Debian | Debian ⁹ |
| Architectures | amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 | i386, amd64, armhf, arm64 |

1. Dernière version compilable sans meson récent (packaging Debian 1.9.9, autotools) ; sans contrôle d'accès polkit (polkit 0.105 < 0.111 demandé), comme le pcsc-lite d'origine de ces distributions.
2. Compilée par autotools (packaging Debian 1.5.2) : mêmes sources que la compilation meson, version annoncée corrigée.
3. FreeRDP 2.11 ne gère pas l'audio de FFmpeg 7.
4. H.264 par OpenH264 seulement (FFmpeg 4.1 trop ancien pour le décodage H.264 de FreeRDP 3 ; les codecs audio FFmpeg restent), sans canal WebAuthn (libcbor trop ancienne), cJSON à la place de json-c, CMake des backports.
5. FreeRDP 3 seulement à partir de Debian 10 (bibliothèques trop anciennes) ; sur stretch, FreeRDP 2 est seul et fournit aussi `winpr-utils` et `freerdp2-shadow-x11`.
6. Remmina 1.4.33 (version minimale retenue) et suivantes demandent GLib ≥ 2.58 et CMake ≥ 3.10 (stretch : GLib 2.50, CMake 3.7 ; le CMake des backports demande une libarchive plus récente ; jessie : GLib 2.42, CMake 3.0).
7. Debian 8 jessie : voir [jessie](#debian-8-jessie) ci-dessous (vérification des sources de jessie).
8. FFmpeg 3.2 et OpenSSL 1.0.2 de jessie-backports (jessie a libav 11 et OpenSSL 1.0.1) ; sans client Wayland (`freerdp2-wayland`) : Wayland 1.6 trop ancien pour FreeRDP 2.11. Le client X11, celui des raccourcis, passe tous les tests (session, son et micro ALSA et PulseAudio, codecs FFmpeg, usbrdr).
9. Pas de module précompilé en jessie arm64 : les en-têtes Debian du noyau 3.16 arm64 sont incomplets (aucun module externe ne s'y compile, DKMS non plus).

### Debian 8 jessie

Toutes les signatures de l'archive de jessie (archive.debian.org) sont faites par des clés aujourd'hui expirées, qu'apt refuse. Contournement autorisé par l'utilisateur, qui **garde la vérification d'intégrité** ([`scripts/apt-archive.sh`](scripts/apt-archive.sh), `jessie_verify`) : les sources de jessie sont déclarées `[trusted=yes]` dans le conteneur de compilation et de test, puis chaque fichier `Release`/`InRelease` téléchargé par apt est vérifié comme à la date de sa signature : signature valide (`VALIDSIG`) d'une clé du trousseau `debian-archive-keyring` de l'image jessie, clé non expirée à la date de la signature, signature pas dans le futur, `Release` de jessie, un fichier vérifié par source. Sinon, les index sont effacés et la compilation s'arrête. Les sommes du `Release` vérifié protègent ensuite les index `Packages`, et les sommes des index protègent chaque paquet (contrôlées par apt). Image Docker : `debian/eol:jessie` (images Debian de fin de vie, la seule avec arm64). Sur un poste jessie, le même contournement est nécessaire pour les paquets de la distribution elle-même ; le dépôt raspberry-roms, lui, est signé par une clé valide.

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
- pour chaque ligne de [`targets.conf`](targets.conf), si upstream a publié une version plus récente, `targets.conf` est mis à jour et la compilation de ce composant pour cette distribution est lancée (toutes ses architectures, tests et publication) ; les compilations passent l'une après l'autre. Les autres composants n'étant pas recompilés, ceux dont il dépend (OpenH264 pour FreeRDP, absent de Debian avant bookworm…) viennent du dépôt publié, pour la compilation comme pour les tests ([`scripts/depot-roms.sh`](scripts/depot-roms.sh)) ;
- en cas d'échec, la ligne revient à la version précédente, qui reste la version maximale du composant sur cette distribution, et un ticket « Échec de compilation de … » est ouvert ; la veille ne retente pas cette version tant que le ticket est ouvert ;
- les lignes dont l'upstream est `deb:<version>` (plafond choisi pour une distribution ancienne : pcsc-lite et ccid de jessie, stretch et buster) ne sont pas suivies : les versions suivantes n'y compilent pas ;
- **noyaux** : pour chaque saveur de [`composants/tusbd-modules/saveurs`](composants/tusbd-modules/saveurs), la dernière version de `linux-headers-<saveur>` (Debian avec ses mises à jour de sécurité, sans backports ; Raspberry Pi) est comparée aux modules publiés ([paquets.txt](https://groupe-gefor.github.io/raspberry-roms/paquets.txt)) ; un nouveau noyau relance la compilation de `tusbd-modules` pour cette distribution et les architectures concernées. Les distributions archivées (jessie à bullseye) ont un noyau figé, non suivi. En cas d'échec, un ticket « Échec de compilation des modules tusbd pour le noyau … » par noyau, non retenté tant qu'il est ouvert ;
- les tickets mentionnent le compte de la variable de dépôt `VEILLE_MENTION` (e-mail de GitHub).

Essai à blanc (affiche ce qui serait compilé, sans rien pousser, lancer ni signaler) : `gh workflow run veille.yml -R GROUPE-GEFOR/raspberry-roms -f dry_run=true`. Avec en plus `-f essai_lancement=true`, la première compilation détectée est réellement lancée, sans publication, retrouvée puis annulée : cela vérifie que la veille sait lancer et suivre `build.yml`.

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
| pcsc-lite | `pcscd` sans arrêt automatique (`--auto-exit`) ; compte sysusers compatible avec systemd < 256 ; donneur 1.x (jessie à buster) : `libpcsclite_real.so.1` (chargée par `libpcsclite.so.1` en 2.x) ajoutée à `libpcsclite1`, compte système `pcscd` créé par le postinst (`User=` du service 2.x), `@requires_polkit@` remplacé dans `pcscd.service` (seul meson le fait) ; systemd < 241 (jessie, stretch) : filtre d'appels retiré de `pcscd.service` (groupe `@system-service` inconnu, liste vide : pcscd tué) ; GLib 2.64 à 2.75 (bullseye, bookworm) : `sched_setattr` réautorisé dans le filtre d'appels de `pcscd.service` (GLib crée ses threads avec, pcscd était tué par seccomp) |
| usb-redirector | packaging propre (`composants/usb-redirector/debian`) : `usb-redirector` (programmes d'Incentives Pro, `usbsrvd` en mode serveur, port 32032, partage manuel) et `tusbd-dkms` (module compilé par DKMS, adapté aux noyaux sans `usb_driver.drvwrap`) ; le canal `usbrdr` (Apache 2.0) est intégré à FreeRDP 2 |
| tusbd-modules | compilation propre (`composants/tusbd-modules/build.sh`) : module `tusbd` précompilé par saveur de noyau, voir [Module tusbd précompilé](#module-tusbd-précompilé-usb-redirector) |

## Ce que fait l'action

1. **Compilation** ([`scripts/build.sh`](scripts/build.sh)), dans un conteneur `debian:<distribution>` de l'architecture visée (runners ARM de GitHub pour armhf et arm64) :
   - téléchargement du packaging Debian donneur, puis du tarball upstream s'il est plus récent, contrôlé par sa signature (clé fournie par Debian dans `debian/upstream/signing-key.asc`) ou, à défaut, par sa somme SHA-256 ;
   - les patches Debian déjà intégrés dans la version upstream sont retirés ; un patch qui ne s'applique plus arrête la compilation ;
   - adaptations roms, puis `dpkg-buildpackage -b` (tests désactivés : `nocheck`).
2. **Test** ([`scripts/smoke-test.sh`](scripts/smoke-test.sh)), dans un conteneur neuf ; **la publication n'a lieu que si tous les tests sont réussis** :
   - installation depuis un dépôt local prioritaire, bibliothèques toutes résolues, lien avec OpenH264 ;
   - **test fonctionnel de FreeRDP** ([`scripts/test-freerdp.sh`](scripts/test-freerdp.sh)) : vrai serveur RDP dans le conteneur (`freerdp-shadow-cli` sur un écran Xvfb), PulseAudio factice ; pour FreeRDP 3 et FreeRDP 2, codecs audio FFmpeg compilés et liés, puis sessions avec **toutes les options des raccourcis des postes** (`gen-xfreerdp-desktop.sh`, `/video`), son et micro par ALSA puis par PulseAudio (canaux rdpsnd et audin chargés sans erreur) ; canal `usbrdr` de FreeRDP 2. En cas d'échec, un diagnostic ajoute les options une à une pour trouver celle qui bloque. Seule exception : `/multitransport` avec FreeRDP 2 est vérifié hors session, le serveur de test de FreeRDP 3 ne permettant pas l'activation dans ce cas ;
   - bascule `update-alternatives` dans les deux sens et désinstallation de FreeRDP 2 ;
   - `pcscd` (démarrage, sans `--auto-exit`, unités sans marqueur `@...@`, compte `pcscd` présent, `libpcsclite_real.so.1` présente, client `pcsc_scan`), réglage de ccid, `remmina --version` ;
   - **`pcscd.service` sous un vrai systemd** ([`scripts/test-pcscd-systemd.sh`](scripts/test-pcscd-systemd.sh), systemd en PID 1 d'un second conteneur, avec D-Bus et polkit) : unité chargée, activation par le socket, toujours active après deux clients (un appel interdit par `SystemCallFilter` la tue), redémarrage ; contre-épreuve sur bullseye et bookworm : `sched_setattr` réinterdit, pcscd doit être tué. Non vérifiable : le filtre d'appels sous QEMU (armhf, seccomp non émulé) et, en trixie armhf, l'isolation de montage et polkit (systemd 257 n'y crée pas les espaces de noms, polkit 126 y refuse le client : test refait sans) ; jessie et stretch si leur systemd ne démarre pas sur l'hôte en cgroup v2 (avertissement) ;
   - usb-redirector installé ; scripts de `tusbd-dkms` complets (plus de `@VERSION@`) ; `tusbd` compilé **et installé** par DKMS, par le postinst du paquet, pour le noyau Debian de la distribution.
3. **Publication** ([`scripts/publish-apt.sh`](scripts/publish-apt.sh), [`scripts/apt-index.py`](scripts/apt-index.py)) : Release GitHub avec tous les paquets, et dépôt APT signé sur la branche `gh-pages`, composant `main`. Le dépôt APT garde les **3 dernières versions** de chaque paquet source par distribution ; les plus anciennes restent dans les Releases. Un composant retiré de `targets.conf` pour une distribution est retiré du dépôt APT à la publication suivante. (Le reprepro de Debian 13 ne sait garder qu'une version par paquet : les index sont faits par `apt-index.py` et `apt-ftparchive`.)

## Installer sur un poste

Les commandes sont sur la [page du dépôt](https://groupe-gefor.github.io/raspberry-roms/), avec un bouton pour les copier. Choix de FreeRDP :

```bash
update-alternatives --display freerdp                 # version utilisée
update-alternatives --set freerdp /usr/bin/freerdp2   # passer à FreeRDP 2
update-alternatives --auto freerdp                    # revenir à FreeRDP 3 (par défaut)
```

## Module tusbd précompilé (USB Redirector)

`usb-redirector` a besoin du module noyau `tusbd`. Deux façons de l'avoir, qui peuvent coexister :
- **`tusbd-dkms`** : le module est compilé sur le poste par DKMS, pour tout noyau dont les en-têtes (`linux-headers-*`) sont installés. C'est le repli, valable pour n'importe quel noyau.
- **modules précompilés** (comme ZFS chez certaines distributions), sans compilation ni en-têtes sur le poste, pour les noyaux suivants :

| Distribution | Architecture | Méta-paquet à installer | Noyau suivi |
|---|---|---|---|
| trixie, bookworm (Raspberry Pi OS) | arm64 | `tusbd-modules-rpi-v8` (Pi 3, 4) et `tusbd-modules-rpi-2712` (Pi 5) | `linux-image-rpi-v8`, `linux-image-rpi-2712` |
| trixie, bookworm (Raspberry Pi OS) | armhf | `tusbd-modules-rpi-v7` (Pi 3), `tusbd-modules-rpi-v7l` (Pi 4, bookworm seulement) | `linux-image-rpi-v7`, `linux-image-rpi-v7l` |
| jessie à trixie (Debian) | amd64 | `tusbd-modules-amd64` | `linux-image-amd64` |
| jessie à bookworm (Debian) | i386 | `tusbd-modules-686-pae` | `linux-image-686-pae` |
| jessie à trixie (Debian) | armhf | `tusbd-modules-armmp` | `linux-image-armmp` |
| stretch à trixie (Debian) | arm64 | `tusbd-modules-arm64` | `linux-image-arm64` |

Raspberry Pi OS 64 bits installe les deux noyaux (`rpi-v8` et `rpi-2712`) sur tous les modèles : installer les deux méta-paquets. Sur Raspberry Pi OS 32 bits, les Pi 4 et 5 démarrent en général sur un noyau 64 bits (`linux-image-rpi-v8:arm64`, `linux-image-rpi-2712:arm64`) : ce sont alors les méta-paquets arm64 qu'il faut (architecture arm64 déjà ajoutée par Raspberry Pi OS dans ce cas).

```bash
# un méta-paquet par noyau installé, par exemple sur Raspberry Pi OS 64 bits :
apt install usb-redirector tusbd-modules-rpi-v8 tusbd-modules-rpi-2712
# ou : méta-paquets correspondant aux noyaux installés (Debian ou Raspberry Pi OS)
for k in $(dpkg-query -W -f '${Package} ${Status}\n' 'linux-image-*' | awk '/ installed$/ {print $1}' \
           | sed -n 's/^linux-image-\(rpi-v8\|rpi-2712\|rpi-v7l\|rpi-v7\|amd64\|686-pae\|armmp\|arm64\)$/\1/p'); do
  apt install -y tusbd-modules-$k
done
```

Fonctionnement :
- `tusbd-modules-<saveur>` (méta-paquet) dépend du paquet du dernier noyau de la saveur, `tusbd-modules-<version du noyau>` (par exemple `tusbd-modules-6.12.57+deb13-amd64`), qui dépend de `linux-image-<version du noyau>` et place le module dans `/lib/modules/<version>/updates/raspberry-roms/`. Comme pour `linux-image-*`, les modules des anciens noyaux restent installés jusqu'à `apt autoremove`.
- Version : `<USB Redirector>+<version du paquet d'en-têtes du noyau>-roms<révision>+deb<N>`, par exemple `3.13+6.18.65.1+rpt1-roms1+deb13` : elle suit le noyau. La veille hebdomadaire recompile les modules quand Debian ou Raspberry Pi publie un nouveau noyau.
- **Coexistence avec `tusbd-dkms`** : rien à désinstaller. Pour un noyau qui a un module précompilé, celui-ci est prioritaire (fichier `depmod.d` du paquet : `override tusbd <version> updates/raspberry-roms`), même si DKMS a aussi compilé le sien ; pour tout autre noyau (noyau plus récent pas encore suivi, noyau personnalisé, backports…), modprobe trouve le module de `tusbd-dkms`. Avec des modules précompilés pour tous les noyaux d'un poste, les en-têtes du noyau ne sont plus nécessaires : sans en-têtes, `tusbd-dkms` ne compile rien.
- Aucun paquet existant ne dépend des modules précompilés : ils ne s'installent que si on les demande (`usb-redirector` dépend toujours de `tusbd-dkms`, ou de tout paquet qui fournit `tusbd-modules`).
- PC avec Secure Boot actif : le noyau refuse les modules non signés (précompilés, ou DKMS sans clé MOK) : utiliser `tusbd-dkms` avec la signature DKMS (clé MOK enregistrée), ou désactiver Secure Boot.

Tests avant publication (le module ne peut pas être chargé dans le conteneur, dont le noyau n'est pas le noyau visé) : modpost sans avertissement, vermagic identique à celui des modules du noyau visé, chaque symbole utilisé exporté par ce noyau avec la même somme (modversions), installation du méta-paquet avec son noyau, choix du module par `modprobe`, puis installation de `tusbd-dkms` à côté (le précompilé reste choisi) et retrait du précompilé (repli sur le module DKMS).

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
