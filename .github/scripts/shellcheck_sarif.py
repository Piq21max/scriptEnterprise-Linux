#!/usr/bin/env python3
"""Convertit la sortie JSON de ShellCheck (format json1) en SARIF 2.1.0.

Le fichier SARIF est envoyé à GitHub (Code scanning) par le workflow
code-scanning.yml : chaque remarque de ShellCheck devient une alerte visible dans
l'onglet « Security and quality » du dépôt, avec un lien vers la page du wiki
ShellCheck qui l'explique.

Utilisation : shellcheck -f json1 FICHIERS | shellcheck_sarif.py VERSION > resultats.sarif
"""
import json
import sys

# Niveaux ShellCheck -> niveaux SARIF
LEVELS = {"error": "error", "warning": "warning", "info": "note", "style": "note"}
WIKI = "https://www.shellcheck.net/wiki/SC{}"


def relative(path: str) -> str:
    """Chemin relatif à la racine du dépôt, sans « ./ » initial."""
    return path[2:] if path.startswith("./") else path


def main() -> int:
    version = sys.argv[1] if len(sys.argv) > 1 else "inconnue"
    raw = sys.stdin.read().strip()
    comments = json.loads(raw).get("comments", []) if raw else []

    rules, results = {}, []
    for c in comments:
        rule_id = f"SC{c['code']}"
        level = LEVELS.get(c.get("level"), "warning")
        if rule_id not in rules:
            rules[rule_id] = {
                "id": rule_id,
                "name": rule_id,
                "shortDescription": {"text": c["message"]},
                "helpUri": WIKI.format(c["code"]),
                "help": {"text": f"Voir {WIKI.format(c['code'])}"},
                "defaultConfiguration": {"level": level},
                "properties": {"tags": ["shell", "qualité"]},
            }
        results.append({
            "ruleId": rule_id,
            "level": level,
            "message": {"text": c["message"]},
            "locations": [{
                "physicalLocation": {
                    "artifactLocation": {"uri": relative(c["file"]), "uriBaseId": "%SRCROOT%"},
                    "region": {
                        "startLine": c["line"],
                        "endLine": c.get("endLine", c["line"]),
                        "startColumn": c["column"],
                        "endColumn": c.get("endColumn", c["column"] + 1),
                    },
                }
            }],
        })

    sarif = {
        "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
        "version": "2.1.0",
        "runs": [{
            "tool": {"driver": {
                "name": "ShellCheck",
                "version": version,
                "informationUri": "https://www.shellcheck.net",
                "rules": list(rules.values()),
            }},
            "results": results,
        }],
    }
    json.dump(sarif, sys.stdout, ensure_ascii=False, indent=1)
    print(file=sys.stderr, end=f"{len(results)} remarque(s) ShellCheck convertie(s).\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
