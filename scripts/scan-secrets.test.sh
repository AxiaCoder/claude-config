#!/bin/sh
# Cas de test du scan des secrets des PR : scripts/scan-secrets.sh, et les étapes `run:` de
# .github/workflows/scan-secrets.yml, extraites du fichier et lancées telles quelles.
# Sortie 0 si tous passent.
#
# betterleaks est un bouchon : il lit la plage de --log-opts avec `git log -p`, lancé depuis
# le dossier source (dernier argument) comme le vrai, rapporte
# (sortie 3) chaque ligne ajoutée qui contient FAUX-SECRET, et LIGNE-EXEMPTEE seulement avec
# --ignore-gitleaks-allow. PANNE=<passe>:<panne> le fait échouer à la passe 1 ou 2.
#
# Essai réel en fin de fichier, avec le betterleaks désigné par BETTERLEAKS_REEL (par défaut
# celui de ~/.claude/bin) : sauté, et dit, quand il est absent. Les faux secrets sont générés
# à l'exécution : ce fichier n'en contient aucun.
#
# ⚠️ L'exemption n'est testée qu'au bouchon : le commentaire d'exemption de betterleaks est
# réservé à l'utilisateur, ce fichier ne l'écrit ni ne l'assemble.

ici=$(cd "$(dirname "$0")" && pwd -P)
racine=$(cd "$ici/.." && pwd -P)
scan="$ici/scan-secrets.sh"
workflow="$racine/.github/workflows/scan-secrets.yml"
reel=${BETTERLEAKS_REEL:-$HOME/.claude/bin/betterleaks}
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/gitconfig" <<'EOF'
[user]
	name = essai
	email = essai@example.invalid
[commit]
	gpgsign = false
[init]
	defaultBranch = main
[core]
	autocrlf = false
[advice]
	detachedHead = false
EOF
GIT_CONFIG_GLOBAL="$tmp/gitconfig"
GIT_CONFIG_NOSYSTEM=1
GIT_CEILING_DIRECTORIES="$tmp"
HOME="$tmp/home"
TMPDIR="$tmp/temporaires"
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_CEILING_DIRECTORIES HOME TMPDIR
unset GITHUB_STEP_SUMMARY PANNE
mkdir -p "$HOME" "$TMPDIR" "$tmp/modele-vide" "$tmp/bin"

cat >"$tmp/bin/betterleaks" <<EOF
#!/bin/sh
passe=1
plage=
for arg; do
	case "\$arg" in
	--log-opts=*) plage=\${arg#--log-opts=} ;;
	--ignore-gitleaks-allow) passe=2 ;;
	esac
done
printf '%s\n' "\$@" >"$tmp/args-\$passe"
env | grep -E '^(GITLEAKS|BETTERLEAKS)_' >"$tmp/env-\$passe"
case "\${PANNE:-}" in
"\$passe:code") echo "detail-de-panne"; exit 1 ;;
"\$passe:stderr") echo "detail-de-panne" >&2; exit 0 ;;
"\$passe:muet") exit 3 ;;
"\$passe:bavard") echo "detail-de-panne"; exit 0 ;;
esac
motif=FAUX-SECRET
[ \$passe = 1 ] || motif='FAUX-SECRET|LIGNE-EXEMPTEE'
git -C "\$arg" log -p --format='commit %h' \$plage >"$tmp/examine" || exit 1
awk -v motif="\$motif" '
	/^commit / { commit = \$2 }
	/^\+\+\+ b\// { fichier = substr(\$0, 7); next }
	/^\+/ && \$0 ~ motif { print "    " fichier ":1  (regle-essai)  commit " commit; n++ }
	END { exit n ? 3 : 0 }' "$tmp/examine"
EOF
chmod +x "$tmp/bin/betterleaks"
BETTERLEAKS="$tmp/bin/betterleaks"
export BETTERLEAKS

echec=0
nb=0

# Affiche le verdict d'un cas. $1 attendu · $2 obtenu · $3 libellé.
verdict() {
	nb=$((nb + 1))
	if [ "$2" = "$1" ]; then v="  ok "; else v="ECHEC"; echec=1; fi
	printf '%s %-8s %s\n' "$v" "$2" "$3"
}

