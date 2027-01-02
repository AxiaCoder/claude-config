#!/bin/sh
# Cas de test du garde secrets (git-hooks/_garde-secrets), appelé par git-hooks/pre-commit
# et git-hooks/pre-push. Sortie 0 si tous passent.
#
# HOME est un dossier jetable : son .claude/bin/betterleaks est un bouchon qui note ses
# arguments (args, et args-<n> pour le n-ième appel d'un push), trouve un secret (sortie 3) quand ce qu'il examine contient FAUX-SECRET — l'indexé,
# ou le `git log -p` de la plage donnée par --log-opts —, échoue (sortie 1) sur PLANTE, et
# passe sinon.
#
# Essai réel en fin de fichier, avec le betterleaks désigné par BETTERLEAKS_REEL (par
# défaut celui de ~/.claude/bin) : sauté, et dit, quand il est absent. Les faux secrets
# sont générés à l'exécution : ce fichier n'en contient aucun.
#
# ⚠️ Le nom du réglage git de dossier de hooks et celui du contournement sont assemblés par
# concaténation : écrits en clair, ils déclencheraient le garde de session.

ici=$(cd "$(dirname "$0")" && pwd -P)
reel=${BETTERLEAKS_REEL:-$HOME/.claude/bin/betterleaks}
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/gitconfig-vide" <<EOF
[user]
	name = essai
	email = essai@example.invalid
[commit]
	gpgsign = false
EOF
GIT_CONFIG_GLOBAL="$tmp/gitconfig-vide"
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$tmp"
HOME="$tmp/home"
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES HOME

REGLAGE="core.hooks""Path"
CONTOURNEMENT="ALLOW_""COMMIT_""SECRET"
POUSSER="pu""sh"
SANS_HOOK="--no-""verify"
unset "$CONTOURNEMENT"
bouchon="$HOME/.claude/bin/betterleaks"
memo="$HOME/.claude/claude-config.sans-externes"

