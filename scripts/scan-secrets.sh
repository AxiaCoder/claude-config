#!/bin/sh
# Scan des secrets d'une plage de commits, lancé en CI par .github/workflows/scan-secrets.yml.
#
# Usage : sh scan-secrets.sh <dépôt> <base> <head>
#
# Examine chaque commit de base..head avec betterleaks ($BETTERLEAKS, sinon celui du PATH) :
# un secret ajouté puis retiré est trouvé. Un merge est examiné sur ce que sa résolution
# ajoute (--diff-merges=remerge) ; un merge à trois parents ou plus, que remerge saute,
# sur tout ce qui le distingue de son premier parent.
#
# Sortie : 0 rien trouvé · 1 secret trouvé · 2 scan impossible ou échoué.
# Le rapport donne fichier:ligne, la règle et le commit, jamais le secret. Il est aussi
# ajouté à $GITHUB_STEP_SUMMARY quand la variable existe.
#
# Les lignes exemptées par un commentaire d'exemption sont listées à part, sans bloquer.
#
# Les fichiers que git tient pour binaires sont listés en dernier, sans bloquer : betterleaks
# peut ne pas savoir les lire.
#
# Dans le rapport, le chemin d'un fichier en conflit de merge peut porter un préfixe « b/ ».
#
# Config, gabarit et liste d'empreintes ignorées sont ceux du garde local
# (git-hooks/_garde-secrets.*). Les fichiers de config, les .gitattributes et les
# variables GITLEAKS_* / BETTERLEAKS_* du dépôt examiné sont sans effet, comme les réglages
# d'affichage des diffs de la config git du runner.

for variable in $(env | grep -oE '^(GITLEAKS|BETTERLEAKS)_[A-Za-z0-9_]*='); do
	unset "${variable%=}"
done
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

# Affiche stdin et l'ajoute au résumé du job GitHub, s'il y en a un.
publier() {
	if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
		tee -a "$GITHUB_STEP_SUMMARY"
	else
		cat
	fi
}

# Annonce que le scan n'a pas pu se faire et sort en 2. $1 raison · $2 fichier de détail, facultatif.
echouer() {
	{
		echo "### ⛔ Scan des secrets impossible"
		echo
		echo "$1"
		if [ -n "${2:-}" ] && [ -s "$2" ]; then
			echo
			echo '```'
			cat "$2"
			echo '```'
		fi
		echo
		echo "Rien ne dit que ces commits sont propres : le job échoue."
	} | publier
	exit 2
}

[ $# -eq 3 ] || echouer "Usage : sh scan-secrets.sh <dépôt> <base> <head>"
depot=$1

config=$(cd "$(dirname "$0")/../git-hooks" 2>/dev/null && pwd -P) || echouer "Dossier git-hooks introuvable à côté de scripts."
for fichier in _garde-secrets.toml _garde-secrets.tmpl _garde-secrets.ignore; do
	[ -f "$config/$fichier" ] || echouer "Fichier de config absent : git-hooks/$fichier."
done

binaire=${BETTERLEAKS:-betterleaks}
command -v "$binaire" >/dev/null 2>&1 || echouer "betterleaks est absent ($binaire)."

dossier_git=$(git -C "$depot" rev-parse --absolute-git-dir 2>/dev/null) || echouer "Pas un dépôt git lisible : $depot."
[ "$(git -C "$depot" rev-parse --is-shallow-repository 2>/dev/null)" = false ] ||
	echouer "Clone superficiel : l'historique est incomplet. Cloner avec fetch-depth: 0."
base=$(git -C "$depot" rev-parse -q --verify "$2^{commit}" 2>/dev/null) || echouer "Commit de base introuvable : $2."
head=$(git -C "$depot" rev-parse -q --verify "$3^{commit}" 2>/dev/null) || echouer "Commit de tête introuvable : $3."
git -C "$depot" log -1 -s --diff-merges=remerge "$head" >/dev/null 2>&1 ||
	echouer "Ce git ne connaît pas --diff-merges=remerge (git ≥ 2.36 requis) : $(git version)."
nombre=$(git -C "$depot" rev-list --count "$base..$head" 2>/dev/null) || echouer "Historique illisible entre $2 et $3."
octopus=$(git -C "$depot" rev-list --count --min-parents=3 "$base..$head" 2>/dev/null) || echouer "Historique illisible entre $2 et $3."

tmp=$(mktemp -d) || echouer "Dossier temporaire impossible à créer."
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/vide" || echouer "Dossier temporaire impossible à créer."

GIT_DIR=$dossier_git
GIT_WORK_TREE=$tmp/vide
GIT_INDEX_FILE=$tmp/index-absent
GIT_ATTR_NOSYSTEM=1
export GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_ATTR_NOSYSTEM

plage=$base..$head
fusions_simples="--max-parents=2 --diff-merges=remerge"
fusions_octopus="--min-parents=3 --diff-merges=first-parent"
diff_lisible="--no-color --text --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/"

# Lance betterleaks sur les commits que désignent les options git log $1, options betterleaks
# en plus dans $2…, et ajoute les trouvailles au fichier $rapport. Rend 0 rien trouvé,
# 3 secret trouvé ; sort en 2 si l'analyse échoue.
analyser() {
	commits=$1
	shift
	"$binaire" git "$@" --validation=false --redact \
		--config="$config/_garde-secrets.toml" --gitleaks-ignore-path="$config/_garde-secrets.ignore" \
		--no-banner --no-color --log-level=error --exit-code=3 \
		--report-format=template --report-template="$config/_garde-secrets.tmpl" --report-path=- \
		--log-opts="$commits" "$tmp/vide" >"$tmp/morceau" 2>"$tmp/erreurs"
	code=$?
	[ ! -s "$tmp/erreurs" ] || echouer "L'analyse de betterleaks a signalé une erreur (code $code)." "$tmp/erreurs"
	case $code in
	0) [ ! -s "$tmp/morceau" ] || echouer "betterleaks sort en 0 avec un rapport non vide." "$tmp/morceau" ;;
	3) [ -s "$tmp/morceau" ] || echouer "betterleaks annonce un secret sans le situer." ;;
	*) echouer "L'analyse de betterleaks a échoué (code $code)." "$tmp/morceau" ;;
	esac
	cat "$tmp/morceau" >>"$rapport" || echouer "Rapport impossible à écrire."
	return "$code"
}