# Crée le dépôt $1, avec un premier commit sur main.
depot() {
	git init -q --template="$tmp/modele-vide" "$1"
	commiter "$1" base.txt base
}

# Commit dans le dépôt $1 le fichier $2 au contenu $3, où « @ » vaut un octet nul.
commiter() {
	printf '%s\n' "$3" | tr '@' '\000' >"$1/$2"
	git -C "$1" add "$2"
	git -C "$1" commit -q -m "commit de $2"
}

# Crée dans le dépôt $1 la branche $2, partie de $3 (main par défaut).
branche() { git -C "$1" switch -q -c "$2" "${3:-main}"; }

# Crée dans le dépôt $1 la branche $2 dont la fusion ajoute, dans fusion.txt, le contenu $3.
# $4… branches fusionnées avec elle.
fusion_qui_ajoute() {
	d_=$1 nom_=$2 contenu_=$3
	shift 3
	branche "$d_" "$nom_"
	commiter "$d_" "$nom_.txt" "travail"
	git -C "$d_" merge -q --no-commit "$@" >/dev/null 2>&1
	commiter "$d_" fusion.txt "$contenu_"
}

# Affiche $1 en UTF-16, au format de contenu de commiter.
utf16() { printf '%s' "$1" | sed 's/./&@/g'; }

# Affiche les 7 premiers caractères du commit de tête de la branche $2 du dépôt $1.
court() { git -C "$1" rev-parse "$2" | cut -c1-7; }

# Affiche le --log-opts attendu dans le dépôt $1 pour main..$2. $3… options de choix des commits.
plage_attendue() {
	plage_="$(git -C "$1" rev-parse main)..$(git -C "$1" rev-parse "$2")"
	shift 2
	echo "--log-opts=$* --no-color --text --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ $plage_"
}

# Lance le scan sur les arguments $3…. $1 code attendu · $2 libellé. Sortie dans $tmp/sortie.
scanner() {
	attendu_=$1 libelle_=$2
	shift 2
	sh "$scan" "$@" >"$tmp/sortie" 2>&1
	verdict "$attendu_" "$?" "$libelle_"
}

# Vérifie que la dernière sortie contient le texte $1. $2 attendu (PRESENT/ABSENT) · $3 libellé.
sortie() {
	if grep -qF -e "$1" "$tmp/sortie"; then trouve=PRESENT; else trouve=ABSENT; fi
	verdict "$2" "$trouve" "  sortie : $3"
}

# Vérifie que la passe $1 a reçu l'argument $2 exactement. $3 attendu (PRESENT/ABSENT).
argument() {
	if grep -qxF -e "$2" "$tmp/args-$1"; then trouve=PRESENT; else trouve=ABSENT; fi
	verdict "$3" "$trouve" "  passe $1 : $2"
}

# Vérifie que la section des fichiers binaires cite sur une même ligne le fichier $1 et le
# commit $2. $3 libellé.
binaire_liste() {
	if sed -n "/$BINAIRES/,\$p" "$tmp/sortie" | grep -F -e "$1" | grep -qF -e "$2"; then trouve=LISTE; else trouve=ABSENT; fi
	verdict LISTE "$trouve" "  $3"
}

# Lance la commande $2 une fois par réglage git « clé valeur » de $3…, posé dans la config
# locale du dépôt $1 et rangé dans $reglage.
sous_chaque_reglage() {
	d_=$1 commande_=$2
	shift 2
	git -C "$d_" config diff.perso.textconv "wc -c"
	for reglage; do
		git -C "$d_" config "${reglage%% *}" "${reglage#* }"
		"$commande_"
		git -C "$d_" config --unset "${reglage%% *}"
	done
}
echo '* -diff' >"$tmp/attributs-sans-diff"
echo '* diff=perso' >"$tmp/attributs-textconv"

BINAIRES="Fichiers binaires"
SECRET="### ⛔ Secret détecté"
PROPRE="### ✅ Aucun secret détecté"
IMPOSSIBLE="### ⛔ Scan des secrets impossible"
EXEMPTEES="⚠️ Lignes exemptées"

d="$tmp/d"
depot "$d"