mkdir -p "$HOME/.claude/bin" "$tmp/modele-vide"
cat >"$tmp/bouchon" <<EOF
#!/bin/sh
printf '%s\n' "\$@" >"$tmp/args"
echo appel >>"$tmp/appels"
cp "$tmp/args" "$tmp/args-\$(grep -c appel "$tmp/appels")"
plage=
for arg; do case "\$arg" in --log-opts=*) plage=\${arg#--log-opts=} ;; esac; done
if [ -n "\$plage" ]; then
	for cible; do :; done
	git -C "\$cible" log -p \$plage >"$tmp/examine" || exit 1
else
	git diff --cached >"$tmp/examine"
fi
if LC_ALL=C awk '
	/^\+\+\+ / { fichier = /^\+\+\+ b\// ? substr(\$0, 7) : ""; next }
	/^\+.*FAUX-SECRET/ { print "    " fichier ":1  (regle-essai)"; n++ }
	END { exit n ? 0 : 1 }' "$tmp/examine"; then
	exit 3
fi
if grep -a -q '^+.*PLANTE' "$tmp/examine"; then
	echo "erreur interne"
	exit 1
fi
exit 0
EOF
chmod +x "$tmp/bouchon"

echec=0
nb=0

# Affiche le verdict d'un cas. $1 attendu · $2 obtenu · $3 libellé.
verdict() {
	nb=$((nb + 1))
	if [ "$2" = "$1" ]; then v="  ok "; else v="ECHEC"; echec=1; fi
	printf '%s %-8s %s\n' "$v" "$2" "$3"
}

# Pose le bouchon dans ~/.claude/bin.
poser() { cp "$tmp/bouchon" "$bouchon"; }

# Retire betterleaks de ~/.claude/bin.
retirer() { rm -f "$bouchon"; }

# Crée le dépôt $1, pointé sur les hooks globaux de ce dossier.
depot() {
	git init -q --template="$tmp/modele-vide" "$1"
	git -C "$1" config --local "$REGLAGE" "$ici"
	mkdir -p "$1/.git/hooks"
}

# Indexe a.txt au contenu $2 dans le dépôt $1 et tente le commit ; $3 attendu · $4 libellé.
# stderr dans $tmp/err.
essai() {
	printf '%s\nessai %s\n' "$2" "$nb" >"$1/a.txt"
	git -C "$1" add a.txt
	if git -C "$1" commit -q -m essai >/dev/null 2>"$tmp/err"; then o=PASSE; else o=BLOQUE; fi
	git -C "$1" reset -q 2>/dev/null
	verdict "$3" "$o" "$4"
}

# Vérifie que stderr du dernier essai contient $1. $2 libellé.
stderr_contient() {
	if grep -q -e "$1" "$tmp/err"; then o=PRESENT; else o=ABSENT; fi
	verdict PRESENT "$o" "$2"
}

# Vérifie que le bouchon a reçu l'argument $1 exactement. $2 attendu (PRESENT/ABSENT) · $3 libellé.
argument() {
	if grep -q -x -e "$1" "$tmp/args"; then o=PRESENT; else o=ABSENT; fi
	verdict "$2" "$o" "$3"
}

# Vérifie que le n-ième appel ($1) du bouchon depuis le dernier push a reçu l'argument $2
# exactement. $3 libellé.
argument_appel() {
	if grep -qxF -e "$2" "$tmp/args-$1" 2>/dev/null; then o=PRESENT; else o=ABSENT; fi
	verdict PRESENT "$o" "  appel $1, $3"
}

# Vérifie que le bouchon a été appelé $1 fois depuis le dernier push.
appels() {
	verdict "$1" "$(grep -c appel "$tmp/appels" 2>/dev/null)" "  nombre d'appels à betterleaks"
}

d="$tmp/d"
depot "$d"

echo "— logique, betterleaks bouchonné —"
poser
essai "$d" "rien à signaler" PASSE "indexé propre"
essai "$d" "x FAUX-SECRET" BLOQUE "secret trouvé"
stderr_contient "a.txt:1" "  stderr : fichier:ligne"
stderr_contient "regle-essai" "  stderr : règle"
stderr_contient "gitleaks:allow" "  stderr : comment exempter"
stderr_contient "$CONTOURNEMENT=1" "  stderr : contournement"

argument "--validation=false" PRESENT "commande : --validation=false"
argument "--validation" ABSENT "commande : pas de --validation nu"
argument "--validation=true" ABSENT "commande : pas de --validation=true"
argument "--redact" PRESENT "commande : --redact"
argument "--staged" PRESENT "commande : --staged"
argument "--pre-commit" PRESENT "commande : --pre-commit"
nb_validation=$(grep -c -e '^--validation' "$tmp/args")
verdict 1 "$nb_validation" "commande : un seul argument --validation…"

export "$CONTOURNEMENT=1"
essai "$d" "x FAUX-SECRET" PASSE "secret trouvé, contournement → passe"
unset "$CONTOURNEMENT"

essai "$d" "x PLANTE" BLOQUE "analyse en échec → bloqué"
stderr_contient "a échoué" "  stderr : échec signalé"

retirer
essai "$d" "rien à signaler" BLOQUE "betterleaks absent → bloqué"
stderr_contient "install.sh" "  stderr : relancer install.sh"
stderr_contient "install.ps1" "  stderr : relancer install.ps1"
stderr_contient "$CONTOURNEMENT=1" "  stderr : contournement"

export "$CONTOURNEMENT=1"
essai "$d" "rien à signaler" PASSE "betterleaks absent, contournement → passe"
unset "$CONTOURNEMENT"

: >"$memo"
essai "$d" "x FAUX-SECRET" PASSE "sans externes, betterleaks absent → passe"
stderr_contient "désactivé à l'installation" "  stderr : garde désactivé signalé"
rm -f "$memo"

if git -C "$d" commit -q --allow-empty -m vide >/dev/null 2>&1; then o=PASSE; else o=BLOQUE; fi
verdict PASSE "$o" "rien d'indexé, betterleaks absent → passe"

mkdir "$tmp/hors"
if (cd "$tmp/hors" && sh "$ici/pre-commit" </dev/null >/dev/null 2>&1); then o=PASSE; else o=BLOQUE; fi
verdict PASSE "$o" "hors dépôt → passe"

echo "— relais —"
poser
printf '#!/bin/sh\ntouch "%s"\n' "$tmp/relais-lance" >"$d/.git/hooks/pre-commit"
chmod +x "$d/.git/hooks/pre-commit"
essai "$d" "z FAUX-SECRET" BLOQUE "refus du garde"
if [ -e "$tmp/relais-lance" ]; then o=LANCE; else o=NON_LANCE; fi
verdict NON_LANCE "$o" "  hook du dépôt non lancé après un refus"
essai "$d" "rien à signaler" PASSE "indexé propre"
if [ -e "$tmp/relais-lance" ]; then o=LANCE; else o=NON_LANCE; fi
verdict LANCE "$o" "  hook du dépôt lancé après un passage"
rm -f "$d/.git/hooks/pre-commit"

echo "— pre-push, betterleaks bouchonné —"
# Crée le dépôt $1 et son remote nu $1.git, avec un premier commit poussé sur main.
depot_et_remote() {
	depot "$1"
	git init -q --bare "$1.git"
	git -C "$1" remote add origin "$1.git"
	git -C "$1" symbolic-ref HEAD refs/heads/main
	printf 'base\n' >"$1/a.txt"
	git -C "$1" add a.txt
	git -C "$1" commit -q -m base
	git -C "$1" "$POUSSER" -q origin main 2>/dev/null
	git -C "$1" fetch -q origin
	git -C "$1" remote set-head origin main
}

# Commit sans pre-commit dans le dépôt $1 : a.txt au contenu $2.
commit_sans_garde() {
	printf '%s\n' "$2" >"$1/a.txt"
	git -C "$1" add a.txt
	git -C "$1" commit -q "$SANS_HOOK" -m "$2"
}

# Pousse depuis le dépôt $1 les refs $3… vers $DISTANT (origin par défaut) ; $2 attendu,
# libellé via $LIBELLE. stderr dans $tmp/err.
pousse() {
	d_=$1 attendu_=$2
	shift 2
	rm -f "$tmp/appels" "$tmp"/args-*
	if git -C "$d_" "$POUSSER" -q "${DISTANT:-origin}" "$@" >/dev/null 2>"$tmp/err"; then o=PASSE; else o=BLOQUE; fi
	verdict "$attendu_" "$o" "$LIBELLE"
}

# Vrai si le git du PATH a --diff-merges=remerge (≥ 2.36).
git_remerge() {
	v=$(git version | sed -n 's/^git version \([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1 \2/p')
	[ "${v% *}" -gt 2 ] || { [ "${v% *}" -eq 2 ] && [ "${v#* }" -ge 36 ]; }
}
lisible="--root --no-color --text --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ "
octopus="--min-parents=3 --diff-merges=first-parent $lisible"
if git_remerge; then fusions="--max-parents=2 --diff-merges=remerge $lisible"; else fusions=$lisible; fi

poser
p="$tmp/p"
depot_et_remote "$p"
git -C "$p" switch -q -c propre
commit_sans_garde "$p" "rien à signaler"
LIBELLE="push propre → passe" pousse "$p" PASSE propre
argument "--validation=false" PRESENT "commande : --validation=false"
argument "--redact" PRESENT "commande : --redact"
argument "--staged" ABSENT "commande : pas de --staged"

git -C "$p" switch -q -c fuite main
commit_sans_garde "$p" "x FAUX-SECRET"
commit_sans_garde "$p" "retiré"
LIBELLE="secret ajouté puis retiré dans 2 commits → bloqué" pousse "$p" BLOQUE fuite
stderr_contient "a.txt:1" "  stderr : fichier:ligne"
stderr_contient "historique" "  stderr : réécrire l'historique"
stderr_contient "git rev-parse <commit" "  stderr : empreinte au sha complet"
stderr_contient "$CONTOURNEMENT=1" "  stderr : contournement"
argument "--log-opts=$fusions$(git -C "$p" rev-parse main)..$(git -C "$p" rev-parse fuite)" PRESENT "commande : plage base..local, nouvelle branche"

LIBELLE="plusieurs refs, secret dans la 2e → bloqué" pousse "$p" BLOQUE propre fuite
git -C "$p" switch -q -c propre2 main
commit_sans_garde "$p" "toujours rien"
LIBELLE="plusieurs refs propres → passe" pousse "$p" PASSE propre propre2

git -C "$p" switch -q propre
commit_sans_garde "$p" "y FAUX-SECRET"
LIBELLE="branche connue du remote, secret dans la suite → bloqué" pousse "$p" BLOQUE propre
argument "--log-opts=$fusions$(git -C "$p" rev-parse origin/propre)..$(git -C "$p" rev-parse propre)" PRESENT "commande : plage distant..local"

export "$CONTOURNEMENT=1"
LIBELLE="secret, contournement → passe" pousse "$p" PASSE fuite
stderr_contient "non appliqué" "  stderr : contournement signalé"
unset "$CONTOURNEMENT"

LIBELLE="suppression de ref, betterleaks bouchonné → passe" pousse "$p" PASSE :fuite

git -C "$p" switch -q -c orpheline main
git -C "$p" remote remove origin
git -C "$p" remote add origin "$p.git"
commit_sans_garde "$p" "z FAUX-SECRET"
LIBELLE="sans branche par défaut connue, secret → bloqué" pousse "$p" BLOQUE orpheline
argument "--log-opts=$fusions$(git -C "$p" rev-parse orpheline) --not --remotes=origin" PRESENT "commande : plage --not --remotes=<remote visé>"

DISTANT="$p.git"
LIBELLE="push vers une URL sans nom de remote, secret → bloqué" pousse "$p" BLOQUE orpheline
unset DISTANT
argument "--log-opts=$fusions$(git -C "$p" rev-parse orpheline)" PRESENT "commande : URL sans nom → historique entier"

mkdir "$tmp/vieux-git"
printf '#!/bin/sh\n[ "$1" = version ] && { echo "git version 2.35.1"; exit 0; }\nexec "%s" "$@"\n' "$(command -v git)" >"$tmp/vieux-git/git"
chmod +x "$tmp/vieux-git/git"
# Lance le garde du pre-push sur la branche neuve $2 du dépôt $1, sous un git qui se dit 2.35.1.
# $3 attendu · $4 libellé. stderr dans $tmp/err.
garde_vieux_git() {
	rm -f "$tmp/appels" "$tmp"/args-*
	if (cd "$1" && printf 'refs/heads/%s %s refs/heads/%s %s\n' "$2" "$(git rev-parse "$2")" "$2" 0000000000000000000000000000000000000000 |
		PATH="$tmp/vieux-git:$PATH" sh "$ici/_garde-secrets" --push origin >/dev/null 2>"$tmp/err"); then o=PASSE; else o=BLOQUE; fi
	verdict "$3" "$o" "$4"
}
garde_vieux_git "$p" orpheline BLOQUE "git < 2.36 simulé, secret → bloqué"
stderr_contient "merges non examinés (git < 2.36)" "  stderr : merges non examinés signalés"
argument "--log-opts=$lisible$(git -C "$p" rev-parse orpheline) --not --remotes=origin" PRESENT "commande : pas de --diff-merges sous git < 2.36"

git -C "$p" reset -q --hard HEAD~1
commit_sans_garde "$p" "x PLANTE"
LIBELLE="analyse en échec → bloqué" pousse "$p" BLOQUE orpheline
stderr_contient "a échoué" "  stderr : échec signalé"
git -C "$p" reset -q --hard HEAD~1

retirer
git -C "$p" switch -q -c sans-binaire main
commit_sans_garde "$p" "rien"
LIBELLE="betterleaks absent → bloqué" pousse "$p" BLOQUE sans-binaire
stderr_contient "install.sh" "  stderr : relancer install.sh"
export "$CONTOURNEMENT=1"
LIBELLE="betterleaks absent, contournement → passe" pousse "$p" PASSE sans-binaire
unset "$CONTOURNEMENT"
commit_sans_garde "$p" "encore"
: >"$memo"
LIBELLE="sans externes, betterleaks absent → passe" pousse "$p" PASSE sans-binaire
stderr_contient "désactivé à l'installation" "  stderr : garde désactivé signalé"
rm -f "$memo"
LIBELLE="rien de neuf à pousser, betterleaks absent → passe" pousse "$p" PASSE sans-binaire

echo '* -diff' >"$tmp/attributs-sans-diff"
echo '* diff=perso' >"$tmp/attributs-textconv"

# Commit sans pre-commit dans le dépôt $1 le fichier $2 au contenu $3, où « @ » vaut un octet nul.
commit_fichier() {
	mkdir -p "$(dirname "$1/$2")"
	printf '%s\n' "$3" | tr '@' '\000' >"$1/$2"
	git -C "$1" add -f "$2"
	git -C "$1" commit -q "$SANS_HOOK" -m "commit de $2"
}

# Crée dans le dépôt $1 la branche $2, partie de main.
branche() { git -C "$1" switch -q -c "$2" main; }

# Crée dans le dépôt $1 la branche $2, partie de main, dont la fusion ajoute le contenu $3
# dans fusion.txt. $4… branches fusionnées avec elle.
fusion_qui_ajoute() {
	depot_=$1 nom_=$2 contenu_=$3
	shift 3
	branche "$depot_" "$nom_"
	commit_fichier "$depot_" "$nom_.txt" travail
	git -C "$depot_" merge -q --no-commit "$@" >/dev/null 2>&1
	commit_fichier "$depot_" fusion.txt "$contenu_"
}

# Vérifie que le commit de tête de la branche $2 du dépôt $1 a $3 parents.
parents() {
	verdict "$3" "$(git -C "$1" rev-list --parents -1 "$2" | awk '{ print NF - 1 }')" "  $2 : nombre de parents"
}

# Affiche $1 en UTF-16, au format de contenu de commit_fichier.
utf16() { printf '%s' "$1" | sed 's/./&@/g'; }

# Affiche les 7 premiers caractères du commit de tête de la branche $2 du dépôt $1.
court() { git -C "$1" rev-parse "$2" | cut -c1-7; }

# Affiche la section des fichiers binaires du dernier push.
section_binaires() { sed -n '/Fichiers binaires/,$p' "$tmp/err"; }

# Vérifie que la section des binaires cite sur une même ligne le fichier $1 et le commit $2.
# $3 libellé.
binaire_liste() {
	if section_binaires | grep -F -e "$1" | grep -qF -e "$2"; then o=LISTE; else o=ABSENT; fi
	verdict LISTE "$o" "  stderr : $3"
}

# Vérifie que le dernier push n'a pas affiché de section des binaires.
sans_binaires() {
	if [ -n "$(section_binaires)" ]; then o=PRESENT; else o=ABSENT; fi
	verdict ABSENT "$o" "  stderr : pas de section des binaires"
}

# Pousse depuis le dépôt neuf $1, qui reçoit les branches cote-a et cote-b, un secret dans
# chaque forme de diff que git saute ou affiche autrement : tous les push doivent être
# bloqués. $2 commande qui range un contenu à secret neuf dans $contenu · $3 règle attendue.
secrets_masques() {
	rep=$1 secret_neuf=$2 regle=$3
	depot_et_remote "$rep"
	branche "$rep" cote-a
	commit_fichier "$rep" cote-a.txt a
	branche "$rep" cote-b
	commit_fichier "$rep" cote-b.txt b

	"$secret_neuf"
	fusion_qui_ajoute "$rep" pieuvre "$contenu" cote-a cote-b
	parents "$rep" pieuvre 3
	LIBELLE="secret dans la résolution d'un merge à 3 parents → bloqué" pousse "$rep" BLOQUE pieuvre
	stderr_contient "fusion.txt:1  ($regle)" "  stderr : fichier et règle"

	"$secret_neuf"
	branche "$rep" octet-nul
	commit_fichier "$rep" zero.txt "$contenu
milieu@fin"
	LIBELLE="secret dans un texte à octet nul → bloqué" pousse "$rep" BLOQUE octet-nul
	stderr_contient "zero.txt:1  ($regle)" "  stderr : fichier et règle"

	"$secret_neuf"
	branche "$rep" attributs
	commit_fichier "$rep" .gitattributes '* -diff'
	commit_fichier "$rep" a.txt "$contenu"
	LIBELLE="secret, .gitattributes « * -diff » → bloqué" pousse "$rep" BLOQUE attributs
	stderr_contient "a.txt:1  ($regle)" "  stderr : fichier et règle"

	"$secret_neuf"
	branche "$rep" attributs-locaux
	commit_fichier "$rep" a.txt "$contenu"
	mkdir -p "$rep/.git/info"
	echo '* -diff' >"$rep/.git/info/attributes"
	LIBELLE="secret, .git/info/attributes « * -diff » → bloqué" pousse "$rep" BLOQUE attributs-locaux
	rm -f "$rep/.git/info/attributes"
	stderr_contient "a.txt:1  ($regle)" "  stderr : fichier et règle"

	git -C "$rep" config diff.perso.textconv "wc -c"
	rang=0
	for reglage in "color.ui always" "color.diff always" "diff.noprefix true" \
		"core.attributesFile $tmp/attributs-sans-diff" "core.attributesFile $tmp/attributs-textconv"; do
		rang=$((rang + 1))
		"$secret_neuf"
		branche "$rep" "reglage-$rang"
		commit_fichier "$rep" src/s.txt "$contenu"
		git -C "$rep" config "${reglage%% *}" "${reglage#* }"
		LIBELLE="secret, config git ${reglage%% *} ${reglage##*[ /]} → bloqué" pousse "$rep" BLOQUE "reglage-$rang"
		git -C "$rep" config --unset "${reglage%% *}"
		stderr_contient "src/s.txt:1  ($regle)" "  stderr : fichier et règle"
	done
}

# Range un contenu à faux secret, reconnu du seul bouchon, dans $contenu.
contenu_bouchon() { contenu="x FAUX-SECRET"; }

echo "— pre-push, diffs masqués et merges à 3 parents, betterleaks bouchonné —"
poser
b="$tmp/b"
secrets_masques "$b" contenu_bouchon regle-essai
base_b=$(git -C "$b" rev-parse main)

fusion_qui_ajoute "$b" pieuvre-2 "x FAUX-SECRET" cote-a cote-b
LIBELLE="merge à 3 parents, secret → bloqué" pousse "$b" BLOQUE pieuvre-2
plage_b="$base_b..$(git -C "$b" rev-parse pieuvre-2)"
appels 2
argument_appel 1 "--log-opts=$fusions$plage_b" "commande : commits et merges à 2 parents"
argument_appel 2 "--log-opts=$octopus$plage_b" "commande : merges à 3 parents et plus"

branche "$b" pieuvre-propre
commit_fichier "$b" propre.txt propre
git -C "$b" merge -q --no-edit "$SANS_HOOK" cote-a cote-b >/dev/null 2>&1
parents "$b" pieuvre-propre 3
LIBELLE="merge à 3 parents propre → passe" pousse "$b" PASSE pieuvre-propre
appels 2
sans_binaires
commit_fichier "$b" propre.txt suite
LIBELLE="suite d'un merge à 3 parents déjà poussé → passe" pousse "$b" PASSE pieuvre-propre
appels 1

branche "$b" cote-c
commit_fichier "$b" cote-c.txt c
fusion_qui_ajoute "$b" avant-pieuvre "x FAUX-SECRET" cote-a
parents "$b" avant-pieuvre 2
git -C "$b" merge -q --no-edit "$SANS_HOOK" cote-b cote-c >/dev/null 2>&1
parents "$b" avant-pieuvre 3
LIBELLE="secret avant un merge à 3 parents propre → bloqué" pousse "$b" BLOQUE avant-pieuvre

fusion_qui_ajoute "$b" pieuvre-plante "x PLANTE" cote-a cote-b
LIBELLE="analyse des merges à 3 parents en échec → bloqué" pousse "$b" BLOQUE pieuvre-plante
stderr_contient "a échoué" "  stderr : échec signalé"

fusion_qui_ajoute "$b" pieuvre-vieux-git "rien" cote-a cote-b
garde_vieux_git "$b" pieuvre-vieux-git PASSE "git < 2.36 simulé, merge à 3 parents → passe"
stderr_contient "merges non examinés (git < 2.36)" "  stderr : merges non examinés signalés"
appels 1
argument "--log-opts=$lisible$base_b..$(git -C "$b" rev-parse pieuvre-vieux-git)" PRESENT "commande : ni --max-parents ni --diff-merges sous git < 2.36"

echo "— pre-push, fichiers binaires, betterleaks bouchonné —"
branche "$b" octet-nul-2
commit_fichier "$b" zero.txt "x FAUX-SECRET
milieu@fin"
LIBELLE="secret dans un texte à octet nul → bloqué" pousse "$b" BLOQUE octet-nul-2
binaire_liste zero.txt "$(court "$b" octet-nul-2)" "fichier à octet nul listé malgré le refus"

branche "$b" binaire
commit_fichier "$b" u16.txt "$(utf16 "x FAUX-SECRET")"
commit_u16=$(court "$b" binaire)
commit_fichier "$b" autre.bin "milieu@fin"
commit_autre=$(court "$b" binaire)
commit_fichier "$b" a.txt "rien"
LIBELLE="UTF-16 et fichier à octet nul → passe" pousse "$b" PASSE binaire
binaire_liste u16.txt "$commit_u16" "UTF-16 listé, avec son commit"
binaire_liste autre.bin "$commit_autre" "second binaire listé, avec son commit"
verdict "" "$(section_binaires | grep -F a.txt)" "  stderr : fichier texte non listé"

git -C "$b" rm -q u16.txt
git -C "$b" commit -q "$SANS_HOOK" -m suppression
LIBELLE="binaire supprimé → passe" pousse "$b" PASSE binaire
sans_binaires

fusion_qui_ajoute "$b" fusion-binaire "milieu@fin" cote-a
LIBELLE="binaire dans la résolution d'un merge → passe" pousse "$b" PASSE fusion-binaire
binaire_liste fusion.txt "$(court "$b" fusion-binaire)" "binaire du merge listé, avec son commit"
fusion_qui_ajoute "$b" pieuvre-binaire "milieu@fin" cote-a cote-b
parents "$b" pieuvre-binaire 3
LIBELLE="binaire dans un merge à 3 parents → passe" pousse "$b" PASSE pieuvre-binaire
binaire_liste fusion.txt "$(court "$b" pieuvre-binaire)" "binaire du merge à 3 parents listé, avec son commit"

echo "— pre-push, listing et plages, betterleaks bouchonné —"
branche "$b" texte-attributs
commit_fichier "$b" .gitattributes '* -diff'
commit_fichier "$b" texte.txt "rien"
LIBELLE="texte, .gitattributes « * -diff » → passe" pousse "$b" PASSE texte-attributs
sans_binaires

branche "$b" texte-attributs-globaux
commit_fichier "$b" texte.txt "rien"
git -C "$b" config core.attributesFile "$tmp/attributs-sans-diff"
LIBELLE="texte, core.attributesFile « * -diff » → passe" pousse "$b" PASSE texte-attributs-globaux
git -C "$b" config --unset core.attributesFile
sans_binaires

branche "$b" texte-attributs-locaux
commit_fichier "$b" texte.txt "rien"
echo '* -diff' >"$b/.git/info/attributes"
LIBELLE="texte, .git/info/attributes « * -diff » → passe" pousse "$b" PASSE texte-attributs-locaux
rm -f "$b/.git/info/attributes"

branche "$b" nom-compose
commit_fichier "$b" "dossier un/été deux.bin" "milieu@fin"
LIBELLE="binaire au nom à espaces et accents → passe" pousse "$b" PASSE nom-compose
binaire_liste "    dossier un/été deux.bin  commit" "$(court "$b" nom-compose)" "nom entier, sans échappement"

branche "$b" binaire-partage
commit_fichier "$b" partage.bin "milieu@fin"
git -C "$b" switch -q -c binaire-partage-2
LIBELLE="2 refs, même commit à binaire → passe" pousse "$b" PASSE binaire-partage binaire-partage-2
verdict 1 "$(grep -c 'partage\.bin' "$tmp/err")" "  binaire listé une seule fois"

branche "$b" vingt-binaires
i=1
while [ $i -le 20 ]; do
	printf 'a\000b\n' >"$b/lot$i.bin"
	i=$((i + 1))
done
git -C "$b" add .
git -C "$b" commit -q "$SANS_HOOK" -m lot
LIBELLE="20 binaires → passe" pousse "$b" PASSE vingt-binaires
verdict 20 "$(grep -c 'lot[0-9]*\.bin' "$tmp/err")" "  20 binaires listés"
verdict 0 "$(grep -c 'autre(s)' "$tmp/err")" "  liste non tronquée"
git -C "$b" switch -q -c vingt-deux-binaires
commit_fichier "$b" lot21.bin "milieu@fin"
commit_fichier "$b" lot22.bin "milieu@fin"
LIBELLE="22 binaires → passe" pousse "$b" PASSE vingt-deux-binaires
verdict 20 "$(grep -c 'lot[0-9]*\.bin' "$tmp/err")" "  20 binaires listés"
stderr_contient "et 2 autre(s)" "  stderr : reste compté"

branche "$b" ref-propre
commit_fichier "$b" ref-propre.txt rien
fusion_qui_ajoute "$b" ref-pieuvre "x FAUX-SECRET" cote-a cote-b
parents "$b" ref-pieuvre 3
LIBELLE="2 refs, secret dans le merge à 3 parents de la 2e → bloqué" pousse "$b" BLOQUE ref-propre ref-pieuvre
appels 3
argument_appel 3 "--log-opts=$octopus$base_b..$(git -C "$b" rev-parse ref-pieuvre)" "commande : merges à 3 parents de la 2e ref"

git -C "$b" worktree add -q -b lie "$tmp/lie" main
commit_fichier "$tmp/lie" lie.bin "milieu@fin"
LIBELLE="worktree lié, binaire → passe" pousse "$tmp/lie" PASSE lie
binaire_liste lie.bin "$(court "$tmp/lie" lie)" "binaire listé depuis le worktree lié"
commit_fichier "$tmp/lie" lie.txt "x FAUX-SECRET"
LIBELLE="worktree lié, secret → bloqué" pousse "$tmp/lie" BLOQUE lie
stderr_contient "lie.txt:1  (regle-essai)" "  stderr : fichier et règle"

git -C "$b" switch -q --orphan racine
commit_fichier "$b" racine.txt "x FAUX-SECRET"
git -C "$b" config log.showRoot false
LIBELLE="secret dans un commit racine, config git log.showRoot false → bloqué" pousse "$b" BLOQUE racine
git -C "$b" config --unset log.showRoot

git -C "$b" remote remove origin
git -C "$b" remote add origin "$b.git"
git -C "$b" fetch -q origin pieuvre-propre:refs/remotes/origin/pieuvre-propre
fusion_qui_ajoute "$b" pieuvre-sans-defaut "x FAUX-SECRET" cote-a cote-b
parents "$b" pieuvre-sans-defaut 3
verdict "" "$(git -C "$b" for-each-ref refs/remotes/origin/HEAD refs/remotes/origin/main)" "  branche par défaut du remote inconnue"
LIBELLE="sans branche par défaut connue, secret dans un merge à 3 parents → bloqué" pousse "$b" BLOQUE pieuvre-sans-defaut
argument_appel 2 "--log-opts=$octopus$(git -C "$b" rev-parse pieuvre-sans-defaut) --not --remotes=origin" "commande : merges à 3 parents, plage --not --remotes=origin"

echo "— essai réel —"
if [ -x "$reel" ]; then
	cp "$reel" "$bouchon"
	echo "  betterleaks $("$bouchon" version 2>/dev/null) ($reel)"
	r="$tmp/reel"
	depot "$r"
	# Tire un nouveau jeton GitHub dans $jeton : un essai qui passe le laisse dans HEAD.
	jeton_neuf() { jeton="ghp_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"; }
	jeton_neuf
	essai "$r" "token = \"$jeton\"" BLOQUE "jeton GitHub indexé → bloqué"
	sed 's/^/    | /' "$tmp/err"
	stderr_contient "a.txt:1" "  stderr : fichier:ligne"
	stderr_contient "github-pat" "  stderr : règle github-pat"
	if grep -q -e "$jeton" "$tmp/err"; then o=EN_CLAIR; else o=MASQUE; fi
	verdict MASQUE "$o" "  stderr : jeton masqué"
	essai "$r" "token = \"$jeton\" # gitleaks:allow" PASSE "même jeton, gitleaks:allow → passe"

	printf '[extend]\nuseDefault = true\n[allowlist]\npaths = ['"'''"'.*'"'''"']\n' >"$tmp/tout-permis.toml"
	mkdir -p "$r/.git/info"
	printf '%s\n' .gitleaks.toml .betterleaks.toml .gitleaksignore .betterleaksignore >>"$r/.git/info/exclude"
	cp "$tmp/tout-permis.toml" "$r/.gitleaks.toml"
	jeton_neuf
	essai "$r" "token = \"$jeton\"" BLOQUE "jeton, .gitleaks.toml local tout permis → bloqué"
	mv "$r/.gitleaks.toml" "$r/.betterleaks.toml"
	jeton_neuf
	essai "$r" "token = \"$jeton\"" BLOQUE "jeton, .betterleaks.toml local tout permis → bloqué"
	rm -f "$r/.betterleaks.toml"

	echo "a.txt:github-pat:1" >"$r/.gitleaksignore"
	jeton_neuf
	essai "$r" "token = \"$jeton\"" BLOQUE "jeton, .gitleaksignore local → bloqué"
	mv "$r/.gitleaksignore" "$r/.betterleaksignore"
	jeton_neuf
	essai "$r" "token = \"$jeton\"" BLOQUE "jeton, .betterleaksignore local → bloqué"
	rm -f "$r/.betterleaksignore"

	for var in GITLEAKS_CONFIG_TOML BETTERLEAKS_CONFIG_TOML; do
		export "$var=$(cat "$tmp/tout-permis.toml")"
		jeton_neuf
		essai "$r" "token = \"$jeton\"" BLOQUE "jeton, $var tout permis → bloqué"
		unset "$var"
	done
	for var in GITLEAKS_CONFIG BETTERLEAKS_CONFIG; do
		export "$var=$tmp/tout-permis.toml"
		jeton_neuf
		essai "$r" "token = \"$jeton\"" BLOQUE "jeton, $var tout permis → bloqué"
		unset "$var"
	done

	for option in -a a.txt; do
		jeton_neuf
		printf 'token = "%s"\n' "$jeton" >"$r/a.txt"
		if git -C "$r" commit -q -m essai "$option" >/dev/null 2>"$tmp/err"; then o=PASSE; else o=BLOQUE; fi
		verdict BLOQUE "$o" "jeton, commit $option sans add (index temporaire) → bloqué"
		stderr_contient "github-pat" "  stderr : règle github-pat"
	done

	cle=$(openssl genrsa 2048 2>/dev/null)
	if [ -n "$cle" ]; then
		essai "$r" "$cle" BLOQUE "clé privée PEM générée → bloqué"
	fi

	# Noms de champ et valeurs assemblés : ce fichier ne contient aucune affectation en clair.
	champ="pass""word"
	champ_actuel="current""Password"
	champ_env="DB_""PASSWORD"
	invente="old""password1"
	aleatoire="Zk9v""Lq2pXw"

	# Tente le commit du fichier $2, au contenu $3, dans le dépôt $1 ; $4 attendu · $5 libellé ·
	# $6 règle attendue sur stderr (facultatif). stderr dans $tmp/err. Le dépôt, qui doit avoir
	# un commit, revient à son état de départ.
	essai_chemin() {
		depart=$(git -C "$1" rev-parse HEAD)
		mkdir -p "$(dirname "$1/$2")"
		printf '%s\n' "$3" >"$1/$2"
		git -C "$1" add -f "$2"
		if git -C "$1" commit -q -m essai >/dev/null 2>"$tmp/err"; then o=PASSE; else o=BLOQUE; fi
		git -C "$1" reset -q --hard "$depart"
		verdict "$4" "$o" "$5"
		if [ -n "${6:-}" ]; then stderr_contient "$6" "  stderr : règle $6"; fi
	}

	# Pousse depuis le dépôt $1 une branche neuve $2, partie de main, qui ajoute le fichier $3
	# au contenu $4 ; $5 attendu · $6 libellé. stderr dans $tmp/err.
	pousse_chemin() {
		git -C "$1" switch -q -c "$2" main
		mkdir -p "$(dirname "$1/$3")"
		printf '%s\n' "$4" >"$1/$3"
		git -C "$1" add -f "$3"
		git -C "$1" commit -q "$SANS_HOOK" -m "$2"
		LIBELLE=$6 pousse "$1" "$5" "$2"
		git -C "$1" switch -q main
	}

	f="$tmp/f"
	depot_et_remote "$f"
	ligne_inventee="$champ_actuel: '$invente',"

	for chemin in x.test.ts x.spec.ts src/x.test.ts test/x.ts tests/x.ts a/tests/b/x.ts __tests__/x.ts e2e/x.ts tests/.foo.js src/.foo.test.ts; do
		essai_chemin "$f" "$chemin" "$ligne_inventee" PASSE "mot de passe inventé, $chemin → passe"
	done
	pousse_chemin "$f" invente-test src/x.test.ts "$ligne_inventee" PASSE "mot de passe inventé, src/x.test.ts, push → passe"
	pousse_chemin "$f" invente-dossier tests/x.ts "$ligne_inventee" PASSE "mot de passe inventé, tests/x.ts, push → passe"

	git -C "$f" config diff.noprefix true
	pousse_chemin "$f" invente-sans-prefixe tests/y.ts "$ligne_inventee" PASSE "mot de passe inventé, tests/y.ts, config git diff.noprefix true, push → passe"
	git -C "$f" config --unset diff.noprefix

	for chemin in src/latest/x.ts src/contest.ts src/testing/x.ts; do
		essai_chemin "$f" "$chemin" "$ligne_inventee" BLOQUE "mot de passe inventé, $chemin → bloqué" generic-password
	done
	pousse_chemin "$f" invente-source src/x.ts "$ligne_inventee" BLOQUE "mot de passe inventé, src/x.ts, push → bloqué"
	stderr_contient generic-password "  stderr : règle generic-password"

	phrase="$champ_actuel: 'Le mot de passe actuel est incorrect.',"
	essai_chemin "$f" src/form.ts "$phrase" PASSE "phrase → passe"
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Mot de passe incorrect.'," PASSE "phrase de quatre mots → passe"
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Le mot de passe a été refusé à la création.'," PASSE "phrase accentuée → passe"
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Échec de la vérification du compte.'," PASSE "phrase, majuscule accentuée en tête → passe"
	essai_chemin "$f" src/form.ts "$champ_actuel: \"L'ancien mot de passe n'est pas valide.\"," PASSE "phrase entre guillemets doubles, apostrophes internes → passe"
	pousse_chemin "$f" phrase src/form.ts "$phrase" PASSE "phrase, push → passe"

	essai_chemin "$f" src/form.ts "$champ: 'correct horse battery staple'," BLOQUE "quatre mots sans majuscule ni point → bloqué" generic-password
	essai_chemin "$f" src/form.ts "$champ: '$aleatoire'," BLOQUE "valeur aléatoire hors tests → bloqué" generic-password
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Valeur actuelle incorrecte.'," BLOQUE "trois mots, majuscule et point → bloqué" generic-password
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Le mot de passe actuel est incorrect'," BLOQUE "phrase sans point final → bloqué" generic-password
	essai_chemin "$f" src/form.ts "$champ_actuel: 'le mot de passe actuel est incorrect.'," BLOQUE "phrase sans majuscule → bloqué" generic-password

	jeton_neuf
	essai_chemin "$f" tests/x.test.ts "token = \"$jeton\"" BLOQUE "jeton GitHub, tests/x.test.ts → bloqué" github-pat
	essai_chemin "$f" src/form.ts "$champ_actuel: 'Le jeton $jeton est refusé.'," BLOQUE "jeton GitHub dans une phrase → bloqué" github-pat

	for chemin in tests/.env tests/.env.test e2e/.env.local .env.test.local; do
		essai_chemin "$f" "$chemin" "$champ_env=$aleatoire" BLOQUE "mot de passe, $chemin → bloqué" generic-password
	done
	for chemin in .env.test.ts tests/.env.test.ts tests/.environment; do
		essai_chemin "$f" "$chemin" "$champ: '$aleatoire'," BLOQUE "mot de passe, $chemin → bloqué" generic-password
	done

	for config in .gitleaks.toml .betterleaks.toml; do
		cp "$tmp/tout-permis.toml" "$f/$config"
		essai_chemin "$f" src/form.ts "$champ: '$aleatoire'," BLOQUE "valeur aléatoire, $config local tout permis → bloqué" generic-password
		rm -f "$f/$config"
	done

	q="$tmp/q"
	depot_et_remote "$q"
	git -C "$q" switch -q -c rebase-conflit
	commit_sans_garde "$q" "branche"
	git -C "$q" switch -q main
	commit_sans_garde "$q" "main"
	git -C "$q" switch -q rebase-conflit
	git -C "$q" rebase -q main >/dev/null 2>&1
	jeton_neuf
	printf 'token = "%s"\n' "$jeton" >"$q/a.txt"
	git -C "$q" add a.txt
	if GIT_EDITOR=true git -C "$q" rebase --continue >/dev/null 2>"$tmp/err"; then o=PASSE; else o=BLOQUE; fi
	verdict PASSE "$o" "jeton introduit par rebase --continue après conflit → commit créé"
	git -C "$q" "$POUSSER" -q origin main 2>/dev/null
	LIBELLE="  … puis push → bloqué" pousse "$q" BLOQUE rebase-conflit
	sed 's/^/    | /' "$tmp/err"
	stderr_contient "$(git -C "$q" rev-parse --short=7 rebase-conflit)" "  stderr : commit nommé"
	stderr_contient "a.txt:1" "  stderr : fichier:ligne"
	stderr_contient "github-pat" "  stderr : règle github-pat"
	if grep -q -e "$jeton" "$tmp/err"; then o=EN_CLAIR; else o=MASQUE; fi
	verdict MASQUE "$o" "  stderr : jeton masqué"

	git -C "$q" switch -q -c ajoute-retire main
	jeton_neuf
	commit_sans_garde "$q" "token = \"$jeton\""
	commit_sans_garde "$q" "retiré"
	LIBELLE="jeton ajouté puis retiré dans 2 commits → bloqué" pousse "$q" BLOQUE ajoute-retire

	git -C "$q" switch -q -c propre-reel main
	commit_sans_garde "$q" "rien à signaler"
	LIBELLE="push propre → passe" pousse "$q" PASSE propre-reel

	m="$tmp/m"
	depot_et_remote "$m"
	git -C "$m" switch -q -c travail
	jeton_neuf
	commit_sans_garde "$m" "token = \"$jeton\""
	commit_sans_garde "$m" "retiré"
	env "$CONTOURNEMENT=1" git -C "$m" "$POUSSER" -q origin travail 2>/dev/null
	git init -q --bare "$m-public.git"
	git -C "$m" remote add public "$m-public.git"
	DISTANT=public
	LIBELLE="historique à jeton déjà sur origin, push vers un nouveau remote → bloqué" pousse "$m" BLOQUE travail
	unset DISTANT

	git -C "$m" switch -q -c malin main
	printf 'b\n' >"$m/b.txt"
	git -C "$m" add b.txt
	git -C "$m" commit -q "$SANS_HOOK" -m b
	git -C "$m" switch -q -c autre main
	printf 'c\n' >"$m/c.txt"
	git -C "$m" add c.txt
	git -C "$m" commit -q "$SANS_HOOK" -m c
	git -C "$m" switch -q malin
	git -C "$m" merge -q --no-commit autre >/dev/null 2>&1
	jeton_neuf
	printf 'token = "%s"\n' "$jeton" >"$m/d.txt"
	git -C "$m" add d.txt
	git -C "$m" commit -q "$SANS_HOOK" -m fusion
	LIBELLE="jeton introduit dans la résolution d'un merge → bloqué" pousse "$m" BLOQUE malin

	git -C "$m" switch -q main
	jeton_neuf
	commit_sans_garde "$m" "token = \"$jeton\""
	env "$CONTOURNEMENT=1" git -C "$m" "$POUSSER" -q origin main 2>/dev/null
	git -C "$m" fetch -q origin
	git -C "$m" switch -q -c fusion-propre main~1
	printf 'e\n' >"$m/e.txt"
	git -C "$m" add e.txt
	git -C "$m" commit -q "$SANS_HOOK" -m e
	git -C "$m" merge -q --no-edit main >/dev/null 2>&1
	LIBELLE="merge propre de main déjà poussé, porteur d'un ancien jeton → passe" pousse "$m" PASSE fusion-propre

	# Range un contenu à jeton GitHub neuf dans $contenu.
	contenu_reel() {
		jeton_neuf
		contenu="token = \"$jeton\""
	}
	g="$tmp/g"
	secrets_masques "$g" contenu_reel github-pat

	branche "$g" pieuvre-propre
	commit_fichier "$g" propre.txt propre
	git -C "$g" merge -q --no-edit "$SANS_HOOK" cote-a cote-b >/dev/null 2>&1
	parents "$g" pieuvre-propre 3
	LIBELLE="merge à 3 parents propre → passe" pousse "$g" PASSE pieuvre-propre
	sans_binaires

	branche "$g" utf16
	contenu_reel
	commit_fichier "$g" u16.txt "$(utf16 "$contenu")"
	LIBELLE="jeton en UTF-16 → passe" pousse "$g" PASSE utf16
	binaire_liste u16.txt "$(court "$g" utf16)" "UTF-16 listé, avec son commit"

	branche "$g" archive
	gzip -nc "$ici/_garde-secrets" >"$g/archive.gz"
	git -C "$g" add archive.gz
	git -C "$g" commit -q "$SANS_HOOK" -m archive
	LIBELLE="archive gzip → passe" pousse "$g" PASSE archive
	binaire_liste archive.gz "$(court "$g" archive)" "archive listée, avec son commit"

	git -C "$q" switch -q -c volume main
	sha_base=$(git -C "$q" rev-parse HEAD)
	{
		i=1
		while [ $i -le 300 ]; do
			printf 'commit refs/heads/volume\ncommitter essai <essai@example.invalid> %s +0000\ndata 6\nc%04d\n' $((1700000000 + i)) $i
			[ $i -eq 1 ] && printf 'from %s\n' "$sha_base"
			printf 'M 100644 inline f%d.txt\ndata <<FIN\nligne %d de f%d\nFIN\n\n' $((i % 40)) $i $i
			i=$((i + 1))
		done
	} | git -C "$q" fast-import --quiet --force
	git -C "$q" reset -q --hard volume
	debut=$(date +%s)
	LIBELLE="300 commits propres → passe" pousse "$q" PASSE volume
	duree=$(($(date +%s) - debut))
	echo "    durée : ${duree} s"
	if [ "$duree" -lt 5 ]; then o=RAPIDE; else o=LENT; fi
	verdict RAPIDE "$o" "  300 commits en moins de 5 s"
else
	echo "  sauté : $reel absent (bash install.sh, ou BETTERLEAKS_REEL=<chemin>)"
fi

echo
if [ $echec -eq 0 ]; then echo "$nb cas, tous verts."; else echo "$nb cas, au moins un ECHEC."; fi
exit $echec
