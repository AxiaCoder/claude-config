#!/usr/bin/env python3
"""Teste le hook Stop `commit-hors-depot.py` sur des transcriptions et des dépôts git temporaires.
Sortie 0 si tout passe.

Se lance par : `python3 hooks/commit-hors-depot.test.py`
"""

from __future__ import annotations

import importlib.util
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

    def consigner(self, appel: dict, transcription: pathlib.Path | None = None, horodatage: str | None = None) -> None:
        """Ajoute à la transcription une ligne assistant portant cet appel d'outil, horodatée par
        `horodatage` (ISO 8601) s'il est donné.
        """
        ligne = {"type": "assistant", "message": {"content": [{"type": "tool_use", **appel}]}}
        self.ajouter_ligne(ligne, transcription, horodatage)

    def refuser(self, identifiant: str, message: str, transcription: pathlib.Path | None = None) -> None:
        """Ajoute à la transcription le résultat en erreur de l'appel d'outil `identifiant`."""
        ligne = {"type": "user", "message": {"content": [{
            "type": "tool_result", "tool_use_id": identifiant, "is_error": True, "content": message,
        }]}}
        self.ajouter_ligne(ligne, transcription)

    def ajouter_ligne(self, ligne: dict, transcription: pathlib.Path | None = None, horodatage: str | None = None) -> None:
        """Ajoute `ligne` à la transcription, avec son champ `timestamp` si `horodatage` est donné."""
        cible = transcription or self.transcription
        cible.parent.mkdir(parents=True, exist_ok=True)
        if horodatage is not None:
            ligne = {**ligne, "timestamp": horodatage}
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


def git(depot: pathlib.Path, *arguments: str, env: dict | None = None) -> None:
    """Lance git dans `depot`, sans hook ni signature, avec `env` ajouté à l'environnement ;
    lève si git échoue.
    """
    subprocess.run(
        ["git", "-c", "user.name=essai", "-c", "user.email=essai@example.invalid",
         "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false", *arguments],
        cwd=depot, check=True, capture_output=True, env={**os.environ, **(env or {})},
    )


def commiter(depot: pathlib.Path, date: str | None = None) -> None:
    """Commite tout ce que le dépôt contient, daté de `date` (ISO 8601) si elle est donnée."""
    git(depot, "add", "-A")
    dates = {"GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date} if date else None
    git(depot, "commit", "-q", "--no-verify", "-m", "essai", env=dates)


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
    if code != 0 or "neuf.md : commitable" not in motif:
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


def cas_lien_et_chemin_reel_fusionnes(bac: Bac) -> list[str] | None:
    lien = bac.base / "raccourci"
    if not creer_lien(lien, bac.autre):
        return None
    fichier = bac.autre / "double.md"
    bac.ecrire(lien / "double.md", "par le lien\n")
    fichier.write_text("par le lien\npar le chemin reel\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "par le lien\n",
        "new_string": "par le lien\npar le chemin reel\n",
    }})
    motif = raison(bac.lancer()[1])
    if motif.count("double.md") != 1 or "double.md : commitable" not in motif:
        return [f"fichier écrit par un lien et par son chemin réel non fusionné : {motif!r}"]
    return []


def cas_edit_commitable(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\najout\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart\n", "new_string": "depart\najout\n",
    }})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI : commitable" not in motif:
        return [f"Edit de la session non reconnu comme commitable : {motif!r}"]
    return []


def cas_worktree_de_la_session(bac: Bac) -> list[str]:
    worktree = bac.base / "wt-x"
    git(bac.session, "worktree", "add", "-q", "-b", "x", str(worktree))
    bac.ecrire(worktree / "f.txt", "de la session\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier d'un worktree du dépôt de la session signalé : {sortie!r}"]
    return []


def preparer_fragment(bac: Bac, commite: str, sur_disque: str) -> pathlib.Path:
    """Commite `commite` dans `f.md` de l'autre dépôt, puis y écrit `sur_disque` sans commiter."""
    fichier = bac.autre / "f.md"
    fichier.write_text(commite, encoding="utf-8")
    commiter(bac.autre)
    fichier.write_text(sur_disque, encoding="utf-8")
    return fichier


def cas_edit_fragment_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + 1\n", "x = bar + 1\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit d'un fragment de ligne non reconnu comme commitable : {motif!r}"]
    return []


