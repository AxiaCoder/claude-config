<#
.SYNOPSIS
  Monte claude-config dans un dossier de configuration Claude Code sur cette machine.

.DESCRIPTION
  La cible est, par defaut, ~/.claude-config : une installation isolee, qui ne
  cree, ne deplace ni ne modifie rien dans ~/.claude et ne touche pas a la
  config git globale. Claude Code s'y lance avec
  $env:CLAUDE_CONFIG_DIR='<cible>'; claude. Sans option, une installation deja
  faite dans ~/.claude (son agents est une jonction vers ce depot) y reste.
  Les cinq dossiers de configuration deviennent des jonctions vers ce repo.
  CLAUDE.md, CAVEMAN.md et settings.json sont rendus : ils portent des chemins
  propres a la machine et ne peuvent pas etre lies. Le script est idempotent.

.PARAMETER Dossier
  Cible de l'installation isolee, creee si elle manque. Exclut -Remplacer.

.PARAMETER Remplacer
  Installe dans ~/.claude lui-meme : ses fichiers et dossiers en place sont
  sauvegardes, et git-hooks devient le dossier de hooks git global
  (core.hooksPath), sauf si un autre dossier y est deja declare. Exclut -Dossier.

.PARAMETER Cumuler
  Installe dans ~/.claude a cote de ce qui s'y trouve, sans rien en retirer. Les
  agents et commandes du depot y sont copies, les skills montes par jonction ; a
  nom egal, celui de l'utilisateur est garde et le conflit est liste a la fin.
  Une copie modifiee a la main est gardee. Ce qui n'est qu'a nous vit dans
  ~/.claude/claude-config.cumul. CLAUDE.md recoit une ligne d'import,
  settings.json ce qui lui manque ; la config git globale n'est pas touchee.
  Memorise : les passes suivantes y restent sans l'option. Exclut -Dossier et
  -Remplacer.

.PARAMETER Perso
  Dossier perso, optionnel : ses settings.json et settings.windows.json
  s'ajoutent par-dessus ceux du depot, et son CLAUDE.md prend la place de
  {{PERSO_CLAUDE_MD}}, avec {{PERSO}} remplace par le chemin du dossier. Son
  CLAUDE.complet.md, s'il en a un, remplace tout le CLAUDE.md du depot et fait
  ignorer son CLAUDE.md. Memorise dans
  <cible>/claude-config.perso, repris sans -Perso aux passes suivantes.

.PARAMETER SansExternes
  N'installe rien de ce qui se telecharge (betterleaks) et desactive le garde
  secrets du pre-commit. Memorise dans <cible>/claude-config.sans-externes,
  repris aux passes suivantes. Sans effet en installation isolee ou cumulee,
  qui ne telechargent rien. Inventaire des outils externes : DEPENDANCES.md.

.PARAMETER AvecExternes
  Defait -SansExternes : retire le memo et installe betterleaks.

.PARAMETER WhatIfOnly
  Affiche les actions sans rien modifier.

.NOTES
  betterleaks, a la version et au sha256 de git-hooks/betterleaks.version, est
  telecharge dans <cible>/bin pour le garde secrets du pre-commit, avec
  -Remplacer seulement.
#>
#Requires -Version 7
[CmdletBinding()]
param(
  [string] $Dossier = '',
  [switch] $Remplacer,
  [switch] $Cumuler,
  [string] $Perso = '',
  [switch] $SansExternes,
  [switch] $AvecExternes,
  [switch] $WhatIfOnly
)

$ErrorActionPreference = 'Stop'
$Repo        = $PSScriptRoot
$ClaudeDefaut = Join-Path $HOME '.claude'
$LinkedDirs  = 'agents', 'commands', 'skills', 'hooks', 'git-hooks'
$Stamp       = Get-Date -Format 'yyyyMMdd-HHmmss'

function Step([string]$text) { Write-Host "  $text" }

if ($Dossier -and $Remplacer) {
  throw "-Dossier et -Remplacer s'excluent : -Remplacer installe dans $ClaudeDefaut, -Dossier ailleurs."
}
if ($Cumuler -and ($Dossier -or $Remplacer)) {
  throw "-Cumuler s'emploie sans -Dossier ni -Remplacer : il installe dans $ClaudeDefaut, a cote de ce qui s'y trouve."
}

