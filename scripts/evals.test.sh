#!/bin/sh
# Cas de test du lanceur d'évals, scripts/evals.sh. Sortie 0 si tous passent.
#
# evals.sh tourne sur une copie, dans un faux dépôt jetable. claude et uname sont des bouchons :
# aucune session ne s'ouvre, aucun quota n'est pris. Le PATH ne contient que ces bouchons et les
# deux commandes dont evals.sh a besoin, donc jamais le vrai claude.

ici=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "${tmp:?}"' EXIT

depot="$tmp/depot avec espace"
appel="$tmp/appel"
mkdir -p "$tmp/bin" "$tmp/bin-claude" "$tmp/ailleurs" "$depot/scripts"
cp "$ici/evals.sh" "$depot/scripts/evals.sh"

# Pose un faux skill $1, avec un cas par argument suivant.
poser_skill() {
	nom="$1"
	shift
	mkdir -p "$depot/skills/$nom"
	for cas; do
		mkdir -p "$depot/evals/$nom-$cas"
		: >"$depot/evals/$nom-$cas/prompt.md"
	done
}

poser_skill cadrer-un-projet se-declenche se-tait
poser_skill systematic-debugging se-declenche se-tait
poser_skill deleguer
poser_skill cadrer-un-proj
: >"$depot/evals/systematic-debugging-se-declenche/case.yaml"

for outil in basename dirname; do
	printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "$outil")" >"$tmp/bin/$outil"
done
cat >"$tmp/bin/uname" <<'EOF'
#!/bin/sh
echo "${FAUX_SYSTEME:-Linux}"
EOF
cat >"$tmp/bin-claude/claude" <<'EOF'
#!/bin/sh
{
	printf 'dossier=%s\n' "$PWD"
	printf '[%s]' "$@"
	echo
} >"$APPEL"
exit "${CODE_CLAUDE:-0}"
EOF
chmod +x "$tmp/bin/basename" "$tmp/bin/dirname" "$tmp/bin/uname" "$tmp/bin-claude/claude"
APPEL="$appel"
export APPEL
unset FAUX_SYSTEME CODE_CLAUDE

echec=0
nb=0

# Affiche le verdict d'un cas, et l'écart s'il y en a un. $1 attendu · $2 obtenu · $3 libellé.
verdict() {
	nb=$((nb + 1))
	if [ "$2" = "$1" ]; then
		printf '  ok  %s\n' "$3"
	else
		printf 'ECHEC %s\n  attendu : %s\n  obtenu  : %s\n' "$3" "$1" "$2"
		echec=1
	fi
}

# Lance evals.sh avec les arguments donnés, sous le PATH $chemin. Pose $code, $tmp/sortie et $tmp/erreur.
lancer() {
	rm -f "$appel"
	PATH="$chemin" /bin/sh "$depot/scripts/evals.sh" "$@" >"$tmp/sortie" 2>"$tmp/erreur"
	code=$?
}

# Affiche les arguments reçus par claude, entre crochets, ou « pas lancé ».
arguments() {
	if [ -f "$appel" ]; then sed -n 2p "$appel"; else echo "pas lancé"; fi
}

# Vérifie que claude a reçu la ligne $1 et que la sortie est 0. $2 libellé.
attendre_appel() {
	verdict "0 $1" "$code $(arguments)" "$2"
}

# Vérifie un refus : sortie 2, claude pas lancé, $1 dans le message d'erreur, rien en sortie standard. $2 libellé.
attendre_refus() {
	verdict "2 pas lancé" "$code $(arguments)" "$2"
	if grep -qF -- "$1" "$tmp/erreur"; then message="$1"; else message=$(cat "$tmp/erreur"); fi
	verdict "$1" "$message" "$2 : le message"
	verdict "" "$(cat "$tmp/sortie")" "$2 : rien sur la sortie standard"
}

# Affiche les skills listés par le dernier refus, séparés par une espace.
skills_listes() {
	sed -n 's/^  //p' "$tmp/erreur" | tr '\n' ' ' | sed 's/ $//'
}

chemin="$tmp/bin-claude:$tmp/bin"
debut='[plugin][eval][.][--trust-plugin][--ablation][none][-j][4]'
avec_bash="$debut[--scaffold][--allow-tools][Edit][Write][Bash][--no-publish]"
sans_bash="$debut[--allow-tools][Edit][Write][--no-publish]"

cd "$depot" || exit 1

lancer
attendre_appel "$avec_bash" "sans argument : toute la suite"

lancer cadrer-un-projet
attendre_appel "$avec_bash[--case][cadrer-un-projet-*]" "un skill : ses seuls cas"

lancer cadrer-un-projet --runs 1
attendre_appel "$avec_bash[--case][cadrer-un-projet-*][--runs][1]" "un skill et une option"

lancer --runs 1
attendre_appel "$avec_bash[--runs][1]" "premier argument en - : option, pas skill"

lancer cadrer-un-projet --model "a  b" ""
attendre_appel "$avec_bash[--case][cadrer-un-projet-*][--model][a  b][]" "espaces et argument vide transmis tels quels"

lancer inconnu
attendre_refus "Aucune éval pour « inconnu »" "skill inconnu"
verdict "cadrer-un-projet systematic-debugging" "$(skills_listes)" "skill inconnu : liste des skills couverts"

lancer deleguer
attendre_refus "Aucune éval pour « deleguer »" "skill sans cas"

lancer cadrer
attendre_refus "Aucune éval pour « cadrer »" "début du nom d'un skill"

lancer cadrer-un-proj
attendre_refus "Aucune éval pour « cadrer-un-proj »" "skill sans cas, au nom tronqué d'un skill couvert"

lancer ""
attendre_refus "Aucune éval pour «  »" "nom vide"

for FAUX_SYSTEME in MINGW64_NT-10.0 MSYS_NT-10.0 CYGWIN_NT-10.0; do
	export FAUX_SYSTEME

	lancer
	attendre_refus "la suite complète demande Bash" "$FAUX_SYSTEME, suite"
	verdict "cadrer-un-projet" "$(skills_listes)" "$FAUX_SYSTEME, suite : liste des skills sans Bash"

	lancer --runs 1
	attendre_refus "la suite complète demande Bash" "$FAUX_SYSTEME, suite avec option"

	lancer systematic-debugging
	attendre_refus "systematic-debugging demande Bash" "$FAUX_SYSTEME, skill à case.yaml"

	lancer cadrer-un-projet --runs 1
	attendre_appel "$sans_bash[--case][cadrer-un-projet-*][--runs][1]" "$FAUX_SYSTEME, skill sans case.yaml : ni Bash ni --scaffold"
done
unset FAUX_SYSTEME

lancer systematic-debugging
attendre_appel "$avec_bash[--case][systematic-debugging-*]" "hors Windows, skill à case.yaml"

CODE_CLAUDE=7
export CODE_CLAUDE
lancer cadrer-un-projet
verdict 7 "$code" "code de sortie de claude rendu"
unset CODE_CLAUDE

cd "$tmp/ailleurs" || exit 1
lancer cadrer-un-projet
attendre_appel "$avec_bash[--case][cadrer-un-projet-*]" "lancé d'un autre dossier"
verdict "dossier=$depot" "$(sed -n 1p "$appel" 2>/dev/null)" "lancé d'un autre dossier : claude part de la racine du dépôt"

chemin="$tmp/bin"
lancer cadrer-un-projet
attendre_refus "claude est introuvable dans le PATH" "claude absent"

echo
if [ "$echec" = 0 ]; then echo "$nb cas conformes"; else echo "Des cas ne sont pas conformes, sur $nb"; fi
exit "$echec"
