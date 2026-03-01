#!/usr/bin/env python3
"""
Génère Utilities/Secrets.swift à partir de la clé PRIM_API_KEY dans .env.

Usage :
    python3 scripts/generate_secrets.py

Le fichier .env doit se trouver à la racine du dépôt (dossier parent de scripts/).
Le fichier Secrets.swift est écrit dans Traintrain francilien/Utilities/Secrets.swift.
"""

import sys
from pathlib import Path


def load_env(env_path: Path) -> dict[str, str]:
    """Charge les variables depuis un fichier .env (format KEY=VALUE)."""
    env = {}
    for line in env_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            continue
        key, _, value = line.partition("=")
        env[key.strip()] = value.strip()
    return env


def main() -> None:
    # Chemins relatifs au script
    script_dir = Path(__file__).parent.resolve()
    root_dir = script_dir.parent
    env_path = root_dir / ".env"
    output_path = root_dir / "Traintrain francilien" / "Utilities" / "Secrets.swift"

    # Vérifier que .env existe
    if not env_path.exists():
        print(f"❌ Fichier .env introuvable : {env_path}", file=sys.stderr)
        print("   Copier .env.example en .env et renseigner PRIM_API_KEY.", file=sys.stderr)
        sys.exit(1)

    # Lire la clé
    env = load_env(env_path)
    api_key = env.get("PRIM_API_KEY", "").strip()

    if not api_key or api_key == "your_prim_api_key_here":
        print("❌ PRIM_API_KEY est vide ou non renseignée dans .env", file=sys.stderr)
        print("   Éditer .env et remplacer 'your_prim_api_key_here' par votre clé.", file=sys.stderr)
        sys.exit(1)

    # Générer Secrets.swift
    swift_content = f'''// Généré automatiquement par scripts/generate_secrets.py
// Ne pas committer — voir .gitignore
// Pour regénérer : python3 scripts/generate_secrets.py

enum Secrets {{
    static let primAPIKey = "{api_key}"
}}
'''

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(swift_content, encoding="utf-8")

    print(f"✅ Secrets.swift généré : {output_path}")


if __name__ == "__main__":
    main()