def cas_edit_fragment_ligne_retouchee_partage(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + 1\n", "x = bar + 2\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : partagé" not in motif:
        return [f"ligne retouchée par un autre après un Edit de fragment non reconnue partagée : {motif!r}"]
    return []


def cas_edit_multiligne_bords_fragments_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "a = foo1\nmilieu\nb = 2 fin\n", "a = bar1\nnouveau\nb = 3 fin\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo1\nmilieu\nb = 2", "new_string": "bar1\nnouveau\nb = 3",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit multi-lignes aux bords fragmentaires non reconnu comme commitable : {motif!r}"]
    return []


def cas_non_suivi_partage(bac: Bac) -> list[str]:
    fichier = bac.autre / "neuf.md"
    bac.ecrire(fichier, "de la session\n")
    fichier.write_text("de la session\najoute par un autre\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "neuf.md : partagé" not in motif:
        return [f"fichier non suivi complété par un autre non reconnu partagé : {motif!r}"]
    return []


def cas_blancs_de_fin_ignores(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nligne   \n\nautre ligne\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart\n", "new_string": "depart\nligne\nautre ligne\n",
    }})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI : commitable" not in motif:
        return [f"blancs de fin ou ligne vide comptés comme lignes étrangères : {motif!r}"]
    return []


def cas_lecture_non_listee(bac: Bac) -> list[str]:
    fichier = bac.autre / "lu.md"
    fichier.write_text("pas de la session\n", encoding="utf-8")
    bac.consigner({"name": "Read", "input": {"file_path": fichier.as_posix()}})
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier seulement lu par la session signalé : {sortie!r}"]
    return []


def cas_chemin_relatif(bac: Bac) -> list[str]:
    fichier = bac.autre / "relatif.md"
    fichier.write_text("de la session\n", encoding="utf-8")
    bac.consigner({"name": "Write", "input": {"file_path": "../autre/relatif.md", "content": "de la session\n"}})
    motif = raison(bac.lancer()[1])
    if "relatif.md" not in motif:
        return [f"chemin relatif au cwd de la session non résolu : {motif!r}"]
    return []


def cas_ligne_illisible_sautee(bac: Bac) -> list[str]:
    with bac.transcription.open("a", encoding="utf-8") as flux:
        flux.write("{pas du json\n")
    bac.ecrire(bac.autre / "apres.md", "de la session\n")
    motif = raison(bac.lancer()[1])
    if "apres.md" not in motif:
        return [f"une ligne illisible de la transcription masque les écritures : {motif!r}"]
    return []


def cas_hors_depot_ne_masque_pas(bac: Bac) -> list[str]:
    bac.ecrire(bac.base / "libre" / "hors.md", "de la session\n")
    bac.ecrire(bac.autre / "dans-un-depot.md", "de la session\n")
    motif = raison(bac.lancer()[1])
    if "dans-un-depot.md" not in motif or "hors.md" in motif:
        return [f"un fichier hors dépôt masque ou rejoint la liste : {motif!r}"]
    return []


