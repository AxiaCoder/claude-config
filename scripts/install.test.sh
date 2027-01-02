#!/bin/sh
# Cas de test de la fusion de settings.json par install.sh. Sortie 0 si tous passent.
#
# Cas de test du rendu de CLAUDE.md, avec ou sans le CLAUDE.md ou le CLAUDE.complet.md du dossier perso.
#
# install.sh tourne sur une copie, avec un faux dépôt, un faux dossier perso et un HOME
# jetables : ni le vrai ~/.claude, ni le vrai dossier perso, ni la config git globale.
#
# Sous Windows (Git Bash, MSYS, Cygwin), rien ne tourne : sortie 0 et un message, install.sh visant macOS et Linux.

case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*)
	echo "ignoré : install.sh vise macOS et Linux ; sous Windows, l'installation passe par install.ps1."
	exit 0
	;;
esac

ici=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT

: >"$tmp/gitconfig-vide"
GIT_CONFIG_GLOBAL="$tmp/gitconfig-vide"
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM

echec=0
nb=0

# Affiche le verdict d'un cas. $1 attendu · $2 obtenu · $3 libellé.
verdict() {
	nb=$((nb + 1))
	if [ "$2" = "$1" ]; then v="  ok "; else v="ECHEC"; echec=1; fi
	printf '%s %-24s %s\n' "$v" "$2" "$3"
}

# Monte un faux dépôt, un HOME vide et un dossier perso vide sous $tmp/$1.
monter() {
	racine="$tmp/$1"
	mkdir -p "$racine/repo" "$racine/home/.claude" "$racine/perso"
	cp "$ici/../install.sh" "$racine/repo/install.sh"
	printf '# avant\n\n{{PERSO_CLAUDE_MD}}\n\n# apres\n' >"$racine/repo/CLAUDE.md"
	: >"$racine/repo/CAVEMAN.md"
	cat >"$racine/repo/settings.base.json" <<'EOF'
{"model": "base", "effort": "base", "env": {"A": "base", "B": "base", "C": "base"}}
EOF
	cat >"$racine/repo/settings.macos.json" <<'EOF'
{"effort": "macos", "env": {"B": "macos", "C": "macos"}}
EOF
}

# Lance install.sh --remplacer du montage $1, les arguments suivants lui étant passés. Sortie : son code retour.
installer() {
	m="$1"
	shift
	HOME="$tmp/$m/home" bash "$tmp/$m/repo/install.sh" --remplacer "$@" >"$tmp/$m/sortie" 2>&1
}

# Lance install.sh du montage $1 avec les seuls arguments suivants, sur la config git globale vide du montage. Sortie : son code retour.
installer_brut() {
	m="$1"
	shift
	: >>"$tmp/$m/gitconfig"
	GIT_CONFIG_GLOBAL="$tmp/$m/gitconfig" HOME="$tmp/$m/home" bash "$tmp/$m/repo/install.sh" "$@" >"$tmp/$m/sortie" 2>&1
}

# Affiche la valeur de settings.json du montage $1 au chemin $2 (« env.A », « model »).
lire() {
	python3 - "$tmp/$1/home/.claude/settings.json" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
for k in sys.argv[2].split("."):
    d = d.get(k, "(absent)") if isinstance(d, dict) else "(absent)"
print(d)
PY
}

# Sans --perso ni mémo : l'install passe, base + macOS seuls.
monter sans-perso
installer sans-perso; verdict 0 "$?" "sans perso : install sans erreur"
verdict macos "$(lire sans-perso env.C)" "sans perso : macOS gagne sur base"
verdict "(absent)" "$(lire sans-perso env.D)" "sans perso : aucune variable perso"
verdict absent "$([ -f "$tmp/sans-perso/home/.claude/claude-config.perso" ] && echo present || echo absent)" "sans perso : aucun mémo écrit"

# Un --perso vide de couches : l'install passe, base + macOS seuls.
monter perso-vide
installer perso-vide --perso "$tmp/perso-vide/perso"; verdict 0 "$?" "perso vide : install sans erreur"
verdict macos "$(lire perso-vide env.C)" "perso vide : macOS gagne sur base"

# Les deux couches perso présentes.
monter avec-perso
cat >"$tmp/avec-perso/perso/settings.json" <<'EOF'
{"model": "perso", "env": {"C": "perso", "D": "perso"}}
EOF
cat >"$tmp/avec-perso/perso/settings.macos.json" <<'EOF'
{"env": {"D": "perso-macos", "E": "perso-macos"}}
EOF
installer avec-perso --perso "$tmp/avec-perso/perso"; verdict 0 "$?" "avec perso : install sans erreur"
verdict base "$(lire avec-perso env.A)" "env : clé de base gardée sous le perso"
verdict macos "$(lire avec-perso env.B)" "env : clé macOS gardée sous le perso"
verdict perso "$(lire avec-perso env.C)" "env : perso gagne sur macOS"
verdict perso-macos "$(lire avec-perso env.D)" "env : perso macOS gagne sur perso"
verdict perso-macos "$(lire avec-perso env.E)" "env : clé ajoutée par perso macOS"
verdict perso "$(lire avec-perso model)" "hors env : perso gagne sur base"
verdict macos "$(lire avec-perso effort)" "hors env : macOS gardé sans perso"

# Le --perso est mémorisé : une 2e passe sans --perso applique encore ses couches.
rm -f "$tmp/avec-perso/home/.claude/settings.json"
installer avec-perso; verdict 0 "$?" "perso mémorisé : 2e passe sans erreur"
verdict perso-macos "$(lire avec-perso env.D)" "perso mémorisé : couches perso appliquées"

# Seule la couche perso macOS présente : les autres sont sautées.
monter perso-macos-seul
cat >"$tmp/perso-macos-seul/perso/settings.macos.json" <<'EOF'
{"env": {"C": "perso-macos"}}
EOF
installer perso-macos-seul --perso "$tmp/perso-macos-seul/perso"; verdict 0 "$?" "perso macOS seul : install sans erreur"
verdict perso-macos "$(lire perso-macos-seul env.C)" "perso macOS seul : gagne sur macOS"

# Un --perso vers un dossier inexistant : refus, rien d'écrit.
monter perso-introuvable
installer perso-introuvable --perso "$tmp/perso-introuvable/nulle-part"
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "perso introuvable : install refusée"
verdict absent "$([ -f "$tmp/perso-introuvable/home/.claude/settings.json" ] && echo present || echo absent)" "perso introuvable : settings.json non écrit"
verdict nomme "$(grep -q 'dossier perso est introuvable' "$tmp/perso-introuvable/sortie" && echo nomme || echo muet)" "perso introuvable : le refus nomme le dossier perso"

# Un mémo vers un dossier disparu, sans --perso : refus qui nomme le mémo.
monter memo-perime
printf '%s\n' "$tmp/memo-perime/disparu" >"$tmp/memo-perime/home/.claude/claude-config.perso"
installer memo-perime
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "mémo périmé : install refusée"
verdict nomme "$(grep -q 'claude-config.perso' "$tmp/memo-perime/sortie" && echo nomme || echo muet)" "mémo périmé : le refus nomme le mémo"

# --dry-run n'écrit pas le mémo.
monter perso-dry-run
installer perso-dry-run --perso "$tmp/perso-dry-run/perso" --dry-run; verdict 0 "$?" "dry-run : install sans erreur"
verdict absent "$([ -f "$tmp/perso-dry-run/home/.claude/claude-config.perso" ] && echo present || echo absent)" "dry-run : mémo non écrit"

# Affiche le CLAUDE.md rendu du montage $1, fins de ligne rendues visibles en « | ».
rendu() {
	tr '\n' '|' <"$tmp/$1/home/.claude/CLAUDE.md"
}

# CLAUDE.md sans perso : le marqueur et sa ligne vide disparaissent, le reste est intact.
verdict '# avant||# apres|' "$(rendu sans-perso)" "CLAUDE.md sans perso : marqueur retiré"

# CLAUDE.md avec un perso qui n'en a pas : idem.
verdict '# avant||# apres|' "$(rendu perso-vide)" "CLAUDE.md perso sans CLAUDE.md : marqueur retiré"

# CLAUDE.md avec un perso qui en a un : inséré à la place du marqueur, {{PERSO}} résolu.
monter perso-md
printf '## perso\nvoir {{PERSO}}/../x/y.md\nhub {{PERSO}}/../\n' >"$tmp/perso-md/perso/CLAUDE.md"
installer perso-md --perso "$tmp/perso-md/perso"; verdict 0 "$?" "CLAUDE.md perso : install sans erreur"
perso_parent=$(cd "$tmp/perso-md" && pwd)
verdict "# avant||## perso|voir $perso_parent/x/y.md|hub $perso_parent/||# apres|" "$(rendu perso-md)" "CLAUDE.md perso : inséré, avant/après intacts"
verdict oui "$(grep -qxF "voir $perso_parent/x/y.md" "$tmp/perso-md/home/.claude/CLAUDE.md" && echo oui || echo non)" "{{PERSO}}/../x/y.md : chemin absolu normalisé"
verdict oui "$(grep -qxF "hub $perso_parent/" "$tmp/perso-md/home/.claude/CLAUDE.md" && echo oui || echo non)" "{{PERSO}}/../ : garde son / final"

# Marqueur suivi d'une seule fin de ligne, avec un perso qui a un CLAUDE.md : marqueur consommé, perso inséré.
monter marqueur-serre
printf '# avant\n{{PERSO_CLAUDE_MD}}\n# apres\n' >"$tmp/marqueur-serre/repo/CLAUDE.md"
printf '## perso serre\n' >"$tmp/marqueur-serre/perso/CLAUDE.md"
installer marqueur-serre --perso "$tmp/marqueur-serre/perso"; verdict 0 "$?" "marqueur serré : install sans erreur"
verdict absent "$(grep -qF '{{PERSO' "$tmp/marqueur-serre/home/.claude/CLAUDE.md" && echo present || echo absent)" "marqueur serré : marqueur absent du rendu"
verdict oui "$(grep -qxF '## perso serre' "$tmp/marqueur-serre/home/.claude/CLAUDE.md" && echo oui || echo non)" "marqueur serré : perso inséré"

# Marqueur suivi d'une seule fin de ligne, sans perso : marqueur consommé.
monter marqueur-serre-sans-perso
printf '# avant\n{{PERSO_CLAUDE_MD}}\n# apres\n' >"$tmp/marqueur-serre-sans-perso/repo/CLAUDE.md"
installer marqueur-serre-sans-perso; verdict 0 "$?" "marqueur serré sans perso : install sans erreur"
verdict absent "$(grep -qF '{{PERSO' "$tmp/marqueur-serre-sans-perso/home/.claude/CLAUDE.md" && echo present || echo absent)" "marqueur serré sans perso : marqueur absent"

