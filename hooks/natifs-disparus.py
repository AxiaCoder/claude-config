#!/usr/bin/env python3
"""Avertit au demarrage quand un outil ou un skill natif de Claude Code cite par le depot a disparu.

La liste des natifs cites est la section « Fourni par Claude Code » de DEPENDANCES.md. Ce que
Claude Code fournit vraiment se lit dans l'evenement `init` de `claude -p --output-format
stream-json --verbose`, que la sonde capture puis coupe : l'API est pointee sur une adresse
injoignable, aucun appel modele n'aboutit.

Deux modes :
  (defaut)   hook SessionStart. Affiche les natifs manquants du dernier controle. Si
             `claude --version` a change depuis, enregistre la nouvelle version puis lance la
             sonde en arriere-plan detache ; son resultat sert a la session suivante.
  --sonde    lance `claude -p`, lit l'evenement `init`, tue le processus, ecrit le resultat.

Etat sous CONFIG/natifs-claude/ : `version.txt` (derniere version controlee), `init.json`
(outils et skills vus par la sonde), `echec.txt` (version dont la sonde n'a recu aucun `init`). Sortie toujours 0 : ce hook ne fait jamais echouer une session.
"""

from __future__ import annotations

import json
import os
import pathlib
import shutil
import subprocess
import sys
import threading

CONFIG = pathlib.Path(os.environ.get("CLAUDE_CONFIG_DIR") or pathlib.Path.home() / ".claude")
ETAT = CONFIG / "natifs-claude"
VERSION = ETAT / "version.txt"
INIT = ETAT / "init.json"
ECHEC = ETAT / "echec.txt"
DEPENDANCES = pathlib.Path(__file__).resolve().parent.parent / "DEPENDANCES.md"
SECTION = "## Fourni par Claude Code"
MARQUEUR_SONDE = "CLAUDE_NATIFS_SONDE"
API_INJOIGNABLE = "http://127.0.0.1:9"
ENV_SONDE = {
    "ANTHROPIC_BASE_URL": API_INJOIGNABLE,
    "CLAUDE_CODE_USE_BEDROCK": "",
    "CLAUDE_CODE_USE_VERTEX": "",
    "CLAUDE_CODE_USE_FOUNDRY": "",
}
DELAI_SONDE = 120
DELAI_VERSION = 15


def declares(texte: str) -> list[dict]:
    """Rend les natifs de la section « Fourni par Claude Code » : nom, type (`outil` ou `skill`), cite_par.

    Lit les lignes de tableau dont la premiere cellule est un nom entre accents graves, jusqu'au
    titre de niveau 2 suivant. Section absente : liste vide.
    """
    natifs: list[dict] = []
    dedans = False
    for ligne in texte.splitlines():
        if ligne.startswith("## "):
            dedans = ligne.strip() == SECTION
            continue
        if not dedans or not ligne.startswith("| `"):
            continue
        cellules = [c.strip() for c in ligne.strip().strip("|").split("|")]
        if len(cellules) < 3:
            continue
        natifs.append({
            "nom": cellules[0].strip("`"),
            "type": cellules[1].lower(),
            "cite_par": cellules[2].replace("`", ""),
        })
    return natifs


def manquants(natifs: list[dict], init: dict) -> list[dict]:
    """Rend les natifs declares absents de l'evenement `init` : outils de `tools`, skills de `skills`."""
    presents = {"outil": set(init.get("tools") or []), "skill": set(init.get("skills") or [])}
    return [n for n in natifs if n["nom"] not in presents.get(n["type"], set())]


def avertissement(absents: list[dict], version: str) -> str:
    """Rend le texte affiche au demarrage, une ligne par natif absent ; vide s'il n'en manque aucun."""
    if not absents:
        return ""
    lignes = [
        f"⚠️ Natifs cités par claude-config absents de Claude Code {version} "
        f"(DEPENDANCES.md § Fourni par Claude Code) :"
    ]
    lignes += [f"- {n['type']} `{n['nom']}` — cité par {n['cite_par']}" for n in absents]
    return "\n".join(lignes)


