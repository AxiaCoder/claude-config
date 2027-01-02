#!/usr/bin/env bash
# Monte claude-config dans un dossier de configuration Claude Code, sur macOS ou Linux.
#
# La cible est, par défaut, ~/.claude-config : une installation isolée, qui ne crée,
# ne déplace ni ne modifie rien dans ~/.claude et ne touche pas à la config git
# globale. Claude Code s'y lance avec CLAUDE_CONFIG_DIR=<cible> claude. --dossier
# choisit une autre cible. --remplacer installe dans ~/.claude lui-même : ses
# fichiers et dossiers en place sont sauvegardés, et git-hooks devient le dossier
# de hooks git global (core.hooksPath), sauf si un autre dossier y est déjà
# déclaré. --cumuler installe aussi dans ~/.claude, mais à côté de ce qui s'y
# trouve. Sans option, une installation déjà faite dans ~/.claude y reste, dans
# son mode.
#
# En cumul, chaque agent, commande et skill du dépôt est lié un par un ; à nom
# égal, celui de l'utilisateur est gardé et le conflit est listé à la fin. Ce qui
# n'est qu'à nous vit dans ~/.claude/claude-config.cumul : CLAUDE.md et CAVEMAN.md
# rendus, lien hooks, et la mémoire de ce qui a été posé (liens.json,
# reglages.json). Le CLAUDE.md de l'utilisateur reçoit une ligne d'import, son
# settings.json ce qui lui manque ; la config git globale n'est pas touchée.
#
# Les cinq dossiers de configuration deviennent des liens symboliques vers ce
# repo. CLAUDE.md, CAVEMAN.md et settings.json sont rendus : ils portent des
# chemins propres à la machine et ne peuvent pas être liés. Le script est
# idempotent.
#
# Le dossier perso, optionnel, porte ce qui est propre à l'utilisateur : ses
# settings.json et settings.macos.json s'ajoutent par-dessus ceux du dépôt, et
# son CLAUDE.md prend la place de {{PERSO_CLAUDE_MD}}, avec {{PERSO}} remplacé
# par le chemin du dossier. Son CLAUDE.complet.md, s'il en a un, remplace tout le
# CLAUDE.md du dépôt et fait ignorer son CLAUDE.md. Il
# est mémorisé dans <cible>/claude-config.perso : les passes suivantes le
# reprennent sans --perso.
#
# betterleaks, à la version et au sha256 de git-hooks/betterleaks.version, est
# téléchargé dans <cible>/bin pour le garde secrets du pre-commit, avec
# --remplacer : les deux autres modes ne téléchargent rien. Inventaire des
# outils externes : DEPENDANCES.md. --sans-externes n'installe rien de ce qui se
# télécharge et désactive le garde secrets ; le choix est mémorisé dans
# <cible>/claude-config.sans-externes, --avec-externes le défait.
#
# Usage : bash install.sh [--dossier <chemin> | --remplacer | --cumuler]
#                         [--perso <dossier>] [--sans-externes | --avec-externes] [--dry-run]

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DEFAUT="$HOME/.claude"
EXTERNES=""
PERSO=""
DOSSIER=""
REMPLACER=0
CUMULER=0
DRY_RUN=0
STAMP="$(date +%Y%m%d-%H%M%S)"
LINKED_DIRS=(agents commands skills hooks git-hooks)

while [ $# -gt 0 ]; do
  case "$1" in
    --perso)   PERSO="$2"; shift 2 ;;
    --dossier)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "--dossier attend un chemin." >&2; exit 1; }
      DOSSIER="$2"; shift 2 ;;
    --remplacer) REMPLACER=1; shift ;;
    --cumuler) CUMULER=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    --sans-externes) EXTERNES=sans; shift ;;
    --avec-externes) EXTERNES=avec; shift ;;
    *) echo "Option inconnue : $1" >&2; exit 1 ;;
  esac
done

if [ -n "$DOSSIER" ] && [ "$REMPLACER" -eq 1 ]; then
  echo "--dossier et --remplacer s'excluent : --remplacer installe dans $CLAUDE_DEFAUT, --dossier ailleurs." >&2
  exit 1
fi

if [ "$CUMULER" -eq 1 ] && { [ -n "$DOSSIER" ] || [ "$REMPLACER" -eq 1 ]; }; then
  echo "--cumuler s'emploie sans --dossier ni --remplacer : il installe dans $CLAUDE_DEFAUT, à côté de ce qui s'y trouve." >&2
  exit 1
fi

