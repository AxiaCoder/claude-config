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
import importlib.util
import time

_ICI = pathlib.Path(__file__).resolve().parent
_HOOK = _ICI / "natifs-disparus.py"
_VERSION = "9.9.9 (Claude Code)"

_ECRIRE_PID = """
provisoire = dossier / "pid.tmp"
provisoire.write_text(str(os.getpid()))
provisoire.replace(dossier / "pid.txt")
"""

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
%(ecrire_pid)s
print(json.dumps({"type": "system", "subtype": "hook_started"}), flush=True)
print(json.dumps({"type": "system", "subtype": "init", "claude_code_version": "9.9.9",
                  "tools": %(outils)r, "skills": []}), flush=True)
time.sleep(60)
"""


_FAUX_CLAUDE_SANS_INIT = """
import json, os, pathlib, sys, time
dossier = pathlib.Path(__file__).parent
if "--version" in sys.argv:
    print(%(version)r)
    sys.exit(0)
print(json.dumps({"type": "system", "subtype": "hook_started"}), flush=True)
%(ecrire_pid)s
time.sleep(60)
"""

_FAUX_CLAUDE_P_EN_ECHEC = """
import json, os, pathlib, sys
dossier = pathlib.Path(__file__).parent
with (dossier / "appels.log").open("a", encoding="utf-8") as journal:
    journal.write(json.dumps({"argv": sys.argv[1:]}) + "\\n")
if "--version" in sys.argv:
    print(%(version)r)
    sys.exit(0)
%(ecrire_pid)s
print("erreur avant init", file=sys.stderr)
sys.exit(2)
"""

_FAUX_CLAUDE_VERSION_EN_ECHEC = """
import json, pathlib, sys
with (pathlib.Path(__file__).parent / "appels.log").open("a", encoding="utf-8") as journal:
    journal.write(json.dumps({"argv": sys.argv[1:]}) + "\\n")
print("boom", file=sys.stderr)
sys.exit(3)
"""

_DEPENDANCES_ESSAI = """# Dépendances

## Supposé présent

| `jq` | outil | `hooks/x.sh` |

## Fourni par Claude Code

Texte libre avec `Bash` cité.

| Nom | Type | Cité par |
|---|---|---|
| `Bash` | outil | `agents/dev.md` |
| `review` | Skill | `commands/pr.md` |
| sans accents | outil | rien |
| `Incomplet` | outil |

## Après

| `Ailleurs` | outil | `x` |
"""


def charger_hook():
    """Importe natifs-disparus.py comme module, pour en appeler les fonctions."""
    spec = importlib.util.spec_from_file_location("natifs_disparus", _HOOK)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def preparer(dossier: pathlib.Path, outils: list[str], corps: str = _FAUX_CLAUDE) -> dict:
    """Pose un faux `claude` dans `dossier/bin` et rend l'environnement qui le met en tête du PATH.

    Par défaut, le faux `claude` journalise chaque appel dans `dossier/bin/appels.log`, répond à
    `--version`, sinon écrit son pid dans `dossier/bin/pid.txt`, émet un `init` dont les outils
    sont `outils` puis dort 60 s. `corps` remplace ce script.
    """
    bin_ = dossier / "bin"
    bin_.mkdir(parents=True)
    script = bin_ / "faux_claude.py"
    script.write_text(corps % {"version": _VERSION, "outils": outils, "ecrire_pid": _ECRIRE_PID},
                      encoding="utf-8")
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


def lancer_complet(env: dict) -> subprocess.CompletedProcess:
    """Lance le hook comme SessionStart et rend le processus terminé."""
    return subprocess.run([sys.executable, str(_HOOK)], input="{}", capture_output=True,
                          text=True, encoding="utf-8", env=env, timeout=60)


def lancer(env: dict) -> str:
    """Lance le hook comme SessionStart et rend sa sortie standard."""
    return lancer_complet(env).stdout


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


def attendre_la_fin(dossier: pathlib.Path) -> bool:
    """Attend la fin du faux `claude` dont `dossier/bin/pid.txt` porte le pid ; rend True s'il est mort."""
    pid = int((dossier / "bin" / "pid.txt").read_text())
    fin = time.time() + 10
    while vivant(pid) and time.time() < fin:
        time.sleep(0.2)
    return not vivant(pid)