def cas_fichier_supprime_absent(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    bac.ecrire(fichier, "reecrit\n")
    commiter(bac.autre)
    fichier.unlink()
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier écrit puis supprimé signalé : {sortie!r}"]
    return []


def cas_ligne_non_assistant_ignoree(bac: Bac) -> list[str]:
    fichier = bac.autre / "cite.md"
    fichier.write_text("pas de la session\n", encoding="utf-8")
    ligne = {"type": "user", "message": {"content": [{"type": "tool_use", "name": "Write",
             "input": {"file_path": fichier.as_posix(), "content": "pas de la session\n"}}]}}
    with bac.transcription.open("a", encoding="utf-8") as flux:
        flux.write(json.dumps(ligne) + "\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"appel d'outil hors message assistant relevé : {sortie!r}"]
    return []


MEMOIRE_ECRITE = (
    "---\nname: verifier-le-fil\ndescription: Après un post, lire le fil\n"
    "metadata:\n  type: feedback\n---\n\nCorps de la mémoire.\n"
)
MEMOIRE_SUR_DISQUE = (
    "---\nname: verifier-le-fil\ndescription: \"Après un post, lire le fil\"\n"
    "metadata:\n  node_type: memory\n  type: feedback\n"
    "  originSessionId: 66258e57-0000-0000-0000-000000000000\n"
    "  modified: 2026-11-28T23:19:42.214Z\n---\n\nCorps de la mémoire.\n"
)


def cas_entete_reecrit_commitable(bac: Bac) -> list[str]:
    fichier = bac.autre / "memoire" / "verifier-le-fil.md"
    bac.ecrire(fichier, MEMOIRE_ECRITE)
    fichier.write_text(MEMOIRE_SUR_DISQUE, encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "verifier-le-fil.md : commitable" not in motif:
        return [f"en-tête YAML réécrit après le Write compté comme lignes étrangères : {motif!r}"]
    return []


def cas_entete_reecrit_corps_etranger_partage(bac: Bac) -> list[str]:
    fichier = bac.autre / "memoire" / "verifier-le-fil.md"
    bac.ecrire(fichier, MEMOIRE_ECRITE)
    fichier.write_text(MEMOIRE_SUR_DISQUE + "ligne d'un autre\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "verifier-le-fil.md : partagé" not in motif:
        return [f"ligne étrangère dans le corps sous un en-tête non reconnue partagée : {motif!r}"]
    return []


def cas_edits_successifs_meme_ligne_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + 1\n", "x = baz + 1\n")
    for ancien, nouveau in (("foo", "bar"), ("bar", "baz")):
        bac.consigner({"name": "Edit", "input": {
            "file_path": fichier.as_posix(), "old_string": ancien, "new_string": nouveau,
        }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"deux Edit successifs sur la même ligne non reconnus commitables : {motif!r}"]
    return []


def cas_edit_replace_all_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + foo\n", "x = bar + bar\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar", "replace_all": True,
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit replace_all sur plusieurs occurrences d'une ligne non reconnu commitable : {motif!r}"]
    return []


def cas_edit_fragment_coupe_la_ligne_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + 1\n", "x = bar\nbaz + 1\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar\nbaz",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit d'un fragment remplacé par plusieurs lignes non reconnu commitable : {motif!r}"]
    return []


def cas_edit_apres_commit_de_la_session_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x = foo + 1\n", "x = bar + 1\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar",
    }})
    commiter(bac.autre)
    fichier.write_text("x = baz + 1\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "bar", "new_string": "baz",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit sur une ligne déjà commitée par la session non reconnu commitable : {motif!r}"]
    return []


def cas_write_suivi_complete_par_un_autre_partage(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    bac.ecrire(fichier, "depart\nde la session\n")
    with fichier.open("a", encoding="utf-8") as flux:
        flux.write("ajoute par un autre\n")
    motif = raison(bac.lancer()[1])
    if "LISEZMOI : partagé" not in motif:
        return [f"Write complété en fin par un autre non reconnu partagé : {motif!r}"]
    return []


def cas_modif_etrangere_avant_la_session_partage(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "a\nb\n", "a etranger\nb\n")
    fichier.write_text("a etranger\nb session\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "b\n", "new_string": "b session\n",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : partagé" not in motif:
        return [f"ligne modifiée par un autre avant l'Edit de la session non reconnue partagée : {motif!r}"]
    return []


def cas_disque_crlf_ecritures_lf_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "depart\r\n", "depart\r\najout\r\n")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart", "new_string": "depart\najout",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"fichier en CRLF écrit par la session en LF non reconnu commitable : {motif!r}"]
    return []


def cas_edit_en_erreur_non_rejoue_commitable(bac: Bac) -> list[str]:
    fichier = preparer_fragment(bac, "x\nfoo\ny\nfoo\n", "x\nfoo\ny\nbar\n")
    bac.consigner({"id": "toolu_refuse", "name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "foo", "new_string": "bar",
    }})
    bac.refuser("toolu_refuse", "Found 2 matches of the string to replace, but replace_all is false. "
                "To replace all occurrences, set replace_all to true.")
    bac.consigner({"id": "toolu_reussi", "name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "y\nfoo", "new_string": "y\nbar",
    }})
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit en erreur rejoué comme s'il avait écrit : {motif!r}"]
    return []