# Un rendu qui garde un marqueur {{PERSO…}} : l'install échoue et nomme le marqueur.
monter marqueur-residuel
printf '## perso\nreste {{PERSO_CLAUDE_MD}}\n' >"$tmp/marqueur-residuel/perso/CLAUDE.md"
installer marqueur-residuel --perso "$tmp/marqueur-residuel/perso"
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "marqueur résiduel : install refusée"
verdict nomme "$(grep -q 'PERSO' "$tmp/marqueur-residuel/sortie" && echo nomme || echo muet)" "marqueur résiduel : le refus nomme le marqueur"

# Un perso avec CLAUDE.complet.md seul : il devient le CLAUDE.md rendu, {{PERSO}} résolu, celui du dépôt non lu.
monter complet-seul
printf '# complet\nvoir {{PERSO}}/../x\n' >"$tmp/complet-seul/perso/CLAUDE.complet.md"
installer complet-seul --perso "$tmp/complet-seul/perso"; verdict 0 "$?" "complet seul : install sans erreur"
complet_parent=$(cd "$tmp/complet-seul" && pwd)
verdict "# complet|voir $complet_parent/x|" "$(rendu complet-seul)" "complet seul : rendu = complet, {{PERSO}} résolu"
verdict absent "$(grep -qE '^# (avant|apres)$' "$tmp/complet-seul/home/.claude/CLAUDE.md" && echo present || echo absent)" "complet seul : CLAUDE.md du dépôt non lu"
verdict muet "$(grep -qF 'est ignoré' "$tmp/complet-seul/sortie" && echo annonce || echo muet)" "complet seul : aucun CLAUDE.md perso annoncé ignoré"

# CLAUDE.complet.md et CLAUDE.md dans le perso : le complet gagne, l'install annonce l'autre ignoré.
monter complet-et-md
printf '# complet gagne\n' >"$tmp/complet-et-md/perso/CLAUDE.complet.md"
printf '## perso ignore\n' >"$tmp/complet-et-md/perso/CLAUDE.md"
installer complet-et-md --perso "$tmp/complet-et-md/perso"; verdict 0 "$?" "complet + CLAUDE.md : install sans erreur"
verdict '# complet gagne|' "$(rendu complet-et-md)" "complet + CLAUDE.md : le complet gagne"
verdict annonce "$(grep -qF "CLAUDE.md : le CLAUDE.md du dossier perso est ignoré, CLAUDE.complet.md le remplace" "$tmp/complet-et-md/sortie" && echo annonce || echo muet)" "complet + CLAUDE.md : CLAUDE.md perso annoncé ignoré"

# Sans CLAUDE.complet.md, un perso avec CLAUDE.md : aucune annonce d'un CLAUDE.md ignoré.
verdict muet "$(grep -qF 'est ignoré' "$tmp/perso-md/sortie" && echo annonce || echo muet)" "CLAUDE.md perso sans complet : rien annoncé ignoré"

# Un CLAUDE.complet.md qui garde {{PERSO_CLAUDE_MD}} : refus, CLAUDE.md non écrit.
monter complet-marqueur
printf '# complet\n{{PERSO_CLAUDE_MD}}\n' >"$tmp/complet-marqueur/perso/CLAUDE.complet.md"
installer complet-marqueur --perso "$tmp/complet-marqueur/perso"
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "complet à marqueur : install refusée"
verdict absent "$([ -f "$tmp/complet-marqueur/home/.claude/CLAUDE.md" ] && echo present || echo absent)" "complet à marqueur : CLAUDE.md non écrit"

# --brain est retiré : refus.
monter option-brain
installer option-brain --brain "$tmp/option-brain/perso"
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--brain : option refusée"

# Pose dans le HOME du montage $1 un CLAUDE.md, un CAVEMAN.md et un settings.json de l'utilisateur.
preexistants() {
	printf '# mon CLAUDE.md\n' >"$tmp/$1/home/.claude/CLAUDE.md"
	printf '# mon CAVEMAN.md\n' >"$tmp/$1/home/.claude/CAVEMAN.md"
	printf '{"model": "le mien"}\n' >"$tmp/$1/home/.claude/settings.json"
	mkdir -p "$tmp/$1/originaux"
	cp "$tmp/$1/home/.claude/CLAUDE.md" "$tmp/$1/home/.claude/CAVEMAN.md" "$tmp/$1/home/.claude/settings.json" "$tmp/$1/originaux/"
}

# Affiche le nombre de dossiers config-backup-* du HOME du montage $1.
sauvegardes() {
	find "$tmp/$1/home/.claude" -maxdepth 1 -name 'config-backup-*' -type d | wc -l | tr -d ' '
}

# 1re passe sur des fichiers de l'utilisateur : les trois sauvegardés à l'identique.
monter premiere-passe
preexistants premiere-passe
installer premiere-passe; verdict 0 "$?" "1re passe : install sans erreur"
verdict 1 "$(sauvegardes premiere-passe)" "1re passe : un dossier de sauvegarde"
for f in CLAUDE.md CAVEMAN.md settings.json; do
	verdict identique "$(cmp -s "$tmp/premiere-passe/originaux/$f" "$tmp/premiere-passe/home/.claude/config-backup-"*"/$f" && echo identique || echo differe)" "1re passe : $f sauvegardé à l'identique"
done

# 2e passe : les fichiers rendus ne sont plus ceux de l'utilisateur, aucune nouvelle sauvegarde.
for d in "$tmp/premiere-passe/home/.claude/config-backup-"*; do [ -d "$d" ] && mv "$d" "$tmp/premiere-passe/sauvegarde-1"; done
installer premiere-passe; verdict 0 "$?" "2e passe : install sans erreur"
verdict 0 "$(sauvegardes premiere-passe)" "2e passe : aucune sauvegarde"
verdict muet "$(grep -q 'existant, sauvegardé' "$tmp/premiere-passe/sortie" && echo annonce || echo muet)" "2e passe : aucune sauvegarde annoncée"

# 1re passe sur un HOME vierge : rien à sauvegarder, aucun dossier.
verdict 0 "$(sauvegardes sans-perso)" "HOME vierge : aucun dossier de sauvegarde"

# --dry-run sur des fichiers de l'utilisateur : rien copié, rien réécrit.
monter sauvegarde-dry-run
preexistants sauvegarde-dry-run
installer sauvegarde-dry-run --dry-run; verdict 0 "$?" "dry-run sauvegarde : install sans erreur"
verdict 0 "$(sauvegardes sauvegarde-dry-run)" "dry-run sauvegarde : aucun dossier"
verdict identique "$(cmp -s "$tmp/sauvegarde-dry-run/originaux/settings.json" "$tmp/sauvegarde-dry-run/home/.claude/settings.json" && echo identique || echo differe)" "dry-run sauvegarde : settings.json intact"

# Un overlay qui garde un marqueur inconnu : refus, settings.json de l'utilisateur intact.
monter marqueur-settings
preexistants marqueur-settings
cat >"$tmp/marqueur-settings/repo/settings.macos.json" <<'EOF'
{"env": {"C": "{{INCONNU}}"}}
EOF
installer marqueur-settings
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "marqueur settings : install refusée"
verdict identique "$(cmp -s "$tmp/marqueur-settings/originaux/settings.json" "$tmp/marqueur-settings/home/.claude/settings.json" && echo identique || echo differe)" "marqueur settings : settings.json non réécrit"
verdict nomme "$(grep -qF '{{INCONNU}}' "$tmp/marqueur-settings/sortie" && echo nomme || echo muet)" "marqueur settings : le refus nomme le marqueur"

# 1re passe interrompue dans la boucle des liens, puis relancée : le CLAUDE.md de l'utilisateur reste sauvegardé.
monter passe-interrompue
preexistants passe-interrompue
mkdir -p "$tmp/passe-interrompue/home/.claude/git-hooks"
chmod 555 "$tmp/passe-interrompue/home/.claude/git-hooks"
installer passe-interrompue
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "passe interrompue : 1re passe en échec"
chmod 755 "$tmp/passe-interrompue/home/.claude/git-hooks"
installer passe-interrompue; verdict 0 "$?" "passe interrompue : relance sans erreur"
verdict sauvegarde "$(cat "$tmp/passe-interrompue/home/.claude/config-backup-"*/CLAUDE.md 2>/dev/null | grep -qxF '# mon CLAUDE.md' && echo sauvegarde || echo perdu)" "passe interrompue : CLAUDE.md de l'utilisateur sauvegardé"

# Affiche en JSON compact la valeur de settings.json du montage $1 au chemin $2 (« permissions.allow »).
lire_json() {
	python3 - "$tmp/$1/home/.claude/settings.json" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
for k in sys.argv[2].split("."):
    d = d.get(k, "(absent)") if isinstance(d, dict) else "(absent)"
print(d if d == "(absent)" else json.dumps(d, separators=(",", ":"), ensure_ascii=False))
PY
}

# Affiche, séparées par des virgules, les commandes des hooks de l'événement $2 du montage $1, dans l'ordre.
commandes() {
	python3 - "$tmp/$1/home/.claude/settings.json" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
blocs = d.get("hooks", {}).get(sys.argv[2], [])
print(",".join(h["command"] for b in blocs for h in b.get("hooks", [])) or "(aucune)")
PY
}

# Pose dans le montage $1 un socle qui définit hooks et permissions, sans model.
socle_hooks() {
	cat >"$tmp/$1/repo/settings.base.json" <<'EOF'
{"effort": "base",
 "hooks": {"PreToolUse": [
   {"matcher": "Bash", "hooks": [{"type": "command", "command": "repo-garde"}]},
   {"matcher": "Edit", "hooks": [{"type": "command", "command": "commun"}]}]},
 "permissions": {"allow": ["Read", "Grep"], "additionalDirectories": ["/repo-dir"], "defaultMode": "default"}}
EOF
	printf '{"effort": "macos"}\n' >"$tmp/$1/repo/settings.macos.json"
}

# Pose dans le HOME du montage $1 un settings.json avec un model, un hook Notification et un allow X.
existant_hooks() {
	cat >"$tmp/$1/home/.claude/settings.json" <<'EOF'
{"model": "le mien",
 "hooks": {"Notification": [{"hooks": [{"type": "command", "command": "vieux"}]}]},
 "permissions": {"allow": ["X"]}}
EOF
}

# Le perso n'ajoute qu'un hook Stop : les hooks du dépôt restent.
monter hook-stop
socle_hooks hook-stop
printf '{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "perso-stop"}]}]}}\n' >"$tmp/hook-stop/perso/settings.json"
installer hook-stop --perso "$tmp/hook-stop/perso"; verdict 0 "$?" "hook Stop perso : install sans erreur"
verdict repo-garde,commun "$(commandes hook-stop PreToolUse)" "hooks : ceux du dépôt gardés sous le perso"
verdict perso-stop "$(commandes hook-stop Stop)" "hooks : Stop ajouté par le perso"

