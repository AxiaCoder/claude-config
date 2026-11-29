#!/usr/bin/env python3
"""Teste le hook Stop `commit-hors-depot.py` sur des transcriptions et des dépôts git temporaires.
Sortie 0 si tout passe.

Se lance par : `python3 hooks/commit-hors-depot.test.py`
"""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import tempfile

HOOK = pathlib.Path(__file__).resolve().parent / "commit-hors-depot.py"


class Bac:
    """Un dossier temporaire avec le dépôt de la session, un autre dépôt et une transcription."""

    def __init__(self, base: pathlib.Path) -> None:
        """Crée les deux dépôts, chacun avec un premier commit, et une transcription vide."""
        self.base = base
        self.session = base / "session"
        self.autre = base / "autre"
        for depot in (self.session, self.autre):
            depot.mkdir()
            git(depot, "init", "-q")
            (depot / "LISEZMOI").write_text("depart\n", encoding="utf-8")
            commiter(depot)
        self.transcription = base / "transcription.jsonl"
        self.transcription.write_text("", encoding="utf-8")

    def ecrire(self, chemin: pathlib.Path, contenu: str, transcription: pathlib.Path | None = None) -> None:
        """Écrit le fichier et consigne un appel `Write` dans la transcription."""
        chemin.parent.mkdir(parents=True, exist_ok=True)
        chemin.write_text(contenu, encoding="utf-8")
        self.consigner({"name": "Write", "input": {"file_path": chemin.as_posix(), "content": contenu}}, transcription)

    def consigner(self, appel: dict, transcription: pathlib.Path | None = None) -> None:
        """Ajoute à la transcription une ligne assistant portant cet appel d'outil."""
        cible = transcription or self.transcription
        cible.parent.mkdir(parents=True, exist_ok=True)
        ligne = {"type": "assistant", "message": {"content": [{"type": "tool_use", **appel}]}}
        with cible.open("a", encoding="utf-8") as flux:
            flux.write(json.dumps(ligne) + "\n")

    def lancer(self, stop_hook_active: bool = False, brut: str | None = None) -> tuple[int, str]:
        """Lance le hook depuis le dépôt de la session ; rend le code de sortie et stdout."""
        entree = brut if brut is not None else json.dumps({
            "session_id": "essai", "transcript_path": str(self.transcription),
            "cwd": str(self.session), "stop_hook_active": stop_hook_active,
        })
        env = {**os.environ, "GIT_CEILING_DIRECTORIES": str(self.base.parent)}
        resultat = subprocess.run(
            [sys.executable, str(HOOK)], input=entree, capture_output=True,
            encoding="utf-8", env=env, timeout=60,
        )
        return resultat.returncode, resultat.stdout


def git(depot: pathlib.Path, *arguments: str) -> None:
    """Lance git dans `depot`, sans hook ni signature ; lève si git échoue."""
    subprocess.run(
        ["git", "-c", "user.name=essai", "-c", "user.email=essai@example.invalid",
         "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false", *arguments],
        cwd=depot, check=True, capture_output=True,
    )


def commiter(depot: pathlib.Path) -> None:
    """Commite tout ce que le dépôt contient."""
    git(depot, "add", "-A")
    git(depot, "commit", "-q", "--no-verify", "-m", "essai")


def raison(sortie: str) -> str:
    """Rend la raison du blocage, ou une chaîne vide si le hook n'a rien bloqué."""
    if not sortie.strip():
        return ""
    reponse = json.loads(sortie)
    return reponse["reason"] if reponse.get("decision") == "block" else ""


def cas_non_commite_bloque(bac: Bac) -> list[str]:
    fichier = bac.autre / "notes" / "neuf.md"
    bac.ecrire(fichier, "ligne de la session\n")
    code, sortie = bac.lancer()
    motif = raison(sortie)
    if code != 0 or "neuf.md" not in motif or "commitable" not in motif:
        return [f"fichier non commité non signalé (code {code}) : {sortie!r}"]
    return []


def cas_non_ecrit_absent(bac: Bac) -> list[str]:
    bac.ecrire(bac.autre / "ecrit.md", "de la session\n")
    (bac.autre / "etranger.md").write_text("pas de la session\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "etranger.md" in motif or "ecrit.md" not in motif:
        return [f"fichier non écrit par la session listé, ou écrit absent : {motif!r}"]
    return []


def cas_commite_absent(bac: Bac) -> list[str]:
    bac.ecrire(bac.autre / "commite.md", "de la session\n")
    commiter(bac.autre)
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier commité encore signalé : {sortie!r}"]
    return []


def cas_partage(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nligne de la session\nligne d'un autre\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart\n",
        "new_string": "depart\nligne de la session\n", "replace_all": False,
    }})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI : partagé" not in motif:
        return [f"fichier partagé non reconnu : {motif!r}"]
    return []