DEJA_DANS_DEFAUT=0
[ -L "$CLAUDE_DEFAUT/agents" ] && [ "$(readlink "$CLAUDE_DEFAUT/agents")" = "$REPO/agents" ] && DEJA_DANS_DEFAUT=1

CUMUL_DIR="$CLAUDE_DEFAUT/claude-config.cumul"
if [ "$CUMULER" -eq 1 ]; then
  for dir in agents commands skills; do
    if [ -d "$CLAUDE_DEFAUT/$dir" ] && [ "$(cd "$CLAUDE_DEFAUT/$dir" && pwd -P)" = "$(cd "$REPO/$dir" && pwd -P)" ]; then
      echo "$CLAUDE_DEFAUT/$dir est déjà un lien vers ce dépôt (installation --remplacer) : la désinstaller d'abord (README.md § Maintenance), puis relancer avec --cumuler." >&2
      exit 1
    fi
  done
fi

if [ "$REMPLACER" -eq 1 ] || [ "$CUMULER" -eq 1 ]; then
  CLAUDE_HOME="$CLAUDE_DEFAUT"
elif [ -n "$DOSSIER" ]; then
  case "$DOSSIER" in
    "~") DOSSIER="$HOME" ;;
    "~/"*) DOSSIER="$HOME/${DOSSIER#"~/"}" ;;
    /*) ;;
    *) DOSSIER="$PWD/$DOSSIER" ;;
  esac
  [ -d "$DOSSIER" ] && DOSSIER="$(cd "$DOSSIER" && pwd)"
  CLAUDE_HOME="${DOSSIER%/}"
elif [ "$DEJA_DANS_DEFAUT" -eq 1 ]; then
  CLAUDE_HOME="$CLAUDE_DEFAUT"
  echo "Installation existante dans $CLAUDE_DEFAUT, conservée (--dossier pour en changer)."
elif [ -f "$CUMUL_DIR/liens.json" ]; then
  CUMULER=1
  CLAUDE_HOME="$CLAUDE_DEFAUT"
  echo "Installation cumulée existante dans $CLAUDE_DEFAUT, conservée (--dossier ou --remplacer pour en changer)."
else
  CLAUDE_HOME="$HOME/.claude-config"
fi

REMPLACE=0
[ "$CLAUDE_HOME" = "$CLAUDE_DEFAUT" ] && [ "$CUMULER" -eq 0 ] && REMPLACE=1
# Dossier où vont CLAUDE.md et CAVEMAN.md rendus.
RENDU_DIR="$CLAUDE_HOME"
[ "$CUMULER" -eq 1 ] && RENDU_DIR="$CUMUL_DIR"
PERSO_MEMO="$CLAUDE_HOME/claude-config.perso"
EXTERNES_MEMO="$CLAUDE_HOME/claude-config.sans-externes"
BACKUP_DIR="$CLAUDE_HOME/config-backup-$STAMP"

if [ "$REMPLACE" -eq 1 ]; then
  [ -d "$CLAUDE_HOME" ] || { echo "'$CLAUDE_HOME' n'existe pas." >&2; exit 1; }
fi
PERSO_SOURCE="--perso"
if [ -z "$PERSO" ] && [ -f "$PERSO_MEMO" ]; then
  PERSO="$(cat "$PERSO_MEMO")"
  PERSO_SOURCE="le mémo $PERSO_MEMO — le supprimer pour s'en passer"
fi
if [ -n "$PERSO" ]; then
  [ -d "$PERSO" ] || { echo "Le dossier perso est introuvable à '$PERSO' (lu dans $PERSO_SOURCE). Relance avec --perso <dossier>." >&2; exit 1; }
  PERSO="$(cd "$PERSO" && pwd)"
fi

echo "claude-config -> $CLAUDE_HOME"
[ "$DRY_RUN" -eq 1 ] && echo "(simulation, rien ne sera écrit)"
if [ "$CUMULER" -eq 1 ]; then
  echo "  installation cumulée : ce qui est déjà dans $CLAUDE_DEFAUT est gardé"
elif [ "$REMPLACE" -eq 0 ]; then
  echo "  installation isolée : rien n'est écrit dans $CLAUDE_DEFAUT"
fi

run() { [ "$DRY_RUN" -eq 1 ] || "$@"; }

if [ ! -d "$CLAUDE_HOME" ]; then
  echo "  $(basename "$CLAUDE_HOME") : absent, création de $CLAUDE_HOME"
  run mkdir -p "$CLAUDE_HOME"
fi

PREMIERE=1
[ -L "$CLAUDE_HOME/agents" ] && [ "$(readlink "$CLAUDE_HOME/agents")" = "$REPO/agents" ] && PREMIERE=0
[ "$CUMULER" -eq 1 ] && [ -f "$CUMUL_DIR/liens.json" ] && PREMIERE=0

# À la première passe, les fichiers que l'installation va réécrire sont ceux de
# l'utilisateur : ils partent dans la sauvegarde avant d'être remplacés.
if [ "$PREMIERE" -eq 1 ]; then
  for fichier in CLAUDE.md CAVEMAN.md settings.json; do
    [ "$CUMULER" -eq 1 ] && [ "$fichier" = CAVEMAN.md ] && continue
    if [ -e "$CLAUDE_HOME/$fichier" ]; then
      echo "  $fichier : existant, sauvegardé dans $(basename "$BACKUP_DIR")"
      run mkdir -p "$BACKUP_DIR"
      run cp "$CLAUDE_HOME/$fichier" "$BACKUP_DIR/$fichier"
    fi
  done
fi

# Ce que l'utilisateur garde à la place de ce que porte le dépôt, une ligne par élément.
CONFLITS=""
if [ "$CUMULER" -eq 1 ]; then
  CONFLITS="$(mktemp)"
  trap 'rm -f "$CONFLITS"' EXIT
  run mkdir -p "$CUMUL_DIR"
  python3 - "$CLAUDE_HOME" "$REPO" "$CUMUL_DIR/liens.json" "$CONFLITS" "$DRY_RUN" <<'PY'
import json, os, pathlib, re, sys
home, repo, memo_path, conflicts_path = map(pathlib.Path, sys.argv[1:5])
dry_run = sys.argv[5] == "1"
memo = json.loads(memo_path.read_text(encoding="utf-8")) if memo_path.exists() else {}


def is_ours(path):
    """Tell whether path is a link posed by a previous pass, or the very link this pass would pose."""
    if not path.is_symlink():
        return False
    relative = path.relative_to(home)
    return os.readlink(path) in (memo.get(str(relative)), str(repo / relative))


def agent_name(path):
    """Return the lowercased `name` of an agent file's frontmatter, or its file stem when it has none."""
    text = path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""
    front = re.match(r"\ufeff?---\r?\n(.*?)\r?\n---", text, re.S)
    name = re.search(r"^name:[ \t]*[\"']?([^\"'\r\n#]+)", front.group(1), re.M) if front else None
    return (name.group(1).strip() if name else path.stem).lower()


def user_agents():
    """Return the names of the user's agents, subfolders included."""
    files = (pathlib.Path(base) / name for base, _, names in os.walk(home / "agents") for name in names)
    return {agent_name(path) for path in files if path.suffix == ".md" and not is_ours(path)}


def user_slash_names():
    """Return the lowercased names of the user's commands and skills, which share one namespace."""
    commands = {path.stem.lower() for path in (home / "commands").glob("*.md") if not is_ours(path)}
    skills = {path.parent.name.lower() for path in (home / "skills").glob("*/SKILL.md") if not is_ours(path.parent)}
    return commands | skills


