#!/usr/bin/env python3
"""Petites retouches de debian/control, utilisées par les hooks des composants.

  control.py drop <paquet>                      retire le paquet binaire de debian/control
  control.py relation <paquet|source> <champ> <valeur>
                                                ajoute <valeur> au champ (Depends, Breaks,
                                                Build-Depends…), créé s'il n'existe pas

Compatible Python 3.4 (Debian 8) : pas de f-string.
"""
import sys

PATH = "debian/control"


def read_stanzas():
    with open(PATH, encoding="utf-8") as f:
        text = f.read()
    stanzas, cur = [], []
    for line in text.splitlines():
        if line.strip() == "":
            if cur:
                stanzas.append(cur)
                cur = []
        else:
            cur.append(line)
    if cur:
        stanzas.append(cur)
    return stanzas


def write_stanzas(stanzas):
    with open(PATH, "w", encoding="utf-8") as f:
        f.write("\n\n".join("\n".join(s) for s in stanzas) + "\n")


def name_of(stanza):
    for line in stanza:
        low = line.lower()
        if low.startswith("package:"):
            return line.split(":", 1)[1].strip()
        if low.startswith("source:"):
            return "source"
    return None


def find(stanzas, pkg):
    for i, s in enumerate(stanzas):
        if name_of(s) == pkg:
            return i
    sys.exit("control.py : paquet {} absent de debian/control".format(pkg))


def drop(pkg):
    stanzas = read_stanzas()
    del stanzas[find(stanzas, pkg)]
    write_stanzas(stanzas)


def relation(pkg, field, value):
    stanzas = read_stanzas()
    s = stanzas[find(stanzas, pkg)]
    start = None
    for i, line in enumerate(s):
        if not line[0].isspace() and line.split(":", 1)[0].lower() == field.lower():
            start = i
            break
    if start is None:
        s.insert(1, "{}: {}".format(field, value))
    else:
        end = start + 1
        while end < len(s) and (s[end][0].isspace() or s[end].startswith("#")):
            end += 1
        parts = [s[start].split(":", 1)[1]] + [l for l in s[start + 1:end] if not l.startswith("#")]
        old = " ".join(p.strip() for p in parts).strip().rstrip(",").strip()
        new = "{}, {}".format(old, value) if old else value
        s[start:end] = ["{}: {}".format(s[start].split(':', 1)[0], new)]
    write_stanzas(stanzas)


def unrelation(pkg, name):
    """Retire de tous les champs du paquet les dépendances sur <name> (ex. libsso-mib-dev [linux-any])."""
    stanzas = read_stanzas()
    s = stanzas[find(stanzas, pkg)]
    out, i, found = [], 0, False
    while i < len(s):
        line = s[i]
        end = i + 1
        while end < len(s) and (s[end][0].isspace() or s[end].startswith("#")):
            end += 1
        field = line.split(":", 1)[0]
        if field.lower().startswith(("depends", "build-depends", "recommends", "suggests", "pre-depends",
                                     "conflicts", "breaks", "replaces", "provides")):
            parts = [line.split(":", 1)[1]] + [l for l in s[i + 1:end] if not l.startswith("#")]
            items = [x.strip() for x in " ".join(p.strip() for p in parts).split(",") if x.strip()]
            kept = [x for x in items if x.split()[0] != name]
            found = found or len(kept) != len(items)
            if kept:
                out.append("{}: {}".format(field, ', '.join(kept)))
        else:
            out.extend(s[i:end])
        i = end
    if not found:
        sys.exit("control.py : pas de dépendance sur {} dans {}".format(name, pkg))
    stanzas[find(stanzas, pkg)] = out
    write_stanzas(stanzas)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "drop":
        drop(sys.argv[2])
    elif len(sys.argv) == 4 and sys.argv[1] == "unrelation":
        unrelation(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 5 and sys.argv[1] == "relation":
        relation(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        sys.exit(__doc__)