echo "— verdicts, betterleaks bouchonné —"
branche "$d" propre
commiter "$d" a.txt "rien"
commiter "$d" b.txt "toujours rien"
scanner 0 "commits propres → 0" "$d" main propre
sortie "$PROPRE (2 commit(s) examiné(s))" PRESENT "aucun secret, 2 commits"
sortie "$EXEMPTEES" ABSENT "pas de liste d'exemptées"
sortie "$BINAIRES" ABSENT "pas de section des binaires"
plage=$(plage_attendue "$d" propre --max-parents=2 --diff-merges=remerge)
for passe in 1 2; do
	argument $passe "--validation=false" PRESENT
	argument $passe "--redact" PRESENT
	argument $passe "--config=$racine/git-hooks/_garde-secrets.toml" PRESENT
	argument $passe "--gitleaks-ignore-path=$racine/git-hooks/_garde-secrets.ignore" PRESENT
	argument $passe "$plage" PRESENT
	verdict 1 "$(grep -c -e '^--validation' "$tmp/args-$passe")" "  passe $passe : un seul argument --validation…"
done
argument 1 "--ignore-gitleaks-allow" ABSENT
argument 2 "--ignore-gitleaks-allow" PRESENT
verdict "" "$(ls -A "$TMPDIR")" "  dossier temporaire retiré"

scanner 0 "aucun commit dans la plage → 0" "$d" main main

branche "$d" fuite
commiter "$d" a.txt "x FAUX-SECRET"
commit_fuite=$(git -C "$d" rev-parse --short fuite)
scanner 1 "secret → 1" "$d" main fuite
sortie "$SECRET" PRESENT "secret détecté"
sortie "a.txt:1  (regle-essai)  commit $commit_fuite" PRESENT "fichier, règle et commit"
sortie "révoquer" PRESENT "révoquer le secret"
sortie "$PROPRE" ABSENT "pas d'annonce « aucun secret »"
sortie "$EXEMPTEES" ABSENT "pas de liste d'exemptées"

commiter "$d" a.txt "retiré"
scanner 1 "secret ajouté puis retiré → 1" "$d" main fuite
sortie "commit $commit_fuite" PRESENT "le commit qui l'a ajouté"

branche "$d" cote-a
commiter "$d" cote-a.txt "a"
branche "$d" cote-b
commiter "$d" cote-b.txt "b"
fusion_qui_ajoute "$d" fusion "x FAUX-SECRET" cote-a
scanner 1 "secret dans la résolution d'un merge → 1" "$d" main fusion
sortie "fusion.txt:1" PRESENT "le fichier de la résolution"
fusion_qui_ajoute "$d" pieuvre "x FAUX-SECRET" cote-a cote-b
verdict 3 "$(git -C "$d" rev-list --parents -1 pieuvre | awk '{ print NF - 1 }')" "merge à trois parents créé"
scanner 1 "secret dans un merge à trois parents → 1" "$d" main pieuvre
plage=$(plage_attendue "$d" pieuvre --min-parents=3 --diff-merges=first-parent)
argument 1 "$plage" PRESENT
argument 2 "$plage" PRESENT

branche "$d" exemptee
commiter "$d" e.txt "x LIGNE-EXEMPTEE"
scanner 0 "ligne exemptée seule → 0" "$d" main exemptee
sortie "$PROPRE" PRESENT "aucun secret"
sortie "$EXEMPTEES" PRESENT "liste des exemptées"
sortie "e.txt:1" PRESENT "la ligne exemptée"

branche "$d" exemptee-et-secret exemptee
commiter "$d" a.txt "x FAUX-SECRET"
scanner 1 "ligne exemptée et secret → 1" "$d" main exemptee-et-secret
avant=$(sed "/$EXEMPTEES/,\$d" "$tmp/sortie" | grep -oE '[ae]\.txt:1' | tr '\n' ' ')
apres=$(sed -n "/$EXEMPTEES/,\$p" "$tmp/sortie" | grep -oE '[ae]\.txt:1' | tr '\n' ' ')
verdict "a.txt:1 " "$avant" "  liste des secrets : le secret seul"
verdict "e.txt:1 " "$apres" "  liste des exemptées : l'exemptée seule"

echo "— fichiers binaires —"
branche "$d" zero
commiter "$d" zero.txt "x FAUX-SECRET
milieu@fin"
scanner 1 "secret dans un texte à octet nul → 1" "$d" main zero
sortie "zero.txt:1  (regle-essai)" PRESENT "fichier et règle"
binaire_liste zero.txt "$(court "$d" zero)" "fichier à octet nul listé, avec son commit"