agents, slash = user_agents(), user_slash_names()
items = [(path, agent_name(path) in agents) for path in sorted((repo / "agents").glob("*.md"))]
items += [(path, path.stem.lower() in slash) for path in sorted((repo / "commands").glob("*.md"))]
items += [(path.parent, path.parent.name.lower() in slash) for path in sorted((repo / "skills").glob("*/SKILL.md"))]

wanted, conflicts = {}, []
for source, taken in items:
    relative = str(source.relative_to(repo))
    target = home / relative
    if taken or (os.path.lexists(target) and not is_ours(target)):
        conflicts.append(relative)
    else:
        wanted[relative] = str(source)

stale = [path for kind in ("agents", "commands", "skills") if (home / kind).is_dir()
         for path in sorted((home / kind).iterdir())
         if str(path.relative_to(home)) in memo and str(path.relative_to(home)) not in wanted and is_ours(path)]
added = [relative for relative, source in wanted.items()
         if not (home / relative).is_symlink() or os.readlink(home / relative) != source]



def remember(links):
    """Write the memo of the links posed: relative path to target."""
    memo_path.write_text(json.dumps(links, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


if not dry_run:
    # Les anciens liens restent mémorisés jusqu'au bout : une passe interrompue doit les reconnaître.
    remember({**wanted, **memo})
    for path in stale:
        path.unlink()
    for relative in added:
        target = home / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_symlink():
            target.unlink()
        target.symlink_to(wanted[relative])
    remember(wanted)
conflicts_path.write_text("".join(f"{relative}\n" for relative in conflicts), encoding="utf-8")
print(f"  agents, commands, skills : {len(wanted)} du dépôt, dont {len(added)} à poser ; {len(stale)} à retirer ; {len(conflicts)} en conflit")
PY
  LINKED_DIRS=(hooks)
fi

# De cumuler à remplacer : les liens du cumul partent avant que les dossiers de
# l'utilisateur ne soient sauvegardés, pour que la sauvegarde ne porte que les siens.
if [ "$REMPLACE" -eq 1 ] && [ -f "$CUMUL_DIR/liens.json" ]; then
  echo "  agents, commands, skills : liens de l'installation cumulée retirés"
  run python3 - "$CLAUDE_HOME" "$CUMUL_DIR/liens.json" <<'PY'
import json, os, pathlib, sys
home, memo_path = map(pathlib.Path, sys.argv[1:3])
for relative, target in json.loads(memo_path.read_text(encoding="utf-8")).items():
    path = home / relative
    if path.is_symlink() and os.readlink(path) == target:
        path.unlink()
PY
fi

for dir in "${LINKED_DIRS[@]}"; do
  target="$RENDU_DIR/$dir"
  source="$REPO/$dir"

  if [ -L "$target" ]; then
    if [ "$(readlink "$target")" = "$source" ]; then
      echo "  $dir : lien déjà en place"
      continue
    fi
    echo "  $dir : lien vers une autre cible, remplacement"
    run rm "$target"
  elif [ -e "$target" ]; then
    echo "  $dir : vrai dossier, sauvegarde dans $(basename "$BACKUP_DIR")"
    run mkdir -p "$BACKUP_DIR"
    run mv "$target" "$BACKUP_DIR/$dir"
  else
    echo "  $dir : absent, création du lien"
  fi

  run ln -s "$source" "$target"
done

if [ -n "$PERSO" ] && [ -f "$PERSO/CLAUDE.complet.md" ]; then
  echo "  CLAUDE.md : remplacé par le CLAUDE.complet.md du dossier perso"
  [ -f "$PERSO/CLAUDE.md" ] && echo "  CLAUDE.md : le CLAUDE.md du dossier perso est ignoré, CLAUDE.complet.md le remplace"
else
  echo "  CLAUDE.md : rendu, avec le CLAUDE.md du dossier perso s'il en a un"
fi
run python3 - "$REPO/CLAUDE.md" "$RENDU_DIR/CLAUDE.md" "$PERSO" <<'PY'
import os, pathlib, re, sys
src, dest, perso = sys.argv[1:4]
perso_md = pathlib.Path(perso) / "CLAUDE.md" if perso else None
perso_complet = pathlib.Path(perso) / "CLAUDE.complet.md" if perso else None

def resolve_perso(content):
    """Replace each {{PERSO}} marker and its path tail with the normalized absolute path under perso."""
    def resolve(m):
        tail = m.group("tail")
        path = os.path.normpath(perso + tail)
        return path + "/" if tail.endswith("/") else path
    return re.sub(r"\{\{PERSO\}\}(?P<tail>[\w./\[\]-]*)", resolve, content)

if perso_complet and perso_complet.exists():
    text = resolve_perso(perso_complet.read_text(encoding="utf-8"))
else:
    insert = ""
    if perso_md and perso_md.exists():
        insert = resolve_perso(perso_md.read_text(encoding="utf-8")) + "\n"
    text = re.sub(r"\{\{PERSO_CLAUDE_MD\}\}\r?\n(?:\r?\n)?", lambda m: insert,
                  pathlib.Path(src).read_text(encoding="utf-8"))
if "{{PERSO" in text:
    sys.exit("CLAUDE.md : un marqueur {{PERSO…}} survit au rendu, " + dest + " n'est pas écrit.")
pathlib.Path(dest).write_text(text, encoding="utf-8")
PY

echo "  CAVEMAN.md : copie"
run cp "$REPO/CAVEMAN.md" "$RENDU_DIR/CAVEMAN.md"

if [ "$CUMULER" -eq 1 ]; then
  echo "  CLAUDE.md : le vôtre est gardé, avec une ligne d'import des règles du dépôt"
  run python3 - "$CLAUDE_HOME/CLAUDE.md" <<'PY'
import pathlib, sys
target = pathlib.Path(sys.argv[1])
line = b"@~/.claude/claude-config.cumul/CLAUDE.md"
content = target.read_bytes() if target.exists() else b""
if line not in (existing.strip() for existing in content.splitlines()):
    eol = b"\r\n" if b"\r\n" in content else b"\n"
    gap = b"" if not content else eol if content.endswith(b"\n") else eol * 2
    with target.open("ab") as file:
        file.write(gap + line + eol)
PY
fi

# On repart des réglages en place pour ne pas perdre les clés écrites par le
# harness et que ce repo ne gère pas.
if [ -n "$PERSO" ]; then
  echo "  dossier perso : $PERSO"
  [ "$DRY_RUN" -eq 1 ] || printf '%s\n' "$PERSO" > "$PERSO_MEMO"
fi

echo "  settings.json : base + overlay macOS + dossier perso, fusionnés sur l'existant"
REGLAGES_CUMUL=""
LANCER=(run python3)
# En cumul, la simulation passe aussi par la fusion, sans rien écrire : elle liste les conflits.
if [ "$CUMULER" -eq 1 ]; then
  REGLAGES_CUMUL="$CUMUL_DIR"
  LANCER=(python3)
fi
"${LANCER[@]}" - "$CLAUDE_HOME" "$REPO" "$PERSO" "$REGLAGES_CUMUL" "$CONFLITS" "$DRY_RUN" <<'PY'
import json, os, pathlib, re, sys
home, repo = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
perso = [pathlib.Path(sys.argv[3]) / name for name in ("settings.json", "settings.macos.json")] if sys.argv[3] else []
cumul = pathlib.Path(sys.argv[4]) if sys.argv[4] else None
dry_run = sys.argv[6] == "1"
target = home / "settings.json"
merged = {}
if target.exists():
    if not dry_run:
        (home / "settings.json.prev").write_text(target.read_text(encoding="utf-8"), encoding="utf-8")
    merged = json.loads(target.read_text(encoding="utf-8"))
# En cumul, les couches se fusionnent entre elles d'abord, puis complètent l'existant.
existing = merged
if cumul:
    merged = {}
def add_unique(target_list, items):
    """Append to target_list each item it does not already hold, in order."""
    for item in items:
        if item not in target_list:
            target_list.append(item)


def mod_dirs():
    """Return the absolute paths of the <REPO>/mods/* folders holding a .claude-plugin/plugin.json, sorted."""
    mods = repo / "mods"
    if not mods.is_dir():
        return []
    return sorted(str(path) for path in mods.iterdir()
                  if (path / ".claude-plugin" / "plugin.json").is_file())


MODS = os.pathsep.join(mod_dirs())


# {{REPO}} : les dossiers de `~/.claude` sont des liens vers ce dépôt ; sans
# cette autorisation, une session ouverte ailleurs ne peut pas les suivre.
def render(text):
    """Replace the {{CLAUDE_HOME}}, {{REPO}} and {{MODS}} markers in a layer's raw JSON text, JSON-escaped.

    {{MODS}} becomes the mod folders joined by the platform's path-list separator, "" when there is none.
    In cumulative mode, {{CLAUDE_HOME}}/hooks names our own hooks link, not the user's hooks folder.
    """
    if cumul:
        text = text.replace("{{CLAUDE_HOME}}/hooks", "{{CLAUDE_HOME}}/claude-config.cumul/hooks")
    for marker, value in (("{{CLAUDE_HOME}}", home), ("{{REPO}}", repo), ("{{MODS}}", MODS)):
        text = text.replace(marker, json.dumps(str(value))[1:-1])
    return text


HOOKS_DIRS = {path for base in (home / "hooks", repo / "hooks")
              for path in (os.path.normpath(str(base)), os.path.realpath(str(base)))}
if cumul:
    # Un hook câblé par l'utilisateur vers le dépôt est à lui : seul notre lien compte.
    HOOKS_DIRS = {os.path.normpath(str(cumul / "hooks"))}
HOOKS_MEMO = home / "claude-config.hooks.json"


def hook_key(event, block, hook):
    """Return the canonical identity of a hook: its event, its block's matcher ("" when absent), its command."""
    matcher = block.get("matcher", "") if isinstance(block, dict) else ""
    command = hook.get("command", "") if isinstance(hook, dict) else ""
    return (str(event), str(matcher or ""), str(command))


def read_memo():
    """Return the hook keys rendered by the previous pass, or an empty set when the memo is absent or unreadable.

    An unreadable or malformed memo is reported on stderr and ignored.
    """
    if not HOOKS_MEMO.exists():
        return set()
    try:
        entries = json.loads(HOOKS_MEMO.read_text(encoding="utf-8"))
        return {(str(e["event"]), str(e["matcher"]), str(e["command"])) for e in entries}
    except (OSError, ValueError, TypeError, KeyError) as error:
        print(f"  ATTENTION : {HOOKS_MEMO} illisible ({error}) : ignoré, seuls les hooks sous hooks/ sont reconnus comme les nôtres.", file=sys.stderr)
        return set()


def is_under_hooks_dir(hook):
    """Tell whether a hook's command, markers expanded, names a file under one of HOOKS_DIRS.

    Each absolute word or quoted string of the command is normalized, `\\` read as `/`.
    """
    command = str(hook.get("command", "")) if isinstance(hook, dict) else ""
    for marker, value in (("{{CLAUDE_HOME}}", home), ("{{REPO}}", repo)):
        command = command.replace(marker, str(value))
    for quoted, single, bare in re.findall(r'"([^"]*)"|\'([^\']*)\'|(\S+)', command):
        word = os.path.expanduser((quoted or single or bare).replace("\\", "/"))
        if not os.path.isabs(word):
            continue
        for path in (os.path.normpath(word), os.path.realpath(word)):
            if any(path.startswith(directory + os.sep) for directory in HOOKS_DIRS):
                return True
    return False


def foreign_blocks(event, blocks, memo):
    """Return the blocks of an event stripped of our hooks, blocks left empty dropped.

    Ours: a hook the previous pass rendered from the layers (memo), or one under a hooks dir.
    """
    kept = []
    for block in blocks if isinstance(blocks, list) else []:
        if not isinstance(block, dict):
            continue
        foreign = [hook for hook in block.get("hooks", [])
                   if hook_key(event, block, hook) not in memo and not is_under_hooks_dir(hook)]
        if foreign:
            kept.append({**block, "hooks": foreign})
    return kept


def complete(user, ours, previous, prefix=""):
    """Add to user the keys of ours it does not hold; return (values posed, dotted names of the keys the user keeps).

    previous holds the values posed by the last pass: one still unchanged in user is ours, so it is refreshed,
    or removed when ours no longer has it. Permission lists get our missing items and lose none of the user's.
    env and permissions are completed key by key.
    """
    posed, kept = {}, []
    sections = () if prefix else ("env", "permissions")
    for key, old in previous.items():
        if key in sections or key not in user:
            continue
        if prefix == "permissions." and isinstance(old, list) and isinstance(user[key], list):
            user[key] = [item for item in user[key] if item not in old]
            if old and not user[key]:
                del user[key]
        elif user[key] == old:
            del user[key]
    for key in sections:
        if key not in ours and key not in previous:
            continue
        if not isinstance(user.get(key, {}), dict):
            kept.append(key)
            continue
        section = user.setdefault(key, {})
        posed[key], names = complete(section, ours.get(key, {}), previous.get(key, {}), f"{key}.")
        kept += names
        if not section:
            del user[key]
    for key, value in ours.items():
        if key in sections:
            continue
        if prefix == "permissions." and isinstance(value, list) and isinstance(user.get(key, []), list):
            posed[key] = [item for item in value if item not in user.get(key, [])]
            add_unique(user.setdefault(key, []), value)
        elif key not in user:
            user[key] = posed[key] = value
        elif user[key] != value:
            kept.append(prefix + key)
    return posed, kept


layers = [repo / "settings.base.json", repo / "settings.macos.json", *perso]
# hooks et permissions se rebâtissent à partir des couches : None tant
# qu'aucune couche ne les définit, et l'existant est alors conservé. Des hooks
# existants, seuls ceux d'autres outils sont repris, après ceux des couches.
hooks, permissions = None, None
for layer in layers:
    if not layer.exists():
        continue
    data = json.loads(render(layer.read_text(encoding="utf-8")))
    # env se fusionne clé par clé : un overlay ajoute une variable au socle,
    # il ne remplace pas le bloc entier.
    env = {**merged.get("env", {}), **data.pop("env", {})}
    layer_hooks = data.pop("hooks", None)
    if layer_hooks is not None:
        hooks = hooks if hooks is not None else {}
        for event, blocks in layer_hooks.items():
            add_unique(hooks.setdefault(event, []), blocks)
    layer_permissions = data.pop("permissions", None)
    if layer_permissions is not None:
        permissions = permissions if permissions is not None else {}
        for key, value in layer_permissions.items():
            if isinstance(value, list):
                if not isinstance(permissions.get(key), list):
                    permissions[key] = []
                add_unique(permissions[key], value)
            else:
                permissions[key] = value
    merged.update(data)
    if env:
        merged["env"] = env
# Un {{MODS}} rendu vide, aucun mod : la variable est retirée plutôt que posée vide.
if isinstance(merged.get("env"), dict) and merged["env"].get("CLAUDE_CODE_PLUGIN_DIRS") == "":
    del merged["env"]["CLAUDE_CODE_PLUGIN_DIRS"]
# Variables que le dépôt ne pose plus : la fusion clé par clé les garderait à vie.
# Liste identique dans install.ps1.
RETIRED_ENV = ["CLAUDE_CODE_DISABLE_TERMINAL_TITLE"]
if isinstance(merged.get("env"), dict) and not cumul:
    for name in RETIRED_ENV:
        merged["env"].pop(name, None)
rendered = []
if hooks is not None:
    for event, blocks in hooks.items():
        for block in blocks if isinstance(blocks, list) else []:
            for hook in block.get("hooks", []) if isinstance(block, dict) else []:
                key = dict(zip(("event", "matcher", "command"), hook_key(event, block, hook)))
                if key not in rendered:
                    rendered.append(key)
    memo = read_memo()
    for event, blocks in (existing.get("hooks") or {}).items():
        foreign = foreign_blocks(event, blocks, memo)
        if foreign:
            add_unique(hooks.setdefault(event, []), foreign)
            if cumul:
                # Un hook que l'utilisateur avait déjà reste à lui, même si le dépôt porte le même.
                theirs = {hook_key(event, block, hook) for block in foreign for hook in block["hooks"]}
                rendered = [key for key in rendered if (key["event"], key["matcher"], key["command"]) not in theirs]
    merged["hooks"] = hooks
if permissions is not None:
    merged["permissions"] = permissions
if cumul:
    settings_memo = cumul / "reglages.json"
    previous = json.loads(settings_memo.read_text(encoding="utf-8")) if settings_memo.exists() else {}
    order = list(existing)
    all_hooks = merged.pop("hooks", None)
    posed, kept = complete(existing, merged, previous)
    if all_hooks is not None:
        existing["hooks"] = all_hooks
    merged = {key: existing[key] for key in [*order, *existing] if key in existing}
text = json.dumps(merged, indent=2, ensure_ascii=False)
reste = re.search(r"\{\{[A-Z_]+\}\}", text)
if reste:
    sys.exit(f"settings.json : le marqueur {reste.group(0)} survit au rendu, ~/.claude/settings.json n'est pas écrit.")
if cumul:
    with open(sys.argv[5], "a", encoding="utf-8") as file:
        file.writelines(f"settings.json : {name}\n" for name in kept)
if dry_run:
    sys.exit()
target.write_text(text + "\n", encoding="utf-8")
if hooks is not None:
    HOOKS_MEMO.write_text(json.dumps(rendered, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
if cumul:
    settings_memo.write_text(json.dumps(posed, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY

hooks_path="$CLAUDE_HOME/git-hooks"
actuel="$(git config --global --get core.hooksPath || true)"
if [ "$REMPLACE" -eq 0 ]; then
  echo "  git : core.hooksPath global non touché : garde pre-push non activé (voir --remplacer)"
elif [ -z "$actuel" ]; then
  echo "  git : core.hooksPath global -> $hooks_path"
  run git config --global core.hooksPath "$hooks_path"
elif [ "${actuel%/}" = "$hooks_path" ]; then
  echo "  git : core.hooksPath global déjà en place"
else
  echo "  ATTENTION : core.hooksPath global vaut déjà '$actuel' : laissé tel quel, le garde pre-push n'est pas actif." >&2
fi

# Pose dans <cible>/bin le betterleaks épinglé par git-hooks/betterleaks.version, s'il
# n'y est pas déjà à cette version. Rend 1, avec un message sur stderr, quand il n'a pas
# pu être posé : fichier de version absent, plateforme sans asset, téléchargement,
# sha256 ou extraction en échec. En simulation, annonce l'installation sans rien écrire.
installer_betterleaks() {
  local fichier="$REPO/git-hooks/betterleaks.version" bin="$CLAUDE_HOME/bin/betterleaks"
  local version os arch sha asset url dl obtenu
  if [ ! -f "$fichier" ]; then
    echo "  ATTENTION : betterleaks : $fichier absent, non installé." >&2
    return 1
  fi
  version="$(sed -n 's/^version=//p' "$fichier")"
  case "$(uname -s)" in Darwin) os=darwin ;; Linux) os=linux ;; *) os="" ;; esac
  case "$(uname -m)" in arm64 | aarch64) arch=arm64 ;; x86_64 | amd64) arch=x64 ;; *) arch="" ;; esac
  sha="$(sed -n "s/^${os}_${arch}=//p" "$fichier")"
  if [ -z "$version" ] || [ -z "$os" ] || [ -z "$arch" ] || [ -z "$sha" ]; then
    echo "  ATTENTION : betterleaks : aucun asset épinglé pour $(uname -s)/$(uname -m) dans $fichier, non installé." >&2
    return 1
  fi
  if [ -x "$bin" ] && [ "$("$bin" version 2>/dev/null)" = "$version" ]; then
    echo "  betterleaks : $version déjà en place"
    return 0
  fi
  asset="betterleaks_${version}_${os}_${arch}.tar.gz"
  url="https://github.com/betterleaks/betterleaks/releases/download/v${version}/${asset}"
  echo "  betterleaks : installation de $version ($asset) dans $CLAUDE_HOME/bin"
  [ "$DRY_RUN" -eq 1 ] && return 0
  dl="$(mktemp -d)" || return 1
  if ! curl -fsSL --max-time 120 -o "$dl/$asset" "$url"; then
    echo "  ATTENTION : betterleaks : téléchargement impossible ($url), non installé." >&2
    rm -rf "${dl:?}"
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    obtenu="$(sha256sum "$dl/$asset" | cut -d' ' -f1)"
  else
    obtenu="$(shasum -a 256 "$dl/$asset" | cut -d' ' -f1)"
  fi
  if [ "$obtenu" != "$sha" ]; then
    echo "  ATTENTION : betterleaks : sha256 inattendu pour $asset (attendu $sha, obtenu $obtenu), non installé." >&2
    rm -rf "${dl:?}"
    return 1
  fi
  if ! { tar -xzf "$dl/$asset" -C "$dl" betterleaks && mkdir -p "$CLAUDE_HOME/bin" && mv -f "$dl/betterleaks" "$bin" && chmod +x "$bin"; }; then
    echo "  ATTENTION : betterleaks : extraction de $asset impossible, non installé." >&2
    rm -rf "${dl:?}"
    return 1
  fi
  rm -rf "${dl:?}"
}

