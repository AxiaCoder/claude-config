#!/usr/bin/env python3
"""Cas de test de natifs-disparus.py, avec un `claude` simulé en tête du PATH. Sortie 0 si tous passent.

`python3 hooks/natifs-disparus.test.py`
"""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

_ICI = pathlib.Path(__file__).resolve().parent
_HOOK = _ICI / "natifs-disparus.py"
_VERSION = "9.9.9 (Claude Code)"

_FAUX_CLAUDE = """
import json, os, pathlib, sys, time
dossier = pathlib.Path(__file__).parent
with (dossier / "appels.log").open("a", encoding="utf-8") as journal:
    journal.write(json.dumps({"argv": sys.argv[1:],
                              "base_url": os.environ.get("ANTHROPIC_BASE_URL"),
                              "sonde": os.environ.get("CLAUDE_NATIFS_SONDE")}) + "\\n")
if "--version" in sys.argv:
    print(%(version)r)
    sys.exit(0)
print(json.dumps({"type": "system", "subtype": "hook_started"}), flush=True)
print(json.dumps({"type": "system", "subtype": "init", "claude_code_version": "9.9.9",
                  "tools": %(outils)r, "skills": []}), flush=True)
(dossier / "pid.txt").write_text(str(os.getpid()))
time.sleep(60)
"""


def preparer(dossier: pathlib.Path, outils: list[str]) -> dict:
    """Pose un faux `claude` dans `dossier/bin` et rend l'environnement qui le met en tête du PATH.

    Le faux `claude` journalise chaque appel dans `dossier/bin/appels.log`, répond à `--version`,
    sinon émet un `init` dont les outils sont `outils` puis dort 60 s.
    """
    bin_ = dossier / "bin"
    bin_.mkdir(parents=True)
    script = bin_ / "faux_claude.py"
    script.write_text(_FAUX_CLAUDE % {"version": _VERSION, "outils": outils}, encoding="utf-8")
    if os.name == "nt":
        (bin_ / "claude.bat").write_text(f'@"{sys.executable}" "{script}" %*\r\n', encoding="utf-8")
    else:
        lanceur = bin_ / "claude"
        lanceur.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{script}" "$@"\n', encoding="utf-8")
        lanceur.chmod(0o755)
    env = {**os.environ, "PATH": str(bin_) + os.pathsep + os.environ.get("PATH", ""),
           "CLAUDE_CONFIG_DIR": str(dossier / "config")}
    env.pop("CLAUDE_NATIFS_SONDE", None)
    return env


def lancer(env: dict) -> str:
    """Lance le hook comme SessionStart et rend sa sortie standard."""
    fini = subprocess.run([sys.executable, str(_HOOK)], input="{}", capture_output=True,
                          text=True, encoding="utf-8", env=env, timeout=60)
    return fini.stdout


def appels(dossier: pathlib.Path) -> list[dict]:
    """Rend les appels reçus par le faux `claude`."""
    journal = dossier / "bin" / "appels.log"
    if not journal.is_file():
        return []
    return [json.loads(l) for l in journal.read_text(encoding="utf-8").splitlines() if l.strip()]


def attendre(chemin: pathlib.Path, delai: float = 60) -> bool:
    """Attend que `chemin` existe ; rend False au bout de `delai` secondes."""
    fin = time.time() + delai
    while time.time() < fin:
        if chemin.is_file():
            return True
        time.sleep(0.2)
    return False


def vivant(pid: int) -> bool:
    """Dit si le processus `pid` tourne encore."""
    if os.name == "nt":
        liste = subprocess.run(["tasklist", "/FI", f"PID eq {pid}", "/NH"],
                               capture_output=True, text=True, timeout=30).stdout
        return str(pid) in liste
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


def verifier_nom_absent_avertit() -> list[str]:
    """Version changée : sonde détachée sans appel réel, puis la session suivante nomme `ToolSearch` et son fichier."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, ["Bash", "Read"])
        etat = dossier / "config" / "natifs-claude"

        premiere = lancer(env)
        if premiere.strip():
            defauts.append(f"premier démarrage : rien attendu, reçu {premiere!r}")
        if (etat / "version.txt").read_text(encoding="utf-8") != _VERSION:
            defauts.append("version non enregistrée avant la sonde")
        if not attendre(etat / "init.json"):
            defauts.append("la sonde n'a pas écrit init.json")
            return defauts

        sonde = [a for a in appels(dossier) if "-p" in a["argv"]]
        if len(sonde) != 1:
            defauts.append(f"un lancement -p attendu, {len(sonde)} reçus")
        elif sonde[0]["base_url"] != "http://127.0.0.1:9" or sonde[0]["sonde"] != "1":
            defauts.append(f"sonde lancée sans API injoignable ni marqueur : {sonde[0]}")

        seconde = lancer(env)
        if "`ToolSearch`" not in seconde or "agents/qa.md" not in seconde:
            defauts.append(f"session suivante : ToolSearch et agents/qa.md attendus, reçu {seconde!r}")
        if "`Bash`" in seconde:
            defauts.append("Bash est présent dans init mais signalé")

        pid = int((dossier / "bin" / "pid.txt").read_text())
        fin = time.time() + 10
        while vivant(pid) and time.time() < fin:
            time.sleep(0.2)
        if vivant(pid):
            defauts.append("le faux claude n'a pas été tué après l'init")
    return defauts


def verifier_version_inchangee_rien_lance() -> list[str]:
    """Version déjà contrôlée : seul `--version` est appelé, aucune sonde, rien affiché."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, [])
        etat = dossier / "config" / "natifs-claude"
        etat.mkdir(parents=True)
        (etat / "version.txt").write_text(_VERSION, encoding="utf-8")

        sortie = lancer(env)
        time.sleep(2)
        argvs = [a["argv"] for a in appels(dossier)]
        if argvs != [["--version"]]:
            defauts.append(f"seul --version attendu, reçu {argvs}")
        if sortie.strip():
            defauts.append(f"rien attendu à l'écran, reçu {sortie!r}")
    return defauts


def verifier_marqueur_sonde_muet() -> list[str]:
    """Sous la sonde (CLAUDE_NATIFS_SONDE posé), le hook sort sans appeler `claude`."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = {**preparer(dossier, []), "CLAUDE_NATIFS_SONDE": "1"}
        sortie = lancer(env)
        if appels(dossier) or sortie.strip():
            defauts.append(f"hook actif sous la sonde : {appels(dossier)} {sortie!r}")
    return defauts


def main() -> int:
    """Lance les cas et rend 1 au premier défaut relevé."""
    sys.stdout.reconfigure(encoding="utf-8")
    echec = False
    for cas in (verifier_nom_absent_avertit, verifier_version_inchangee_rien_lance,
                verifier_marqueur_sonde_muet):
        defauts = cas()
        for d in defauts:
            print(f"ÉCHEC {cas.__name__} : {d}")
        echec = echec or bool(defauts)
        if not defauts:
            print(f"OK {cas.__name__}")
    return 1 if echec else 0


if __name__ == "__main__":
    raise SystemExit(main())