branche "$d" binaire
commiter "$d" u16.txt "$(utf16 "x FAUX-SECRET")"
commit_binaire=$(court "$d" binaire)
commiter "$d" a.txt "rien"
export GITHUB_STEP_SUMMARY="$tmp/resume-binaire"
scanner 0 "UTF-16 → 0, non bloquant" "$d" main binaire
unset GITHUB_STEP_SUMMARY
sortie "$PROPRE" PRESENT "aucun secret"
binaire_liste u16.txt "$commit_binaire" "UTF-16 listé, avec son commit"
verdict "" "$(sed -n "/$BINAIRES/,\$p" "$tmp/sortie" | grep -F a.txt)" "  fichier texte non listé"
if grep -qF u16.txt "$tmp/resume-binaire"; then trouve=PRESENT; else trouve=ABSENT; fi
verdict PRESENT "$trouve" "  résumé du job : UTF-16 listé"

branche "$d" binaire-supprime binaire
git -C "$d" rm -q u16.txt
git -C "$d" commit -q -m "suppression"
scanner 0 "binaire supprimé → 0" "$d" binaire binaire-supprime
sortie "$BINAIRES" ABSENT "pas de section des binaires"

fusion_qui_ajoute "$d" fusion-binaire "milieu@fin" cote-a
scanner 0 "binaire dans la résolution d'un merge → 0" "$d" main fusion-binaire
binaire_liste fusion.txt "$(court "$d" fusion-binaire)" "binaire du merge listé, avec son commit"
fusion_qui_ajoute "$d" pieuvre-binaire "milieu@fin" cote-a cote-b
scanner 0 "binaire dans un merge à trois parents → 0" "$d" main pieuvre-binaire
binaire_liste fusion.txt "$(court "$d" pieuvre-binaire)" "binaire du merge à trois parents listé, avec son commit"

echo "— résumé du job —"
for cas in "0 exemptee" "1 fuite" "2 inconnue"; do
	echo "déjà là" >"$tmp/resume"
	export GITHUB_STEP_SUMMARY="$tmp/resume"
	scanner "${cas% *}" "${cas#* }, avec résumé → ${cas% *}" "$d" main "${cas#* }"
	unset GITHUB_STEP_SUMMARY
	if { echo "déjà là"; cat "$tmp/sortie"; } | cmp -s - "$tmp/resume"; then egal=IDENTIQUE; else egal=DIFFERENT; fi
	verdict IDENTIQUE "$egal" "  résumé complété par la sortie entière"
done

echo "— scan impossible —"
# Vérifie un scan impossible : sortie 2 et raison donnée. $1 raison · $2 libellé · $3… arguments.
impossible() {
	raison_=$1 titre_=$2
	shift 2
	scanner 2 "$titre_ → 2" "$@"
	sortie "$IMPOSSIBLE" PRESENT "scan impossible"
	sortie "$raison_" PRESENT "« $raison_ »"
}

for passe in 1 2; do
	export PANNE=$passe:code
	impossible "a échoué (code 1)" "passe $passe, code ni 0 ni 3" "$d" main propre
	sortie "detail-de-panne" PRESENT "détail de la panne"
	export PANNE=$passe:stderr
	impossible "a signalé une erreur (code 0)" "passe $passe, stderr non vide" "$d" main propre
	sortie "detail-de-panne" PRESENT "détail de la panne"
	export PANNE=$passe:muet
	impossible "sans le situer" "passe $passe, secret sans rapport" "$d" main propre
	export PANNE=$passe:bavard
	impossible "rapport non vide" "passe $passe, rapport avec code 0" "$d" main propre
done
unset PANNE

impossible "Usage :" "deux arguments" "$d" main
impossible "Commit de base introuvable : inconnue" "base inconnue" "$d" inconnue propre
impossible "Commit de base introuvable" "base vide" "$d" "" propre
impossible "Commit de tête introuvable : inconnue" "head inconnu" "$d" main inconnue
mkdir "$tmp/hors"
impossible "Pas un dépôt git lisible" "hors dépôt" "$tmp/hors" main propre
git clone -q --no-local --depth 1 --no-single-branch "$d" "$tmp/superficiel" 2>/dev/null
impossible "Clone superficiel" "clone superficiel" "$tmp/superficiel" origin/main origin/propre
BETTERLEAKS="$tmp/bin/absent"
impossible "betterleaks est absent ($tmp/bin/absent)" "binaire absent" "$d" main propre
BETTERLEAKS="$tmp/bin/betterleaks"