# Le perso ajoute des blocs au même événement, dont un identique à celui du dépôt.
monter fusion
socle_hooks fusion
existant_hooks fusion
cat >"$tmp/fusion/perso/settings.json" <<'EOF'
{"hooks": {"PreToolUse": [
   {"matcher": "Write", "hooks": [{"type": "command", "command": "perso-garde"}]},
   {"matcher": "Edit", "hooks": [{"type": "command", "command": "commun"}]}]},
 "permissions": {"allow": ["Grep", "Bash(ls:*)"], "defaultMode": "acceptEdits"}}
EOF
installer fusion --perso "$tmp/fusion/perso"; verdict 0 "$?" "fusion : install sans erreur"
verdict repo-garde,commun,perso-garde "$(commandes fusion PreToolUse)" "hooks : dépôt puis perso, bloc identique une fois"
verdict '["Read","Grep","Bash(ls:*)"]' "$(lire_json fusion permissions.allow)" "permissions : allow en union sans doublon"
verdict '["/repo-dir"]' "$(lire_json fusion permissions.additionalDirectories)" "permissions : liste du dépôt gardée sous le perso"
verdict '"acceptEdits"' "$(lire_json fusion permissions.defaultMode)" "permissions : non-liste, le perso gagne"
verdict vieux "$(commandes fusion Notification)" "hooks : celui d'un autre outil, dans l'existant, gardé"
verdict absent "$(lire_json fusion permissions.allow | grep -qF '"X"' && echo present || echo absent)" "permissions : allow de l'existant retiré"
verdict '"le mien"' "$(lire_json fusion model)" "hors couches : model de l'existant gardé"

# 2e passe : settings.json identique octet pour octet.
cp "$tmp/fusion/home/.claude/settings.json" "$tmp/fusion/settings-passe-1.json"
installer fusion; verdict 0 "$?" "fusion 2e passe : install sans erreur"
verdict identique "$(cmp -s "$tmp/fusion/settings-passe-1.json" "$tmp/fusion/home/.claude/settings.json" && echo identique || echo differe)" "fusion 2e passe : settings.json identique"

# L'existant mêle des hooks d'autres outils et des hooks à nous (sous <CLAUDE_HOME>/hooks).
monter etrangers
socle_hooks etrangers
et_home="$tmp/etrangers/home/.claude"
cat >"$et_home/settings.json" <<EOF
{"hooks": {
   "PreToolUse": [
     {"matcher": "Edit", "hooks": [{"type": "command", "command": "commun"}]},
     {"matcher": "Bash", "hooks": [{"type": "command", "command": "tiers"}]},
     {"matcher": "Write", "hooks": [
       {"type": "command", "command": "tiers-mixte"},
       {"type": "command", "command": "$et_home/hooks/ancien.py"}]}],
   "Stop": [{"hooks": [{"type": "command", "command": "$et_home/hooks/ancien.py"}]}],
   "SessionStart": [{"hooks": [
     {"type": "command", "command": "python3 \"$et_home/hooks/demarrage.py\""},
     {"type": "command", "command": "{{CLAUDE_HOME}}/hooks/autre.py"}]}]}}
EOF
installer etrangers; verdict 0 "$?" "étrangers : install sans erreur"
verdict repo-garde,commun,tiers,tiers-mixte "$(commandes etrangers PreToolUse)" "hooks : étrangers après les couches, identique une fois"
verdict '[{"type":"command","command":"tiers-mixte"}]' "$(python3 -c 'import json,sys; print(json.dumps([b["hooks"] for b in json.load(open(sys.argv[1]))["hooks"]["PreToolUse"] if b.get("matcher") == "Write"][0], separators=(",", ":")))' "$et_home/settings.json" 2>&1)" "hooks : bloc mixte, seul l'étranger reste, matcher Write gardé"
verdict '(absent)' "$(lire_json etrangers hooks.Stop)" "hooks : celui à nous de l'existant retiré"
verdict '(absent)' "$(lire_json etrangers hooks.SessionStart)" "hooks : bloc de l'existant tout à nous retiré"
cp "$et_home/settings.json" "$tmp/etrangers/settings-passe-1.json"
installer etrangers; verdict 0 "$?" "étrangers 2e passe : install sans erreur"
verdict identique "$(cmp -s "$tmp/etrangers/settings-passe-1.json" "$et_home/settings.json" && echo identique || echo differe)" "étrangers 2e passe : settings.json identique"

# Aucune couche ne définit hooks ni permissions : ceux de l'existant restent.
monter sans-cle
existant_hooks sans-cle
installer sans-cle; verdict 0 "$?" "sans hooks ni permissions : install sans erreur"
verdict '["X"]' "$(lire_json sans-cle permissions.allow)" "permissions : existant gardé si aucune couche n'en a"
verdict vieux "$(commandes sans-cle Notification)" "hooks : existant gardé si aucune couche n'en a"

# Le perso recopie, chemins déjà développés, un bloc et un dossier que le dépôt porte à marqueur : une fois chacun.
monter marqueur-developpe
cat >"$tmp/marqueur-developpe/repo/settings.base.json" <<'EOF'
{"hooks": {"PreToolUse": [
   {"matcher": "Bash", "hooks": [{"type": "command", "command": "{{CLAUDE_HOME}}/hooks/guardrail.py"}]}]},
 "permissions": {"additionalDirectories": ["{{REPO}}"]}}
EOF
printf '{}\n' >"$tmp/marqueur-developpe/repo/settings.macos.json"
md_home="$tmp/marqueur-developpe/home/.claude"
md_repo="$tmp/marqueur-developpe/repo"
cat >"$tmp/marqueur-developpe/perso/settings.json" <<EOF
{"hooks": {"PreToolUse": [
   {"matcher": "Bash", "hooks": [{"type": "command", "command": "$md_home/hooks/guardrail.py"}]}]},
 "permissions": {"additionalDirectories": ["$md_repo"]}}
EOF
installer marqueur-developpe --perso "$tmp/marqueur-developpe/perso"; verdict 0 "$?" "marqueur développé : install sans erreur"
verdict "$md_home/hooks/guardrail.py" "$(commandes marqueur-developpe PreToolUse)" "hooks : bloc à marqueur et son rendu perso, une fois"
verdict "[\"$md_repo\"]" "$(lire_json marqueur-developpe permissions.additionalDirectories)" "permissions : {{REPO}} et son rendu perso, une fois"

# Un hook déclaré par le perso hors <CLAUDE_HOME>/hooks, puis retiré du perso : la passe suivante le retire.
monter perso-retire
socle_hooks perso-retire
printf '{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "{{REPO}}/../perso/mine.sh"}]}]}}\n' >"$tmp/perso-retire/perso/settings.json"
installer perso-retire --perso "$tmp/perso-retire/perso"; verdict 0 "$?" "perso retiré : 1re passe sans erreur"
verdict "$tmp/perso-retire/repo/../perso/mine.sh" "$(commandes perso-retire Stop)" "perso retiré : hook Stop posé à la 1re passe"
printf '{}\n' >"$tmp/perso-retire/perso/settings.json"
installer perso-retire; verdict 0 "$?" "perso retiré : 2e passe sans erreur"
verdict "(aucune)" "$(commandes perso-retire Stop)" "hooks : celui que le perso ne déclare plus, retiré"

# L'existant porte un hook au chemin du dépôt (<repo>/hooks, cible du lien), qu'aucune couche ne déclare : retiré.
monter hook-depot
socle_hooks hook-depot
cat >"$tmp/hook-depot/home/.claude/settings.json" <<EOF
{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "$tmp/hook-depot/repo/hooks/x.py"}]}]}}
EOF
installer hook-depot; verdict 0 "$?" "hook du dépôt : install sans erreur"
verdict "(aucune)" "$(commandes hook-depot Stop)" "hooks : celui au chemin réel du dépôt, retiré"

# Un hook d'un autre outil, posé à la main entre deux passes : conservé aux passes suivantes.
monter etranger-manuel
socle_hooks etranger-manuel
installer etranger-manuel; verdict 0 "$?" "étranger manuel : 1re passe sans erreur"
python3 - "$tmp/etranger-manuel/home/.claude/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["hooks"].setdefault("Notification", []).append({"hooks": [{"type": "command", "command": "/opt/tiers/notifier.sh"}]})
json.dump(d, open(sys.argv[1], "w", encoding="utf-8"), indent=2)
PY
installer etranger-manuel; verdict 0 "$?" "étranger manuel : 2e passe sans erreur"
verdict /opt/tiers/notifier.sh "$(commandes etranger-manuel Notification)" "hooks : étranger posé à la main, gardé à la 2e passe"
installer etranger-manuel; verdict 0 "$?" "étranger manuel : 3e passe sans erreur"
verdict /opt/tiers/notifier.sh "$(commandes etranger-manuel Notification)" "hooks : étranger posé à la main, gardé à la 3e passe"

# Monte $1 avec {{MODS}} dans le socle et un mod sous mods/ par argument suivant.
socle_mods() {
	m="$1"
	shift
	monter "$m"
	cat >"$tmp/$m/repo/settings.base.json" <<'EOF'
{"env": {"A": "base", "CLAUDE_CODE_PLUGIN_DIRS": "{{MODS}}"}}
EOF
	for mod in "$@"; do
		mkdir -p "$tmp/$m/repo/mods/$mod/.claude-plugin"
		printf '{"name": "%s"}\n' "$mod" >"$tmp/$m/repo/mods/$mod/.claude-plugin/plugin.json"
	done
}

# Affiche les chemins en arguments tels que python3 les écrit, joints par le séparateur de liste de chemins de la plateforme.
natifs() {
	python3 -c 'import os, pathlib, sys; print(os.pathsep.join(str(pathlib.Path(p)) for p in sys.argv[1:]))' "$@"
}

# Aucun mod : la variable est retirée du rendu, y compris celle d'une passe précédente.
socle_mods zero-mod
mkdir -p "$tmp/zero-mod/repo/mods"
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": "/ancien/mod"}}\n' >"$tmp/zero-mod/home/.claude/settings.json"
installer zero-mod; verdict 0 "$?" "0 mod : install sans erreur"
verdict "(absent)" "$(lire zero-mod env.CLAUDE_CODE_PLUGIN_DIRS)" "0 mod : CLAUDE_CODE_PLUGIN_DIRS retirée"
verdict base "$(lire zero-mod env.A)" "0 mod : le reste de env intact"