# Examine toute la plage et écrit les trouvailles dans le fichier $1, options betterleaks en
# plus dans $2…. Rend 0 rien trouvé, 3 secret trouvé ; sort en 2 si une analyse échoue.
passe() {
	rapport=$1
	shift
	: >"$rapport"
	resultat=0
	analyser "$fusions_simples $diff_lisible $plage" "$@" || resultat=3
	if [ "$octopus" -gt 0 ]; then
		analyser "$fusions_octopus $diff_lisible $plage" "$@" || resultat=3
	fi
	return "$resultat"
}

# Ajoute à $tmp/binaires les fichiers que git tient pour binaires dans les commits que
# désignent les options git log $@ : chemin et commit, un par ligne. Sort en 2 si git échoue.
lister_binaires() {
	git -c core.attributesFile= -c core.quotePath=false log --numstat --no-renames --diff-filter=d \
		--no-color --no-ext-diff --no-textconv --format='commit %H' "$@" >"$tmp/numstat" 2>"$tmp/erreurs" ||
		echouer "Liste des fichiers binaires impossible à établir." "$tmp/erreurs"
	awk '
		/^commit / { commit = substr($2, 1, 7) }
		/^-\t-\t/ { print "    " substr($0, 5) "  commit " commit }
	' "$tmp/numstat" >>"$tmp/binaires" || echouer "Liste des fichiers binaires impossible à établir."
}

passe "$tmp/trouvailles"
verdict=$?
passe "$tmp/toutes" --ignore-gitleaks-allow
grep -Fxv -f "$tmp/trouvailles" "$tmp/toutes" >"$tmp/exemptees"
[ $? -le 1 ] || echouer "Comparaison des deux passes impossible."

: >"$tmp/binaires"
lister_binaires $fusions_simples "$plage"
[ "$octopus" -eq 0 ] || lister_binaires $fusions_octopus "$plage"

{
	if [ "$verdict" = 3 ]; then
		echo "### ⛔ Secret détecté dans les commits de la PR"
		echo
		echo '```'
		cat "$tmp/trouvailles"
		echo '```'
		echo
		echo "Le secret est déjà sur GitHub : le considérer comme compromis."
		echo
		echo "1. Le révoquer d'abord, chez le service qui l'a émis."
		echo "2. Réécrire ensuite l'historique de la branche (git rebase -i), puis la repousser."
		echo
		echo "Un commit correctif ne suffit pas : chaque commit de la PR est examiné."
	else
		echo "### ✅ Aucun secret détecté ($nombre commit(s) examiné(s))"
	fi
	if [ -s "$tmp/exemptees" ]; then
		echo
		echo "⚠️ Lignes exemptées par un commentaire d'exemption, à vérifier en review (non bloquant) :"
		echo
		echo '```'
		cat "$tmp/exemptees"
		echo '```'
	fi
	if [ -s "$tmp/binaires" ]; then
		echo
		echo "⚠️ Fichiers binaires, à vérifier en review (non bloquant) : betterleaks peut ne pas savoir les lire (archive, image, texte UTF-16)."
		echo
		echo '```'
		cat "$tmp/binaires"
		echo '```'
	fi
} | publier

[ "$verdict" = 0 ] || exit 1