mkdir "$tmp/vieux-git"
cat >"$tmp/vieux-git/git" <<EOF
#!/bin/sh
for arg; do
	case "\$arg" in --diff-merges=remerge*) echo "fatal: unrecognized argument" >&2; exit 128 ;; esac
done
exec "$(command -v git)" "\$@"
EOF
chmod +x "$tmp/vieux-git/git"
chemin=$PATH
PATH="$tmp/vieux-git:$PATH"
impossible "git ≥ 2.36 requis" "git sans remerge" "$d" main propre
PATH=$chemin

mkdir -p "$tmp/incomplet/scripts" "$tmp/incomplet/git-hooks"
cp "$scan" "$tmp/incomplet/scripts/"
complet=$scan
scan="$tmp/incomplet/scripts/scan-secrets.sh"
impossible "Fichier de config absent : git-hooks/_garde-secrets.toml" "config absente" "$d" main propre
scan=$complet

echo "— environnement —"
unset BETTERLEAKS
PATH="$tmp/bin:$PATH"
scanner 1 "betterleaks pris dans le PATH → 1" "$d" main fuite
PATH=$chemin
export BETTERLEAKS="$tmp/bin/betterleaks"
export GITLEAKS_CONFIG="$tmp/x.toml" BETTERLEAKS_CONFIG_TOML="x"
scanner 0 "variables GITLEAKS_* et BETTERLEAKS_* posées → 0" "$d" main propre
unset GITLEAKS_CONFIG BETTERLEAKS_CONFIG_TOML
verdict "" "$(cat "$tmp/env-1" "$tmp/env-2")" "  aucune n'atteint betterleaks"
depot "$tmp/autre"
export GIT_DIR="$tmp/autre/.git"
scanner 1 "GIT_DIR hérité d'un autre dépôt → 1" "$d" main fuite
unset GIT_DIR
branche "$d" attributs
commiter "$d" .gitattributes '* -diff'
commiter "$d" a.txt "x FAUX-SECRET"
scanner 1 ".gitattributes qui masque les diffs → 1" "$d" main attributs
# Scanne la branche fuite de $d sous $reglage.
fuite_sous_reglage() {
	scanner 1 "config git ${reglage##*/} → 1" "$d" main fuite
	sortie "a.txt:1  (regle-essai)" PRESENT "fichier bien nommé"
}
sous_chaque_reglage "$d" fuite_sous_reglage "color.ui always" "color.diff always" "diff.noprefix true" \
	"core.attributesFile $tmp/attributs-sans-diff" "core.attributesFile $tmp/attributs-textconv"

echo "— étapes du workflow —"
# Écrit dans $2 le script `run:` de l'étape du workflow nommée $1.
extraire() {
	awk -v etape="      - name: $1" '
		$0 == etape { dedans = 1; next }
		/^      - / { dedans = 0; corps = 0 }
		dedans && $0 == "        run: |" { corps = 1; next }
		corps { sub(/^          /, ""); print }' "$workflow" >"$2"
	if [ -s "$2" ]; then trouve=TROUVEE; else trouve=ABSENTE; fi
	verdict TROUVEE "$trouve" "étape « $1 »"
}

# Lance le script d'étape $3 dans $job, comme le runner. $1 attendu · $2 libellé.
# Sortie dans $tmp/sortie.
etape() {
	(cd "$job" && bash -e "$3") >"$tmp/sortie" 2>&1
	verdict "$1" "$?" "$2"
}

job="$tmp/job"
mkdir -p "$job/outil/git-hooks" "$job/outil/scripts"
cp "$scan" "$job/outil/scripts/"
cp "$racine"/git-hooks/_garde-secrets.* "$job/outil/git-hooks/"