def vivant(pid: int) -> bool:
    """Dit si le processus `pid` tourne encore ; un enfant terminé est récolté et compte pour mort."""
    if os.name == "nt":
        liste = subprocess.run(["tasklist", "/FI", f"PID eq {pid}", "/NH"],
                               capture_output=True, text=True, timeout=30).stdout
        return str(pid) in liste
    try:
        if os.waitpid(pid, os.WNOHANG)[0] == pid:
            return False
    except ChildProcessError:
        pass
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


def verifier_tableau_lu_seulement_dans_sa_section() -> list[str]:
    """`declares` ne lit que les lignes à nom entre accents graves et à trois cellules de la section."""
    defauts: list[str] = []
    hook = charger_hook()
    attendu = [{"nom": "Bash", "type": "outil", "cite_par": "agents/dev.md"},
               {"nom": "review", "type": "skill", "cite_par": "commands/pr.md"}]
    recu = hook.declares(_DEPENDANCES_ESSAI)
    if recu != attendu:
        defauts.append(f"declares : {attendu} attendu, reçu {recu}")
    if hook.declares("# Rien\n\n| `Bash` | outil | x |\n") != []:
        defauts.append("section absente : liste vide attendue")
    return defauts


def verifier_skill_absent_signale() -> list[str]:
    """Un skill se cherche dans `skills`, un outil dans `tools` ; seul l'absent est affiché."""
    defauts: list[str] = []
    hook = charger_hook()
    natifs = hook.declares(_DEPENDANCES_ESSAI)
    absents = hook.manquants(natifs, {"tools": ["review"], "skills": ["Bash"]})
    if [n["nom"] for n in absents] != ["Bash", "review"]:
        defauts.append(f"type ignoré : Bash et review attendus absents, reçu {absents}")
    absents = hook.manquants(natifs, {"tools": ["Bash"], "skills": []})
    if [n["nom"] for n in absents] != ["review"]:
        defauts.append(f"skill manquant : review attendu, reçu {absents}")
    if hook.manquants(natifs, {"tools": ["Bash"], "skills": ["review"]}):
        defauts.append("tout est présent mais un manquant est rendu")
    texte = hook.avertissement(absents, "9.9.9")
    if "skill `review` — cité par commands/pr.md" not in texte or "9.9.9" not in texte:
        defauts.append(f"avertissement : ligne du skill attendue, reçu {texte!r}")
    if hook.avertissement([], "9.9.9") != "":
        defauts.append("aucun absent : texte vide attendu")
    return defauts


def verifier_claude_introuvable_muet() -> list[str]:
    """Sans `claude` dans le PATH : sortie 0, rien affiché, aucun état écrit."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        vide = dossier / "vide"
        vide.mkdir()
        env = {**os.environ, "PATH": str(vide), "CLAUDE_CONFIG_DIR": str(dossier / "config")}
        env.pop("CLAUDE_NATIFS_SONDE", None)
        fini = lancer_complet(env)
        if fini.returncode != 0 or fini.stdout.strip() or fini.stderr.strip():
            defauts.append(f"rc={fini.returncode} out={fini.stdout!r} err={fini.stderr!r}")
        if (dossier / "config" / "natifs-claude").exists():
            defauts.append("état écrit sans claude")
    return defauts


def verifier_version_en_echec_rien_lance() -> list[str]:
    """`claude --version` en échec : sortie 0, aucune version enregistrée, aucune sonde."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, [], _FAUX_CLAUDE_VERSION_EN_ECHEC)
        fini = lancer_complet(env)
        time.sleep(2)
        if fini.returncode != 0 or fini.stdout.strip():
            defauts.append(f"rc={fini.returncode} out={fini.stdout!r}")
        if (dossier / "config" / "natifs-claude" / "version.txt").exists():
            defauts.append("version.txt écrit malgré l'échec de --version")
        argvs = [a["argv"] for a in appels(dossier)]
        if argvs != [["--version"]]:
            defauts.append(f"seul --version attendu, reçu {argvs}")
    return defauts