# Un mod : son chemin absolu.
socle_mods un-mod alpha
installer un-mod; verdict 0 "$?" "1 mod : install sans erreur"
verdict "$(natifs "$tmp/un-mod/repo/mods/alpha")" "$(lire un-mod env.CLAUDE_CODE_PLUGIN_DIRS)" "1 mod : son chemin absolu"

# Deux mods, créés dans le désordre : triés, joints par le séparateur de la plateforme.
socle_mods deux-mods zeta alpha
installer deux-mods; verdict 0 "$?" "2 mods : install sans erreur"
verdict "$(natifs "$tmp/deux-mods/repo/mods/alpha" "$tmp/deux-mods/repo/mods/zeta")" "$(lire deux-mods env.CLAUDE_CODE_PLUGIN_DIRS)" "2 mods : triés, joints par le séparateur"

# Un dossier sous mods/ sans .claude-plugin/plugin.json : ignoré.
socle_mods sans-manifeste alpha
mkdir -p "$tmp/sans-manifeste/repo/mods/brouillon/hooks"
installer sans-manifeste; verdict 0 "$?" "sans manifeste : install sans erreur"
verdict "$(natifs "$tmp/sans-manifeste/repo/mods/alpha")" "$(lire sans-manifeste env.CLAUDE_CODE_PLUGIN_DIRS)" "sans manifeste : dossier ignoré"

# Un dépôt dont le chemin porte une espace : le chemin du mod reste entier.
socle_mods "avec espace" alpha
installer "avec espace"; verdict 0 "$?" "chemin à espace : install sans erreur"
verdict "$(natifs "$tmp/avec espace/repo/mods/alpha")" "$(lire "avec espace" env.CLAUDE_CODE_PLUGIN_DIRS)" "chemin à espace : chemin du mod entier"

# Aucun mod, mais le perso déclare ses propres dossiers de plugins : sa valeur est gardée.
socle_mods zero-mod-perso
mkdir -p "$tmp/zero-mod-perso/repo/mods"
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": "/perso/mod"}}
' >"$tmp/zero-mod-perso/perso/settings.json"
installer zero-mod-perso --perso "$tmp/zero-mod-perso/perso"; verdict 0 "$?" "0 mod + perso : install sans erreur"
verdict /perso/mod "$(lire zero-mod-perso env.CLAUDE_CODE_PLUGIN_DIRS)" "0 mod + perso : la valeur du perso gardée"

# betterleaks : curl est un bouchon qui sert $tmp/asset.tar.gz, une archive dont le
# « betterleaks » affiche 9.9.9 ; aucun appel réseau.
mkdir -p "$tmp/asset" "$tmp/bin-curl"
printf '#!/bin/sh\necho 9.9.9\n' >"$tmp/asset/betterleaks"
chmod +x "$tmp/asset/betterleaks"
tar -czf "$tmp/asset.tar.gz" -C "$tmp/asset" betterleaks
sha_asset=$(shasum -a 256 "$tmp/asset.tar.gz" 2>/dev/null || sha256sum "$tmp/asset.tar.gz")
sha_asset=${sha_asset%% *}
cat >"$tmp/bin-curl/curl" <<EOF
#!/bin/sh
echo "\$*" >>"$tmp/curl-appels"
while [ \$# -gt 0 ]; do
	[ "\$1" = -o ] && { cp "$tmp/asset.tar.gz" "\$2"; exit 0; }
	shift
done
exit 1
EOF
chmod +x "$tmp/bin-curl/curl"

# Monte le socle $1 avec un git-hooks/betterleaks.version 9.9.9 au sha256 $2 pour toutes les plateformes.
socle_betterleaks() {
	monter "$1"
	mkdir -p "$tmp/$1/repo/git-hooks"
	printf 'version=9.9.9\n' >"$tmp/$1/repo/git-hooks/betterleaks.version"
	for p in darwin_arm64 darwin_x64 linux_arm64 linux_x64; do
		printf '%s=%s\n' "$p" "$2" >>"$tmp/$1/repo/git-hooks/betterleaks.version"
	done
}

# Lance install.sh --remplacer du montage $1 avec le bouchon curl en tête du PATH.
installer_bouchon() {
	m="$1"
	shift
	PATH="$tmp/bin-curl:$PATH" HOME="$tmp/$m/home" bash "$tmp/$m/repo/install.sh" --remplacer "$@" >"$tmp/$m/sortie" 2>&1
}

# Affiche present ou absent selon que le fichier $1 existe.
existe() { [ -e "$1" ] && echo present || echo absent; }

socle_betterleaks bl-ok "$sha_asset"
installer_bouchon bl-ok; verdict 0 "$?" "betterleaks : install sans erreur"
verdict 9.9.9 "$("$tmp/bl-ok/home/.claude/bin/betterleaks" version 2>/dev/null)" "betterleaks : posé dans ~/.claude/bin"
verdict present "$(grep -q 'releases/download/v9.9.9/betterleaks_9.9.9_' "$tmp/curl-appels" && echo present || echo absent)" "betterleaks : URL de l'asset épinglé"
: >"$tmp/curl-appels"
installer_bouchon bl-ok; verdict 0 "$?" "betterleaks en place : 2e passe sans erreur"
verdict 0 "$(wc -l <"$tmp/curl-appels" | tr -d ' ')" "betterleaks en place : aucun téléchargement"

socle_betterleaks bl-sha 0000000000000000000000000000000000000000000000000000000000000000
installer_bouchon bl-sha; verdict 0 "$?" "sha256 faux : le reste de l'install passe"
verdict absent "$(existe "$tmp/bl-sha/home/.claude/bin/betterleaks")" "sha256 faux : betterleaks non posé"
verdict present "$(grep -q 'sha256 inattendu' "$tmp/bl-sha/sortie" && echo present || echo absent)" "sha256 faux : message"
verdict present "$(grep -q 'garde secrets inactif' "$tmp/bl-sha/sortie" && echo present || echo absent)" "sha256 faux : signalé en fin d'install"

socle_betterleaks bl-dry "$sha_asset"
installer_bouchon bl-dry --dry-run; verdict 0 "$?" "betterleaks dry-run : sans erreur"
verdict absent "$(existe "$tmp/bl-dry/home/.claude/bin/betterleaks")" "betterleaks dry-run : rien de posé"

socle_betterleaks bl-sans "$sha_asset"
: >"$tmp/curl-appels"
installer_bouchon bl-sans --sans-externes; verdict 0 "$?" "--sans-externes : install sans erreur"
verdict absent "$(existe "$tmp/bl-sans/home/.claude/bin/betterleaks")" "--sans-externes : betterleaks non posé"
verdict 0 "$(wc -l <"$tmp/curl-appels" | tr -d ' ')" "--sans-externes : aucun téléchargement"
verdict present "$(existe "$tmp/bl-sans/home/.claude/claude-config.sans-externes")" "--sans-externes : choix mémorisé"
installer_bouchon bl-sans; verdict 0 "$?" "sans externes mémorisé : 2e passe sans erreur"
verdict absent "$(existe "$tmp/bl-sans/home/.claude/bin/betterleaks")" "sans externes mémorisé : toujours rien de posé"
installer_bouchon bl-sans --avec-externes; verdict 0 "$?" "--avec-externes : install sans erreur"
verdict absent "$(existe "$tmp/bl-sans/home/.claude/claude-config.sans-externes")" "--avec-externes : mémo retiré"
verdict 9.9.9 "$("$tmp/bl-sans/home/.claude/bin/betterleaks" version 2>/dev/null)" "--avec-externes : betterleaks posé"

socle_betterleaks bl-sans-dry "$sha_asset"
installer_bouchon bl-sans-dry --sans-externes --dry-run; verdict 0 "$?" "--sans-externes dry-run : sans erreur"
verdict absent "$(existe "$tmp/bl-sans-dry/home/.claude/claude-config.sans-externes")" "--sans-externes dry-run : mémo non écrit"

# Affiche l'arborescence du dossier $1, avec la somme de contrôle de chaque fichier et la cible de chaque lien.
empreinte() {
	(cd "$1" && find . | sort | while IFS= read -r f; do
		if [ -L "$f" ]; then
			printf '%s -> %s\n' "$f" "$(readlink "$f")"
		elif [ -f "$f" ]; then
			printf '%s %s\n' "$f" "$(cksum <"$f")"
		else
			printf '%s/\n' "$f"
		fi
	done)
}

# Affiche le core.hooksPath de la config git globale du montage $1, « (vide) » s'il n'en a pas.
hooks_path() {
	v=$(GIT_CONFIG_GLOBAL="$tmp/$1/gitconfig" git config --global --get core.hooksPath)
	echo "${v:-(vide)}"
}

# Sans option : install isolée dans ~/.claude-config, ~/.claude peuplé laissé intact.
monter isole
preexistants isole
mkdir -p "$tmp/isole/home/.claude/agents"
printf 'mon agent\n' >"$tmp/isole/home/.claude/agents/a.md"
printf '{"env": {"H": "{{CLAUDE_HOME}}"}}\n' >"$tmp/isole/repo/settings.macos.json"
empreinte "$tmp/isole/home/.claude" >"$tmp/isole/avant"
installer_brut isole; verdict 0 "$?" "isolée : install sans erreur"
empreinte "$tmp/isole/home/.claude" >"$tmp/isole/apres"
verdict identique "$(cmp -s "$tmp/isole/avant" "$tmp/isole/apres" && echo identique || echo differe)" "isolée : ~/.claude identique avant/après"
verdict present "$(existe "$tmp/isole/home/.claude-config/CLAUDE.md")" "isolée : CLAUDE.md dans ~/.claude-config"
verdict present "$(existe "$tmp/isole/home/.claude-config/settings.json")" "isolée : settings.json dans ~/.claude-config"
verdict lien "$([ -L "$tmp/isole/home/.claude-config/agents" ] && echo lien || echo pas-lien)" "isolée : agents lié dans ~/.claude-config"
verdict "$(natifs "$tmp/isole/home/.claude-config")" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["env"]["H"])' "$tmp/isole/home/.claude-config/settings.json")" "isolée : {{CLAUDE_HOME}} rendu vers la cible"
verdict "(vide)" "$(hooks_path isole)" "isolée : core.hooksPath global non touché"
verdict annonce "$(grep -q 'garde pre-push non activé' "$tmp/isole/sortie" && echo annonce || echo muet)" "isolée : garde pre-push annoncé inactif"
verdict annonce "$(grep -qF "CLAUDE_CONFIG_DIR='$tmp/isole/home/.claude-config' claude" "$tmp/isole/sortie" && echo annonce || echo muet)" "isolée : commande de lancement affichée"

