# Les hooks — déclarer, vérifier

> **Comment déclarer un hook dans ce dépôt, et comment vérifier qu'il tourne sur un poste.**
> Ce que fait chaque hook → [README](./README.md#les-hooks).

---

## La procédure, dans cet ordre

1. **Ce qu'appelle un hook d'abord.** Un hook déclaré dont le script ou l'interpréteur manque
   **échoue à chaque appel d'outil**.
2. **Déclarer les hooks** dans l'overlay de l'OS — `settings.macos.json` ou
   `settings.windows.json`. ⛔ Avec `{{CLAUDE_HOME}}` pour le chemin, **jamais un chemin absolu**,
   et l'interpréteur de la plateforme : `python3` sur macOS, `{{PYTHON}}` sous Windows.
   **Puis dans `hooks/hooks.json`**, celui du plugin `atelier`, avec `${CLAUDE_PLUGIN_ROOT}`
   pour le chemin. ⛔ Un hook propre au poste — la télémétrie de `collecteur-agents.py` — n'y
   entre pas. `python3 hooks/hooks-parite.test.py` tombe si les déclarations de macOS et celles du plugin
   divergent.
3. **Rendre la configuration** : `./install.sh` ou `.\install.ps1`.
4. **Vérifier** — la section suivante, qui n'est pas optionnelle.

⚠️ **Les enveloppes `.sh` ne s'exécutent pas sous Windows.** Là-bas, la déclaration appelle le `.py`
directement.

---

## ⛔ La vérification, qui n'est pas optionnelle

**Un hook déclaré dont le script ou le binaire manque échoue à chaque appel d'outil**, et rien ne
le signale : la réponse aboutit, le hook coûte un démarrage d'interpréteur pour rien.

🔴 **Elle se lance après chaque fusion qui touche aux hooks, pas seulement à l'installation.** La
configuration rendue retarde sur le dépôt jusqu'au prochain `install.sh` : un fichier renommé côté
dépôt laisse une déclaration morte côté poste, et le dépôt a l'air propre.

**Sur Unix :**

```bash
python3 - <<'EOF'
import json, os, pathlib, shutil

def cibles_de(commande):
    """Rend les mots d'une commande de hook qui désignent un fichier à trouver.

    Tout mot portant un séparateur de chemin ou une extension de script compte ; à
    défaut le premier mot, qui est alors un binaire cherché dans le PATH.
    """
    mots = [m.strip('"\'') for m in commande.split()]
    chemins = [m for m in mots if "/" in m or "\\" in m or m.endswith((".py", ".sh", ".ps1"))]
    return chemins or mots[:1]

for source in ("settings.json", "settings.local.json"):
    chemin = pathlib.Path.home() / ".claude" / source
    if not chemin.exists():
        continue
    for evenement, blocs in json.loads(chemin.read_text()).get("hooks", {}).items():
        for bloc in blocs:
            for hook in bloc.get("hooks", []):
                for cible in cibles_de(hook.get("command", "")):
                    if not (os.path.exists(cible) or shutil.which(cible)):
                        print(f"MANQUANT  {source:22} {evenement:15} {cible}")
print("verification terminee")
EOF
```

**Sur Windows :**

```powershell
foreach ($source in @("settings.json", "settings.local.json")) {
  $f = Join-Path $HOME ".claude\$source"
  if (-not (Test-Path $f)) { continue }
  $reglages = Get-Content $f -Raw | ConvertFrom-Json
  if (-not $reglages.hooks) { continue }
  $reglages.hooks.PSObject.Properties | ForEach-Object {
    $evenement = $_.Name
    $_.Value | ForEach-Object { $_.hooks } | Where-Object { $_.command } | ForEach-Object {
      $mots = @(($_.command -split '\s+') | ForEach-Object { $_.Trim('"') })
      $cibles = @($mots | Where-Object { $_ -match '[\\/]' -or $_ -match '\.(py|sh|ps1)$' })
      if (-not $cibles) { $cibles = @($mots[0]) }
      foreach ($c in $cibles) {
        if (-not (Test-Path $c) -and -not (Get-Command $c -ErrorAction SilentlyContinue)) {
          "MANQUANT  $source  $evenement  $c"
        }
      }
    }
  }
}
```

⚠️ **Le contrôle regarde chaque mot qui désigne un fichier, pas seulement le premier.** Une commande
de la forme `python3 /chemin/hook.py` — sans guillemets, la forme que l'étape 2 préconise — ne
ferait sinon vérifier que `python3`, qui existe toujours. Et il lit `settings.local.json` en plus de
`settings.json`, les deux pouvant déclarer.

✅ **Aucune ligne `MANQUANT` = les hooks sont installés.**

⚠️ **Installé ne veut pas dire qu'il fait ce qu'il doit.** Ça se vérifie en lançant le hook **tel
que l'hôte le lance** : la commande exacte de sa déclaration dans `settings.json` — `guardrail.py`
appelé directement sur macOS, précédé de `{{PYTHON}}` sous Windows —, avec sur stdin la charge
JSON réelle de l'événement, chemins réels compris (`agent_transcript_path` pour
`collecteur-agents.py`). Ce qui tranche dépend du hook :

- **un hook de garde** (`guardrail.py`, `garde-push.py`) : son **code de sortie** — `2` refuse,
  `0` laisse passer — et le motif qu'il donne (JSON `decision`/`reason` sur stdout et
  `reason` seul sur stderr pour `guardrail.py`, message sur stderr pour `garde-push.py`) ;
