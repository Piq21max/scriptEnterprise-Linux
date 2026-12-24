#!/usr/bin/env python3
"""Vérifie les liens internes de la documentation : fichier présent, titre visé existant.

Utilisation : outils/liens.py   (depuis la racine du dépôt ; code 1 si un lien est mort)
"""
import glob
import os
import re
import sys


def ancre(titre: str) -> str:
    """Ancre que GitHub donne à un titre."""
    texte = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", titre).strip().lower().replace("`", "")
    return "".join(c for c in texte if c.isalnum() or c in " -_").replace(" ", "-")


def titres(chemin: str) -> set:
    """Ancres de tous les titres d'un fichier, blocs de code exclus."""
    trouves, code = set(), False
    with open(chemin, encoding="utf-8") as fichier:
        for ligne in fichier:
            if ligne.startswith("```"):
                code = not code
            elif not code and (m := re.match(r"#+ (.*)", ligne)):
                trouves.add(ancre(m.group(1)))
    return trouves


fichiers = [os.path.normpath(f) for f in glob.glob("**/*.md", recursive=True)]
ancres = {f: titres(f) for f in fichiers}
total = morts = 0
for f in fichiers:
    with open(f, encoding="utf-8") as fichier:
        texte = re.sub(r"```.*?```", "", fichier.read(), flags=re.S)
    for lien in re.findall(r"\]\(([^)\s]+)\)", texte):
        if re.match(r"[a-z]+:", lien):          # adresse extérieure : non vérifiée ici
            continue
        total += 1
        chemin, _, titre = lien.partition("#")
        cible = os.path.normpath(os.path.join(os.path.dirname(f), chemin)) if chemin else f
        if not os.path.exists(cible):
            print(f"  ÉCHEC  {f} : {lien} n'existe pas")
            morts += 1
        elif titre and cible in ancres and titre not in ancres[cible]:
            print(f"  ÉCHEC  {f} : titre introuvable pour {lien}")
            morts += 1
print(f"{total} liens internes, {morts} mort(s)")
sys.exit(1 if morts else 0)