extraire "Vérifier le contexte" "$tmp/contexte"
export OUTIL_DEPOT=x/y OUTIL_SHA=abc HEAD_SHA=def BASE_REF=main
etape 0 "contexte complet → 0" "$tmp/contexte"
for var in OUTIL_DEPOT OUTIL_SHA HEAD_SHA BASE_REF; do
	eval "garde=\$$var"
	export "$var="
	etape 1 "$var vide → 1" "$tmp/contexte"
	sortie "::error::" PRESENT "annotation d'erreur"
	export "$var=$garde"
done

extraire "Installer betterleaks" "$tmp/installer"
mkdir "$tmp/faux"
RUNNER_TEMP="$tmp/runner"
export RUNNER_TEMP
tar -czf "$tmp/archive.tar.gz" -C "$tmp/bin" betterleaks
somme=$(sha256sum "$tmp/archive.tar.gz" | cut -d' ' -f1)
cat >"$tmp/faux/uname" <<'EOF'
#!/bin/sh
case "$1" in -s) echo "${PLATEFORME% *}" ;; -m) echo "${PLATEFORME#* }" ;; esac
EOF
cat >"$tmp/faux/curl" <<EOF
#!/bin/sh
while [ \$# -gt 0 ]; do
	case "\$1" in -o) cible=\$2; shift ;; https:*) echo "\$1" >"$tmp/url" ;; esac
	shift
done
[ -z "\${CURL_PANNE:-}" ] || exit 22
cp "$tmp/archive.tar.gz" "\$cible"
EOF
chmod +x "$tmp/faux/uname" "$tmp/faux/curl"

# Lance l'installation sur la plateforme $3 avec le fichier de versions $4. $1 attendu · $2 libellé.
installer() {
	rm -rf "$RUNNER_TEMP"
	mkdir "$RUNNER_TEMP"
	rm -f "$tmp/url"
	printf '%s\n' "$4" >"$job/outil/git-hooks/betterleaks.version"
	PLATEFORME=$3
	export PLATEFORME
	PATH="$tmp/faux:$PATH"
	etape "$1" "$2" "$tmp/installer"
	PATH=$chemin
}

# Affiche POSE si betterleaks est installé, ABSENT sinon.
pose() { if [ -x "$RUNNER_TEMP/betterleaks/betterleaks" ]; then echo POSE; else echo ABSENT; fi; }

fausse=$(printf '%064d' 0)
url="https://github.com/betterleaks/betterleaks/releases/download/v9.8.7/betterleaks_9.8.7"
versions_x64="version=9.8.7
linux_arm64=$fausse
linux_x64=$somme"
versions_arm64="version=9.8.7
linux_arm64=$somme
linux_x64=$fausse"
for machine in aarch64 arm64; do
	installer 0 "Linux $machine → 0" "Linux $machine" "$versions_arm64"
	verdict "${url}_linux_arm64.tar.gz" "$(cat "$tmp/url")" "  archive arm64 de la version épinglée"
	verdict POSE "$(pose)" "  betterleaks installé"
done
installer 1 "Linux x86_64, sha256 différent → 1" "Linux x86_64" "$versions_arm64"
sortie "::error::sha256" PRESENT "annotation d'erreur"
verdict ABSENT "$(pose)" "  betterleaks non installé"
installer 1 "plateforme inconnue → 1" "Darwin arm64" "$versions_arm64"
sortie "::error::Plateforme non prise en charge : Darwin/arm64" PRESENT "plateforme nommée"
installer 1 "version absente → 1" "Linux x86_64" "linux_x64=$somme"
sortie "::error::Version ou sha256 absent" PRESENT "annotation d'erreur"
installer 1 "sha256 absent → 1" "Linux x86_64" "version=9.8.7"
sortie "::error::Version ou sha256 absent" PRESENT "annotation d'erreur"
export CURL_PANNE=1
installer 22 "téléchargement en échec → échec" "Linux x86_64" "$versions_x64"
unset CURL_PANNE
installer 0 "Linux x86_64 → 0" "Linux x86_64" "$versions_x64"
verdict "${url}_linux_x64.tar.gz" "$(cat "$tmp/url")" "  archive x64 de la version épinglée"
verdict POSE "$(pose)" "  betterleaks installé"
for plateforme in linux_x64 linux_arm64; do
	nb_sommes=$(grep -cE "^$plateforme=[0-9a-f]{64}\$" "$racine/git-hooks/betterleaks.version")
	verdict 1 "$nb_sommes" "  sha256 $plateforme présent dans git-hooks/betterleaks.version"