def cas_write_en_erreur_seul_non_liste(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nligne d'un autre\n", encoding="utf-8")
    bac.consigner({"id": "toolu_refuse", "name": "Write", "input": {
        "file_path": fichier.as_posix(), "content": "depart\nde la session\n",
    }})
    bac.refuser("toolu_refuse", "File has not been read yet. Read it first before writing to it.")
    code, sortie = bac.lancer()
    if code != 0 or "LISEZMOI" in raison(sortie):
        return [f"fichier dont la seule écriture a échoué listé : {sortie!r}"]
    return []


def cas_edit_deja_commite_non_rejoue_commitable(bac: Bac) -> list[str]:
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nz\n", encoding="utf-8")
    commiter(bac.autre, "2026-11-29T10:00:00Z")
    fichier.write_text("a\nb\nz\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "a", "new_string": "a\nb",
    }}, horodatage="2026-11-29T11:00:00.000Z")
    commiter(bac.autre, "2026-11-29T12:00:00Z")
    fichier.write_text("a\nb\nz\nc\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "z", "new_string": "z\nc",
    }}, horodatage="2026-11-29T13:00:00.000Z")
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"Edit antérieur au dernier commit du fichier rejoué une deuxième fois : {motif!r}"]
    return []


def preparer_commit_partiel_d_un_autre(bac: Bac) -> pathlib.Path:
    """`f.md` commité à `a x z` (10:00Z), Edit de la session `a` → `a b` (11:00Z), puis un autre
    change `x` en `y` et commite ce seul changement (12:00Z) ; le disque garde la ligne `b`.
    """
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nx\nz\n", encoding="utf-8")
    commiter(bac.autre, "2026-11-29T10:00:00Z")
    fichier.write_text("a\nb\nx\nz\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "a", "new_string": "a\nb",
    }}, horodatage="2026-11-29T11:00:00.000Z")
    fichier.write_text("a\ny\nz\n", encoding="utf-8")
    commiter(bac.autre, "2026-11-29T12:00:00Z")
    fichier.write_text("a\nb\ny\nz\n", encoding="utf-8")
    return fichier


def cas_commit_partiel_d_un_autre_commitable(bac: Bac) -> list[str]:
    preparer_commit_partiel_d_un_autre(bac)
    motif = raison(bac.lancer()[1])
    if "f.md : commitable" not in motif:
        return [f"ligne de la session restée hors d'un commit partiel d'un autre non reconnue commitable : {motif!r}"]
    return []


def cas_commit_partiel_d_un_autre_reste_etranger_partage(bac: Bac) -> list[str]:
    fichier = preparer_commit_partiel_d_un_autre(bac)
    fichier.write_text("a\nb\ny\nz\nw\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "f.md : partagé" not in motif:
        return [f"ligne de la session et ligne d'un autre hors d'un commit partiel non reconnues partagé : {motif!r}"]
    return []


def cas_ecriture_commitee_puis_modif_etrangere_non_liste(bac: Bac) -> list[str]:
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nb\n", encoding="utf-8")
    bac.consigner({"name": "Write", "input": {"file_path": fichier.as_posix(), "content": "a\nb\n"}},
                  horodatage="2026-11-29T11:00:00.000Z")
    commiter(bac.autre, "2026-11-29T12:00:00Z")
    fichier.write_text("a\nb\nc d'un autre\n", encoding="utf-8")
    code, sortie = bac.lancer()
    if code != 0 or "f.md" in raison(sortie):
        return [f"fichier commité entier puis modifié par un autre seul listé : {sortie!r}"]
    return []


def preparer_suppression_puis_ligne_d_un_autre(bac: Bac, ancien: str, nouveau: str) -> pathlib.Path:
    """`f.md` commité à `a b c` (10:00Z), Edit de la session `ancien` → `nouveau` qui retire `b`
    (11:00Z), puis un autre ajoute une ligne sans commiter ; le disque porte `a c w`.
    """
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nb\nc\n", encoding="utf-8")
    commiter(bac.autre, "2026-11-29T10:00:00Z")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": ancien, "new_string": nouveau,
    }}, horodatage="2026-11-29T11:00:00.000Z")
    fichier.write_text("a\nc\nw d'un autre\n", encoding="utf-8")
    return fichier


def cas_suppression_seule_puis_ligne_d_un_autre_partage(bac: Bac) -> list[str]:
    preparer_suppression_puis_ligne_d_un_autre(bac, "b\n", "")
    motif = raison(bac.lancer()[1])
    if "f.md : partagé" not in motif:
        return [f"Edit qui ne fait que supprimer, puis ligne d'un autre non commitée, non reconnus partagé : {motif!r}"]
    return []


def cas_suppression_avec_contexte_puis_ligne_d_un_autre_partage(bac: Bac) -> list[str]:
    preparer_suppression_puis_ligne_d_un_autre(bac, "a\nb\nc", "a\nc")
    motif = raison(bac.lancer()[1])
    if "f.md : partagé" not in motif:
        return [f"Edit qui supprime une ligne entre deux lignes de contexte, puis ligne d'un autre non commitée, "
                f"non reconnus partagé : {motif!r}"]
    return []