def cas_multiedit_commitable(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nun\ndeux\n", encoding="utf-8")
    bac.consigner({"name": "MultiEdit", "input": {"file_path": fichier.as_posix(), "edits": [
        {"old_string": "depart\n", "new_string": "depart\nun\n"},
        {"old_string": "un\n", "new_string": "un\ndeux\n"},
    ]}})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI : commitable" not in motif:
        return [f"MultiEdit de la session non reconnu comme commitable : {motif!r}"]
    return []


def cas_stop_hook_active(bac: Bac) -> list[str]:
    bac.ecrire(bac.autre / "neuf.md", "de la session\n")
    code, sortie = bac.lancer(stop_hook_active=True)
    if code != 0 or sortie.strip():
        return [f"bloqué alors que stop_hook_active est vrai : {sortie!r}"]
    return []


def cas_hors_depot_ignore(bac: Bac) -> list[str]:
    bac.ecrire(bac.base / "libre" / "hors.md", "de la session\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier hors de tout dépôt signalé : {sortie!r}"]
    return []


def cas_erreurs_passent(bac: Bac) -> list[str]:
    defauts = []
    for libelle, brut in (
        ("stdin illisible", "pas du json"),
        ("transcription absente", json.dumps({"transcript_path": str(bac.base / "absente.jsonl"), "cwd": str(bac.session)})),
        ("champ manquant", json.dumps({"cwd": str(bac.session)})),
    ):
        code, sortie = bac.lancer(brut=brut)
        if code != 0 or sortie.strip():
            defauts.append(f"{libelle} : code {code}, sortie {sortie!r}")
    return defauts


def cas_depot_de_la_session(bac: Bac) -> list[str]:
    bac.ecrire(bac.session / "interne.md", "de la session\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier du dépôt de la session signalé : {sortie!r}"]
    return []


def cas_sous_agent(bac: Bac) -> list[str]:
    sous_agent = bac.transcription.with_suffix("") / "subagents" / "agent-1.jsonl"
    bac.ecrire(bac.autre / "du-sous-agent.md", "du sous-agent\n", sous_agent)
    motif = raison(bac.lancer()[1])
    if "du-sous-agent.md" not in motif:
        return [f"écriture d'un sous-agent non relevée : {motif!r}"]
    return []


def creer_lien(lien: pathlib.Path, cible: pathlib.Path) -> bool:
    """Crée un lien de dossier (symbolique, ou jonction sous Windows) ; rend False si impossible."""
    try:
        os.symlink(cible, lien, target_is_directory=True)
        return True
    except OSError:
        pass
    if os.name == "nt":
        try:
            import _winapi
            _winapi.CreateJunction(str(cible), str(lien))
            return True
        except OSError:
            return False
    return False


def cas_lien(bac: Bac) -> list[str] | None:
    cible = bac.autre / "memoire"
    cible.mkdir()
    lien = bac.base / "projet" / "memory"
    lien.parent.mkdir()
    if not creer_lien(lien, cible):
        return None
    bac.ecrire(lien / "fiche.md", "de la session\n")
    motif = raison(bac.lancer()[1])
    if "fiche.md" not in motif:
        return [f"écriture par un lien vers un autre dépôt non relevée : {motif!r}"]
    return []


def cas_lien_vers_la_session(bac: Bac) -> list[str] | None:
    lien = bac.base / "raccourci"
    if not creer_lien(lien, bac.session):
        return None
    bac.ecrire(lien / "par-le-lien.md", "de la session\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier du dépôt de la session écrit par un lien signalé : {sortie!r}"]
    return []


CAS = (
    ("fichier écrit hors dépôt, non commité : bloqué et listé", cas_non_commite_bloque),
    ("fichier non commité non écrit par la session : non listé", cas_non_ecrit_absent),
    ("fichier écrit puis commité : non listé", cas_commite_absent),
    ("fichier écrit par la session et modifié par un autre : partagé", cas_partage),
    ("MultiEdit dont toutes les lignes viennent de la session : commitable", cas_multiedit_commitable),
    ("stop_hook_active vrai : passe", cas_stop_hook_active),
    ("fichier hors de tout dépôt git : ignoré", cas_hors_depot_ignore),
    ("erreur du hook : passe", cas_erreurs_passent),
    ("fichier du dépôt de la session : jamais listé", cas_depot_de_la_session),
    ("écriture d'un sous-agent : relevée", cas_sous_agent),
    ("écriture par un lien vers un autre dépôt : relevée", cas_lien),
    ("écriture par un lien vers le dépôt de la session : non listée", cas_lien_vers_la_session),
)


def main() -> int:
    """Joue chaque cas dans un bac neuf et rend 1 si l'un d'eux échoue."""
    sys.stdout.reconfigure(encoding="utf-8")
    echec = False
    for libelle, verifier in CAS:
        with tempfile.TemporaryDirectory() as dossier:
            defauts = verifier(Bac(pathlib.Path(dossier).resolve()))
        if defauts is None:
            print(f"SAUTE {libelle} : lien impossible à créer sur ce poste")
            continue
        echec = echec or bool(defauts)
        print(f"{'  ok ' if not defauts else 'ECHEC'} {libelle}")
        for defaut in defauts:
            print(f"  {defaut}")
    return 1 if echec else 0


if __name__ == "__main__":
    raise SystemExit(main())
