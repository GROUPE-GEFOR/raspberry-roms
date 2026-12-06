#!/usr/bin/env python3
"""Dépôt APT raspberry-roms : pool, rétention et index Packages (sans reprepro).

  apt-index.py <dossier gh-pages> <dossier des artefacts debs-*> <racine du dépôt git> [versions gardées]

- range les nouveaux .deb dans pool/main/<préfixe>/<source>/ (un seul exemplaire des paquets « all ») ;
- retire les paquets source absents de targets.conf pour une distribution ;
- garde les N dernières versions de chaque paquet source par distribution (3 par défaut) : les
  versions précédentes restent installables par apt (retour arrière), les plus anciennes sont
  dans les Releases GitHub ;
- écrit dists/<distribution>/main/binary-<architecture>/Packages(.gz, .xz).
La distribution d'un paquet est donnée par le suffixe de sa version (+deb13 = trixie).
Le fichier Release et sa signature sont faits ensuite par publish-apt.sh.
"""
import collections
import fnmatch
import functools
import gzip
import hashlib
import lzma
import os
import re
import shutil
import subprocess
import sys

import apt_pkg

apt_pkg.init_system()

SITE, DL, ROOT = sys.argv[1:4]
KEEP = int(sys.argv[4]) if len(sys.argv) > 4 else 3
DEBN = {"jessie": 8, "stretch": 9, "buster": 10, "bullseye": 11, "bookworm": 12, "trixie": 13, "forky": 14}
POOL = os.path.join(SITE, "pool", "main")


def control(deb):
    return subprocess.run(["dpkg-deb", "-f", deb], check=True, capture_output=True, text=True).stdout


def field(ctrl, name):
    m = re.search(rf"^{name}: *(.*)$", ctrl, re.M)
    return m.group(1).strip() if m else ""


def info(deb):
    """(source, version, architecture, paquet) d'un .deb."""
    c = control(deb)
    pkg, version, arch = field(c, "Package"), field(c, "Version"), field(c, "Architecture")
    src = field(c, "Source") or pkg
    m = re.match(r"(\S+)(?: \((.+)\))?", src)
    src, src_version = m.group(1), m.group(2) or version
    return src, src_version, arch, pkg


def debn_of(version):
    m = re.search(r"\+deb(\d+)$", version)
    return int(m.group(1)) if m else None


def pool_dir(src):
    return os.path.join(POOL, src[:4] if src.startswith("lib") else src[0], src)


# --- distributions (apt/distributions) et composants autorisés (targets.conf)
dists = {}
for stanza in open(os.path.join(ROOT, "apt", "distributions"), encoding="utf-8").read().split("\n\n"):
    f = dict(l.split(": ", 1) for l in stanza.strip().splitlines() if ": " in l)
    if "Codename" in f:
        dists[f["Codename"]] = f["Architectures"].split()

allowed = collections.defaultdict(set)   # numéro Debian -> paquets source autorisés (motifs)
multi = set()                            # motifs des composants à plusieurs paquets source (SOURCES=)
for line in open(os.path.join(ROOT, "targets.conf"), encoding="utf-8"):
    parts = line.split()
    if not parts or parts[0].startswith("#") or len(parts) < 2 or parts[1] not in DEBN:
        continue
    conf = open(os.path.join(ROOT, "composants", parts[0], "conf"), encoding="utf-8").read()
    allowed[DEBN[parts[1]]].add(re.search(r"^SRC=(\S+)", conf, re.M).group(1))
    # SOURCES="motif …" : paquets source produits par le composant (ex. tusbd-modules-* : un par saveur de noyau)
    m = re.search(r'^SOURCES="?([^"\n]*)"?', conf, re.M)
    if m:
        allowed[DEBN[parts[1]]].update(m.group(1).split())
        multi.update(m.group(1).split())


def is_allowed(src, n):
    return n in allowed and any(fnmatch.fnmatchcase(src, p) for p in allowed[n])


def is_multi(src):
    return any(fnmatch.fnmatchcase(src, p) for p in multi)

