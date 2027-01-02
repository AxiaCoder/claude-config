#!/bin/sh
# Lance les évals des skills (evals/) avec les options qu'elles demandent.
#
# Usage : sh scripts/evals.sh [skill] [options de claude plugin eval…]
#
#   sh scripts/evals.sh                             toute la suite
#   sh scripts/evals.sh cadrer-un-projet            les cas d'un seul skill
#   sh scripts/evals.sh cadrer-un-projet --runs 1   options transmises telles quelles
#
# Chaque lancement ouvre des sessions prises sur le quota du compte. Une option transmise
# l'emporte sur la même option posée ici, sauf --allow-tools, qui s'ajoute : pour retirer un outil,
# --disallow-tools. Un chemin relatif se lit depuis la racine du dépôt.
#
# Windows hors WSL n'a pas de bac à sable, donc pas de Bash : la suite complète et les skills
# dont un cas a un case.yaml y sont refusés.
#
# Sortie : celle de claude · 2 si rien n'a été lancé.

# Affiche le message $1 sur la sortie d'erreur et sort en 2.
refuser() {
	printf '%s\n' "$1" >&2
	exit 2
}

# Dit si le skill $1 a au moins un cas.
a_des_cas() {
	for cas in "evals/$1"-*/; do
		[ -d "$cas" ] && return 0
	done
	return 1
}

# Dit si un cas du skill $1 pose un script, et demande donc Bash.
demande_bash() {
	for fichier in "evals/$1"-*/case.yaml; do
		[ -f "$fichier" ] && return 0
	done
	return 1
}

# Liste les skills qui ont des cas, un par ligne. Avec « sans-bash » en $1, omet ceux qui demandent Bash.
lister_skills() {
	for dossier in skills/*/; do
		nom=$(basename "$dossier")
		a_des_cas "$nom" || continue
		[ "${1:-}" = sans-bash ] && demande_bash "$nom" && continue
		printf '  %s\n' "$nom"
	done
}

racine=$(CDPATH='' cd "$(dirname "$0")/.." && pwd -P) && cd "$racine" || refuser "Racine du dépôt introuvable."

skill=
case ${1-} in
-*) ;;
*)
	if [ $# -gt 0 ]; then
		skill=$1
		shift
		{ [ -n "$skill" ] && [ -d "skills/$skill" ] && a_des_cas "$skill"; } ||
			refuser "Aucune éval pour « $skill ». Skills couverts :
$(lister_skills)"
	fi
	;;
esac

bac_a_sable=oui
case $(uname -s) in
MINGW* | MSYS* | CYGWIN*) bac_a_sable=non ;;
esac

if [ "$bac_a_sable" = non ] && { [ -z "$skill" ] || demande_bash "$skill"; }; then
	refuser "Impossible sous Windows : ${skill:-la suite complète} demande Bash, que claude n'accorde que dans un bac à sable, absent de Windows.
Lancer depuis WSL, ou un de ces skills avec sh scripts/evals.sh <skill> :
$(lister_skills sans-bash)"
fi

command -v claude >/dev/null 2>&1 || refuser "claude est introuvable dans le PATH : installer Claude Code, ou l'ajouter au PATH."

# --allow-tools prend tous les mots qui le suivent : une option fixe doit le fermer.
[ -z "$skill" ] || set -- --case "$skill-*" "$@"
if [ "$bac_a_sable" = oui ]; then
	set -- --scaffold --allow-tools Edit Write Bash --no-publish "$@"
else
	set -- --allow-tools Edit Write --no-publish "$@"
fi
exec claude plugin eval . --trust-plugin --ablation none -j 4 "$@"