# --dossier : install dans le dossier donné, créé s'il manque ; ~/.claude vide et ~/.claude-config absent.
monter dossier
installer_brut dossier --dossier "$tmp/dossier/ailleurs"; verdict 0 "$?" "--dossier : install sans erreur"
verdict present "$(existe "$tmp/dossier/ailleurs/CLAUDE.md")" "--dossier : CLAUDE.md dans le dossier"
verdict 0 "$(ls -A "$tmp/dossier/home/.claude" | wc -l | tr -d ' ')" "--dossier : ~/.claude laissé vide"
verdict absent "$(existe "$tmp/dossier/home/.claude-config")" "--dossier : ~/.claude-config non créé"
verdict "(vide)" "$(hooks_path dossier)" "--dossier : core.hooksPath global non touché"

# --dossier '~/x' : ~ développé en $HOME, pas de dossier « ~ » sous le répertoire courant.
monter tilde
mkdir -p "$tmp/tilde/cwd"
(cd "$tmp/tilde/cwd" && installer_brut tilde --dossier '~/x'); verdict 0 "$?" "--dossier '~/x' : install sans erreur"
verdict present "$(existe "$tmp/tilde/home/x/CLAUDE.md")" "--dossier '~/x' : install dans \$HOME/x"
verdict absent "$(existe "$tmp/tilde/cwd/~")" "--dossier '~/x' : aucun ~ littéral créé"

# Isolée : betterleaks ni téléchargé ni signalé, une seule ligne l'annonce.
socle_betterleaks bl-isole "$sha_asset"
: >"$tmp/curl-appels"
(PATH="$tmp/bin-curl:$PATH"; installer_brut bl-isole); verdict 0 "$?" "isolée betterleaks : install sans erreur"
verdict absent "$(existe "$tmp/bl-isole/home/.claude-config/bin/betterleaks")" "isolée betterleaks : rien dans <cible>/bin"
verdict 0 "$(wc -l <"$tmp/curl-appels" | tr -d ' ')" "isolée betterleaks : aucun téléchargement"
verdict annonce "$(grep -qF 'betterleaks : non installé, hooks git non posés (voir --remplacer)' "$tmp/bl-isole/sortie" && echo annonce || echo muet)" "isolée betterleaks : non-installation annoncée"

socle_betterleaks bl-isole-sha 0000000000000000000000000000000000000000000000000000000000000000
(PATH="$tmp/bin-curl:$PATH"; installer_brut bl-isole-sha); verdict 0 "$?" "isolée sha faux : install sans erreur"
verdict muet "$(grep -qE 'commits sont refusés|garde secrets' "$tmp/bl-isole-sha/sortie" && echo annonce || echo muet)" "isolée sha faux : ni garde secrets ni commits refusés"

socle_betterleaks bl-isole-sans "$sha_asset"
(PATH="$tmp/bin-curl:$PATH"; installer_brut bl-isole-sans --sans-externes); verdict 0 "$?" "isolée --sans-externes : install sans erreur"
verdict absent "$(existe "$tmp/bl-isole-sans/home/.claude-config/claude-config.sans-externes")" "isolée --sans-externes : aucun mémo écrit"

# --dossier et --remplacer ensemble : refus, rien d'écrit.
monter exclusives
installer_brut exclusives --dossier "$tmp/exclusives/ailleurs" --remplacer
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--dossier + --remplacer : refus"
verdict 0 "$(ls -A "$tmp/exclusives/home/.claude" | wc -l | tr -d ' ')" "--dossier + --remplacer : ~/.claude vide"
verdict absent "$(existe "$tmp/exclusives/ailleurs")" "--dossier + --remplacer : dossier non créé"
verdict absent "$(existe "$tmp/exclusives/home/.claude-config")" "--dossier + --remplacer : ~/.claude-config non créé"
verdict "(vide)" "$(hooks_path exclusives)" "--dossier + --remplacer : core.hooksPath non touché"

# --remplacer : ~/.claude cible, core.hooksPath posé.
monter remplacer
installer_brut remplacer --remplacer; verdict 0 "$?" "--remplacer : install sans erreur"
verdict lien "$([ -L "$tmp/remplacer/home/.claude/agents" ] && echo lien || echo pas-lien)" "--remplacer : agents lié dans ~/.claude"
verdict pose "$(case "$(hooks_path remplacer)" in (*/remplacer/home/.claude/git-hooks*) echo pose ;; (*) echo autre ;; esac)" "--remplacer : core.hooksPath global vers ~/.claude/git-hooks"
verdict absent "$(existe "$tmp/remplacer/home/.claude-config")" "--remplacer : ~/.claude-config non créé"

# Sans option, une install existante dans ~/.claude : conservée, rien dans ~/.claude-config.
installer_brut remplacer; verdict 0 "$?" "existante : relance sans option sans erreur"
verdict absent "$(existe "$tmp/remplacer/home/.claude-config")" "existante : ~/.claude-config non créé"
verdict annonce "$(grep -q 'conservée' "$tmp/remplacer/sortie" && echo annonce || echo muet)" "existante : ~/.claude annoncé conservé"

# Pose dans le montage $1 un dépôt complet : trois agents, deux commandes, deux skills, un hook et des réglages.
socle_cumul() {
	monter "$1"
	r="$tmp/$1/repo"
	mkdir -p "$r/agents" "$r/commands" "$r/skills/deleguer" "$r/skills/outil" "$r/hooks" "$r/git-hooks"
	for a in dev relecteur testeur; do printf -- '---\nname: %s\n---\ndépôt\n' "$a" >"$r/agents/$a.md"; done
	for c in pr livrer; do printf 'dépôt\n' >"$r/commands/$c.md"; done
	for s in deleguer outil; do printf -- '---\nname: %s\n---\ndépôt\n' "$s" >"$r/skills/$s/SKILL.md"; done
	printf '#!/bin/sh\n' >"$r/hooks/garde.sh"
	printf '# caveman du dépôt\n' >"$r/CAVEMAN.md"
	cat >"$r/settings.base.json" <<'EOF'
{"model": "depot", "theme": "depot", "env": {"A": "depot", "B": "depot"},
 "permissions": {"allow": ["Read", "Grep"], "deny": ["Edit(x)"], "defaultMode": "auto"}}
EOF
	cat >"$r/settings.macos.json" <<'EOF'
{"statusLine": {"type": "command", "command": "{{CLAUDE_HOME}}/hooks/ligne.sh"},
 "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "{{CLAUDE_HOME}}/hooks/garde.sh"}]}]}}
EOF
}

# Pose dans le ~/.claude du montage $1 une configuration d'utilisateur, dont des noms que le dépôt porte aussi.
chez_moi() {
	h="$tmp/$1/home/.claude"
	mkdir -p "$h/agents/equipe" "$h/commands" "$h/skills/perso" "$h/skills/pr" "$h/hooks"
	printf -- '---\nname: dev\n---\nle mien\n' >"$h/agents/dev.md"
	printf -- '---\ndescription: x\nname: "Relecteur" # le mien\n---\nle mien\n' >"$h/agents/equipe/autre-nom.md"
	printf 'le mien\n' >"$h/commands/outil.md"
	printf 'le mien\n' >"$h/commands/perso.md"
	printf 'le mien\n' >"$h/skills/pr/SKILL.md"
	printf 'le mien\n' >"$h/skills/perso/SKILL.md"
	printf 'le mien\n' >"$h/hooks/mien.sh"
	printf '# mon CAVEMAN\n' >"$h/CAVEMAN.md"
	printf '# mes règles\n' >"$h/CLAUDE.md"
	cat >"$h/settings.json" <<EOF
{"model": "le mien",
 "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "$h/hooks/mien.sh"}]}],
           "Stop": [{"hooks": [{"type": "command", "command": "fin"}]}]},
 "statusLine": {"type": "command", "command": "la mienne"},
 "env": {"A": "le mien", "M": "le mien"},
 "permissions": {"defaultMode": "plan", "allow": ["Grep", "WebFetch"], "ask": ["Bash(rm *)"]},
 "inconnue": [1]}
EOF
}

# Affiche le chemin, le type et le contenu (sha256, ou cible du lien) de tout ce que porte le HOME du montage $1.
inventaire() {
	python3 - "$tmp/$1/home" <<'PY'
import hashlib, pathlib, os, sys
racine = pathlib.Path(sys.argv[1])
for chemin in sorted(racine.rglob("*")):
    nom = chemin.relative_to(racine)
    if chemin.is_symlink():
        print("lien", nom, os.readlink(chemin))
    elif chemin.is_dir():
        print("dossier", nom)
    else:
        print("fichier", nom, hashlib.sha256(chemin.read_bytes()).hexdigest())
PY
}

# Dit si $3 dans le ~/.claude du montage $1 est un lien vers $2 du dépôt : « lie », « autre » ou « absent ».
etat_lien() {
	c="$tmp/$1/home/.claude/$3"
	if [ -L "$c" ] && [ "$(readlink "$c")" -ef "$tmp/$1/repo/$2" ]; then
		echo lie
	elif [ -L "$c" ] || [ -e "$c" ]; then
		echo autre
	else
		echo absent
	fi
}

# Affiche, triés et séparés par des virgules, les conflits listés à la fin de la sortie du montage $1.
conflits() {
	c=$(sed -n '/^Conflits/,$s/^  - //p' "$tmp/$1/sortie" | LC_ALL=C sort | paste -sd, -)
	echo "${c:-(aucun)}"
}

# Dit « identique » ou « differe » selon les fichiers $1 et $2.
comparer() { cmp -s "$1" "$2" && echo identique || echo differe; }

# --cumuler sur un ~/.claude peuplé : tout ce qui y était reste, à l'identique hors CLAUDE.md et settings.json.
import_cumul='@~/.claude/claude-config.cumul/CLAUDE.md'
socle_cumul cumul
chez_moi cumul
ch="$tmp/cumul/home/.claude"
cp "$ch/settings.json" "$tmp/cumul/settings.origine"
inventaire cumul >"$tmp/cumul/avant"
printf '[user]\n\tname = x\n' >"$tmp/cumul/gitconfig"
cp "$tmp/cumul/gitconfig" "$tmp/cumul/gitconfig.origine"
installer_brut cumul --cumuler; verdict 0 "$?" "cumul : install sans erreur"
inventaire cumul >"$tmp/cumul/apres"
touches=$(grep -vE ' \.claude/(CLAUDE\.md|settings\.json) ' "$tmp/cumul/avant" | grep -vxFf "$tmp/cumul/apres")
verdict "(aucun)" "${touches:-(aucun)}" "cumul : aucun fichier de l'utilisateur déplacé ni changé"
verdict identique "$(comparer "$tmp/cumul/gitconfig.origine" "$tmp/cumul/gitconfig")" "cumul : config git globale intacte"
verdict absent "$(existe "$tmp/cumul/home/.claude-config")" "cumul : ~/.claude-config non créé"
verdict identique "$(comparer "$tmp/cumul/settings.origine" "$(echo "$ch"/config-backup-*/settings.json)")" "cumul : settings.json sauvegardé à l'identique"
verdict '# mes règles' "$(cat "$ch"/config-backup-*/CLAUDE.md)" "cumul : CLAUDE.md sauvegardé à l'identique"

