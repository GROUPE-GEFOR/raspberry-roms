#!/usr/bin/env python3
"""Met à jour le tableau « Versions par distribution » du README d'après les paquets publiés.

  readme-versions.py <paquets.txt> [README.md]

paquets.txt : liste écrite par apt-index.py dans le dépôt APT (« distribution architecture paquet
version »). Pour chaque composant, la version affichée est la version upstream la plus récente
publiée pour la distribution (sans époque ni suffixe -romsN+debN). Seule la version est remplacée
dans chaque case : les renvois aux notes (¹, ², …) sont conservés. Un composant absent du dépôt
pour une distribution est affiché « — ». Les lignes « tusbd précompilé » et « Architectures »
sont aussi recalculées. Le README n'est réécrit que s'il change ; code de sortie 0 dans tous les cas.
"""
import collections
import functools
import re
import sys

PAQUETS = sys.argv[1]
README = sys.argv[2] if len(sys.argv) > 2 else "README.md"

# ligne du tableau → paquet binaire représentatif du composant
LIGNES = {
    "libusb": "libusb-1.0-0",
    "pcsc-lite": "pcscd",
    "ccid": "libccid",
    "pcsc-tools": "pcsc-tools",
    "OpenH264": "libopenh264-8",
    "FreeRDP 2": "libfreerdp-client2-2",
    "FreeRDP 3": "libfreerdp-client3-3",
    "Remmina": "remmina",
    "usb-redirector": "usb-redirector",
}
ARCHS = ["i386", "amd64", "armhf", "arm64"]
NOTES = "⁰¹²³⁴⁵⁶⁷⁸⁹"

try:
    import apt_pkg
    apt_pkg.init_system()
    comparer = apt_pkg.version_compare
except ImportError:  # hors Debian : comparaison approchée (chiffres comparés comme des nombres)
    def cle(v):
        return [(0, int(x)) if x.isdigit() else (1, x) for x in re.findall(r"\d+|[^\d]+", v)]

    def comparer(a, b):
        return (cle(a) > cle(b)) - (cle(a) < cle(b))

versions = collections.defaultdict(list)   # (distribution, paquet) → versions
archs = collections.defaultdict(set)       # distribution → architectures
tusbd = collections.defaultdict(set)       # distribution → saveurs de noyau
with open(PAQUETS, encoding="utf-8") as f:
    for ligne in f:
        if ligne.startswith("#") or not ligne.strip():
            continue
        dist, arch, paquet, version = ligne.split()[:4]
        versions[dist, paquet].append(version)
        if arch in ARCHS:
            archs[dist].add(arch)
        if paquet.startswith("tusbd-modules-") and not re.match(r"tusbd-modules-\d", paquet):
            tusbd[dist].add(paquet[len("tusbd-modules-"):])


def upstream(dist, paquet):
    vs = versions.get((dist, paquet))
    if not vs:
        return None
    v = max(vs, key=functools.cmp_to_key(comparer))
    return re.sub(r"-roms\d+.*$", "", v.split(":", 1)[-1])


def note(case):
    """Renvois aux notes en fin de case (« 2.4.1 ¹ » → « ¹ »)."""
    m = re.search(r"(\s+[" + NOTES + r"]+)+$", case)
    return m.group(0) if m else ""


def remplacer(case, valeur):
    return (valeur if valeur else "—") + note(case)


with open(README, encoding="utf-8") as f:
    texte = f.read()
lignes = texte.split("\n")

debut = next(i for i, l in enumerate(lignes) if l.startswith("## Versions par distribution"))
entete = next(i for i in range(debut, len(lignes)) if lignes[i].startswith("| Composant |"))
dists = [c.strip().split()[0] for c in lignes[entete].strip("|").split("|")[1:]]

i = entete + 2
while i < len(lignes) and lignes[i].startswith("|"):
    cases = [c.strip() for c in lignes[i].strip().strip("|").split("|")]
    nom, valeurs = cases[0], cases[1:]
    for j, dist in enumerate(dists):
        if nom in LIGNES:
            valeurs[j] = remplacer(valeurs[j], upstream(dist, LIGNES[nom]))
        elif nom == "tusbd précompilé":
            s = tusbd.get(dist, set())
            genres = [g for g, ok in (("Debian", any(not x.startswith("rpi-") for x in s)),
                                      ("Pi", any(x.startswith("rpi-") for x in s))) if ok]
            valeurs[j] = remplacer(valeurs[j], ", ".join(genres))
        elif nom == "Architectures":
            valeurs[j] = remplacer(valeurs[j], ", ".join(a for a in ARCHS if a in archs.get(dist, ())))
    lignes[i] = "| " + " | ".join([nom] + valeurs) + " |"
    i += 1

nouveau = "\n".join(lignes)
if nouveau != texte:
    with open(README, "w", encoding="utf-8", newline="\n") as f:
        f.write(nouveau)
    print("README mis à jour")
else:
    print("README déjà à jour")