done

extraire "Chercher des secrets" "$tmp/chercher"
unset BETTERLEAKS
amont="$tmp/amont"
depot "$amont"
branche "$amont" travail
commiter "$amont" t.txt "travail"
git -C "$amont" switch -q main
commiter "$amont" ancien.txt "x FAUX-SECRET"
git -C "$amont" switch -q travail
git -C "$amont" merge -q --no-edit main
branche "$amont" travail-fuite travail
commiter "$amont" t.txt "x FAUX-SECRET"

# Clone $amont comme le runner, puis lance l'étape de scan sur la branche $3. $1 attendu · $2 libellé.
chercher() {
	rm -rf "$job/appelant"
	git clone -q "$amont" "$job/appelant"
	HEAD_SHA=$(git -C "$amont" rev-parse "$3")
	etape "$1" "$2" "$tmp/chercher"
}
chercher 0 "main avancé, porteur d'un secret, mergé dans la branche → 0" travail
sortie "$PROPRE" PRESENT "aucun secret"
chercher 1 "même branche, secret ajouté ensuite → 1" travail-fuite
sortie "t.txt:1" PRESENT "le secret de la branche"
sortie "ancien.txt" ABSENT "pas celui de main"
BASE_REF=disparue
chercher 2 "branche de base absente → 2" travail
sortie "Commit de base introuvable : refs/remotes/origin/disparue" PRESENT "base nommée"
unset OUTIL_DEPOT OUTIL_SHA HEAD_SHA BASE_REF

echo "— essai réel —"
if [ -x "$reel" ]; then
	export BETTERLEAKS="$reel"
	echo "  betterleaks $("$reel" version 2>/dev/null) ($reel)"
	r="$tmp/reel"
	depot "$r"
	export GITHUB_STEP_SUMMARY="$tmp/resume-reel"

	# Tire un nouveau jeton GitHub dans $jeton.
	jeton_neuf() { jeton="ghp_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"; }

	# Scanne la branche $1, qui porte $jeton : bloqué, situé dans $2, jeton masqué. $3 libellé.
	fuite_reelle() {
		: >"$GITHUB_STEP_SUMMARY"
		scanner 1 "$3 → 1" "$r" main "$1"
		sortie "$2:1  (github-pat)" PRESENT "fichier et règle"
		for ou in "$tmp/sortie" "$GITHUB_STEP_SUMMARY"; do
			if [ ! -s "$ou" ]; then masque=VIDE; elif grep -qF -e "$jeton" "$ou"; then masque=EN_CLAIR; else masque=MASQUE; fi
			verdict MASQUE "$masque" "  jeton masqué : ${ou##*/}"
		done
	}

	branche "$r" propre
	commiter "$r" a.txt "rien"
	scanner 0 "commits propres → 0" "$r" main propre
	sortie "$PROPRE" PRESENT "aucun secret"
	sortie "$EXEMPTEES" ABSENT "pas de liste d'exemptées"

	branche "$r" fuite
	jeton_neuf
	commiter "$r" a.txt "token = \"$jeton\""
	commiter "$r" a.txt "retiré"
	fuite_reelle fuite a.txt "jeton ajouté puis retiré"
	sed 's/^/    | /' "$tmp/sortie"

	# Nom de champ et valeur assemblés : ce fichier ne contient aucune affectation en clair.
	ligne_inventee="pass""word: 'Zk9v""Lq2pXw',"
	branche "$r" invente-test
	mkdir -p "$r/tests"
	commiter "$r" tests/x.ts "$ligne_inventee"
	scanner 0 "mot de passe inventé, tests/x.ts → 0" "$r" main invente-test
	sortie "$PROPRE" PRESENT "aucun secret"
	branche "$r" phrase
	mkdir -p "$r/src"
	commiter "$r" src/form.ts "pass""word: 'Le mot de passe actuel est incorrect.',"
	scanner 0 "phrase, src/form.ts → 0" "$r" main phrase
	sortie "$PROPRE" PRESENT "aucun secret"
	branche "$r" invente-source
	mkdir -p "$r/src"
	commiter "$r" src/x.ts "$ligne_inventee"
	scanner 1 "mot de passe inventé, src/x.ts → 1" "$r" main invente-source
	sortie "src/x.ts:1  (generic-password)" PRESENT "fichier et règle"
	branche "$r" env-test
	mkdir -p "$r/tests"
	commiter "$r" tests/.env.test "$ligne_inventee"
	scanner 1 "mot de passe, tests/.env.test → 1" "$r" main env-test
	sortie "tests/.env.test:1  (generic-password)" PRESENT "fichier et règle"

	branche "$r" cote
	commiter "$r" cote.txt "c"
	jeton_neuf
	fusion_qui_ajoute "$r" fusion "token = \"$jeton\"" cote
	fuite_reelle fusion fusion.txt "jeton dans la résolution d'un merge"

	branche "$r" autre-cote
	commiter "$r" autre-cote.txt "c"
	jeton_neuf
	fusion_qui_ajoute "$r" pieuvre "token = \"$jeton\"" cote autre-cote
	fuite_reelle pieuvre fusion.txt "jeton dans un merge à trois parents"

	tout_permis="[extend]