# --- nouveaux paquets dans le pool
for root, _, files in os.walk(DL):
    for name in sorted(files):
        if not name.endswith(".deb") or "-dbgsym_" in name:
            continue
        deb = os.path.join(root, name)
        src, _, arch, _ = info(deb)
        dest = os.path.join(pool_dir(src), name)
        if os.path.exists(dest):
            if is_multi(src) and open(dest, "rb").read() != open(deb, "rb").read():
                # modules précompilés : même version = même noyau (paquet d'en-têtes), même USB
                # Redirector et même révision ; recompilés avec une autre saveur de la même
                # architecture, l'exemplaire déjà publié (et déjà installé sur les postes) est gardé
                print(f"gardé    {name} (déjà publié, même noyau et même version)")
                continue
            if arch != "all" and open(dest, "rb").read() != open(deb, "rb").read():
                sys.exit(f"::error::{name} existe déjà dans le dépôt avec un autre contenu : "
                         "recompiler avec une révision roms supérieure")
            continue  # « all » : on garde l'exemplaire déjà publié
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        shutil.copy2(deb, dest)
        print(f"ajouté   {name}")

# --- inventaire du pool : retrait des sources hors targets.conf, rétention des N dernières versions
pool = collections.defaultdict(list)       # (source, debN) -> [(version, chemin, arch)]
for root, _, files in os.walk(POOL):
    for name in files:
        if name.endswith(".deb"):
            path = os.path.join(root, name)
            src, version, arch, _ = info(path)
            pool[(src, debn_of(version))].append((version, path, arch))

kept = collections.defaultdict(list)       # debN -> [(chemin, arch)]
for (src, n), entries in sorted(pool.items(), key=lambda kv: (kv[0][0], kv[0][1] or 0)):
    if not is_allowed(src, n):
        for _, path, _ in entries:
            os.remove(path)
        print(f"retiré   {src} (+deb{n}) : absent de targets.conf")
        continue
    versions = sorted({v for v, _, _ in entries}, key=functools.cmp_to_key(apt_pkg.version_compare), reverse=True)
    for v, path, arch in entries:
        if v in versions[:KEEP]:
            kept[n].append((path, arch))
        else:
            os.remove(path)
            print(f"ancienne {os.path.basename(path)} (gardées : {', '.join(versions[:KEEP])})")
for root, dirs, files in os.walk(POOL, topdown=False):
    if not dirs and not files and root != POOL:
        os.rmdir(root)

# --- index Packages par distribution et architecture
shutil.rmtree(os.path.join(SITE, "dists"), ignore_errors=True)
listing = []
for dist, archs in dists.items():
    n = DEBN[dist]
    for arch in archs:
        stanzas = []
        for path, a in sorted(kept.get(n, []), key=lambda e: os.path.basename(e[0])):
            if a not in (arch, "all"):
                continue
            data = open(path, "rb").read()
            c = control(path).rstrip("\n")
            rel = os.path.relpath(path, SITE).replace(os.sep, "/")
            c += (f"\nFilename: {rel}\nSize: {len(data)}\nMD5sum: {hashlib.md5(data).hexdigest()}"
                  f"\nSHA1: {hashlib.sha1(data).hexdigest()}\nSHA256: {hashlib.sha256(data).hexdigest()}")
            stanzas.append(c)
            listing.append(f"{dist} {arch} {field(c, 'Package')} {field(c, 'Version')}")
        d = os.path.join(SITE, "dists", dist, "main", f"binary-{arch}")
        os.makedirs(d, exist_ok=True)
        text = ("\n\n".join(stanzas) + "\n").encode() if stanzas else b""
        open(os.path.join(d, "Packages"), "wb").write(text)
        with gzip.open(os.path.join(d, "Packages.gz"), "wb", 9) as g:
            g.write(text)
        with lzma.open(os.path.join(d, "Packages.xz"), "wb") as x:
            x.write(text)
        print(f"index    {dist}/{arch} : {len(stanzas)} paquets")

with open(os.path.join(SITE, "paquets.txt"), "w", encoding="utf-8") as f:
    f.write("# distribution architecture paquet version (les " + str(KEEP) + " dernières versions sont gardées)\n")
    f.write("\n".join(sorted(listing)) + "\n")