def verifier_init_jamais_emis_coupe_au_delai() -> list[str]:
    """Sans `init`, la sonde rend None au bout du délai et tue `claude`."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, [], _FAUX_CLAUDE_SANS_INIT)
        hook = charger_hook()
        hook.DELAI_SONDE = 3
        ancien_path = os.environ["PATH"]
        os.environ["PATH"] = env["PATH"]
        try:
            debut = time.time()
            evenement = hook.evenement_init()
            duree = time.time() - debut
        finally:
            os.environ["PATH"] = ancien_path
        if evenement is not None:
            defauts.append(f"None attendu, reçu {evenement}")
        if duree > 30:
            defauts.append(f"coupure attendue vers 3 s, a pris {duree:.0f} s")
        if not (dossier / "bin" / "pid.txt").is_file():
            defauts.append("le faux claude n'a pas démarré")
        elif not attendre_la_fin(dossier):
            defauts.append("le faux claude n'a pas été tué au délai")
    return defauts


def verifier_init_corrompu_relance_la_sonde() -> list[str]:
    """init.json illisible et version changée : sortie 0, nouvelle version enregistrée, sonde relancée."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, ["Bash"])
        etat = dossier / "config" / "natifs-claude"
        etat.mkdir(parents=True)
        (etat / "version.txt").write_text("0.0.1 (Claude Code)", encoding="utf-8")
        (etat / "init.json").write_text("{tronqué", encoding="utf-8")
        fini = lancer_complet(env)
        if fini.returncode != 0:
            defauts.append(f"sortie {fini.returncode}, 0 attendue")
        if (etat / "version.txt").read_text(encoding="utf-8") != _VERSION:
            defauts.append(f"version non enregistrée après init.json corrompu ; stderr={fini.stderr!r}")
        elif not attendre(dossier / "bin" / "pid.txt"):
            defauts.append("la sonde n'a pas été relancée")
        else:
            attendre_la_fin(dossier)
    return defauts


def verifier_sonde_sans_init_signalee_au_demarrage_suivant() -> list[str]:
    """Sonde sans `init` : le démarrage suivant signale le contrôle impossible pour la version, sans relancer `-p`."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, [], _FAUX_CLAUDE_P_EN_ECHEC)
        premier = lancer_complet(env)
        if premier.returncode != 0:
            defauts.append(f"démarrage 1 : sortie {premier.returncode}, 0 attendue")
        if not attendre(dossier / "bin" / "pid.txt"):
            defauts.append("la sonde n'a pas lancé claude -p")
            return defauts
        attendre_la_fin(dossier)
        if not attendre(dossier / "config" / "natifs-claude" / "echec.txt"):
            defauts.append("la sonde n'a pas écrit echec.txt")
            return defauts
        second = lancer_complet(env)
        sortie = second.stdout
        version = _VERSION.split()[0]
        if version not in sortie or "ontrôle" not in sortie:
            defauts.append(f"démarrage 2 : contrôle impossible pour {version} attendu, reçu {sortie!r}")
        sondes = [a["argv"] for a in appels(dossier) if "-p" in a["argv"]]
        if len(sondes) != 1:
            defauts.append(f"une seule sonde -p attendue, reçu {len(sondes)}")
    return defauts


def verifier_echec_ancien_tu_quand_version_change() -> list[str]:
    """echec.txt d'une ancienne version et version changée : aucune ligne de contrôle impossible, sonde relancée."""
    defauts: list[str] = []
    with tempfile.TemporaryDirectory() as brut:
        dossier = pathlib.Path(brut)
        env = preparer(dossier, ["Bash"])
        etat = dossier / "config" / "natifs-claude"
        etat.mkdir(parents=True)
        (etat / "version.txt").write_text("0.0.1 (Claude Code)", encoding="utf-8")
        (etat / "echec.txt").write_text("0.0.1", encoding="utf-8")
        sortie = lancer(env)
        if "ontrôle" in sortie:
            defauts.append(f"échec de l'ancienne version affiché : {sortie!r}")
        if not attendre(dossier / "bin" / "pid.txt"):
            defauts.append("la sonde n'a pas été relancée")
        else:
            attendre_la_fin(dossier)
    return defauts


def main() -> int:
    """Lance les cas et rend 1 au premier défaut relevé."""
    sys.stdout.reconfigure(encoding="utf-8")
    echec = False
    for cas in (verifier_nom_absent_avertit, verifier_version_inchangee_rien_lance,
                verifier_marqueur_sonde_muet, verifier_tableau_lu_seulement_dans_sa_section,
                verifier_skill_absent_signale, verifier_claude_introuvable_muet,
                verifier_version_en_echec_rien_lance, verifier_init_jamais_emis_coupe_au_delai,
                verifier_init_corrompu_relance_la_sonde,
                verifier_sonde_sans_init_signalee_au_demarrage_suivant,
                verifier_echec_ancien_tu_quand_version_change):
        defauts = cas()
        for d in defauts:
            print(f"ÉCHEC {cas.__name__} : {d}")
        echec = echec or bool(defauts)
        if not defauts:
            print(f"OK {cas.__name__}")
    return 1 if echec else 0


if __name__ == "__main__":
    raise SystemExit(main())