- **un hook collecteur** (`collecteur-agents.py`) : il sort toujours `0`, son code ne dit rien. Ce
  qui tranche est ce qu'il a produit — sa ligne `… — envoye` ou `… — en attente`, et
  `~/.claude/telemetrie-agents/en-attente.jsonl` quand l'envoi a échoué.

⚠️ **`guardrail.py` garde un état** (`~/.claude/hook-state/`) et refuse au 4ᵉ appel identique. Le
tester avec `HOME` sur un dossier jetable (`USERPROFILE` sous Windows) et la charge lue depuis un
fichier : sinon les essais donnent un faux refus, s'écrivent dans l'état de la session en cours, et
une charge de refus passée en ligne est bloquée par le `guardrail.py` installé avant d'atteindre
celui qu'on teste. Même piège pour `garde-push.py` : une charge qui cite un de ses motifs, passée en
ligne, est refusée par le `garde-push.py` installé — la lire depuis un fichier.

---

## Ce dont chaque brique a besoin

| Brique | Ce qu'elle demande |
|---|---|
| `guardrail.py` | rien — bibliothèque standard. **Commandes destructrices : outil `Bash` seulement, pas l'outil PowerShell**. Refuse aussi un Write, Edit, MultiEdit ou NotebookEdit qui **ajoute** une exemption `gitleaks:allow` / `betterleaks:allow` : il compte les marqueurs avant et après (fichier sur disque pour Write, cellule pour NotebookEdit) ; une écriture qui conserve leur nombre passe |
| `collecteur-agents.py` | une adresse de collecte dans `env` (dossier perso), et une instance VictoriaMetrics derrière — celle de [claude-code-telemetry](https://github.com/AxiaCoder/claude-code-telemetry), par exemple |
| `session-git-context`, `post-write-lint` | `sh` sur macOS ; `pwsh` (PowerShell 7) sous Windows. `post-write-lint` demande aussi `pnpm` dans un projet AdonisJS |
| `statusline.py` | rien — bibliothèque standard |
| `natifs-disparus.py` | python — bibliothèque standard, et `claude` dans le `PATH`. Garde son état dans `~/.claude/natifs-claude/` ; le supprimer relance le contrôle au démarrage suivant. Sa sonde lance `claude -p` avec `CLAUDE_NATIFS_SONDE=1` — le hook s'y tait — et l'API pointée sur `127.0.0.1:9`, puis le tue dès l'événement `init` |
| `garde-push.py` | python — bibliothèque standard. Refuse une commande de l'agent qui désarmerait `git-hooks/pre-push` ou `git-hooks/pre-commit`, mémo `--sans-externes` compris, et toute commande qui cite `gitleaks:allow` / `betterleaks:allow` ; l'écriture de ce mémo par les outils d'édition est refusée par `permissions.deny` (`settings.base.json`) |
| `git-hooks/` (`pre-push` et le relais `_relais`) | git et `sh` (celui de Git for Windows sous Windows). Hooks git, pas hooks Claude ; chacun relaie au hook du même nom dans `.git/hooks/` du dépôt — détail au README, § Hooks git globaux. Ils sont activés par `install` via `core.hooksPath` global, **sauf si un autre dossier y est déjà déclaré** — l'installation avertit et n'écrase pas. Contrôle : `git config --global --get core.hooksPath` |
| `git-hooks/_garde-public` (lancé par `pre-push`) | `gh` connecté, et la variable `GARDE_PUBLIC_MARQUEURS` qui désigne le fichier de marqueurs du dossier perso. Sans l'un ou l'autre, il laisse passer avec une ligne sur stderr — format et périmètre au README, § Hooks git globaux |
| `git-hooks/_garde-secrets` (lancé par `pre-commit` sur l'indexé, et par `pre-push` sur chaque commit qui part : `rebase --continue`, `cherry-pick` ou `commit-tree` créent des commits sans `pre-commit`) | `~/.claude/bin/betterleaks`, posé par `install` à la version épinglée de `git-hooks/betterleaks.version` ([`DEPENDANCES.md`](./DEPENDANCES.md)). Absent, il **bloque** les commits et les pushes ; installation faite avec `--sans-externes`, il laisse passer avec une ligne sur stderr. Gabarit du rapport : `git-hooks/_garde-secrets.tmpl` ; config fixée par `git-hooks/_garde-secrets.toml` (règles par défaut de betterleaks ; `generic-password` épargne les fichiers de test et les phrases) et liste d'empreintes ignorées vide `git-hooks/_garde-secrets.ignore` — un `.gitleaks.toml`, un `.gitleaksignore` ou une variable `GITLEAKS_*` / `BETTERLEAKS_*` du dépôt sont sans effet |

⚠️ **`OTEL_LOG_TOOL_DETAILS=1` (`settings.base.json`) ne met aujourd'hui que des noms d'agents et de
skills sur les métriques.** Il déverrouille aussi, sur les *événements* et les *traces*, la commande
Bash complète, les chemins de fichiers et les diffs. Les deux sont coupés (`OTEL_LOGS_EXPORTER=none`,
pas d'exporteur de traces) : **qui les active envoie ces contenus aux points de collecte** — le
décider en connaissance de cause, ou retirer ce réglage d'abord.

---

## ⚠️ Un piège qui coûte un essai

**`"hooks": {}` dans un fichier passé à `--settings` ne désactive rien** — les hooks
s'additionnent entre niveaux de réglages. La clé qui coupe est **`disableAllHooks: true`**. Sans
elle, un essai « avec » contre « sans » compare deux fois « avec ».