GARDE_SECRETS_INACTIF=0
if [ "$REMPLACE" -eq 0 ]; then
  echo "  betterleaks : non installé, hooks git non posés (voir --remplacer)"
else
  case "$EXTERNES" in
    sans)
      echo "  externes : désactivés (--sans-externes), choix mémorisé dans $EXTERNES_MEMO"
      [ "$DRY_RUN" -eq 1 ] || : > "$EXTERNES_MEMO"
      SANS_EXTERNES=1 ;;
    avec)
      echo "  externes : réactivés (--avec-externes)"
      run rm -f "$EXTERNES_MEMO"
      SANS_EXTERNES=0 ;;
    *)
      SANS_EXTERNES=0
      if [ -f "$EXTERNES_MEMO" ]; then SANS_EXTERNES=1; fi ;;
  esac

  if [ "$SANS_EXTERNES" -eq 1 ]; then
    echo "  betterleaks : non installé (sans externes ; --avec-externes pour revenir) : garde secrets désactivé"
    if [ -e "$CLAUDE_HOME/bin/betterleaks" ]; then
      echo "  betterleaks : $CLAUDE_HOME/bin/betterleaks reste en place, le retirer à la main (DEPENDANCES.md)"
    fi
  else
    installer_betterleaks || GARDE_SECRETS_INACTIF=1
  fi