def preparer_ecritures_qui_redonnent_head(bac: Bac, appels: list[dict]) -> pathlib.Path:
    """`f.md` commité à `a b c` (10:00Z), écritures `appels` de la session (à partir de 11:00Z) qui
    le ramènent à ce contenu, puis un autre ajoute une ligne sans commiter ; le disque porte `a b c w`.
    """
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nb\nc\n", encoding="utf-8")
    commiter(bac.autre, "2026-11-29T10:00:00Z")
    for minute, appel in enumerate(appels):
        bac.consigner({**appel, "input": {"file_path": fichier.as_posix(), **appel["input"]}},
                      horodatage=f"2026-11-29T11:{minute:02d}:00.000Z")
    fichier.write_text("a\nb\nc\nw d'un autre\n", encoding="utf-8")
    return fichier


def cas_edit_aller_retour_puis_ligne_d_un_autre_non_liste(bac: Bac) -> list[str]:
    preparer_ecritures_qui_redonnent_head(bac, [
        {"name": "Edit", "input": {"old_string": "b", "new_string": "x"}},
        {"name": "Edit", "input": {"old_string": "x", "new_string": "b"}},
    ])
    code, sortie = bac.lancer()
    if code != 0 or "f.md" in raison(sortie):
        return [f"Edit aller-retour qui redonne HEAD, puis ligne d'un autre, listé : {sortie!r}"]
    return []


def cas_write_egal_a_head_puis_ligne_d_un_autre_non_liste(bac: Bac) -> list[str]:
    preparer_ecritures_qui_redonnent_head(bac, [{"name": "Write", "input": {"content": "a\nb\nc\n"}}])
    code, sortie = bac.lancer()
    if code != 0 or "f.md" in raison(sortie):
        return [f"Write identique à HEAD, puis ligne d'un autre, listé : {sortie!r}"]
    return []