# Liens un par un, et conflits de nom.
verdict lie "$(etat_lien cumul agents/testeur.md agents/testeur.md)" "cumul : agent sans conflit lié"
verdict lie "$(etat_lien cumul commands/livrer.md commands/livrer.md)" "cumul : commande sans conflit liée"
verdict lie "$(etat_lien cumul skills/deleguer skills/deleguer)" "cumul : skill sans conflit lié"
verdict lie "$(etat_lien cumul hooks claude-config.cumul/hooks)" "cumul : hooks lié sous claude-config.cumul"
verdict absent "$(etat_lien cumul agents/relecteur.md agents/relecteur.md)" "cumul : même name en sous-dossier, agent non posé"
verdict absent "$(etat_lien cumul commands/pr.md commands/pr.md)" "cumul : skill du même nom, commande non posée"
verdict absent "$(etat_lien cumul skills/outil skills/outil)" "cumul : commande du même nom, skill non posé"
verdict "agents/dev.md,agents/relecteur.md,commands/pr.md,settings.json : env.A,settings.json : model,settings.json : permissions.defaultMode,settings.json : statusLine,skills/outil" "$(conflits cumul)" "cumul : conflits listés, et eux seuls"

# CLAUDE.md et CAVEMAN.md du dépôt rendus à part, celui de l'utilisateur complété d'une ligne.
verdict "# mes règles||$import_cumul|" "$(rendu cumul)" "cumul : CLAUDE.md reçoit la ligne d'import"
verdict '# avant||# apres|' "$(tr '\n' '|' <"$ch/claude-config.cumul/CLAUDE.md")" "cumul : règles du dépôt rendues à part"
verdict '# caveman du dépôt' "$(cat "$ch/claude-config.cumul/CAVEMAN.md")" "cumul : CAVEMAN.md du dépôt à part"

# settings.json complété sans rien retirer.
verdict '"le mien"' "$(lire_json cumul model)" "cumul : model de l'utilisateur gardé"
verdict '"la mienne"' "$(lire_json cumul statusLine.command)" "cumul : statusLine de l'utilisateur gardée"
verdict '"plan"' "$(lire_json cumul permissions.defaultMode)" "cumul : defaultMode de l'utilisateur gardé"
verdict '["Grep","WebFetch","Read"]' "$(lire_json cumul permissions.allow)" "cumul : allow réunis, sans doublon"
verdict '["Bash(rm *)"]' "$(lire_json cumul permissions.ask)" "cumul : ask de l'utilisateur gardé"
verdict '["Edit(x)"]' "$(lire_json cumul permissions.deny)" "cumul : deny du dépôt ajouté"
verdict '{"A":"le mien","M":"le mien","B":"depot"}' "$(lire_json cumul env)" "cumul : env complété clé par clé"
verdict '"depot"' "$(lire_json cumul theme)" "cumul : clé absente ajoutée"
verdict '[1]' "$(lire_json cumul inconnue)" "cumul : clé inconnue du dépôt gardée"
verdict "$ch/claude-config.cumul/hooks/garde.sh,$ch/hooks/mien.sh" "$(commandes cumul PreToolUse)" "cumul : hook du dépôt ajouté, le mien gardé"
verdict fin "$(commandes cumul Stop)" "cumul : hook d'un autre événement gardé"

# Relances, sans option puis avec : rien ne bouge.
cp "$ch/settings.json" "$tmp/cumul/settings.passe1"
mv "$ch"/config-backup-* "$tmp/cumul/sauvegarde-1"
installer_brut cumul; verdict 0 "$?" "cumul relancé sans option : sans erreur"
verdict identique "$(comparer "$tmp/cumul/settings.passe1" "$ch/settings.json")" "cumul relancé : settings.json identique à l'octet"
verdict 1 "$(grep -cxF "$import_cumul" "$ch/CLAUDE.md")" "cumul relancé : une seule ligne d'import"
verdict 0 "$(sauvegardes cumul)" "cumul relancé : aucune sauvegarde"
verdict absent "$(existe "$tmp/cumul/home/.claude-config")" "cumul relancé sans option : ~/.claude-config non créé"
verdict lie "$(etat_lien cumul agents/testeur.md agents/testeur.md)" "cumul relancé : lien d'agent gardé"
verdict pas-lien "$([ -L "$ch/agents" ] && echo lien || echo pas-lien)" "cumul relancé sans option : agents reste un dossier"
inventaire cumul >"$tmp/cumul/passe2"
installer_brut cumul --cumuler; verdict 0 "$?" "cumul relancé avec l'option : sans erreur"
inventaire cumul >"$tmp/cumul/passe3"
verdict identique "$(comparer "$tmp/cumul/passe2" "$tmp/cumul/passe3")" "cumul, 3e passe : tout ~/.claude identique"

# L'utilisateur crée après coup un agent du nom d'un lien posé : le sien gagne, le lien part ; il revient avec lui.
printf -- '---\nname: testeur\n---\nle mien\n' >"$ch/agents/le-mien.md"
installer_brut cumul; verdict 0 "$?" "conflit tardif : sans erreur"
verdict absent "$(etat_lien cumul agents/testeur.md agents/testeur.md)" "conflit tardif : lien du dépôt retiré"
verdict liste "$(conflits cumul | grep -q 'agents/testeur.md' && echo liste || echo muet)" "conflit tardif : listé"
mv "$ch/agents/le-mien.md" "$tmp/cumul/"
installer_brut cumul
verdict lie "$(etat_lien cumul agents/testeur.md agents/testeur.md)" "conflit levé : lien du dépôt posé"

# ~/.claude absent : tout est posé, aucun conflit.
socle_cumul cumul-vierge
rmdir "$tmp/cumul-vierge/home/.claude"
vh="$tmp/cumul-vierge/home/.claude"
installer_brut cumul-vierge --cumuler; verdict 0 "$?" "cumul vierge : install sans erreur"
verdict "(aucun)" "$(conflits cumul-vierge)" "cumul vierge : aucun conflit"
verdict "$import_cumul|" "$(rendu cumul-vierge)" "cumul vierge : CLAUDE.md réduit à l'import"
verdict '"auto"' "$(lire_json cumul-vierge permissions.defaultMode)" "cumul vierge : defaultMode du dépôt posé"
verdict "\"$vh/claude-config.cumul/hooks/ligne.sh\"" "$(lire_json cumul-vierge statusLine.command)" "cumul vierge : statusLine vers le lien hooks du cumul"

# Une clé écrite après l'installation : la passe suivante laisse settings.json tel quel, ordre compris.
python3 - "$vh/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["ajoutee"] = True
open(sys.argv[1], "w", encoding="utf-8").write(json.dumps(d, indent=2, ensure_ascii=False) + "\n")
PY
cp "$vh/settings.json" "$tmp/cumul-vierge/settings.ajout"
installer_brut cumul-vierge; verdict 0 "$?" "clé ajoutée après coup : relance sans erreur"
verdict identique "$(comparer "$tmp/cumul-vierge/settings.ajout" "$vh/settings.json")" "clé ajoutée après coup : settings.json identique à l'octet"

# Le dépôt change : lien retiré, valeurs posées rafraîchies ou retirées, ajouts de l'utilisateur gardés.
python3 - "$vh/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
d["theme"] = "changé"
d["permissions"]["allow"].append("Ajout")
json.dump(d, open(sys.argv[1], "w", encoding="utf-8"))
PY
mkdir "$tmp/cumul-vierge/retires"
mv "$tmp/cumul-vierge/repo/agents/dev.md" "$tmp/cumul-vierge/repo/commands/pr.md" "$tmp/cumul-vierge/repo/skills/outil" "$tmp/cumul-vierge/retires/"
cat >"$tmp/cumul-vierge/repo/settings.base.json" <<'EOF'
{"theme": "depot2", "env": {"B": "depot2"}, "permissions": {"allow": ["Grep", "Glob"], "defaultMode": "default"}}
EOF
sed -i.bak 's/ligne\.sh/ligne2.sh/; s/garde\.sh/garde2.sh/' "$tmp/cumul-vierge/repo/settings.macos.json"
installer_brut cumul-vierge; verdict 0 "$?" "dépôt changé : relance sans erreur"
for f in agents/dev.md commands/pr.md skills/outil; do
	verdict retire "$([ -L "$vh/$f" ] && echo reste || echo retire)" "dépôt changé : lien $f retiré"
done
verdict lie "$(etat_lien cumul-vierge agents/testeur.md agents/testeur.md)" "dépôt changé : autres liens gardés"
verdict "\"$vh/claude-config.cumul/hooks/ligne2.sh\"" "$(lire_json cumul-vierge statusLine.command)" "dépôt changé : statusLine rafraîchie"
verdict "$vh/claude-config.cumul/hooks/garde2.sh" "$(commandes cumul-vierge PreToolUse)" "dépôt changé : hook remplacé, pas doublé"
verdict "(absent)" "$(lire_json cumul-vierge model)" "dépôt changé : clé que le dépôt ne porte plus retirée"
verdict '{"B":"depot2"}' "$(lire_json cumul-vierge env)" "dépôt changé : env rafraîchi et nettoyé"
verdict '["Ajout","Grep","Glob"]' "$(lire_json cumul-vierge permissions.allow)" "dépôt changé : allow rafraîchi, ajout de l'utilisateur gardé"
verdict "(absent)" "$(lire_json cumul-vierge permissions.deny)" "dépôt changé : liste deny vidée retirée"
verdict '"default"' "$(lire_json cumul-vierge permissions.defaultMode)" "dépôt changé : defaultMode posé rafraîchi"
verdict '"changé"' "$(lire_json cumul-vierge theme)" "dépôt changé : valeur modifiée par l'utilisateur gardée"
verdict "settings.json : theme" "$(conflits cumul-vierge)" "dépôt changé : valeur modifiée listée"
cp "$vh/settings.json" "$tmp/cumul-vierge/settings.avant"
installer_brut cumul-vierge
verdict identique "$(comparer "$tmp/cumul-vierge/settings.avant" "$vh/settings.json")" "dépôt changé, passe suivante : settings.json identique"