fi

echo
echo "Terminé. Vérifier les liens :"
if [ "$CUMULER" -eq 1 ]; then
  echo "  ls -l '$CLAUDE_HOME/agents' '$CLAUDE_HOME/commands' '$CLAUDE_HOME/skills' '$CUMUL_DIR'"
else
  echo "  ls -l '$CLAUDE_HOME' | grep -E 'agents|commands|skills|hooks'"
fi
if [ "$REMPLACE" -eq 1 ]; then
  echo "  git config --global --get core.hooksPath"
elif [ "$CUMULER" -eq 1 ]; then
  if [ -s "$CONFLITS" ]; then
    echo "Conflits : déjà chez vous, gardés tels quels ; la version du dépôt n'est pas installée :"
    sed 's/^/  - /' "$CONFLITS"
  fi
else
  echo "Lancer Claude Code sur cette configuration :"
  echo "  CLAUDE_CONFIG_DIR='$CLAUDE_HOME' claude"
fi
# Passé de cumuler à remplacer : la mémoire du cumul ne vaut plus.
if [ "$REMPLACE" -eq 1 ] && [ -f "$CUMUL_DIR/liens.json" ]; then
  run rm -f "$CUMUL_DIR/liens.json" "$CUMUL_DIR/reglages.json"
fi
[ -d "$BACKUP_DIR" ] && echo "Sauvegarde : $BACKUP_DIR"
if [ "$GARDE_SECRETS_INACTIF" -eq 1 ]; then
  echo "ATTENTION : garde secrets inactif : betterleaks absent. les commits sont refusés tant qu'il manque : relancer install.sh, ou --sans-externes pour s'en passer." >&2
fi
exit 0