$agentsDefaut = Get-Item (Join-Path $ClaudeDefaut 'agents') -Force -ErrorAction SilentlyContinue
$DejaDansDefaut = [bool]($agentsDefaut -and $agentsDefaut.LinkType -eq 'Junction' -and ($agentsDefaut.Target -contains (Join-Path $Repo 'agents')))
$CumulDir = Join-Path $ClaudeDefaut 'claude-config.cumul'
$LiensMemo = Join-Path $CumulDir 'liens.json'
$Cumul = [bool]$Cumuler
if ($Cumul) {
  foreach ($dir in 'agents', 'commands', 'skills') {
    $item = Get-Item (Join-Path $ClaudeDefaut $dir) -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -and (@($item.Target) -contains (Join-Path $Repo $dir))) {
      throw "$($item.FullName) est deja un lien vers ce depot (installation -Remplacer) : la desinstaller d'abord (README.md, Maintenance), puis relancer avec -Cumuler."
    }
  }
}
if ($Remplacer -or $Cumul) { $ClaudeHome = $ClaudeDefaut }
elseif ($Dossier) {
  if ($Dossier -match '^~([\\/]|$)') { $Dossier = $HOME + $Dossier.Substring(1) }
  $ClaudeHome =[System.IO.Path]::GetFullPath($Dossier, (Get-Location).ProviderPath).TrimEnd('\', '/')
}
elseif ($DejaDansDefaut) {
  $ClaudeHome = $ClaudeDefaut
  Write-Host "Installation existante dans $ClaudeDefaut, conservee (-Dossier pour en changer)."
}
elseif (Test-Path $LiensMemo) {
  $Cumul = $true
  $ClaudeHome = $ClaudeDefaut
  Write-Host "Installation cumulee existante dans $ClaudeDefaut, conservee (-Dossier ou -Remplacer pour en changer)."
}
else { $ClaudeHome = Join-Path $HOME '.claude-config' }

$Remplace = ($ClaudeHome -eq $ClaudeDefaut) -and -not $Cumul
# Dossier ou vont CLAUDE.md et CAVEMAN.md rendus.
$RenduDir = if ($Cumul) { $CumulDir } else { $ClaudeHome }
# Ce que l'utilisateur garde a la place de ce que porte le depot.
$Conflits = New-Object System.Collections.Generic.List[string]
$BackupDir = Join-Path $ClaudeHome "config-backup-$Stamp"

if ($Remplace -and -not (Test-Path $ClaudeHome)) { throw "'$ClaudeHome' n'existe pas." }
# Le lanceur py d'abord : le python.exe de WindowsApps n'est qu'un raccourci vers le Store.
$Python = $null
foreach ($candidat in @(@('py', '-3'), @('python'))) {
  if (-not (Get-Command $candidat[0] -ErrorAction SilentlyContinue)) { continue }
  $arguments = @($candidat | Select-Object -Skip 1) +
    @('-c', 'import sys; assert sys.version_info[0] == 3; print(sys.executable)')
  try {
    $sortie = & $candidat[0] @arguments 2>$null
    $code = $LASTEXITCODE
  } catch { continue }
  $exe = "$(@($sortie)[0])".Trim()
  if ($code -eq 0 -and $exe -and (Test-Path $exe)) { $Python = $exe; break }
}
if (-not $Python) { throw "Python 3 introuvable (ni py -3 ni python). Installe-le, puis relance." }
$PersoMemo = Join-Path $ClaudeHome 'claude-config.perso'
$PersoSource = '-Perso'
if (-not $Perso -and (Test-Path $PersoMemo)) {
  $Perso = "$(Get-Content $PersoMemo -Raw)".Trim()
  $PersoSource = "le memo $PersoMemo -- le supprimer pour s'en passer"
}
if ($Perso) {
  if (-not (Test-Path $Perso -PathType Container)) {
    throw "Le dossier perso est introuvable a '$Perso' (lu dans $PersoSource). Relance avec -Perso <dossier>."
  }
  $Perso = (Resolve-Path $Perso).Path
}

Write-Host "claude-config -> $ClaudeHome"
if ($WhatIfOnly) { Write-Host "(simulation, rien ne sera ecrit)" }
if ($Cumul) { Step "installation cumulee : ce qui est deja dans $ClaudeDefaut est garde" }
elseif (-not $Remplace) { Step "installation isolee : rien n'est ecrit dans $ClaudeDefaut" }
if (-not (Test-Path $ClaudeHome -PathType Container)) {
  Step "$(Split-Path $ClaudeHome -Leaf) : absent, creation de $ClaudeHome"
  if (-not $WhatIfOnly) { New-Item -ItemType Directory -Force -Path $ClaudeHome | Out-Null }
}

# --- Dossiers : sauvegarde puis jonction ---------------------------------
$agents = Get-Item (Join-Path $ClaudeHome 'agents') -Force -ErrorAction SilentlyContinue
$Premiere = -not ($agents -and $agents.LinkType -eq 'Junction' -and ($agents.Target -contains (Join-Path $Repo 'agents')))
if ($Cumul) { $Premiere = -not (Test-Path $LiensMemo) }
# A la premiere passe, les fichiers que l'installation va reecrire sont ceux de
# l'utilisateur : ils partent dans la sauvegarde avant d'etre remplaces.
if ($Premiere) {
  foreach ($fichier in 'CLAUDE.md', 'CAVEMAN.md', 'settings.json') {
    if ($Cumul -and $fichier -eq 'CAVEMAN.md') { continue }
    $existant = Join-Path $ClaudeHome $fichier
    if (Test-Path $existant) {
      Step "$fichier : existant, sauvegarde dans $(Split-Path $BackupDir -Leaf)"
      if (-not $WhatIfOnly) {
        New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
        Copy-Item $existant (Join-Path $BackupDir $fichier)
      }
    }
  }
}
if ($Cumul) {
  $memoLiens = [ordered]@{}
  if (Test-Path $LiensMemo) {
    (Get-Content $LiensMemo -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $memoLiens[$_.Name] = $_.Value }
  }
  function Get-Relative([string] $Base, [string] $Path) {
    <# Returns $Path relative to $Base, with '/' separators. #>
    return [System.IO.Path]::GetRelativePath($Base, $Path).Replace('\', '/')
  }
  function Test-Ours($Item) {
    <# Tells whether an item under ~/.claude was posed by us: a link we recorded, or a copy unchanged since we posed it. #>
    $known = $memoLiens[(Get-Relative $ClaudeHome $Item.FullName)]
    if (-not $known) { return $false }
    if ($Item.LinkType) { return "$(@($Item.Target)[0])" -eq $known }
    if ($Item.PSIsContainer) { return $false }
    return (Get-FileHash -LiteralPath $Item.FullName -Algorithm SHA256).Hash -eq $known
  }
  function Get-AgentName($File) {
    <# Returns the name of an agent file's frontmatter, or its base name when it has none. #>
    $text = "$(Get-Content -LiteralPath $File.FullName -Raw)"
    $front = [regex]::Match($text, '\A\uFEFF?---\r?\n(.*?)\r?\n---', 'Singleline')
    $name = [regex]::Match($front.Groups[1].Value, '(?m)^name:[ \t]*["'']?([^"''\r\n#]+)')
    if ($name.Success) { return $name.Groups[1].Value.Trim() }
    return $File.BaseName
  }
  function Get-Children([string] $Dir, [switch] $Recurse) {
    <# Returns the .md files of $Dir, or nothing when it does not exist. #>
    if (-not (Test-Path $Dir)) { return }
    Get-ChildItem $Dir -Filter '*.md' -File -Force -Recurse:$Recurse
  }
  function Get-Skills([string] $Dir) {
    <# Returns the folders of $Dir that hold a SKILL.md, sorted by name. #>
    if (-not (Test-Path $Dir)) { return }
    Get-ChildItem $Dir -Directory -Force | Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') } | Sort-Object Name
  }

  $nomsAgents = @(Get-Children (Join-Path $ClaudeHome 'agents') -Recurse | Where-Object { -not (Test-Ours $_) } | ForEach-Object { Get-AgentName $_ })
  # Commandes et skills partagent un seul espace de noms.
  $nomsSlash = @(Get-Children (Join-Path $ClaudeHome 'commands') | Where-Object { -not (Test-Ours $_) } | ForEach-Object { $_.BaseName })
  $nomsSlash += @(Get-Skills (Join-Path $ClaudeHome 'skills') | Where-Object { -not (Test-Ours $_) } | ForEach-Object { $_.Name })

  $sources = @(Get-Children (Join-Path $Repo 'agents') | Sort-Object Name | ForEach-Object { @{ Item = $_; Pris = $nomsAgents -contains (Get-AgentName $_) } })
  $sources += @(Get-Children (Join-Path $Repo 'commands') | Sort-Object Name | ForEach-Object { @{ Item = $_; Pris = $nomsSlash -contains $_.BaseName } })
  $sources += @(Get-Skills (Join-Path $Repo 'skills') | ForEach-Object { @{ Item = $_; Pris = $nomsSlash -contains $_.Name } })

  $voulus = [ordered]@{}
  foreach ($source in $sources) {
    $relatif = Get-Relative $Repo $source.Item.FullName
    $existant = Get-Item -LiteralPath (Join-Path $ClaudeHome $relatif) -Force -ErrorAction SilentlyContinue
    if ($source.Pris -or ($existant -and -not (Test-Ours $existant))) { $Conflits.Add($relatif) }
    else { $voulus[$relatif] = $source.Item }
  }
  $perimes = @(foreach ($dir in 'agents', 'commands', 'skills') {
    Get-ChildItem (Join-Path $ClaudeHome $dir) -Force -ErrorAction SilentlyContinue |
      Where-Object {
        $relatif = Get-Relative $ClaudeHome $_.FullName
        $memoLiens.Contains($relatif) -and -not $voulus.Contains($relatif) -and (Test-Ours $_)
      }
  })
  Step "agents, commands, skills : $($voulus.Count) du depot ; $($perimes.Count) a retirer ; $($Conflits.Count) en conflit"

  if (-not $WhatIfOnly) {
    New-Item -ItemType Directory -Force -Path $CumulDir | Out-Null
    foreach ($item in $perimes) {
      # Le seul point de reparse : un Remove-Item recursif suivrait la jonction.
      if ($item.PSIsContainer) { [System.IO.Directory]::Delete($item.FullName) }
      else { [System.IO.File]::Delete($item.FullName) }
    }
    foreach ($cle in @($memoLiens.Keys)) { if (-not $voulus.Contains($cle)) { $memoLiens.Remove($cle) } }
    foreach ($relatif in $voulus.Keys) {
      $source = $voulus[$relatif]
      $target = Join-Path $ClaudeHome $relatif
      New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
      $existant = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
      if ($source.PSIsContainer) {
        $dejaPose = $existant -and @($existant.Target) -contains $source.FullName
        if ($existant -and -not $dejaPose) { [System.IO.Directory]::Delete($target) }
        # Memorisee avant d'etre posee : une jonction sans memoire passerait pour celle de l'utilisateur.
        $memoLiens[$relatif] = $source.FullName
        Set-Content $LiensMemo ($memoLiens | ConvertTo-Json) -Encoding utf8
        if (-not $dejaPose) { New-Item -ItemType Junction -Path $target -Target $source.FullName | Out-Null }
      }
      else {
        if ($existant) { [System.IO.File]::Delete($target) }
        Copy-Item -LiteralPath $source.FullName $target
        $memoLiens[$relatif] = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
      }
      # A chaque element : une passe interrompue doit reconnaitre ce qu'elle a deja pose.
      Set-Content $LiensMemo ($memoLiens | ConvertTo-Json) -Encoding utf8
    }
    if ($voulus.Count -eq 0) { Set-Content $LiensMemo '{}' -Encoding utf8 }
  }
  $LinkedDirs = @('hooks')
}
# De cumuler a remplacer : ce que le cumul a pose part avant que les dossiers de
# l'utilisateur ne soient sauvegardes, pour que la sauvegarde ne porte que les siens.
if ($Remplace -and (Test-Path $LiensMemo)) {
  Step "agents, commands, skills : elements de l'installation cumulee retires"
  if (-not $WhatIfOnly) {
    foreach ($entree in (Get-Content $LiensMemo -Raw | ConvertFrom-Json).PSObject.Properties) {
      $chemin = Join-Path $ClaudeHome $entree.Name
      # Derriere un dossier parent deja lie au depot, le fichier serait celui du depot.
      $parent = Get-Item -LiteralPath (Split-Path $chemin) -Force -ErrorAction SilentlyContinue
      if (-not $parent -or @($parent.Target) -contains (Join-Path $Repo (Split-Path $entree.Name))) { continue }
      $item = Get-Item -LiteralPath $chemin -Force -ErrorAction SilentlyContinue
      if (-not $item) { continue }
      if ($item.LinkType) {
        # Le seul point de reparse : un Remove-Item recursif suivrait la jonction.
        if (@($item.Target) -contains $entree.Value) { [System.IO.Directory]::Delete($item.FullName) }
      }
      elseif (-not $item.PSIsContainer -and (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -eq $entree.Value) {
        [System.IO.File]::Delete($item.FullName)
      }
    }
    Remove-Item -LiteralPath $LiensMemo -Force
  }
}
foreach ($dir in $LinkedDirs) {
  $target = Join-Path $RenduDir $dir
  $source = Join-Path $Repo $dir
  $item   = Get-Item $target -Force -ErrorAction SilentlyContinue

  if ($item -and $item.LinkType -eq 'Junction') {
    if ($item.Target -contains $source) { Step "$dir : jonction deja en place"; continue }
    Step "$dir : jonction vers une autre cible, remplacement"
    # Suppression du seul point de reparse : un Remove-Item recursif risquerait
    # de descendre dans la cible.
    if (-not $WhatIfOnly) { [System.IO.Directory]::Delete($target) }
  }
  elseif ($item) {
    Step "$dir : vrai dossier, sauvegarde dans $(Split-Path $BackupDir -Leaf)"
    if (-not $WhatIfOnly) {
      New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
      Move-Item $target (Join-Path $BackupDir $dir)
    }
  }
  else { Step "$dir : absent, creation de la jonction" }

  if (-not $WhatIfOnly) {
    New-Item -ItemType Junction -Path $target -Target $source | Out-Null
  }
}

# --- Fichiers rendus ------------------------------------------------------
$persoMd = if ($Perso) { Join-Path $Perso 'CLAUDE.md' } else { $null }
$persoComplet = if ($Perso) { Join-Path $Perso 'CLAUDE.complet.md' } else { $null }
$useComplet = $persoComplet -and (Test-Path $persoComplet)

function Resolve-PersoMarker([string] $Text) {
  <# Replaces each {{PERSO}} marker and the path tail following it with the normalized absolute path under $Perso. #>
  # Le marqueur et la suite du chemin partent ensemble : sinon seul le premier
  # separateur passe en Windows et la ligne rendue melange les deux formes.
  [regex]::Replace(
    $Text,
    '\{\{PERSO\}\}(?<tail>[\w./\[\]-]*)',
    { param($m) [System.IO.Path]::GetFullPath($Perso + $m.Groups['tail'].Value.Replace('/', [char]92)) }
  )
}

if ($useComplet) {
  $claudeMd = Resolve-PersoMarker (Get-Content $persoComplet -Raw)
}
else {
  $insert = ''
  if ($persoMd -and (Test-Path $persoMd)) {
    $insert = (Resolve-PersoMarker (Get-Content $persoMd -Raw)) + "`n"
  }
  $claudeMd = [regex]::Replace(
    (Get-Content (Join-Path $Repo 'CLAUDE.md') -Raw),
    '\{\{PERSO_CLAUDE_MD\}\}\r?\n(?:\r?\n)?',
    { param($m) $insert }
  )
}
if ($claudeMd.Contains('{{PERSO')) {
  throw "CLAUDE.md : un marqueur {{PERSO...}} survit au rendu, $(Join-Path $RenduDir 'CLAUDE.md') n'est pas ecrit."
}
if ($useComplet) {
  Step "CLAUDE.md : remplace par le CLAUDE.complet.md du dossier perso"
  if (Test-Path $persoMd) {
    Step "CLAUDE.md : le CLAUDE.md du dossier perso est ignore, CLAUDE.complet.md le remplace"
  }
}
else { Step "CLAUDE.md : rendu, avec le CLAUDE.md du dossier perso s'il en a un" }
if (-not $WhatIfOnly) {
  Set-Content (Join-Path $RenduDir 'CLAUDE.md') $claudeMd -NoNewline -Encoding utf8
  Copy-Item (Join-Path $Repo 'CAVEMAN.md') (Join-Path $RenduDir 'CAVEMAN.md') -Force
}
Step "CAVEMAN.md : copie"
if ($Cumul) {
  Step "CLAUDE.md : le votre est garde, avec une ligne d'import des regles du depot"
  $import = '@~/.claude/claude-config.cumul/CLAUDE.md'
  $votreMd = Join-Path $ClaudeHome 'CLAUDE.md'
  # Lu octet par octet (Latin-1) et complete en fin de fichier : ses octets restent les siens.
  $contenu = if (Test-Path $votreMd) { [System.IO.File]::ReadAllText($votreMd, [System.Text.Encoding]::GetEncoding(28591)) } else { '' }
  $lignes = @($contenu -split '\r?\n' | ForEach-Object { $_.Trim() })
  if (-not $WhatIfOnly -and $lignes -cnotcontains $import) {
    $eol = if ($contenu.Contains("`r`n")) { "`r`n" } else { "`n" }
    $ecart = if (-not $contenu) { '' } elseif ($contenu.EndsWith("`n")) { $eol } else { $eol * 2 }
    $flux = [System.IO.File]::Open($votreMd, [System.IO.FileMode]::Append)
    try {
      $octets = [System.Text.Encoding]::ASCII.GetBytes($ecart + $import + $eol)
      $flux.Write($octets, 0, $octets.Length)
    } finally { $flux.Dispose() }
  }
}

# --- settings.json --------------------------------------------------------
# On repart des reglages en place pour ne pas perdre les cles ecrites par le
# harness et que ce repo ne gere pas.
$settingsPath = Join-Path $ClaudeHome 'settings.json'
$merged = [ordered]@{}
if (Test-Path $settingsPath) {
  # Une seule copie, ecrasee a chaque passe : le dossier horodate est reserve
  # aux vrais dossiers deplaces, qui eux ne se recreent pas.
  if (-not $WhatIfOnly) {
    Copy-Item $settingsPath (Join-Path $ClaudeHome 'settings.json.prev') -Force
  }
  (Get-Content $settingsPath -Raw | ConvertFrom-Json).PSObject.Properties |
    ForEach-Object { $merged[$_.Name] = $_.Value }
}
# En cumul, les couches se fusionnent entre elles d'abord, puis completent l'existant.
$existing = $merged
if ($Cumul) { $merged = [ordered]@{} }
if ($Perso) {
  Step "dossier perso : $Perso"
  if (-not $WhatIfOnly) { Set-Content $PersoMemo $Perso -Encoding utf8 }
}
$layers = @((Join-Path $Repo 'settings.base.json'), (Join-Path $Repo 'settings.windows.json'))
if ($Perso) { $layers += (Join-Path $Perso 'settings.json'), (Join-Path $Perso 'settings.windows.json') }
function ConvertTo-Canonical($Value) {
  <# Returns a copy of $Value whose object properties are sorted by name at every depth. #>
  if ($Value -is [System.Management.Automation.PSCustomObject]) {
    $sorted = [ordered]@{}
    foreach ($property in ($Value.PSObject.Properties | Sort-Object Name -CaseSensitive)) {
      $sorted[$property.Name] = ConvertTo-Canonical $property.Value
    }
    return $sorted
  }
  if ($Value -is [System.Collections.IDictionary]) {
    $sorted = [ordered]@{}
    foreach ($key in ($Value.Keys | Sort-Object -CaseSensitive)) {
      $sorted[$key] = ConvertTo-Canonical $Value[$key]
    }
    return $sorted
  }
  if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
    return , @($Value | ForEach-Object { ConvertTo-Canonical $_ })
  }
  return $Value
}
function Add-Unique($List, $Items) {
  <# Appends to $List each item of $Items not already held, comparing compact JSON with properties sorted, in order. #>
  foreach ($item in $Items) {
    $itemJson = ConvertTo-Json -InputObject (ConvertTo-Canonical $item) -Depth 20 -Compress
    $present = $false
    foreach ($existing in $List) {
      if ((ConvertTo-Json -InputObject (ConvertTo-Canonical $existing) -Depth 20 -Compress) -ceq $itemJson) { $present = $true; break }
    }
    if (-not $present) { [void]$List.Add($item) }
  }
}
function Get-ModDirs {
  <# Returns the full paths of the <Repo>\mods\* folders holding a .claude-plugin\plugin.json, sorted ordinally. #>
  $modsRoot = Join-Path $Repo 'mods'
  if (-not (Test-Path $modsRoot -PathType Container)) { return , @() }
  $dirs = @(Get-ChildItem $modsRoot -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName '.claude-plugin\plugin.json') -PathType Leaf } |
    ForEach-Object { $_.FullName })
  [Array]::Sort($dirs, [StringComparer]::Ordinal)
  return , $dirs
}
$Mods = (Get-ModDirs) -join [IO.Path]::PathSeparator
function Expand-Markers($Text) {
  <# Replaces the {{CLAUDE_HOME}}, {{PYTHON}}, {{MODS}} and {{REPO}} markers in a layer's raw JSON text, backslashes escaped.
     {{MODS}} becomes the mod folders joined by the platform's path-list separator, '' when there is none.
     In cumulative mode, {{CLAUDE_HOME}}\hooks names our own hooks junction, not the user's hooks folder. #>
  if ($Cumul) {
    $Text = $Text.Replace('{{CLAUDE_HOME}}\\hooks', '{{CLAUDE_HOME}}\\claude-config.cumul\\hooks')
    $Text = $Text.Replace('{{CLAUDE_HOME}}/hooks', '{{CLAUDE_HOME}}/claude-config.cumul/hooks')
  }
  $Text = $Text.Replace('{{CLAUDE_HOME}}', $ClaudeHome.Replace('\', '\\'))
  $Text = $Text.Replace('{{PYTHON}}', $Python.Replace('\', '\\'))
  $Text = $Text.Replace('{{MODS}}', $Mods.Replace('\', '\\'))
  # {{REPO}} : les dossiers de ~/.claude sont des jonctions vers ce depot ; sans
  # cette autorisation, une session ouverte ailleurs ne peut pas les suivre.
  return $Text.Replace('{{REPO}}', $Repo.Replace('\', '\\'))
}

$HooksMemo = Join-Path $ClaudeHome 'claude-config.hooks.json'
function Get-HookKey($HookEvent, $Block, $Hook) {
  <# Returns the canonical identity of a hook: its event, its block's matcher ('' when absent) and its command, joined by newlines. #>
  return "$HookEvent`n$([string]$Block.matcher)`n$([string]$Hook.command)"
}
function Read-HooksMemo {
  <# Returns the hook keys rendered by the previous pass; empty when the memo is absent, or unreadable (reported, then ignored). #>
  $keys = New-Object 'System.Collections.Generic.HashSet[string]'
  if (-not (Test-Path $HooksMemo)) { return , $keys }
  try {
    foreach ($entry in @(Get-Content $HooksMemo -Raw | ConvertFrom-Json)) {
      if ($entry -isnot [System.Management.Automation.PSCustomObject] -or
          $null -eq $entry.event -or $null -eq $entry.matcher -or $null -eq $entry.command) { throw 'entree mal formee' }
      [void]$keys.Add("$($entry.event)`n$($entry.matcher)`n$($entry.command)")
    }
  } catch {
    Write-Warning "$HooksMemo illisible ($($_.Exception.Message)) : ignore, seuls les hooks sous hooks/ sont reconnus comme les notres."
    $keys.Clear()
  }
  return , $keys
}
function Test-UnderHooksDir($Hook) {
  <# Tells whether a hook's command, markers expanded, names a file under <ClaudeHome>\hooks or <Repo>\hooks (in cumulative mode, under our own hooks junction only); each rooted word or quoted string is normalized, '\' and '/' alike. #>
  $command = [string]$Hook.command
  $command = $command.Replace('{{CLAUDE_HOME}}', $ClaudeHome).Replace('{{PYTHON}}', $Python).Replace('{{REPO}}', $Repo)
  $sep = [IO.Path]::DirectorySeparatorChar
  $hooksDirs = foreach ($base in $(if ($Cumul) { $CumulDir } else { $ClaudeHome, $Repo })) {
    [IO.Path]::GetFullPath((Join-Path $base 'hooks').Replace('\', '/')).TrimEnd($sep) + $sep
  }
  $comparison = if ($sep -eq '\') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
  foreach ($match in [regex]::Matches($command, '"([^"]*)"|''([^'']*)''|(\S+)')) {
    $word = ($match.Groups[1].Value + $match.Groups[2].Value + $match.Groups[3].Value).Replace('\', '/')
    if ($word -match '^~/') { $word = $HOME.Replace('\', '/') + $word.Substring(1) }
    if (-not [IO.Path]::IsPathRooted($word)) { continue }
    $full = [IO.Path]::GetFullPath($word)
    foreach ($dir in $hooksDirs) { if ($full.StartsWith($dir, $comparison)) { return $true } }
  }
  return $false
}
function Get-ForeignBlocks($HookEvent, $Blocks, $Memo) {
  <# Returns the blocks of an event stripped of our hooks (in $Memo, or under a hooks dir), blocks left empty dropped. #>
  $kept = New-Object System.Collections.Generic.List[object]
  foreach ($block in @($Blocks)) {
    if ($block -isnot [System.Management.Automation.PSCustomObject]) { continue }
    $foreign = @(@($block.hooks) | Where-Object {
      $null -ne $_ -and -not $Memo.Contains((Get-HookKey $HookEvent $block $_)) -and -not (Test-UnderHooksDir $_)
    })
    if ($foreign.Count -eq 0) { continue }
    if ($foreign.Count -eq @($block.hooks).Count) { [void]$kept.Add($block); continue }
    $copy = [ordered]@{}
    foreach ($property in $block.PSObject.Properties) { $copy[$property.Name] = $property.Value }
    $copy['hooks'] = $foreign
    [void]$kept.Add([PSCustomObject]$copy)
  }
  return , $kept
}

function ConvertTo-Ordered($Value) {
  <# Returns a shallow ordered dictionary of an object's properties or a dictionary's entries; empty for $null. #>
  $copy = [ordered]@{}
  if ($Value -is [System.Collections.IDictionary]) { foreach ($key in $Value.Keys) { $copy[$key] = $Value[$key] } }
  elseif ($null -ne $Value) { foreach ($property in $Value.PSObject.Properties) { $copy[$property.Name] = $property.Value } }
  return $copy
}
function Test-SameValue($Left, $Right) {
  <# Tells whether two JSON values are equal, property order aside. #>
  return (ConvertTo-Json -InputObject (ConvertTo-Canonical $Left) -Depth 20 -Compress) -ceq
    (ConvertTo-Json -InputObject (ConvertTo-Canonical $Right) -Depth 20 -Compress)
}
function Complete-Settings($User, $Ours, $Previous, [string] $Prefix = '') {
  <# Adds to $User, in place, the keys of $Ours it does not hold; returns Posed (values posed) and Kept (dotted names the user keeps).
     $Previous holds the values posed by the last pass: one still unchanged in $User is ours, so it is refreshed, or removed
     when $Ours no longer has it. Permission lists get our missing items and lose none of the user's.
     env and permissions are completed key by key. The three arguments are ordered dictionaries. #>
  $posed = [ordered]@{}
  $kept = New-Object System.Collections.Generic.List[string]
  $sections = if ($Prefix) { @() } else { @('env', 'permissions') }
  $isList = { param($v) $v -is [System.Collections.IList] }
  foreach ($key in @($Previous.Keys)) {
    if ($sections -contains $key -or -not $User.Contains($key)) { continue }
    $old = $Previous[$key]
    if ($Prefix -eq 'permissions.' -and (& $isList $old) -and (& $isList $User[$key])) {
      $rest = New-Object System.Collections.Generic.List[object]
      foreach ($item in $User[$key]) {
        $wasOurs = $false
        foreach ($oldItem in $old) { if (Test-SameValue $item $oldItem) { $wasOurs = $true; break } }
        if (-not $wasOurs) { $rest.Add($item) }
      }
      if ($old.Count -gt 0 -and $rest.Count -eq 0) { $User.Remove($key) } else { $User[$key] = $rest }
    }
    elseif (Test-SameValue $User[$key] $old) { $User.Remove($key) }
  }
  foreach ($key in $sections) {
    if (-not $Ours.Contains($key) -and -not $Previous.Contains($key)) { continue }
    if ($User.Contains($key) -and $User[$key] -isnot [System.Management.Automation.PSCustomObject]) { $kept.Add($key); continue }
    $section = ConvertTo-Ordered $User[$key]
    $result = Complete-Settings $section (ConvertTo-Ordered $Ours[$key]) (ConvertTo-Ordered $Previous[$key]) "$key."
    $posed[$key] = $result.Posed
    foreach ($name in $result.Kept) { $kept.Add($name) }
    if ($section.Count -eq 0) { $User.Remove($key) } else { $User[$key] = $section }
  }
  foreach ($key in @($Ours.Keys)) {
    if ($sections -contains $key) { continue }
    $value = $Ours[$key]
    if ($Prefix -eq 'permissions.' -and (& $isList $value) -and (-not $User.Contains($key) -or (& $isList $User[$key]))) {
      $list = New-Object System.Collections.Generic.List[object]
      if ($User.Contains($key)) { foreach ($item in $User[$key]) { $list.Add($item) } }
      $before = $list.Count
      Add-Unique $list $value
      $posed[$key] = $list.GetRange($before, $list.Count - $before)
      $User[$key] = $list
    }
    elseif (-not $User.Contains($key)) { $User[$key] = $value; $posed[$key] = $value }
    elseif (-not (Test-SameValue $User[$key] $value)) { $kept.Add($Prefix + $key) }
  }
  return [PSCustomObject]@{ Posed = $posed; Kept = $kept }
}

# hooks et permissions se rebatissent a partir des couches : $null tant
# qu'aucune couche ne les definit, et l'existant est alors conserve. Des hooks
# existants, seuls ceux d'autres outils sont repris, apres ceux des couches.
$existingHooks = $existing['hooks']
$hooks = $null
$permissions = $null
foreach ($layer in $layers) {
  if (-not (Test-Path $layer)) { continue }
  (Expand-Markers (Get-Content $layer -Raw) | ConvertFrom-Json).PSObject.Properties |
    ForEach-Object {
      if ($_.Name -eq 'hooks') {
        if ($null -eq $hooks) { $hooks = [ordered]@{} }
        foreach ($hookEvent in $_.Value.PSObject.Properties) {
          if (-not $hooks.Contains($hookEvent.Name)) {
            $hooks[$hookEvent.Name] = New-Object System.Collections.Generic.List[object]
          }
          Add-Unique $hooks[$hookEvent.Name] $hookEvent.Value
        }
      } elseif ($_.Name -eq 'permissions') {
        if ($null -eq $permissions) { $permissions = [ordered]@{} }
        foreach ($entry in $_.Value.PSObject.Properties) {
          if ($entry.Value -is [array]) {
            if (-not ($permissions[$entry.Name] -is [System.Collections.Generic.List[object]])) {
              $permissions[$entry.Name] = New-Object System.Collections.Generic.List[object]
            }
            Add-Unique $permissions[$entry.Name] $entry.Value
          } else {
            $permissions[$entry.Name] = $entry.Value
          }
        }
      } elseif ($_.Name -eq 'env') {
        # env se fusionne cle par cle : un overlay ajoute une variable au socle,
        # il ne remplace pas le bloc entier.
        $envMerged = [ordered]@{}
        if ($merged['env']) {
          $merged['env'].PSObject.Properties | ForEach-Object { $envMerged[$_.Name] = $_.Value }
        }
        $_.Value.PSObject.Properties | ForEach-Object { $envMerged[$_.Name] = $_.Value }
        $merged['env'] = [PSCustomObject]$envMerged
      } else {
        $merged[$_.Name] = $_.Value
      }
    }
}
# Un {{MODS}} rendu vide, aucun mod : la variable est retiree plutot que posee vide.
if ($merged['env'] -is [System.Management.Automation.PSCustomObject] -and
    $merged['env'].PSObject.Properties['CLAUDE_CODE_PLUGIN_DIRS'] -and
    $merged['env'].CLAUDE_CODE_PLUGIN_DIRS -ceq '') {
  $merged['env'].PSObject.Properties.Remove('CLAUDE_CODE_PLUGIN_DIRS')
}
# Variables que le depot ne pose plus : la fusion cle par cle les garderait a vie.
# Liste identique dans install.sh.
$retiredEnv = @('CLAUDE_CODE_DISABLE_TERMINAL_TITLE')
if (-not $Cumul -and $merged['env'] -is [System.Management.Automation.PSCustomObject]) {
  foreach ($name in $retiredEnv) {
    if ($merged['env'].PSObject.Properties[$name]) { $merged['env'].PSObject.Properties.Remove($name) }
  }
}
$rendered = New-Object System.Collections.Generic.List[object]
if ($null -ne $hooks) {
  $renderedKeys = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($hookEvent in $hooks.Keys) {
    foreach ($block in $hooks[$hookEvent]) {
      foreach ($hook in @($block.hooks)) {
        if ($null -eq $hook -or -not $renderedKeys.Add((Get-HookKey $hookEvent $block $hook))) { continue }
        [void]$rendered.Add([ordered]@{ event = $hookEvent; matcher = [string]$block.matcher; command = [string]$hook.command })
      }
    }
  }
  $memo = Read-HooksMemo
  if ($existingHooks -is [System.Management.Automation.PSCustomObject]) {
    foreach ($hookEvent in $existingHooks.PSObject.Properties) {
      $foreign = Get-ForeignBlocks $hookEvent.Name $hookEvent.Value $memo
      if ($foreign.Count -eq 0) { continue }
      if (-not $hooks.Contains($hookEvent.Name)) {
        $hooks[$hookEvent.Name] = New-Object System.Collections.Generic.List[object]
      }
      Add-Unique $hooks[$hookEvent.Name] $foreign
      if ($Cumul) {
        # Un hook que l'utilisateur avait deja reste a lui, meme si le depot porte le meme.
        foreach ($block in $foreign) {
          foreach ($hook in @($block.hooks)) {
            $key = Get-HookKey $hookEvent.Name $block $hook
            [void]$rendered.RemoveAll({ param($entry) "$($entry.event)`n$($entry.matcher)`n$($entry.command)" -ceq $key })
          }
        }
      }
    }
  }
  $merged['hooks'] = $hooks
}
if ($null -ne $permissions) { $merged['permissions'] = $permissions }
if ($Cumul) {
  $ReglagesMemo = Join-Path $CumulDir 'reglages.json'
  $previous = ConvertTo-Ordered $(if (Test-Path $ReglagesMemo) { Get-Content $ReglagesMemo -Raw | ConvertFrom-Json })
  $order = @($existing.Keys)
  $merged.Remove('hooks')
  $result = Complete-Settings $existing $merged $previous
  foreach ($name in $result.Kept) { $Conflits.Add("settings.json : $name") }
  if ($null -ne $hooks) { $existing['hooks'] = $hooks }
  $merged = [ordered]@{}
  foreach ($key in @($order) + @($existing.Keys)) {
    if ($existing.Contains($key) -and -not $merged.Contains($key)) { $merged[$key] = $existing[$key] }
  }
  $posedJson = ConvertTo-Json -InputObject $result.Posed -Depth 20
}
$json = $merged | ConvertTo-Json -Depth 20
if ($json -cmatch '\{\{[A-Z_]+\}\}') {
  throw "settings.json : le marqueur $($Matches[0]) survit au rendu, ~/.claude/settings.json n'est pas ecrit."
}
Step "settings.json : base + overlay Windows + dossier perso, fusionnes sur l'existant"
if (-not $WhatIfOnly) { Set-Content $settingsPath $json -Encoding utf8 }
if (-not $WhatIfOnly -and $null -ne $hooks) {
  Set-Content $HooksMemo (ConvertTo-Json -InputObject $rendered.ToArray() -Depth 5) -Encoding utf8
}
if (-not $WhatIfOnly -and $Cumul) { Set-Content $ReglagesMemo $posedJson -Encoding utf8 }

# --- Hooks git globaux -----------------------------------------------------
$hooksPath = (Join-Path $ClaudeHome 'git-hooks').Replace('\', '/')
$actuel = (& git config --global --get core.hooksPath 2>$null)
if (-not $Remplace) {
  Step "git : core.hooksPath global non touche : garde pre-push non active (voir -Remplacer)"
}
elseif (-not $actuel) {
  Step "git : core.hooksPath global -> $hooksPath"
  if (-not $WhatIfOnly) { & git config --global core.hooksPath $hooksPath }
}
elseif ($actuel.Replace('\', '/').TrimEnd('/') -eq $hooksPath) {
  Step "git : core.hooksPath global deja en place"
}
else {
  Write-Warning "core.hooksPath global vaut deja '$actuel' : laisse tel quel, le garde pre-push n'est pas actif."
}

# --- betterleaks, garde secrets du pre-commit ------------------------------

# Pose dans <cible>/bin le betterleaks.exe epingle par git-hooks/betterleaks.version,
# s'il n'y est pas deja a cette version. Rend $false, avec un avertissement, quand il n'a
# pas pu etre pose : fichier de version absent, plateforme sans asset, telechargement,
# sha256 ou extraction en echec. En simulation, annonce l'installation sans rien ecrire.
function Install-Betterleaks {
  $fichier = Join-Path $Repo 'git-hooks/betterleaks.version'
  $bin = Join-Path $ClaudeHome 'bin/betterleaks.exe'
  if (-not (Test-Path $fichier)) {
    Write-Warning "betterleaks : $fichier absent, non installe."
    return $false
  }
  $valeurs = @{}
  foreach ($ligne in Get-Content $fichier) {
    if ($ligne -match '^([a-z0-9_]+)=(.+)$') { $valeurs[$Matches[1]] = $Matches[2].Trim() }
  }
  $arch = switch ($env:PROCESSOR_ARCHITECTURE) { 'ARM64' { 'arm64' } 'AMD64' { 'x64' } default { '' } }
  $version = $valeurs['version']
  $sha = $valeurs["windows_$arch"]
  if (-not $version -or -not $arch -or -not $sha) {
    Write-Warning "betterleaks : aucun asset epingle pour windows/$($env:PROCESSOR_ARCHITECTURE) dans $fichier, non installe."
    return $false
  }
  if (Test-Path $bin) {
    $actuelle = "$(& $bin version 2>$null)".Trim()
    if ($actuelle -eq $version) {
      Step "betterleaks : $version deja en place"
      return $true
    }
  }
  $asset = "betterleaks_${version}_windows_$arch.zip"
  $url = "https://github.com/betterleaks/betterleaks/releases/download/v$version/$asset"
  Step "betterleaks : installation de $version ($asset) dans $(Join-Path $ClaudeHome 'bin')"
  if ($WhatIfOnly) { return $true }
  $dl = Join-Path ([System.IO.Path]::GetTempPath()) "betterleaks-$Stamp"
  New-Item -ItemType Directory -Force -Path $dl | Out-Null
  try {
    try {
      Invoke-WebRequest -Uri $url -OutFile (Join-Path $dl $asset) -UseBasicParsing -TimeoutSec 120
    } catch {
      Write-Warning "betterleaks : telechargement impossible ($url), non installe."
      return $false
    }
    $obtenu = (Get-FileHash (Join-Path $dl $asset) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($obtenu -ne $sha) {
      Write-Warning "betterleaks : sha256 inattendu pour $asset (attendu $sha, obtenu $obtenu), non installe."
      return $false
    }
    try {
      Expand-Archive -Path (Join-Path $dl $asset) -DestinationPath (Join-Path $dl 'x') -Force
      New-Item -ItemType Directory -Force -Path (Join-Path $ClaudeHome 'bin') | Out-Null
      Move-Item -Force (Join-Path $dl 'x/betterleaks.exe') $bin
    } catch {
      Write-Warning "betterleaks : extraction de $asset impossible, non installe."
      return $false
    }
    return $true
  } finally {
    Remove-Item -Recurse -Force $dl -ErrorAction SilentlyContinue
  }
}

$GardeSecretsInactif = $false
if (-not $Remplace) {
  Step "betterleaks : non installe, hooks git non poses (voir -Remplacer)"
}
else {
  $ExternesMemo = Join-Path $ClaudeHome 'claude-config.sans-externes'
  if ($SansExternes) {
    Step "externes : desactives (-SansExternes), choix memorise dans $ExternesMemo"
    if (-not $WhatIfOnly) { Set-Content $ExternesMemo '' -Encoding utf8 }
    $Sans = $true
  }
  elseif ($AvecExternes) {
    Step "externes : reactives (-AvecExternes)"
    if (-not $WhatIfOnly) { Remove-Item $ExternesMemo -Force -ErrorAction SilentlyContinue }
    $Sans = $false
  }
  else {
    $Sans = Test-Path $ExternesMemo
  }

  if ($Sans) {
    Step "betterleaks : non installe (sans externes ; -AvecExternes pour revenir) : garde secrets desactive"
    if (Test-Path (Join-Path $ClaudeHome 'bin/betterleaks.exe')) {
      Step "betterleaks : $(Join-Path $ClaudeHome 'bin/betterleaks.exe') reste en place, le retirer a la main (DEPENDANCES.md)"
    }
  }
  elseif (-not (Install-Betterleaks)) {
    $GardeSecretsInactif = $true
  }
}

Write-Host ""
Write-Host "Termine. Verifier les liens :"
$aVerifier = if ($Cumul) { "'$CumulDir', '$(Join-Path $ClaudeHome 'skills')'" } else { "'$ClaudeHome'" }
Write-Host "  Get-ChildItem $aVerifier -Force | Where-Object LinkType | Select-Object Name, LinkType, Target"
if ($Remplace) { Write-Host "  git config --global --get core.hooksPath" }
elseif ($Cumul) {
  if ($Conflits.Count -gt 0) {
    Write-Host "Conflits : deja chez vous, gardes tels quels ; la version du depot n'est pas installee :"
    foreach ($conflit in $Conflits) { Write-Host "  - $conflit" }
  }
}
else {
  Write-Host "Lancer Claude Code sur cette configuration :"
  Write-Host "  `$env:CLAUDE_CONFIG_DIR='$ClaudeHome'; claude"
}
if (Test-Path $BackupDir) { Write-Host "Sauvegarde : $BackupDir" }
if ($GardeSecretsInactif) {
  Write-Warning "garde secrets inactif : betterleaks absent. les commits sont refuses tant qu'il manque : relancer install.ps1, ou -SansExternes pour s'en passer."
}