# Le dépôt déménage : les liens posés suivent, aucun conflit avec eux-mêmes.
socle_cumul cumul-demenage
installer_brut cumul-demenage --cumuler
mv "$tmp/cumul-demenage/repo" "$tmp/cumul-demenage/ancien"
monter cumul-demenage
mv "$tmp/cumul-demenage/repo" "$tmp/cumul-demenage/vide"
mkdir "$tmp/cumul-demenage/nouveau"
mv "$tmp/cumul-demenage/ancien" "$tmp/cumul-demenage/nouveau/repo"
mkdir "$tmp/cumul-demenage/nouveau/home"
mv "$tmp/cumul-demenage/home/.claude" "$tmp/cumul-demenage/nouveau/home/.claude"
installer_brut cumul-demenage/nouveau; verdict 0 "$?" "dépôt déplacé : relance sans erreur"
verdict lie "$(etat_lien cumul-demenage/nouveau agents/testeur.md agents/testeur.md)" "dépôt déplacé : lien d'agent refait"
verdict lie "$(etat_lien cumul-demenage/nouveau skills/outil skills/outil)" "dépôt déplacé : lien de skill refait"
verdict lie "$(etat_lien cumul-demenage/nouveau hooks claude-config.cumul/hooks)" "dépôt déplacé : lien hooks refait"
verdict muet "$(conflits cumul-demenage/nouveau | grep -qE 'agents/|commands/|skills/' && echo liste || echo muet)" "dépôt déplacé : aucun conflit avec ses propres liens"

# CLAUDE.md en CRLF, sans fin de ligne, ou portant déjà l'import.
socle_cumul cumul-crlf
printf '# mes\r\nrègles\r\n' >"$tmp/cumul-crlf/home/.claude/CLAUDE.md"
installer_brut cumul-crlf --cumuler
installer_brut cumul-crlf
verdict 1 "$(grep -cF "$import_cumul" "$tmp/cumul-crlf/home/.claude/CLAUDE.md")" "CLAUDE.md CRLF : un seul import après deux passes"
verdict 0 "$(LC_ALL=C grep -vc "$(printf '\r')\$" "$tmp/cumul-crlf/home/.claude/CLAUDE.md")" "CLAUDE.md CRLF : aucune ligne en LF"
socle_cumul cumul-sans-eol
printf '# mes règles' >"$tmp/cumul-sans-eol/home/.claude/CLAUDE.md"
installer_brut cumul-sans-eol --cumuler
verdict "# mes règles||$import_cumul|" "$(rendu cumul-sans-eol)" "CLAUDE.md sans fin de ligne : import sur sa propre ligne"
socle_cumul cumul-deja
printf '%s\n# mes règles\n' "$import_cumul" >"$tmp/cumul-deja/home/.claude/CLAUDE.md"
installer_brut cumul-deja --cumuler
verdict "$import_cumul|# mes règles|" "$(rendu cumul-deja)" "CLAUDE.md portant déjà l'import : inchangé"

# --dry-run : rien d'écrit, à la première passe comme après ; conflits de nom listés.
socle_cumul cumul-sec
chez_moi cumul-sec
inventaire cumul-sec >"$tmp/cumul-sec/avant"
installer_brut cumul-sec --cumuler --dry-run; verdict 0 "$?" "cumul dry-run : sans erreur"
inventaire cumul-sec >"$tmp/cumul-sec/apres"
verdict identique "$(comparer "$tmp/cumul-sec/avant" "$tmp/cumul-sec/apres")" "cumul dry-run : rien d'écrit dans HOME"
verdict 4 "$(conflits cumul-sec | tr ',' '\n' | grep -cxE 'agents/dev\.md|agents/relecteur\.md|commands/pr\.md|skills/outil')" "cumul dry-run : conflits de nom listés"
verdict "(vide)" "$(hooks_path cumul-sec)" "cumul dry-run : config git globale intacte"
installer_brut cumul-sec --cumuler
mv "$tmp/cumul-sec/repo/agents/testeur.md" "$tmp/cumul-sec/"
inventaire cumul-sec >"$tmp/cumul-sec/avant"
installer_brut cumul-sec --dry-run; verdict 0 "$?" "cumul dry-run après installation : sans erreur"
inventaire cumul-sec >"$tmp/cumul-sec/apres"
verdict identique "$(comparer "$tmp/cumul-sec/avant" "$tmp/cumul-sec/apres")" "cumul dry-run après installation : rien d'écrit"

# Options exclusives : refus, rien d'écrit.
socle_cumul cumul-dossier
installer_brut cumul-dossier --cumuler --dossier "$tmp/cumul-dossier/ailleurs"
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--cumuler + --dossier : refus"
verdict "dossier .claude" "$(inventaire cumul-dossier)" "--cumuler + --dossier : ~/.claude vide"
verdict absent "$(existe "$tmp/cumul-dossier/ailleurs")" "--cumuler + --dossier : dossier non créé"
socle_cumul cumul-remplacer
installer_brut cumul-remplacer --cumuler --remplacer
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--cumuler + --remplacer : refus"
verdict "dossier .claude" "$(inventaire cumul-remplacer)" "--cumuler + --remplacer : ~/.claude vide"
verdict "(vide)" "$(hooks_path cumul-remplacer)" "--cumuler + --remplacer : config git globale intacte"

# Un dossier de ~/.claude déjà lié au dépôt : refus, rien d'écrit.
for d in agents commands skills; do
	socle_cumul "cumul-lie-$d"
	ln -s "$tmp/cumul-lie-$d/repo/$d" "$tmp/cumul-lie-$d/home/.claude/$d"
	inventaire "cumul-lie-$d" >"$tmp/cumul-lie-$d/avant"
	installer_brut "cumul-lie-$d" --cumuler
	verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--cumuler, $d lié au dépôt : refus"
	inventaire "cumul-lie-$d" >"$tmp/cumul-lie-$d/apres"
	verdict identique "$(comparer "$tmp/cumul-lie-$d/avant" "$tmp/cumul-lie-$d/apres")" "--cumuler, $d lié au dépôt : rien d'écrit"
done

# --remplacer après un cumul : la mémoire du cumul part, et la passe sans option reste en remplacement.
socle_cumul cumul-puis
chez_moi cumul-puis
ph="$tmp/cumul-puis/home/.claude"
installer_brut cumul-puis --cumuler
installer_brut cumul-puis --remplacer; verdict 0 "$?" "cumul puis --remplacer : sans erreur"
verdict lie "$(etat_lien cumul-puis agents agents)" "cumul puis --remplacer : agents lié en entier"
verdict absent "$(existe "$ph/claude-config.cumul/liens.json")" "cumul puis --remplacer : mémoire des liens retirée"
verdict present "$(existe "$ph/claude-config.cumul/reglages.json")" "cumul puis --remplacer : mémoire des réglages gardée"
verdict 1 "$(commandes cumul-puis PreToolUse | tr ',' '\n' | grep -c 'garde\.sh')" "cumul puis --remplacer : hook du dépôt non doublé"
installer_brut cumul-puis; verdict 0 "$?" "--remplacer puis sans option : sans erreur"
verdict lie "$(etat_lien cumul-puis agents agents)" "--remplacer puis sans option : reste en remplacement"
verdict absent "$(existe "$ph/claude-config.cumul/liens.json")" "--remplacer puis sans option : pas de retour en cumul"

# --dry-run liste les mêmes conflits que l'installation, réglages compris, sans rien écrire.
socle_cumul cumul-sec-reglages
chez_moi cumul-sec-reglages
inventaire cumul-sec-reglages >"$tmp/cumul-sec-reglages/avant"
installer_brut cumul-sec-reglages --cumuler --dry-run; verdict 0 "$?" "dry-run, réglages en conflit : sans erreur"
conflits_sec=$(conflits cumul-sec-reglages)
inventaire cumul-sec-reglages >"$tmp/cumul-sec-reglages/apres"
verdict identique "$(comparer "$tmp/cumul-sec-reglages/avant" "$tmp/cumul-sec-reglages/apres")" "dry-run, réglages en conflit : rien d'écrit"
verdict liste "$(echo "$conflits_sec" | tr ',' '\n' | grep -qxF 'settings.json : model' && echo liste || echo muet)" "dry-run, réglages en conflit : model listé"
installer_brut cumul-sec-reglages --cumuler
verdict "$(conflits cumul-sec-reglages)" "$conflits_sec" "dry-run : mêmes conflits que l'installation"

# Des liens de l'utilisateur vers le dépôt, sous ses propres noms : gardés d'une passe à l'autre.
socle_cumul cumul-liens
lh="$tmp/cumul-liens/home/.claude"
mkdir -p "$lh/agents" "$lh/skills" "$tmp/cumul-liens/repo/perso/mon-skill"
printf 'le mien\n' >"$tmp/cumul-liens/repo/perso/mon-skill/SKILL.md"
ln -s "$tmp/cumul-liens/repo/agents/dev.md" "$lh/agents/mon-dev.md"
ln -s "$tmp/cumul-liens/repo/perso/mon-skill" "$lh/skills/mon-skill"
for passe in 1re 2e; do
	installer_brut cumul-liens --cumuler; verdict 0 "$?" "liens de l'utilisateur, $passe passe : sans erreur"
	verdict lie "$(etat_lien cumul-liens agents/dev.md agents/mon-dev.md)" "liens de l'utilisateur, $passe passe : agent gardé"
	verdict lie "$(etat_lien cumul-liens perso/mon-skill skills/mon-skill)" "liens de l'utilisateur, $passe passe : skill gardé"
	verdict absent "$(etat_lien cumul-liens agents/dev.md agents/dev.md)" "liens de l'utilisateur, $passe passe : agent de même name non posé"
	verdict agents/dev.md "$(conflits cumul-liens)" "liens de l'utilisateur, $passe passe : seul conflit listé"
done

# Une passe arrêtée au milieu des liens, puis relancée : ses propres liens ne sont pas des conflits.
socle_cumul cumul-interrompu
ih="$tmp/cumul-interrompu/home/.claude"
mkdir "$ih/skills"
chmod 555 "$ih/skills"
installer_brut cumul-interrompu --cumuler
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "cumul interrompu : 1re passe en échec"
verdict lie "$(etat_lien cumul-interrompu agents/dev.md agents/dev.md)" "cumul interrompu : agents déjà liés"
chmod 755 "$ih/skills"
installer_brut cumul-interrompu --cumuler; verdict 0 "$?" "cumul interrompu : relance sans erreur"
verdict "(aucun)" "$(conflits cumul-interrompu)" "cumul interrompu : aucun conflit à la relance"
verdict lie "$(etat_lien cumul-interrompu agents/dev.md agents/dev.md)" "cumul interrompu : lien d'agent gardé"
verdict lie "$(etat_lien cumul-interrompu skills/outil skills/outil)" "cumul interrompu : lien de skill posé"