def cas_sous_agent_avant_la_principale_commitable(bac: Bac) -> list[str]:
    fichier = bac.autre / "neuf.md"
    sous_agent = bac.transcription.with_suffix("") / "subagents" / "agent-1.jsonl"
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "a", "new_string": "b",
    }}, horodatage="2026-11-29T14:00:00.000Z")
    bac.consigner({"name": "Write", "input": {"file_path": fichier.as_posix(), "content": "a\n"}},
                  sous_agent, horodatage="2026-11-29T13:00:00.000Z")
    fichier.write_text("b\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "neuf.md : commitable" not in motif:
        return [f"écriture d'un sous-agent antérieure à celle de la principale rejouée après elle : {motif!r}"]
    return []


def charger_le_hook():
    """Charge `commit-hors-depot.py` comme module, sans lancer son `main`."""
    spec = importlib.util.spec_from_file_location("commit_hors_depot", HOOK)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def cas_non_suivi_sans_git_log(bac: Bac) -> list[str]:
    fichier = bac.autre / "neuf.md"
    bac.ecrire(fichier, "de la session\n")
    hook = charger_le_hook()
    appels_git: list[tuple[str, ...]] = []
    lancer_git = hook.lancer_git

    def noter(dossier: str, *arguments: str) -> subprocess.CompletedProcess:
        appels_git.append(arguments)
        return lancer_git(dossier, *arguments)

    hook.lancer_git = noter
    ancien_plafond = os.environ.get("GIT_CEILING_DIRECTORIES")
    os.environ["GIT_CEILING_DIRECTORIES"] = str(bac.base.parent)
    try:
        par_depot = hook.a_commiter({"transcript_path": str(bac.transcription), "cwd": str(bac.session)})
    finally:
        if ancien_plafond is None:
            os.environ.pop("GIT_CEILING_DIRECTORIES", None)
        else:
            os.environ["GIT_CEILING_DIRECTORIES"] = ancien_plafond
    defauts = []
    logs = [arguments for arguments in appels_git if arguments[:1] == ("log",) and "neuf.md" in arguments]
    if logs:
        defauts.append(f"`git log` lancé pour un fichier non suivi : {logs!r}")
    etats = [(pathlib.Path(chemin).name, etat) for fichiers in par_depot.values() for chemin, etat in fichiers]
    if ("neuf.md", "commitable") not in etats:
        defauts.append(f"fichier non suivi écrit par la session non listé commitable : {etats!r}")
    return defauts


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
    ("même fichier écrit par un lien et par son chemin réel : une seule entrée", cas_lien_et_chemin_reel_fusionnes),
    ("Edit dont toutes les lignes viennent de la session : commitable", cas_edit_commitable),
    ("fichier d'un worktree du dépôt de la session : non listé", cas_worktree_de_la_session),
    ("Edit d'un fragment de ligne : commitable", cas_edit_fragment_commitable),
    ("Edit d'un fragment, ligne retouchée ensuite par un autre : partagé", cas_edit_fragment_ligne_retouchee_partage),
    ("Edit multi-lignes dont la 1re et la dernière ligne sont des fragments : commitable", cas_edit_multiligne_bords_fragments_commitable),
    ("fichier non suivi complété par un autre : partagé", cas_non_suivi_partage),
    ("blancs de fin et lignes vides : ignorés dans la comparaison", cas_blancs_de_fin_ignores),
    ("fichier seulement lu : non listé", cas_lecture_non_listee),
    ("chemin relatif : résolu depuis le cwd de la session", cas_chemin_relatif),
    ("ligne illisible de la transcription : sautée", cas_ligne_illisible_sautee),
    ("fichier hors dépôt à côté d'un autre : ne masque pas l'autre", cas_hors_depot_ne_masque_pas),
    ("fichier écrit puis supprimé : non listé", cas_fichier_supprime_absent),
    ("appel d'outil hors message assistant : ignoré", cas_ligne_non_assistant_ignoree),
    ("en-tête YAML réécrit après le Write : commitable", cas_entete_reecrit_commitable),
    ("ligne étrangère dans le corps sous un en-tête : partagé", cas_entete_reecrit_corps_etranger_partage),
    ("deux Edit successifs sur la même ligne : commitable", cas_edits_successifs_meme_ligne_commitable),
    ("Edit replace_all sur deux occurrences d'une ligne : commitable", cas_edit_replace_all_commitable),
    ("Edit d'un fragment remplacé par deux lignes : commitable", cas_edit_fragment_coupe_la_ligne_commitable),
    ("Edit sur une ligne que la session a déjà commitée : commitable", cas_edit_apres_commit_de_la_session_commitable),
    ("Write d'un fichier suivi complété en fin par un autre : partagé", cas_write_suivi_complete_par_un_autre_partage),
    ("ligne modifiée par un autre avant l'Edit de la session : partagé", cas_modif_etrangere_avant_la_session_partage),
    ("fichier en CRLF, écritures de la session en LF : commitable", cas_disque_crlf_ecritures_lf_commitable),
    ("Edit en erreur puis Edit réussi : l'Edit en erreur n'est pas rejoué, commitable", cas_edit_en_erreur_non_rejoue_commitable),
    ("seule écriture du fichier en erreur : non listé", cas_write_en_erreur_seul_non_liste),
    ("Edit antérieur au dernier commit du fichier : non rejoué, commitable", cas_edit_deja_commite_non_rejoue_commitable),
    ("sous-agent qui écrit avant la principale : rejoué dans l'ordre des horodatages, commitable",
     cas_sous_agent_avant_la_principale_commitable),
    ("Edit de la session laissé hors du commit partiel d'un autre : commitable", cas_commit_partiel_d_un_autre_commitable),
    ("Edit de la session et ligne d'un autre hors d'un commit partiel : partagé",
     cas_commit_partiel_d_un_autre_reste_etranger_partage),
    ("écriture commitée entière, puis modifiée par un autre seul : non listé",
     cas_ecriture_commitee_puis_modif_etrangere_non_liste),
    ("Edit qui ne fait que supprimer, puis ligne d'un autre non commitée : partagé",
     cas_suppression_seule_puis_ligne_d_un_autre_partage),
    ("Edit qui supprime avec contexte, puis ligne d'un autre non commitée : partagé",
     cas_suppression_avec_contexte_puis_ligne_d_un_autre_partage),
    ("Edit aller-retour qui redonne HEAD, puis ligne d'un autre non commitée : non listé",
     cas_edit_aller_retour_puis_ligne_d_un_autre_non_liste),
    ("Write identique à HEAD, puis ligne d'un autre non commitée : non listé",
     cas_write_egal_a_head_puis_ligne_d_un_autre_non_liste),
    ("fichier non suivi : aucun `git log` lancé pour lui, commitable", cas_non_suivi_sans_git_log),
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
