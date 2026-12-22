# Dépendances externes

Tout ce que claude-config installe ou suppose présent hors du dépôt. ⛔ **Rien n'est installé
qui ne figure ici** : un outil ajouté à `install.sh` / `install.ps1` ou à un hook entre dans ce
fichier dans le même commit.

## Installé par claude-config

### betterleaks

| | |
|---|---|
| Ce que c'est | Détecteur de secrets (jetons, clés privées…), successeur de gitleaks |
| Version | **1.9.0**, épinglée dans [`git-hooks/betterleaks.version`](./git-hooks/betterleaks.version) |
| Source | `https://github.com/betterleaks/betterleaks/releases/download/v1.9.0/betterleaks_1.9.0_<plateforme>.tar.gz` (`.zip` sous Windows) |
| Empreinte | sha256 par plateforme dans `git-hooks/betterleaks.version`, recopié du `checksums.txt` de la release. L'installation refuse un asset dont le sha256 diffère |
| Où | `~/.claude/bin/betterleaks` (Windows : `betterleaks.exe`) |
| À quoi il sert | Le garde secrets du `pre-commit` et du `pre-push` globaux (`git-hooks/_garde-secrets`), et le scan des PR (`.github/workflows/scan-secrets.yml`), qui le télécharge sur le runner, au même sha256. Lancé avec `--validation=false` : aucun appel réseau |
| Le refuser | `bash install.sh --sans-externes` / `.\install.ps1 -SansExternes` : rien n'est téléchargé, le garde secrets est désactivé. Choix mémorisé dans `~/.claude/claude-config.sans-externes` ; `--avec-externes` / `-AvecExternes` le défait |
| Le retirer | supprimer `~/.claude/bin/betterleaks` (ou `.exe`), puis relancer l'installation avec `--sans-externes` — sans quoi la passe suivante le repose et, d'ici là, le `pre-commit` refuse les commits et le `pre-push` les pushes |

**Monter de version.** Lire les assets et le `checksums.txt` de la nouvelle release, reporter
version et sha256 dans `git-hooks/betterleaks.version`, vérifier les options du garde sur le
binaire (`betterleaks git --help`), relancer `sh git-hooks/garde-secrets.test.sh` après
l'installation : son essai réel tourne avec le binaire de `~/.claude/bin`.

## Supposé présent — installé par l'utilisateur

| Outil | Qui s'en sert | Sans lui |
|---|---|---|
| Claude Code | tout | l'installation s'arrête (`~/.claude` absent) |
| `git` | installation, hooks git, `statusline.py` | rien ne marche |
| Python 3, bibliothèque standard (`python3` ; `py -3` ou `python` sous Windows) | installation (rendu des fichiers), hooks Claude `*.py` | l'installation s'arrête |
| PowerShell 7 (`pwsh`), Windows | `install.ps1`, hooks `session-git-context.ps1`, `post-write-lint.ps1` | l'installation ne se lance pas |
| Git for Windows (`sh`), Windows | les hooks git, écrits en `sh` | les hooks git ne tournent pas |
| `curl` | `install.sh` (téléchargement de betterleaks), `_garde-public` (visibilité d'un dépôt) | betterleaks non installé ; `_garde-public` se replie sur `gh` |
| `tar`, `shasum` ou `sha256sum` | `install.sh` (extraction, empreinte de betterleaks) | betterleaks non installé |
| `gh`, connecté | `_garde-public` (repli pour la visibilité d'un dépôt) | push bloqué si l'API GitHub ne répond pas non plus |
| `ssh` | `_remote-github` (résolution d'un alias SSH, pour le garde de `main` et `_garde-public`) | un alias vers GitHub n'est pas reconnu |
| `pnpm` | `post-write-lint`, dans un projet AdonisJS | le lint après écriture ne tourne pas |
| `openssl` | `git-hooks/garde-secrets.test.sh`, essai réel seulement | le cas « clé privée PEM » est sauté |
| une instance VictoriaMetrics et son adresse dans `env` | `collecteur-agents.py` | rien n'est envoyé |
| le serveur MCP `chrome-devtools`, connecté | `agents/qa.md`, `skills/piloter-un-navigateur/SKILL.md` | `qa` se replie sur Playwright, ou rend la main |

## Fourni par Claude Code

Les outils et skills natifs que citent `skills/`, `commands/`, `agents/` et `CLAUDE.md`.
⛔ **Un natif cité entre dans ce tableau dans le même commit.**

Au démarrage, quand `claude --version` a changé, le hook `natifs-disparus.py` compare ce tableau
aux outils et skills que la nouvelle version déclare ; la session suivante s'ouvre sur la liste de
ceux qui manquent. Le hook lit les lignes dont la première cellule est un nom entre accents
graves : le nom exact que Claude Code expose, type `outil` ou `skill`.

| Nom | Type | Cité par |
|---|---|---|
| `Bash` | outil | `agents/*.md`, `commands/pr-review.md`, `skills/systematic-debugging/SKILL.md` |
| `Read` | outil | `agents/*.md`, `commands/pr-review.md`, `skills/systematic-debugging/SKILL.md` |
| `Write` | outil | `agents/dev.md`, `agents/tester.md` |
| `Edit` | outil | `agents/dev.md`, `agents/tester.md` |
| `Glob` | outil | `agents/*.md`, `commands/pr-review.md` |
| `Grep` | outil | `agents/ci.md`, `agents/dev.md`, `agents/reviewer.md`, `agents/tester.md`, `commands/pr-review.md`, `skills/systematic-debugging/SKILL.md` |
| `ToolSearch` | outil | `agents/qa.md`, `skills/piloter-un-navigateur/SKILL.md` |
| `TaskStop` | outil | `agents/qa.md` |
| `Monitor` | outil | `skills/traiter-une-review/SKILL.md` |
| `Skill` | outil | `skills/audit-seo/SKILL.md` |
| `Task` | outil | `skills/deleguer/SKILL.md`, `skills/systematic-debugging/SKILL.md` (cité aussi sous son autre nom, `Agent`) |
| `WebSearch` | outil | `skills/systematic-debugging/SKILL.md` |
| `WebFetch` | outil | `skills/systematic-debugging/SKILL.md` |
| `ListAgents` | outil | `CLAUDE.md` |

📌 **Un serveur MCP n'entre pas ici**, même ceux que les agents nomment (`mcp__chrome-devtools__*`) :
Claude Code ne le fournit pas, et il ne figure au démarrage que s'il s'est connecté à temps. Il
va dans « Supposé présent ».