# Un hook que l'utilisateur et le dépôt ont tous deux : présent une fois, gardé quand le dépôt le retire.
socle_cumul cumul-hook-commun
bloc_commun='{"matcher": "Bash", "hooks": [{"type": "command", "command": "commun"}]}'
printf '{"hooks": {"PreToolUse": [%s]}}\n' "$bloc_commun" >"$tmp/cumul-hook-commun/home/.claude/settings.json"
printf '{"hooks": {"PreToolUse": [%s]}}\n' "$bloc_commun" >"$tmp/cumul-hook-commun/repo/settings.macos.json"
installer_brut cumul-hook-commun --cumuler
verdict commun "$(commandes cumul-hook-commun PreToolUse)" "hook commun, 1re passe : présent une fois"
installer_brut cumul-hook-commun
verdict commun "$(commandes cumul-hook-commun PreToolUse)" "hook commun, 2e passe : présent une fois"
printf '{"hooks": {"PreToolUse": []}}\n' >"$tmp/cumul-hook-commun/repo/settings.macos.json"
installer_brut cumul-hook-commun; verdict 0 "$?" "hook commun retiré du dépôt : sans erreur"
verdict commun "$(commandes cumul-hook-commun PreToolUse)" "hook commun retiré du dépôt : celui de l'utilisateur gardé"
installer_brut cumul-hook-commun
verdict commun "$(commandes cumul-hook-commun PreToolUse)" "hook commun retiré du dépôt, passe suivante : toujours gardé"

# Affiche combien de fois la commande $2 est câblée sur PreToolUse dans le montage $1.
nb_hook() { commandes "$1" PreToolUse | tr ',' '\n' | grep -cxF "$2"; }

# Des hooks que l'utilisateur a câblés lui-même vers un script du dépôt, en direct ou par un lien : gardés.
socle_cumul cumul-hook-cable
kh="$tmp/cumul-hook-cable/home/.claude"
printf 'pass\n' >"$tmp/cumul-hook-cable/repo/hooks/x.py"
mkdir "$kh/hooks"
ln -s "$tmp/cumul-hook-cable/repo/hooks/x.py" "$kh/hooks/x.py"
direct="python3 $tmp/cumul-hook-cable/repo/hooks/x.py"
par_lien="python3 $kh/hooks/x.py"
garde="$kh/claude-config.cumul/hooks/garde.sh"
cat >"$kh/settings.json" <<EOF
{"hooks": {"PreToolUse": [
   {"matcher": "Write", "hooks": [{"type": "command", "command": "$direct"}]},
   {"matcher": "Edit", "hooks": [{"type": "command", "command": "$par_lien"}]}]}}
EOF
for passe in 1re 2e; do
	installer_brut cumul-hook-cable --cumuler; verdict 0 "$?" "hook câblé vers le dépôt, $passe passe : sans erreur"
	verdict 1 "$(nb_hook cumul-hook-cable "$direct")" "hook câblé vers le dépôt, $passe passe : chemin direct gardé"
	verdict 1 "$(nb_hook cumul-hook-cable "$par_lien")" "hook câblé vers le dépôt, $passe passe : chemin par lien gardé"
	verdict 1 "$(nb_hook cumul-hook-cable "$garde")" "hook câblé vers le dépôt, $passe passe : hook du dépôt une fois"
done
printf '{"hooks": {"PreToolUse": []}}\n' >"$tmp/cumul-hook-cable/repo/settings.macos.json"
installer_brut cumul-hook-cable; verdict 0 "$?" "hook câblé, dépôt sans hook : sans erreur"
verdict 0 "$(nb_hook cumul-hook-cable "$garde")" "hook câblé, dépôt sans hook : celui du dépôt retiré"
verdict 1 "$(nb_hook cumul-hook-cable "$direct")" "hook câblé, dépôt sans hook : chemin direct gardé"
verdict 1 "$(nb_hook cumul-hook-cable "$par_lien")" "hook câblé, dépôt sans hook : chemin par lien gardé"

# --remplacer après un cumul : la sauvegarde porte les fichiers et liens de l'utilisateur, pas ceux du cumul.
socle_cumul cumul-sauvegarde
chez_moi cumul-sauvegarde
bh="$tmp/cumul-sauvegarde/home/.claude"
ln -s "$tmp/cumul-sauvegarde/repo/agents/dev.md" "$bh/agents/mon-dev.md"
(cd "$bh" && find agents commands skills ! -type d | LC_ALL=C sort) >"$tmp/cumul-sauvegarde/attendu"
installer_brut cumul-sauvegarde --cumuler
for f in agents/testeur.md commands/livrer.md skills/deleguer; do
	verdict lie "$(etat_lien cumul-sauvegarde "$f" "$f")" "cumul avant --remplacer : $f lié"
done
mv "$tmp/cumul-sauvegarde/repo/commands/livrer.md" "$tmp/cumul-sauvegarde/"
inventaire cumul-sauvegarde >"$tmp/cumul-sauvegarde/avant"
installer_brut cumul-sauvegarde --remplacer --dry-run; verdict 0 "$?" "cumul puis --remplacer --dry-run : sans erreur"
inventaire cumul-sauvegarde >"$tmp/cumul-sauvegarde/apres"
verdict identique "$(comparer "$tmp/cumul-sauvegarde/avant" "$tmp/cumul-sauvegarde/apres")" "cumul puis --remplacer --dry-run : rien d'écrit"
installer_brut cumul-sauvegarde --remplacer; verdict 0 "$?" "sauvegarde du cumul : --remplacer sans erreur"
bs=$(dirname "$(echo "$bh"/config-backup-*/agents)")
(cd "$bs" && find agents commands skills ! -type d | LC_ALL=C sort) >"$tmp/cumul-sauvegarde/obtenu"
en_trop=$(grep -vxFf "$tmp/cumul-sauvegarde/attendu" "$tmp/cumul-sauvegarde/obtenu" | paste -sd, -)
manquants=$(grep -vxFf "$tmp/cumul-sauvegarde/obtenu" "$tmp/cumul-sauvegarde/attendu" | paste -sd, -)
verdict "(aucun)" "${en_trop:-(aucun)}" "sauvegarde du cumul : aucun lien posé par le cumul"
verdict "(aucun)" "${manquants:-(aucun)}" "sauvegarde du cumul : tous les fichiers de l'utilisateur"
verdict oui "$([ "$(readlink "$bs/agents/mon-dev.md")" = "$tmp/cumul-sauvegarde/repo/agents/dev.md" ] && echo oui || echo non)" "sauvegarde du cumul : lien de l'utilisateur gardé"
verdict 'le mien' "$(cat "$bs/skills/perso/SKILL.md")" "sauvegarde du cumul : contenu de l'utilisateur intact"

# Des liens de l'utilisateur identiques à ceux que le cumul poserait : ils restent à lui, jusque dans la sauvegarde.
socle_cumul cumul-memes-liens
mh="$tmp/cumul-memes-liens/home/.claude"
mkdir "$mh/agents" "$mh/skills"
for f in agents/dev.md skills/outil; do ln -s "$tmp/cumul-memes-liens/repo/$f" "$mh/$f"; done
for passe in 1re 2e; do
	installer_brut cumul-memes-liens --cumuler; verdict 0 "$?" "liens identiques, $passe passe : sans erreur"
	verdict agents/dev.md,skills/outil "$(conflits cumul-memes-liens)" "liens identiques, $passe passe : listés en conflit, et eux seuls"
	for f in agents/dev.md skills/outil; do
		verdict lie "$(etat_lien cumul-memes-liens "$f" "$f")" "liens identiques, $passe passe : $f gardé"
		verdict absent "$(grep -qF "\"$f\"" "$mh/claude-config.cumul/liens.json" && echo present || echo absent)" "liens identiques, $passe passe : $f absent de liens.json"
	done
	verdict present "$(grep -qF '"agents/testeur.md"' "$mh/claude-config.cumul/liens.json" && echo present || echo absent)" "liens identiques, $passe passe : lien du cumul dans liens.json"
done
installer_brut cumul-memes-liens --remplacer; verdict 0 "$?" "liens identiques puis --remplacer : sans erreur"
ms=$(dirname "$(echo "$mh"/config-backup-*/agents)")
verdict agents/dev.md,skills/outil "$(cd "$ms" && find agents skills -type l | LC_ALL=C sort | paste -sd, -)" "liens identiques puis --remplacer : eux seuls dans la sauvegarde"

# Affiche la somme de contrôle de chaque fichier du dépôt du montage $1.
sommes_depot() { (cd "$tmp/$1/repo" && find . ! -type d -exec cksum {} + | LC_ALL=C sort); }

# --remplacer après un cumul, arrêté par un settings.json invalide, puis relancé sans option : reste en remplacement.
socle_cumul cumul-remplacer-interrompu
rh="$tmp/cumul-remplacer-interrompu/home/.claude"
installer_brut cumul-remplacer-interrompu --cumuler
sommes_depot cumul-remplacer-interrompu >"$tmp/cumul-remplacer-interrompu/depot-avant"
cp "$rh/settings.json" "$tmp/cumul-remplacer-interrompu/settings.valide"
printf '{ invalide\n' >"$rh/settings.json"
installer_brut cumul-remplacer-interrompu --remplacer
verdict refus "$([ "$?" -ne 0 ] && echo refus || echo accepte)" "--remplacer interrompu : passe en échec"
verdict lie "$(etat_lien cumul-remplacer-interrompu agents agents)" "--remplacer interrompu : agents déjà lié en entier"
verdict absent "$(existe "$rh/claude-config.cumul/liens.json")" "--remplacer interrompu : mémoire des liens déjà retirée"
cp "$tmp/cumul-remplacer-interrompu/settings.valide" "$rh/settings.json"
installer_brut cumul-remplacer-interrompu; verdict 0 "$?" "--remplacer interrompu, relance sans option : sans erreur"
for d in agents commands skills hooks; do
	verdict lie "$(etat_lien cumul-remplacer-interrompu "$d" "$d")" "--remplacer interrompu, relance sans option : $d lié en entier"
done
verdict absent "$(existe "$rh/claude-config.cumul/liens.json")" "--remplacer interrompu, relance sans option : pas de retour en cumul"
verdict absent "$(existe "$tmp/cumul-remplacer-interrompu/home/.claude-config")" "--remplacer interrompu, relance sans option : ~/.claude-config non créé"
sommes_depot cumul-remplacer-interrompu >"$tmp/cumul-remplacer-interrompu/depot-apres"
verdict identique "$(comparer "$tmp/cumul-remplacer-interrompu/depot-avant" "$tmp/cumul-remplacer-interrompu/depot-apres")" "--remplacer interrompu puis relancé : dépôt intact"

echo "$nb cas, $([ "$echec" -eq 0 ] && echo 'tous passent' || echo 'ECHEC')"
exit "$echec"
