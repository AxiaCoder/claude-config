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
    if code != 0 or "neuf.md" not in raison(sortie):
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


def cas_modifie_par_un_autre_liste_avec_consigne(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nligne de la session\nligne d'un autre\n", encoding="utf-8")
    bac.consigner({"name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart\n",
        "new_string": "depart\nligne de la session\n", "replace_all": False,
    }})
    motif = raison(bac.lancer()[1])
    defauts = []
    if "LISEZMOI" not in motif:
        defauts.append(f"fichier écrit par la session et modifié par un autre non listé : {motif!r}")
    if "`git diff`" not in motif or "seules lignes de cette session" not in motif:
        defauts.append(f"le message ne demande pas de lire le diff pour ne commiter que les lignes de la session : {motif!r}")
    if "rien sans son accord" not in motif.replace("\n", " "):
        defauts.append(f"le message ne demande pas l'accord de l'utilisateur : {motif!r}")
    if "Ne pousse rien" not in motif:
        defauts.append(f"le message n'interdit pas de pousser : {motif!r}")
    return defauts


def cas_liste_par_depot(bac: Bac) -> list[str]:
    troisieme = bac.base / "troisieme"
    troisieme.mkdir()
    git(troisieme, "init", "-q")
    (troisieme / "LISEZMOI").write_text("depart\n", encoding="utf-8")
    commiter(troisieme)
    bac.ecrire(bac.autre / "a.md", "de la session\n")
    bac.ecrire(troisieme / "b.md", "de la session\n")
    lignes = raison(bac.lancer()[1]).splitlines()
    entetes = [ligne for ligne in lignes if ligne.startswith("- dépôt ")]
    if len(entetes) != 2:
        return [f"les fichiers ne sont pas groupés sous un en-tête par dépôt : {lignes!r}"]
    for entete in entetes:
        depot = entete.removeprefix("- dépôt ")
        suivante = lignes[lignes.index(entete) + 1]
        attendu = "a.md" if pathlib.Path(depot).name == "autre" else "b.md"
        if attendu not in suivante:
            return [f"fichier {attendu} absent sous l'en-tête de son dépôt {depot} : {lignes!r}"]
    return []


def cas_commite_avec_voisin_modifie_absent(bac: Bac) -> list[str]:
    bac.ecrire(bac.autre / "commite.md", "de la session\n")
    commiter(bac.autre)
    (bac.autre / "LISEZMOI").write_text("depart\nd'un autre\n", encoding="utf-8")
    (bac.autre / "voisin.md").write_text("d'un autre\n", encoding="utf-8")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier commité signalé parce qu'un autre fichier de son dépôt est modifié : {sortie!r}"]
    return []


def cas_commite_nom_a_crochets_avec_voisin_modifie_absent(bac: Bac) -> list[str]:
    bac.ecrire(bac.autre / "[id].tsx", "de la session\n")
    (bac.autre / "i.tsx").write_text("depart\n", encoding="utf-8")
    commiter(bac.autre)
    (bac.autre / "i.tsx").write_text("depart\nd'un autre\n", encoding="utf-8")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier [id].tsx commité signalé parce que i.tsx, que son nom couvre en motif, est modifié : {sortie!r}"]
    return []