def version_installee() -> str | None:
    """Rend la sortie de `claude --version`, ou None si `claude` est introuvable ou ne repond pas."""
    executable = shutil.which("claude")
    if not executable:
        return None
    try:
        fini = subprocess.run(
            [executable, "--version"], capture_output=True, text=True,
            timeout=DELAI_VERSION, stdin=subprocess.DEVNULL,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    sortie = fini.stdout.strip()
    return sortie if fini.returncode == 0 and sortie else None


def lancer_detache() -> None:
    """Relance ce script en mode --sonde, detache de la session : sans console, sans flux herites."""
    options: dict = {
        "stdin": subprocess.DEVNULL, "stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL,
        "cwd": str(pathlib.Path.home()), "env": {**os.environ, MARQUEUR_SONDE: "1"},
        "close_fds": True,
    }
    commande = [sys.executable, str(pathlib.Path(__file__).resolve()), "--sonde"]
    if os.name != "nt":
        subprocess.Popen(commande, start_new_session=True, **options)
        return
    drapeaux = subprocess.CREATE_NEW_PROCESS_GROUP | subprocess.CREATE_NO_WINDOW
    try:
        subprocess.Popen(commande, creationflags=drapeaux | subprocess.CREATE_BREAKAWAY_FROM_JOB, **options)
    except OSError:
        subprocess.Popen(commande, creationflags=drapeaux, **options)


def tuer(processus: subprocess.Popen) -> None:
    """Tue le processus et ses descendants."""
    if processus.poll() is not None:
        return
    try:
        if os.name == "nt":
            subprocess.run(
                ["taskkill", "/PID", str(processus.pid), "/T", "/F"],
                capture_output=True, timeout=DELAI_VERSION,
            )
        else:
            os.killpg(processus.pid, 9)
    except (OSError, subprocess.SubprocessError):
        pass
    if processus.poll() is None:
        processus.kill()


def evenement_init() -> dict | None:
    """Lance `claude -p`, rend son evenement `init` puis le tue ; None sans `init` dans DELAI_SONDE secondes.

    L'API est pointee sur une adresse injoignable, par l'environnement et par `--settings` — dont
    le bloc `env` l'emporte sur celui des reglages de l'utilisateur, qui lui-meme l'emporte sur
    l'environnement du processus. La session n'est pas conservee. L'evenement `init` sort avant
    tout appel modele, et cet appel, s'il part avant la coupure, echoue.
    """
    executable = shutil.which("claude")
    if not executable:
        return None
    processus = subprocess.Popen(
        [executable, "-p", "x", "--output-format", "stream-json", "--verbose",
         "--no-session-persistence", "--settings", json.dumps({"env": ENV_SONDE})],
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        env={**os.environ, MARQUEUR_SONDE: "1", **ENV_SONDE},
        start_new_session=os.name != "nt",
    )
    minuteur = threading.Timer(DELAI_SONDE, tuer, [processus])
    minuteur.start()
    try:
        for ligne in processus.stdout:
            try:
                evenement = json.loads(ligne)
            except ValueError:
                continue
            if evenement.get("type") == "system" and evenement.get("subtype") == "init":
                return evenement
        return None
    finally:
        minuteur.cancel()
        tuer(processus)


def sonder() -> None:
    """Capture l'evenement `init` et en ecrit les outils, les skills et la version dans INIT."""
    evenement = evenement_init()
    ETAT.mkdir(parents=True, exist_ok=True)
    if evenement is None:
        version = VERSION.read_text(encoding="utf-8").strip() if VERSION.is_file() else ""
        ECHEC.write_text(version.split(" ")[0] if version else "?", encoding="utf-8")
        return
    ECHEC.unlink(missing_ok=True)
    INIT.write_text(json.dumps({
        "version": evenement.get("claude_code_version") or "",
        "tools": evenement.get("tools") or [],
        "skills": evenement.get("skills") or [],
    }, ensure_ascii=False), encoding="utf-8")


def dernier_init() -> dict | None:
    """Rend le contenu de INIT, ou None s'il est absent ; un INIT illisible est supprimé et vaut absent."""
    if not INIT.is_file():
        return None
    try:
        init = json.loads(INIT.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        init = None
    if isinstance(init, dict):
        return init
    INIT.unlink(missing_ok=True)
    return None


def demarrage() -> None:
    """Lance un controle si la version a change ; sinon affiche les natifs manquants ou l'echec du dernier controle."""
    version = version_installee()
    if version is not None and not (
        VERSION.is_file() and VERSION.read_text(encoding="utf-8").strip() == version
    ):
        ETAT.mkdir(parents=True, exist_ok=True)
        VERSION.write_text(version, encoding="utf-8")
        INIT.unlink(missing_ok=True)
        ECHEC.unlink(missing_ok=True)
        lancer_detache()
        return

    init = dernier_init()
    if init is not None and DEPENDANCES.is_file():
        texte = avertissement(manquants(declares(DEPENDANCES.read_text(encoding="utf-8")), init),
                              init.get("version") or "?")
        if texte:
            print(texte)
    if ECHEC.is_file():
        print(f"⚠️ Contrôle des natifs impossible pour Claude Code "
              f"{ECHEC.read_text(encoding='utf-8').strip()} : la sonde n'a reçu aucun événement init. "
              f"Supprimer {ETAT} relance le contrôle au démarrage suivant.")


def main() -> int:
    """Point d'entree : --sonde pour la sonde, hook SessionStart sinon ; muet sous la sonde elle-meme."""
    if "--sonde" in sys.argv:
        sonder()
        return 0
    if os.environ.get(MARQUEUR_SONDE):
        return 0
    sys.stdout.reconfigure(encoding="utf-8")
    demarrage()
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as erreur:  # noqa: BLE001 - un hook de demarrage ne casse jamais la session
        print(f"natifs-disparus : {erreur}", file=sys.stderr)
        sys.exit(0)