useDefault = true
[allowlist]
paths = ['''.*''']"
	for config in .gitleaks.toml .betterleaks.toml; do
		branche "$r" "config$config"
		commiter "$r" "$config" "$tout_permis"
		jeton_neuf
		commiter "$r" a.txt "token = \"$jeton\""
		fuite_reelle "config$config" a.txt "$config tout permis dans le dépôt"
	done
	for ignore in .gitleaksignore .betterleaksignore; do
		branche "$r" "liste$ignore"
		jeton_neuf
		commiter "$r" a.txt "token = \"$jeton\""
		commiter "$r" "$ignore" "a.txt:github-pat:1
$(git -C "$r" rev-parse HEAD):a.txt:github-pat:1"
		fuite_reelle "liste$ignore" a.txt "$ignore qui nomme le jeton"
	done
	branche "$r" attributs
	commiter "$r" .gitattributes '* -diff'
	jeton_neuf
	commiter "$r" a.txt "token = \"$jeton\""
	fuite_reelle attributs a.txt ".gitattributes qui masque les diffs"

	branche "$r" reglages
	jeton_neuf
	commiter "$r" a.txt "token = \"$jeton\""
	# Scanne la branche reglages de $r sous $reglage.
	fuite_reelle_sous_reglage() {
		scanner 1 "config git ${reglage##*/} → 1" "$r" main reglages
		sortie "a.txt:1  (github-pat)" PRESENT "fichier et règle"
	}
	sous_chaque_reglage "$r" fuite_reelle_sous_reglage "color.ui always" \
		"core.attributesFile $tmp/attributs-sans-diff" "core.attributesFile $tmp/attributs-textconv" \
		"diff.noprefix true" "diff.mnemonicPrefix true" "diff.external true"

	branche "$r" zero
	jeton_neuf
	commiter "$r" zero.txt "token = \"$jeton\"
milieu@fin"
	fuite_reelle zero zero.txt "jeton dans un texte à octet nul"

	branche "$r" binaire
	jeton_neuf
	commiter "$r" u16.txt "$(utf16 "token = \"$jeton\"")"
	scanner 0 "jeton en UTF-16 → 0, non bloquant" "$r" main binaire
	binaire_liste u16.txt "$(court "$r" binaire)" "UTF-16 listé, avec son commit"
	branche "$r" image
	gzip -nc "$scan" >"$r/image.gz"
	git -C "$r" add image.gz
	git -C "$r" commit -q -m "image"
	scanner 0 "archive gzip → 0, non bloquant" "$r" main image
	binaire_liste image.gz "$(court "$r" image)" "archive listée, avec son commit"

	printf '%s\n' "$tout_permis" >"$tmp/tout-permis.toml"
	for var in GITLEAKS_CONFIG BETTERLEAKS_CONFIG; do
		export "$var=$tmp/tout-permis.toml"
		fuite_reelle attributs a.txt "$var tout permis"
		unset "$var"
	done
else
	echo "  sauté : $reel absent (bash install.sh, ou BETTERLEAKS_REEL=<chemin>)"
fi

echo
if [ $echec -eq 0 ]; then echo "$nb cas, tous verts."; else echo "$nb cas, au moins un ECHEC."; fi
exit $echec