def cas_ecriture_reussie_apres_un_echec_listee(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    bac.consigner({"id": "toolu_refuse", "name": "Write", "input": {
        "file_path": fichier.as_posix(), "content": "depart\nde la session\n",
    }})
    bac.refuser("toolu_refuse", "File has not been read yet. Read it first before writing to it.")
    fichier.write_text("depart\nde la session\n", encoding="utf-8")
    bac.consigner({"id": "toolu_reussi", "name": "Edit", "input": {
        "file_path": fichier.as_posix(), "old_string": "depart\n", "new_string": "depart\nde la session\n",
    }})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI" not in motif:
        return [f"fichier écrit avec succès après un appel en erreur non listé : {motif!r}"]
    return []


def cas_multiedit_liste(bac: Bac) -> list[str]:
    fichier = bac.autre / "LISEZMOI"
    fichier.write_text("depart\nun\ndeux\n", encoding="utf-8")
    bac.consigner({"name": "MultiEdit", "input": {"file_path": fichier.as_posix(), "edits": [
        {"old_string": "depart\n", "new_string": "depart\nun\n"},
        {"old_string": "un\n", "new_string": "un\ndeux\n"},
    ]}})
    motif = raison(bac.lancer()[1])
    if "LISEZMOI" not in motif:
        return [f"fichier écrit par MultiEdit non listé : {motif!r}"]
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
    if motif.count("double.md") != 1:
        return [f"fichier écrit par un lien et par son chemin réel non fusionné : {motif!r}"]
    return []


def cas_worktree_de_la_session(bac: Bac) -> list[str]:
    worktree = bac.base / "wt-x"
    git(bac.session, "worktree", "add", "-q", "-b", "x", str(worktree))
    bac.ecrire(worktree / "f.txt", "de la session\n")
    code, sortie = bac.lancer()
    if code != 0 or sortie.strip():
        return [f"fichier d'un worktree du dépôt de la session signalé : {sortie!r}"]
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


def cas_ecriture_apres_le_dernier_commit_listee(bac: Bac) -> list[str]:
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
    if "f.md" not in motif:
        return [f"fichier réécrit par la session après son dernier commit non listé : {motif!r}"]
    return []


def cas_ecriture_commitee_puis_modif_etrangere_listee(bac: Bac) -> list[str]:
    fichier = bac.autre / "f.md"
    fichier.write_text("a\nb\n", encoding="utf-8")
    bac.consigner({"name": "Write", "input": {"file_path": fichier.as_posix(), "content": "a\nb\n"}},
                  horodatage="2026-11-29T11:00:00.000Z")
    commiter(bac.autre, "2026-11-29T12:00:00Z")
    fichier.write_text("a\nb\nc d'un autre\n", encoding="utf-8")
    motif = raison(bac.lancer()[1])
    if "f.md" not in motif:
        return [f"fichier écrit par la session, commité, puis modifié par un autre non listé : {motif!r}"]
    return []


def cas_commit_partiel_d_un_autre_liste(bac: Bac) -> list[str]:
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
    motif = raison(bac.lancer()[1])
    if "f.md" not in motif:
        return [f"ligne de la session laissée hors du commit partiel d'un autre non listée : {motif!r}"]
    return []


CAS = (
    ("fichier écrit hors dépôt, non commité : bloqué et listé", cas_non_commite_bloque),
    ("fichier non commité non écrit par la session : non listé", cas_non_ecrit_absent),
    ("fichier écrit puis commité : non listé", cas_commite_absent),
    ("fichier écrit par la session et modifié par un autre : listé, consigne de lire le diff",
     cas_modifie_par_un_autre_liste_avec_consigne),
    ("fichiers de deux autres dépôts : chacun sous l'en-tête de son dépôt", cas_liste_par_depot),
    ("fichier écrit puis commité, voisin modifié par un autre : non listé", cas_commite_avec_voisin_modifie_absent),
    ("fichier [id].tsx commité, voisin i.tsx modifié par un autre : non listé", cas_commite_nom_a_crochets_avec_voisin_modifie_absent),
    ("écriture réussie après un appel en erreur sur le même fichier : listé",
     cas_ecriture_reussie_apres_un_echec_listee),
    ("fichier écrit par MultiEdit : listé", cas_multiedit_liste),
    ("stop_hook_active vrai : passe", cas_stop_hook_active),
    ("fichier hors de tout dépôt git : ignoré", cas_hors_depot_ignore),
    ("erreur du hook : passe", cas_erreurs_passent),
    ("fichier du dépôt de la session : jamais listé", cas_depot_de_la_session),
    ("écriture d'un sous-agent : relevée", cas_sous_agent),
    ("écriture par un lien vers un autre dépôt : relevée", cas_lien),
    ("écriture par un lien vers le dépôt de la session : non listée", cas_lien_vers_la_session),
    ("même fichier écrit par un lien et par son chemin réel : une seule entrée", cas_lien_et_chemin_reel_fusionnes),
    ("fichier d'un worktree du dépôt de la session : non listé", cas_worktree_de_la_session),
    ("fichier seulement lu : non listé", cas_lecture_non_listee),
    ("chemin relatif : résolu depuis le cwd de la session", cas_chemin_relatif),
    ("ligne illisible de la transcription : sautée", cas_ligne_illisible_sautee),
    ("fichier hors dépôt à côté d'un autre : ne masque pas l'autre", cas_hors_depot_ne_masque_pas),
    ("fichier écrit puis supprimé : non listé", cas_fichier_supprime_absent),
    ("appel d'outil hors message assistant : ignoré", cas_ligne_non_assistant_ignoree),
    ("seule écriture du fichier en erreur : non listé", cas_write_en_erreur_seul_non_liste),
    ("écriture de la session après le dernier commit du fichier : listé", cas_ecriture_apres_le_dernier_commit_listee),
    ("écriture commitée par la session, puis modifiée par un autre : listé",
     cas_ecriture_commitee_puis_modif_etrangere_listee),
    ("ligne de la session laissée hors du commit partiel d'un autre : listé", cas_commit_partiel_d_un_autre_liste),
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
