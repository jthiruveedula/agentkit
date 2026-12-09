<#
.SYNOPSIS
  agentkit installer for Windows -- mirrors install.sh's contract.
.DESCRIPTION
  Symlinks (default) or copies (-Copy) dist/<tool>/ into each tool's global
  config location. Idempotent: re-running never clobbers a file this
  installer didn't create; conflicting existing files are backed up.
.PARAMETER Tools
  Comma-separated: claude,copilot,cursor,antigravity (default: all four)
.PARAMETER Copy
  Copy instead of symlink (use when Developer Mode / symlink privilege is
  unavailable).
.PARAMETER Uninstall
  Remove everything this installer created, restoring any backups.
.PARAMETER Upgrade
  git pull the clone, then re-link using your last-used -Tools, pruning any
  installed entry whose source skill was removed upstream (symlink and
  -Copy installs alike).
.PARAMETER Version
  Show the installed vs. latest released version.
.PARAMETER DryRun
  Print what would happen without touching the filesystem.
.PARAMETER OnDemand
  The default. Install only the Tier 0 skills (skills\manifest.json entries
  with on_demand false), no agents/workflows, and record the verified skill
  index ($STATE\index.json) and this clone's path ($STATE\home). Copilot,
  Cursor and Antigravity get one always-on gateway rule (agentkit-gateway.*)
  that runs scripts\lib\router.py to pick the skills a task needs. Makes no
  network calls. Needs a git clone and python: the manifest must pass
  `python scripts/build.py --verify-manifest`; outside a git checkout it also
  needs a prior `.\install.ps1 attest`. Cannot be combined with -WithExternal
  or -WithBoost. With no flag and no saved mode it is used when this copy can
  run it; otherwise the install falls back to -Full and says why. The mode is
  saved in $STATE\mode and re-applied by later runs and -Upgrade until you
  pass the other flag. Switching modes backs up the old global config to
  $STATE\backups\<UTC timestamp>\ before removing anything no longer wanted
  (including legacy ~\AGENTS.md and copilot-instructions.md).
.PARAMETER Full
  Install every skill plus agents/workflows.
.PARAMETER WithExternal
  Also fetch every source pinned in external/skills.lock.json (requires a
  bash on PATH -- Git Bash/WSL; the sync script itself is POSIX sh).
.PARAMETER WithBoost
  Install jfrog/boost (CLI output compression) and wire it into every
  -Tools target boost supports (claude, cursor, copilot). THIS ACCEPTS
  JFROG'S ONLINE PREVIEW AGREEMENT (boost.jfrog.com/preview-agreement)
  NON-INTERACTIVELY and sends them command metadata (timing, exit codes,
  token savings -- never raw output or file contents). Pass it only once
  you already agree to those terms; never on by default.
.EXAMPLE
  .\install.ps1 -Tools claude,cursor
.EXAMPLE
  .\install.ps1 -OnDemand
.EXAMPLE
  .\install.ps1 attest
.EXAMPLE
  .\install.ps1 -Uninstall
.EXAMPLE
  .\install.ps1 -Upgrade
#>
[CmdletBinding()]
param(
    [string]$Tools = "",
    [switch]$Copy,
    [switch]$Uninstall,
    [switch]$Upgrade,
    [switch]$Version,
    [switch]$DryRun,
    [switch]$WithExternal,
    [switch]$WithBoost,
    [switch]$OnDemand,
    [switch]$Full,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = "Stop"
$AgentkitHome = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dist = Join-Path $AgentkitHome "dist"
$ManifestDir = Join-Path $env:LOCALAPPDATA "agentkit"
$StateDir = $ManifestDir
$ModeFile = Join-Path $StateDir "mode"
$AttestedFile = Join-Path $StateDir "attested.sha256"
$RepoSlug = "jthiruveedula/agentkit"
$KitMode = "full"
$ModeDefaulted = $false
$ManifestSha = ""
$T0Names = @()
$Planning = $false
$Plan = $null
$Action = "install"
foreach ($r in @($Rest)) {
    if ($r -eq "attest") { $Action = "attest" }
    elseif ($r) { [Console]::Error.WriteLine("error: unknown argument '$r'"); exit 2 }
}
$Manifest = Join-Path $ManifestDir "manifest.tsv"
$ToolsFile = Join-Path $ManifestDir "tools"
$ToolsGiven = $PSBoundParameters.ContainsKey("Tools")

$BoostInstallUrl = "https://boost.jfrog.com/install.ps1"
# Pinned SHA-256 of the upstream boost installer (fetched 2026-09-20). No
# versioned installer URL exists -- boost.jfrog.com only serves the rolling
# install.ps1 -- so the installer itself is pinned: it is downloaded to a
# temp file, verified, and only then executed. Refresh:
#   Invoke-WebRequest $BoostInstallUrl -OutFile "$env:TEMP\boost-install.ps1"
#   (Get-FileHash "$env:TEMP\boost-install.ps1" -Algorithm SHA256).Hash
# then update $BoostInstallPs1Sha256 below. A mismatch fails closed -- the
# installer is never executed.
$BoostInstallPs1Sha256 = "4D90B20551257D9FC2493FCBE70DA407B18790E99FCB733DC99E688474DD1CBC"

if ($Full -and $OnDemand) {
    [Console]::Error.WriteLine("error: -OnDemand and -Full are mutually exclusive")
    exit 2
}

function Write-Log($msg) { Write-Host $msg }
function Write-Warn($msg) { Write-Warning $msg }
# Write-Err -- stderr only: Write-Error would throw under $ErrorActionPreference
# = Stop and swallow the explicit exit code.
function Write-Err($msg) { [Console]::Error.WriteLine("error: $msg") }

# Initialize-State -- create the state dir and record file. Runs only after the
# on-demand manifest gate, so a refused install changes nothing.
function Initialize-State {
    if ($DryRun) { return }
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    if (-not (Test-Path $Manifest)) { New-Item -ItemType File -Path $Manifest -Force | Out-Null }
}

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# Get-TreeHash -- digest of a file, or of a dir's sorted relative names plus
# regular-file contents (added, removed or edited files all change it).
function Get-TreeHash([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) { return Get-FileSha256 $Path }
    $root = (Resolve-Path -LiteralPath $Path).Path.TrimEnd('\', '/')
    $rows = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Path -Recurse -Force)) {
        $rel = $f.FullName.Substring($root.Length)
        if ($f.PSIsContainer) { $line = $rel } else { $line = "$(Get-FileSha256 $f.FullName) $rel" }
        $rows += [pscustomobject]@{ Rel = $rel; Line = $line }
    }
    $text = (@($rows | Sort-Object Rel | ForEach-Object { $_.Line })) -join "`n"
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text)) } finally { $sha.Dispose() }
    return ([BitConverter]::ToString($h) -replace '-', '').ToLowerInvariant()
}

function Test-Under([string]$Path, [string]$Base) {
    return $Path.StartsWith($Base.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-CopilotBase { if ($env:COPILOT_HOME) { return $env:COPILOT_HOME }; return Join-Path $env:USERPROFILE ".copilot" }
function Get-CursorBase { if ($env:CURSOR_HOME) { return $env:CURSOR_HOME }; return Join-Path $env:USERPROFILE ".cursor" }
function Get-AntigravityBase { if ($env:ANTIGRAVITY_HOME) { return $env:ANTIGRAVITY_HOME }; return Join-Path $env:USERPROFILE ".gemini" }

# Get-PythonCommand -- the first of python, python3 that actually runs. The
# Windows Store alias (WindowsApps\python.exe) is found by Get-Command but
# exits 9009, so a found command is not enough.
function Get-PythonCommand {
    foreach ($n in "python", "python3") {
        $c = Get-Command $n -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $c) { continue }
        try { & $c.Source -I -c "import sys" 2>$null | Out-Null } catch { continue }
        if ($LASTEXITCODE -eq 0) { return $c }
    }
    return $null
}

# Get-GatewayDest -- where the always-on gateway rule for $GatewayHost lives.
function Get-GatewayDest([string]$GatewayHost) {
    switch ($GatewayHost) {
        "copilot"     { return Join-Path (Get-CopilotBase) "instructions\agentkit-gateway.instructions.md" }
        "cursor"      { return Join-Path (Get-CursorBase) "rules\agentkit-gateway.mdc" }
        "antigravity" { return Join-Path (Get-AntigravityBase) "config\rules\agentkit-gateway.md" }
    }
    return $null
}

# Get-GatewayHostOf -- the host whose gateway rule $Path is, else $null.
function Get-GatewayHostOf([string]$Path) {
    foreach ($h in "copilot", "cursor", "antigravity") { if ($Path -eq (Get-GatewayDest $h)) { return $h } }
    return $null
}

# Write-GatewayRule -- python renders the rule straight to $OutPath (UTF-8, LF;
# PS 5.1 '>' would write UTF-16). False when python or the router is missing
# or the render fails.
function Write-GatewayRule([string]$GatewayHost, [string]$OutPath) {
    $router = Join-Path $AgentkitHome "scripts\lib\router.py"
    $py = Get-PythonCommand
    if (-not $py -or -not (Test-Path -LiteralPath $router)) { return $false }
    $pyName = [System.IO.Path]::GetFileNameWithoutExtension($py.Source)
    try { & $py.Source -I $router gateway --host $GatewayHost --python $pyName --out $OutPath | Out-Null } catch { return $false }
    return ($LASTEXITCODE -eq 0)
}

# Install-GatewayRule -- on-demand only: render the host's gateway rule and copy
# it into place (a copy, so it never points into a moved clone).
function Install-GatewayRule([string]$GatewayHost) {
    if ($script:KitMode -ne "ondemand") { return }
    $dest = Get-GatewayDest $GatewayHost
    if ($script:Planning -or $DryRun) { Install-One (Join-Path $AgentkitHome "scripts\lib\router.py") $dest -ForceCopy; return }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("agentkit-gateway-" + [guid]::NewGuid().ToString("N"))
    if (-not (Write-GatewayRule $GatewayHost $tmp)) {
        Remove-Item -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
        Write-Err "could not render the $GatewayHost gateway rule"
        exit 1
    }
    Install-One $tmp $dest -ForceCopy
    Remove-Item -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
}
# The VS Code user dir older installers wrote copilot files into.
function Get-LegacyCopilotBase {
    $a = $env:APPDATA
    if (-not $a) { $a = Join-Path $env:USERPROFILE "AppData\Roaming" }
    return Join-Path $a "Code\User"
}

# Test-WantSkill -- every skill in full mode, only the Tier 0 ones in ondemand.
function Test-WantSkill([string]$Name) {
    if ($script:KitMode -ne "ondemand") { return $true }
    return (@($script:T0Names) -contains $Name)
}

# Test-ClaudePluginEnabled -- "enabledPlugins": {"agentkit@<marketplace>": true}
# in Claude's settings.json. Regex, tolerant of formatting; never fails the install.
function Test-ClaudePluginEnabled {
    $settings = Join-Path (Get-ClaudeBase) "settings.json"
    if (-not (Test-Path -LiteralPath $settings)) { return $false }
    $raw = Get-Content -LiteralPath $settings -Raw -ErrorAction SilentlyContinue
    if (-not $raw) { return $false }
    return ($raw.Contains('"enabledPlugins"') -and [regex]::IsMatch($raw, '"agentkit@[^"]*"\s*:\s*true'))
}

# Get-ClaudeBase -- mirrors install.sh: $env:CLAUDE_HOME, else ~/.claude.
function Get-ClaudeBase {
    if ($env:CLAUDE_HOME) { return $env:CLAUDE_HOME }
    return Join-Path $env:USERPROFILE ".claude"
}

# Remove-Managed -- delete $Path. A symlink/junction is unlinked with
# .Delete() so Remove-Item -Recurse never descends into its target.
function Remove-Managed([string]$Path) {
    $item = Get-Item $Path -Force
    if ($item.LinkType) { $item.Delete() } else { Remove-Item -Recurse -Force $Path }
}

function Install-One([string]$SourcePath, [string]$DestPath, [switch]$ForceCopy) {
    if (-not (Test-Path $SourcePath)) { return }

    if ($script:Planning) { $script:Plan.Add($DestPath); return }

    $manifestLines = Get-Content $Manifest -ErrorAction SilentlyContinue
    $isOurs = $manifestLines -contains $DestPath

    # State files are copies: skip when already recorded and current.
    if ($ForceCopy -and $isOurs -and (Test-Path -LiteralPath $DestPath -PathType Leaf)) {
        $di = Get-Item -LiteralPath $DestPath -Force
        if (-not $di.LinkType -and (Get-FileSha256 $DestPath) -eq (Get-FileSha256 $SourcePath)) { return }
    }

    if (Test-Path $DestPath) {
        $item = Get-Item $DestPath -Force
        $alreadyLinked = ($item.LinkType -eq "SymbolicLink") -and
            ((Get-Item $item.Target -ErrorAction SilentlyContinue).FullName -eq (Resolve-Path $SourcePath).Path)
        if ($alreadyLinked) { return }

        if (-not $isOurs) {
            $ts = Get-Date -Format "yyyyMMddHHmmss"
            $bak = "$DestPath.bak.$ts"
            Write-Warn "$DestPath exists and is not managed by agentkit -- backing up to $bak"
            if (-not $DryRun) { Move-Item -Force $DestPath $bak }
        } else {
            if (-not $DryRun) { Remove-Managed $DestPath }
        }
    }

    if ($DryRun) { Write-Log "  would install: $DestPath"; return }

    $destDir = Split-Path -Parent $DestPath
    if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }

    if ($Copy -or $ForceCopy) {
        Copy-Item -Recurse -Force $SourcePath $DestPath
    } else {
        try {
            New-Item -ItemType SymbolicLink -Path $DestPath -Target $SourcePath -Force | Out-Null
        } catch {
            Write-Warn "symlink failed (enable Developer Mode or run as admin) -- falling back to copy for $DestPath"
            Copy-Item -Recurse -Force $SourcePath $DestPath
        }
    }
    if (-not $isOurs) { Add-Content -Path $Manifest -Value $DestPath }
    Write-Log "  installed: $DestPath"
}

function Install-Claude {
    Write-Log "claude:"
    $base = Get-ClaudeBase
    if (Test-ClaudePluginEnabled) {
        Write-Warn "the agentkit Claude Code plugin is enabled -- skipping symlinks (one install path per host); disable the plugin to use them"
        return
    }
    Get-ChildItem -Directory (Join-Path $Dist "claude\skills") -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not (Test-WantSkill $_.Name)) { return }
        Install-One $_.FullName (Join-Path $base "skills\$($_.Name)")
    }
    if ($script:KitMode -eq "full") {
        Get-ChildItem -File (Join-Path $Dist "claude\agents") -Filter *.md -ErrorAction SilentlyContinue | ForEach-Object {
            Install-One $_.FullName (Join-Path $base "agents\$($_.Name)")
        }
    }
    # Claude Code lists installed skills itself; don't link AGENTS.md over
    # the user's CLAUDE.md. Undo the link older versions made.
    if ($script:Planning) { return }
    $claudeMd = Join-Path $base "CLAUDE.md"
    $item = Get-Item $claudeMd -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -and $item.Target -eq (Join-Path $AgentkitHome "AGENTS.md")) {
        $bak = Get-ChildItem "$claudeMd.bak.*" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $DryRun) {
            Remove-Item -Force $claudeMd
            if ($bak) { Move-Item -Force $bak.FullName $claudeMd }
        }
        Write-Log "  unlinked legacy CLAUDE.md -> AGENTS.md"
    }
    if ($script:KitMode -eq "ondemand") { Invoke-ClaudeHooks "add" } else { Invoke-ClaudeHooks "remove" }
}

# Invoke-ClaudeHooks add|remove -- mirrors claude_hooks in install.sh. On-demand
# Claude Code loads no skill listing, so the gateway runs as a SessionStart hook
# and the router as a UserPromptSubmit hook in settings.json. router.py edits
# that file: idempotent, it backs the file up under $StateDir\backups first and
# refuses one it cannot parse. The hook command pins the python the gate ran.
# Remove runs only when an agentkit hook is there, so -Full needs no python.
function Invoke-ClaudeHooks([string]$Action) {
    if ($script:Planning) { return }
    $settings = Join-Path (Get-ClaudeBase) "settings.json"
    $router = Join-Path $AgentkitHome "scripts\lib\router.py"
    if ($Action -eq "remove") {
        $raw = $null
        if (Test-Path -LiteralPath $settings) { $raw = Get-Content -LiteralPath $settings -Raw -ErrorAction SilentlyContinue }
        if (-not $raw -or -not [regex]::IsMatch($raw, 'scripts[/\\]+lib[/\\]+router\.py')) { return }
    }
    if ($DryRun) { Write-Log "  would $Action agentkit hooks: $settings"; return }
    $py = Get-PythonCommand
    if (-not $py -or -not (Test-Path -LiteralPath $router)) {
        if ($Action -eq "add") {
            Write-Err "-OnDemand needs python and $router to register its hooks"
            exit 1
        }
        Write-Warn "could not remove the agentkit hooks from $settings (needs python and $router); delete the entries that run scripts/lib/router.py yourself"
        return
    }
    $backups = Join-Path $StateDir "backups"
    if (-not (Test-Path -LiteralPath $backups)) { New-Item -ItemType Directory -Path $backups -Force | Out-Null }
    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
    # stderr is not redirected: under "Stop", Windows PowerShell turns a native
    # command's redirected stderr into a terminating error.
    $out = & $py.Source $router hooks $Action $settings --python $py.Source --backup-dir (Join-Path $backups $stamp)
    if ($LASTEXITCODE -eq 0) {
        foreach ($line in @($out)) { Write-Log "  $line" }
        return
    }
    if ($Action -eq "add") {
        Write-Err "on-demand hooks not registered, so nothing routes to the skills; fix $settings and re-run, or use -Full"
        exit 1
    }
    Write-Warn "could not remove the agentkit hooks from $settings; delete the entries that run scripts/lib/router.py yourself"
}

# Copilot: VS Code reads ~/.copilot/instructions/**/*.instructions.md. The
# _<name>\ Tier 2 dirs hold only reference files, so they are reachable but
# never auto-loaded. No copilot-instructions.md link.
function Install-Copilot {
    Write-Log "copilot:"
    $base = Join-Path (Get-CopilotBase) "instructions"
    $srcDir = Join-Path $Dist "copilot\instructions"
    Get-ChildItem -File $srcDir -Filter *.instructions.md -ErrorAction SilentlyContinue | ForEach-Object {
        $n = $_.Name.Substring(0, $_.Name.Length - ".instructions.md".Length)
        if (-not (Test-WantSkill $n)) { return }
        Install-One $_.FullName (Join-Path $base $_.Name)
        $tier2 = Join-Path $srcDir ("_" + $n)
        if (Test-Path -LiteralPath $tier2 -PathType Container) { Install-One $tier2 (Join-Path $base ("_" + $n)) }
    }
    Install-GatewayRule "copilot"
}

function Install-Cursor {
    Write-Log "cursor:"
    $base = Get-CursorBase
    Get-ChildItem -File (Join-Path $Dist "cursor\rules") -Filter *.mdc -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not (Test-WantSkill $_.BaseName)) { return }
        Install-One $_.FullName (Join-Path $base "rules\$($_.Name)")
    }
    Install-GatewayRule "cursor"
}

function Install-Antigravity {
    Write-Log "antigravity:"
    $base = Get-AntigravityBase
    Get-ChildItem -File (Join-Path $Dist "antigravity\rules") -Filter *.md -ErrorAction SilentlyContinue | ForEach-Object {
        if (-not (Test-WantSkill $_.BaseName)) { return }
        Install-One $_.FullName (Join-Path $base "config\rules\$($_.Name)")
    }
    Install-GatewayRule "antigravity"
    if ($script:KitMode -eq "full") {
        Get-ChildItem -File (Join-Path $Dist "antigravity\workflows") -Filter *.md -ErrorAction SilentlyContinue | ForEach-Object {
            Install-One $_.FullName (Join-Path $base "antigravity\global_workflows\$($_.Name)")
        }
    }
}

# Install-OnDemandState -- ondemand only: a copy of the verified skill index
# and this clone's path, so the gateway can find the Tier 1/2 skills.
function Install-OnDemandState {
    if ($script:KitMode -ne "ondemand") { return }
    Write-Log "on-demand index:"
    $src = Join-Path $AgentkitHome "skills\manifest.json"
    $idx = Join-Path $StateDir "index.json"
    $homeFile = Join-Path $StateDir "home"
    $homeNew = Join-Path $StateDir "home.new"
    $real = (-not $script:Planning) -and (-not $DryRun)
    if ($real) {
        # Install exactly the bytes the gate verified.
        if ((Get-FileSha256 $src) -ne $script:ManifestSha) {
            Write-Err "skills\manifest.json changed after verification -- aborting; re-run"
            exit 1
        }
        Set-Content -Path $homeNew -Value $AgentkitHome
    }
    Install-One $src $idx -ForceCopy
    if ($real) {
        Install-One $homeNew $homeFile -ForceCopy
        Remove-Item -Force $homeNew -ErrorAction SilentlyContinue
    } else {
        Install-One $src $homeFile -ForceCopy
    }
}

# Install-Selected -- every selected tool (and the ondemand index). Used by
# both the write-nothing plan pass and the real pass.
function Install-Selected {
    foreach ($tool in $Tools -split ",") {
        switch ($tool.Trim()) {
            "claude"      { Install-Claude }
            "copilot"     { Install-Copilot }
            "cursor"      { Install-Cursor }
            "antigravity" { Install-Antigravity }
            default       { Write-Warn "unknown tool '$tool', skipping" }
        }
    }
    Install-OnDemandState
}

function Uninstall-All {
    Invoke-ClaudeHooks "remove"
    if (-not (Test-Path $Manifest) -or (Get-Content $Manifest).Count -eq 0) {
        Write-Log "nothing to uninstall (no manifest at $Manifest)"
        return
    }
    Get-Content $Manifest | ForEach-Object {
        $path = $_
        if (-not (Test-Path $path)) { return }
        # The manifest is plain text: only remove what an Install-* function
        # could have written (a recognized layout, no ".." escape).
        if ($path -match '(^|[\\/])\.\.([\\/]|$)') {
            Write-Warn "skipping manifest entry with '..': $path"
            return
        }
        if (-not (Get-DistSourceForCopy $path)) {
            Write-Warn "skipping manifest entry outside the agentkit install locations: $path"
            return
        }
        if ($DryRun) { Write-Log "  would remove: $path"; return }
        Remove-Managed $path
        $bak = Get-ChildItem -Path (Split-Path $path -Parent) -Filter "$(Split-Path $path -Leaf).bak.*" -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($bak) {
            Move-Item -Force $bak.FullName $path
            Write-Log "  removed: $path (restored backup $($bak.Name))"
        } else {
            Write-Log "  removed: $path"
        }
    }
    if (-not $DryRun) { Set-Content -Path $Manifest -Value @() }
    Write-Log "uninstall complete"
}

# Get-DistSourceForCopy -- returns the dist/ (or repo) path a -Copy install
# would have copied $DestPath from, or $null when $DestPath doesn't match a
# known install layout. Mirrors the dest layouts in Install-Claude/Copilot/
# Cursor/Antigravity above; keep in sync when those change.
function Get-DistSourceForCopy([string]$DestPath) {
    $claudeBase = Get-ClaudeBase
    $copilotBase = Get-CopilotBase
    $cursorBase = Get-CursorBase
    $agBase = Get-AntigravityBase
    $legacy = Get-LegacyCopilotBase
    $leaf = Split-Path $DestPath -Leaf
    $parent = Split-Path $DestPath -Parent
    if ($parent -eq (Join-Path $claudeBase "skills")) { return Join-Path $Dist "claude\skills\$leaf" }
    if ($parent -eq (Join-Path $claudeBase "agents")) { return Join-Path $Dist "claude\agents\$leaf" }
    if ($DestPath -eq (Join-Path $claudeBase "CLAUDE.md")) { return Join-Path $AgentkitHome "AGENTS.md" }
    if (Get-GatewayHostOf $DestPath) { return Join-Path $AgentkitHome "scripts\lib\router.py" }
    if ($parent -eq (Join-Path $copilotBase "instructions")) { return Join-Path $Dist "copilot\instructions\$leaf" }
    if ($parent -eq (Join-Path $cursorBase "rules")) { return Join-Path $Dist "cursor\rules\$leaf" }
    if ($parent -eq (Join-Path $agBase "config\rules")) { return Join-Path $Dist "antigravity\rules\$leaf" }
    if ($parent -eq (Join-Path $agBase "antigravity\global_workflows")) { return Join-Path $Dist "antigravity\workflows\$leaf" }
    if ($DestPath -eq (Join-Path $StateDir "index.json")) { return Join-Path $AgentkitHome "skills\manifest.json" }
    if ($DestPath -eq (Join-Path $StateDir "home")) { return $AgentkitHome }
    # Legacy layouts (older installers): still resolvable so uninstall and
    # migration can trace old records back to dist/.
    if ($parent -eq (Join-Path $legacy "instructions")) { return Join-Path $Dist "copilot\instructions\$leaf" }
    if ($DestPath -eq (Join-Path $legacy "copilot-instructions.md")) { return Join-Path $AgentkitHome "AGENTS.md" }
    if ($DestPath -eq (Join-Path $env:USERPROFILE "AGENTS.md")) { return Join-Path $AgentkitHome "AGENTS.md" }
    if ($parent -eq (Join-Path $agBase "rules") -or $parent -eq (Join-Path (Join-Path $env:USERPROFILE ".antigravity") "rules")) { return Join-Path $Dist "antigravity\rules\$leaf" }
    if ($parent -eq (Join-Path $agBase "workflows") -or $parent -eq (Join-Path (Join-Path $env:USERPROFILE ".antigravity") "workflows")) { return Join-Path $Dist "antigravity\workflows\$leaf" }
    return $null
}

# Get-ToolOf -- which -Tools name owns $Path ($null for state files).
function Get-ToolOf([string]$Path) {
    if (Test-Under $Path (Get-ClaudeBase)) { return "claude" }
    if ((Test-Under $Path (Get-CopilotBase)) -or (Test-Under $Path (Get-LegacyCopilotBase))) { return "copilot" }
    if ((Test-Under $Path (Get-CursorBase)) -or $Path -eq (Join-Path $env:USERPROFILE "AGENTS.md")) { return "cursor" }
    if ((Test-Under $Path (Get-AntigravityBase)) -or (Test-Under $Path (Join-Path $env:USERPROFILE ".antigravity"))) { return "antigravity" }
    return $null
}

# Test-LeakPath -- legacy always-loaded paths, removed whichever tools are selected.
function Test-LeakPath([string]$Path) {
    return ($Path -eq (Join-Path $env:USERPROFILE "AGENTS.md")) -or ($Path -eq (Join-Path (Get-LegacyCopilotBase) "copilot-instructions.md"))
}

# Test-Recognized -- a path an Install-* function could have written (a known
# layout, no ".." escape). Same guard uninstall applies.
function Test-Recognized([string]$Path) {
    if ($Path -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
    return [bool](Get-DistSourceForCopy $Path)
}

# Test-Ours -- true when $Path is safe to delete: a link into $AgentkitHome, or
# a copy identical to its dist source (the state home file: to AgentkitHome's
# path). Anything else is user content.
function Test-Ours([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $false }
    if ($item.LinkType) {
        $t = [string]($item.Target | Select-Object -First 1)
        return (Test-Under $t $AgentkitHome)
    }
    if ($Path -eq (Join-Path $StateDir "home")) {
        $c = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
        return ($c -and $c.Trim() -eq $AgentkitHome)
    }
    $gw = Get-GatewayHostOf $Path
    if ($gw) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("agentkit-gateway-" + [guid]::NewGuid().ToString("N"))
        $ok = (Write-GatewayRule $gw $tmp) -and ((Get-FileSha256 $tmp) -eq (Get-FileSha256 $Path))
        Remove-Item -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
        return $ok
    }
    $src = Get-DistSourceForCopy $Path
    if (-not $src -or -not (Test-Path -LiteralPath $src)) { return $false }
    return ((Get-TreeHash $Path) -eq (Get-TreeHash $src))
}

# Drop manifest entries whose source no longer exists in dist/ (the source
# skill/agent was removed upstream) so an upgrade leaves nothing stale.
# Two cases:
#   * symlink installs (default): prune when the link target is under $Dist
#     and no longer exists.
#   * -Copy installs: the manifest only records the destination, so the dist
#     source is re-derived with Get-DistSourceForCopy. An entry is pruned
#     only when the mapping is recognized AND the dist source is gone;
#     anything unrecognized is kept -- better a stale copy than deleting a
#     file we can't trace back to dist/.
function Remove-StaleEntries {
    if (-not (Test-Path $Manifest)) { return }
    $kept = @()
    foreach ($path in (Get-Content $Manifest)) {
        if (-not $path) { continue }
        $stale = $false
        if (Test-Path $path) {
            $item = Get-Item $path -Force -ErrorAction SilentlyContinue
            if ($item -and $item.LinkType -eq "SymbolicLink" -and "$($item.Target)".StartsWith($Dist + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase) -and -not (Test-Path $item.Target)) {
                $stale = $true
            } elseif ($item -and $item.LinkType -ne "SymbolicLink") {
                $src = Get-DistSourceForCopy $path
                if ($src -and -not (Test-Path $src)) { $stale = $true }
            }
        }
        if ($stale) {
            if (-not $DryRun) { Remove-Managed $path }
            Write-Log "  pruned (removed upstream): $path"
        } else {
            $kept += $path
        }
    }
    if (-not $DryRun) { Set-Content -Path $Manifest -Value $kept }
}

function Show-Version {
    Push-Location $AgentkitHome
    try {
        $installed = git describe --tags --always 2>$null
        if (-not $installed) { Write-Log "installed: unknown (not a git clone)"; return }
        Write-Log "installed: $installed"
        git fetch --tags --quiet origin 2>$null
        $latest = (git tag --list "v*" --sort=-v:refname | Select-Object -First 1)
        if ($latest) { Write-Log "latest:    $latest" }
        if ($latest -and $installed -ne $latest) { Write-Log "-> run '.\install.ps1 -Upgrade' to update" }
    } finally { Pop-Location }
}

function Invoke-Upgrade {
    Push-Location $AgentkitHome
    try {
        if (-not (Test-Path ".git")) {
            Write-Error "$AgentkitHome is not a git clone -- can't auto-upgrade; git pull it yourself, or re-clone"
            exit 1
        }
        $before = git rev-parse --short HEAD
        Write-Log "pulling latest agentkit into $AgentkitHome ..."
        if (-not $DryRun) { git pull --ff-only }
        $after = git rev-parse --short HEAD
        if ($before -eq $after) { Write-Log "already up to date ($before)" } else { Write-Log "updated $before -> $after" }
    } finally { Pop-Location }

    if (-not $ToolsGiven -and (Test-Path $ToolsFile)) {
        $script:Tools = Get-Content $ToolsFile -Raw
    }
    if (-not $script:Tools) { $script:Tools = "claude,copilot,cursor,antigravity" }

    # The pull may have changed the manifest: gate again before touching anything.
    if ($KitMode -eq "ondemand") { Test-OnDemandGate }
    Initialize-State
    Remove-StaleEntries
    Invoke-Install
}

# Backup-One -- copy $Path into $Dir keeping its path relative to the profile.
# A link is recorded as a small text file naming its target, not followed.
function Backup-One([string]$Path, [string]$Dir) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return }
    $prefix = $env:USERPROFILE.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if ($Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        $rel = $Path.Substring($prefix.Length)
    } else {
        $rel = "_abs\" + ($Path -replace '^[A-Za-z]:', '' -replace '^[\\/]+', '')
    }
    $out = Join-Path $Dir $rel
    $outDir = Split-Path -Parent $out
    if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
    if ($item.LinkType) {
        Set-Content -LiteralPath "$out.symlink.txt" -Value ([string]($item.Target | Select-Object -First 1))
    } else {
        Copy-Item -LiteralPath $Path -Destination $out -Recurse -Force
    }
}

function Backup-Previous($Stale) {
    $ts = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
    $bdir = Join-Path (Join-Path $StateDir "backups") $ts
    New-Item -ItemType Directory -Path $bdir -Force | Out-Null
    $paths = @($Manifest, $ToolsFile, $ModeFile,
        (Join-Path $env:USERPROFILE "AGENTS.md"),
        (Join-Path (Get-ClaudeBase) "CLAUDE.md"),
        (Join-Path (Get-LegacyCopilotBase) "copilot-instructions.md"),
        (Join-Path (Get-CopilotBase) "copilot-instructions.md"),
        (Join-Path (Get-AntigravityBase) "GEMINI.md"),
        (Join-Path (Get-AntigravityBase) "AGENTS.md"))
    foreach ($p in $paths) { Backup-One $p $bdir }
    foreach ($p in @($Stale)) { Backup-One $p $bdir }
    $script:MigrationBackupDir = $bdir
    Write-Log "migration: backed up the previous global config to $bdir"
}

function Remove-Record([string]$Path) {
    if (-not (Test-Path $Manifest)) { return }
    $kept = @(Get-Content $Manifest -ErrorAction SilentlyContinue | Where-Object { $_ -and $_ -ne $Path })
    Set-Content -Path $Manifest -Value $kept
}

# Update-HookPaths -- mirrors repoint_hooks in install.sh. A Claude Code hook can
# run a file inside a dest this migration removes (README once had the
# context-budget hooks installed from ~/.claude/skills). A hook whose file is
# gone exits 2, and on UserPromptSubmit that blocks every prompt, so point those
# commands at the clone's copy first. $false when they could not be repointed:
# the caller keeps $Path.
function Update-HookPaths([string]$Path) {
    $settings = Join-Path (Get-ClaudeBase) "settings.json"
    $raw = $null
    if (Test-Path -LiteralPath $settings) { $raw = Get-Content -LiteralPath $settings -Raw -ErrorAction SilentlyContinue }
    # Cheap filter: names are plain ASCII, so JSON escaping cannot hide them.
    if (-not $raw -or -not $raw.Contains((Split-Path $Path -Leaf))) { return $true }
    $src = Get-DistSourceForCopy $Path
    $py = Get-PythonCommand
    $router = Join-Path $AgentkitHome "scripts\lib\router.py"
    if ($src -and (Test-Path -LiteralPath $src) -and $py -and (Test-Path -LiteralPath $router)) {
        $bdir = $script:MigrationBackupDir
        if (-not $bdir) {
            $bdir = Join-Path (Join-Path $StateDir "backups") ((Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ"))
        }
        $code = 1
        $out = $null
        # stderr is not redirected (see Invoke-ClaudeHooks).
        try {
            $out = & $py.Source -I $router hooks repoint $settings $Path $src --backup-dir $bdir
            $code = $LASTEXITCODE
        } catch { $code = 1 }
        if ($code -eq 0) {
            foreach ($line in @($out)) { if ("$line" -like "*repointed*") { Write-Log "  $line" } }
            return $true
        }
    }
    $to = if ($src) { $src } else { "the copy in the clone" }
    Write-Warn "kept ${Path}: $settings has hooks that may run files inside it; point them at $to, then re-run .\install.ps1"
    return $false
}

# Remove-MigratedStale -- after the new layout is in place, remove stale dests
# that are ours (restoring the newest .bak.* like uninstall); keep edited ones,
# and keep any that hooks still run files from and could not be repointed.
function Remove-MigratedStale($Stale) {
    foreach ($p in @($Stale)) {
        $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
        if ($null -ne $item) {
            if (Test-Ours $p) {
                if ($DryRun) {
                    Write-Log "  would remove stale: $p"
                } else {
                    if (-not (Update-HookPaths $p)) { continue }
                    Remove-Managed $p
                    $bak = Get-ChildItem -Path (Split-Path $p -Parent) -Filter "$(Split-Path $p -Leaf).bak.*" -ErrorAction SilentlyContinue |
                        Sort-Object Name -Descending | Select-Object -First 1
                    if ($bak) {
                        Move-Item -Force $bak.FullName $p
                        Write-Log "  removed stale: $p (restored backup $($bak.Name))"
                    } else {
                        Write-Log "  removed stale: $p"
                    }
                }
            } else {
                Write-Warn "$p is no longer part of this layout but was modified since install -- leaving it (no longer managed)"
            }
        }
        if (-not $DryRun) { Remove-Record $p }
    }
}

function Invoke-Install {
    Write-Log "agentkit install ($(if ($Copy) {'copy'} else {'link'}) mode, $KitMode) -- tools: $Tools"
    $selected = @($Tools -split "," | ForEach-Object { $_.Trim() })

    # Plan pass: what this run will own. Writes nothing.
    $script:Plan = New-Object 'System.Collections.Generic.List[string]'
    $script:Planning = $true
    try { Install-Selected *> $null } finally { $script:Planning = $false }

    # Stale = recorded dests the plan no longer wants (for the selected tools),
    # plus legacy leak paths and ondemand state files whichever tools are chosen.
    $stale = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path $Manifest) {
        foreach ($p in @(Get-Content $Manifest -ErrorAction SilentlyContinue)) {
            if (-not $p) { continue }
            if ($script:Plan -contains $p) { continue }
            if (-not (Test-Recognized $p)) { continue }
            $t = Get-ToolOf $p
            if ((Test-LeakPath $p) -or (-not $t) -or ($selected -contains $t)) { $stale.Add($p) }
        }
    }
    if ($stale.Count -gt 0) {
        if ($DryRun) {
            Write-Log "migration: would back up the previous global config, then remove $($stale.Count) stale path(s)"
        } else {
            Backup-Previous $stale
        }
    }

    Install-Selected
    Remove-MigratedStale $stale
    if (-not $DryRun) { Set-Content -Path $ModeFile -Value $KitMode -NoNewline }
    if (-not $DryRun) { Set-Content -Path $ToolsFile -Value $Tools -NoNewline }

    if ($WithExternal) {
        Write-Log "fetching pinned external skill sources..."
        $bash = Get-Command bash -ErrorAction SilentlyContinue
        if (-not $bash) {
            Write-Warn "no bash on PATH (install Git for Windows / WSL) -- skipping; run scripts/sync-external.sh manually once bash is available"
        } elseif ($DryRun) {
            Write-Log "  would run: bash scripts/sync-external.sh"
        } else {
            & $bash.Source (Join-Path $AgentkitHome "scripts/sync-external.sh")
            if ($LASTEXITCODE -ne 0) { Write-Warn "sync-external.sh failed -- native skills are still installed; re-run it yourself when ready" }
        }
    }

    if ($WithBoost) { Install-Boost }

    Write-Log "done. re-run any time -- already-linked files are skipped, edits outside agentkit are backed up, never overwritten."
}

# Downloads the boost installer to a temp file (3 attempts with backoff).
# Returns the temp path, or $null when all attempts fail.
function Get-BoostInstaller {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("agentkit-boost-install-" + [guid]::NewGuid().ToString("N") + ".ps1")
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            Invoke-WebRequest -Uri $BoostInstallUrl -OutFile $tmp -UseBasicParsing
            return $tmp
        } catch {
            Write-Warn "boost installer download failed (attempt $attempt/3)"
            if (Test-Path $tmp) { Remove-Item -Force $tmp }
            if ($attempt -lt 3) { Start-Sleep -Seconds ($attempt * 2) }
        }
    }
    return $null
}

# Install-Boost -- installs jfrog/boost if missing, wires it into every
# -Tools target boost supports (claude, cursor, copilot). Accepts JFrog's
# Online Preview Agreement non-interactively -- only reached via -WithBoost,
# which is the consent (see the .PARAMETER WithBoost doc above).
function Install-Boost {
    Write-Log "boost (CLI output compression):"
    if ($DryRun) {
        Write-Log "  would install/wire boost for: $Tools (accepts JFrog's Online Preview Agreement)"
        return
    }

    if (-not (Get-Command boost -ErrorAction SilentlyContinue)) {
        Write-Log "  installing boost (boost.jfrog.com, preview software)..."
        $installer = Get-BoostInstaller
        if (-not $installer) {
            Write-Warn "boost installer download failed -- skipping; re-run with -WithBoost once resolved"
            return
        }
        try {
            $hash = (Get-FileHash -Path $installer -Algorithm SHA256).Hash.ToUpperInvariant()
            if ($hash -ne $BoostInstallPs1Sha256.ToUpperInvariant()) {
                Write-Warn "boost installer SHA-256 mismatch (got $hash) -- refusing to run it; upstream may have changed (see pinning comment)"
                return
            }
            & $installer
        } catch {
            Write-Warn "boost install failed -- skipping; re-run with -WithBoost once resolved"
            return
        } finally {
            if (Test-Path $installer) { Remove-Item -Force $installer }
        }
    }
    if (-not (Get-Command boost -ErrorAction SilentlyContinue)) {
        Write-Warn "boost installed but not on PATH yet -- open a new shell, then run: boost init --accept-terms"
        return
    }

    foreach ($tool in $Tools -split ",") {
        $t = $tool.Trim()
        if ($t -in @("claude", "cursor", "copilot")) {
            & boost init "--$t" --accept-terms *> $null
            if ($LASTEXITCODE -eq 0) {
                Write-Log "  wired: $t (takes effect on its next session/reload)"
            } else {
                Write-Warn "  boost init --$t failed -- see 'boost init --$t -DryRun' for why"
            }
        }
    }
}

# Invoke-Attest -- explicit, network allowed: verify skills\manifest.json's
# Sigstore attestation (same flags as install.sh do_attest) and record its
# sha256 so -OnDemand accepts a copy that is not a git checkout.
function Invoke-Attest {
    $m = Join-Path $AgentkitHome "skills\manifest.json"
    if (-not (Test-Path -LiteralPath $m)) { Write-Err "$m not found; nothing to attest"; exit 1 }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Err "attest needs the GitHub CLI (gh): https://cli.github.com"
        exit 1
    }
    $sha = Get-FileSha256 $m
    if ($DryRun) { Write-Log "would run: gh attestation verify skills\manifest.json --repo $RepoSlug ..."; return }
    & gh attestation verify $m --repo $RepoSlug --signer-workflow "$RepoSlug/.github/workflows/ci.yml" --source-ref refs/heads/main --deny-self-hosted-runners
    if ($LASTEXITCODE -eq 0) {
        if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
        Set-Content -Path $AttestedFile -Value $sha
        Write-Log "attested: $sha"
    } else {
        Remove-Item -Force $AttestedFile -ErrorAction SilentlyContinue
        Write-Err "attestation did not verify; -OnDemand will refuse this copy"
        exit 1
    }
}

# Test-OnDemandGate -- refuse -OnDemand unless skills\manifest.json verifies.
# Runs before ANY filesystem change. Sets ManifestSha and T0Names.
function Test-OnDemandGate {
    $m = Join-Path $AgentkitHome "skills\manifest.json"
    if (-not (Test-Path -LiteralPath $m)) {
        Write-Err "-OnDemand needs skills\manifest.json, which the npm and PyPI packages do not ship; use a git clone: https://github.com/jthiruveedula/agentkit"
        exit 1
    }
    $py = Get-PythonCommand
    if (-not $py) {
        Write-Err "-OnDemand needs python to verify skills\manifest.json; install python or use -Full"
        exit 1
    }
    # -I: ignore cwd and user site, so a stray module cannot shadow the loader.
    $verifier = @'
import hashlib
import sys
from pathlib import Path

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "scripts" / "lib"))
try:
    import manifest

    data = (root / manifest.REL_PATH).read_bytes()
    entries = manifest.verify(data, root)  # the body of manifest.load(root)
except Exception as exc:  # ManifestError, or a missing/odd loader: refuse
    sys.stderr.write("manifest refused: %s\n" % exc)
    sys.exit(3)
print(hashlib.sha256(data).hexdigest())
for e in entries:
    if e["on_demand"] is False and "\n" not in e["name"]:
        print(e["name"])
'@
    $out = $verifier | & $py.Source -I - $AgentkitHome
    if ($LASTEXITCODE -ne 0) {
        Write-Err "skills\manifest.json was refused; no skills were installed. Repair: python scripts/build.py --verify-manifest   (then rebuild with: python scripts/build.py)"
        exit 1
    }
    $lines = @($out | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    if ($lines.Count -lt 1) {
        Write-Err "skills\manifest.json was refused; no skills were installed. Repair: python scripts/build.py --verify-manifest"
        exit 1
    }
    $script:ManifestSha = $lines[0]
    $script:T0Names = @($lines | Select-Object -Skip 1)
    if (-not (Test-Path -LiteralPath (Join-Path $AgentkitHome ".git"))) {
        # Not a local checkout: its owner is someone else, so the signature decides.
        $att = ""
        if (Test-Path -LiteralPath $AttestedFile) {
            $att = Get-Content -LiteralPath $AttestedFile -Raw
            if ($null -eq $att) { $att = "" }
            $att = $att.Trim()
        }
        if (-not $att -or $att -ne $script:ManifestSha) {
            Invoke-GateRefuse "skills\manifest.json is not from a local checkout and has no verified attestation; run .\install.ps1 attest (needs network and gh) or clone the repo"
            return
        }
    }
    # Claude Code routes through hooks in settings.json: refuse before linking
    # anything if that file cannot be parsed, rather than half-install.
    $selected = @($Tools -split "," | ForEach-Object { $_.Trim() })
    if (($selected -contains "claude") -and -not (Test-ClaudePluginEnabled)) {
        $settings = Join-Path (Get-ClaudeBase) "settings.json"
        & $py.Source (Join-Path $AgentkitHome "scripts\lib\router.py") hooks check $settings | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Invoke-GateRefuse "on-demand registers its hooks in $settings, which cannot be parsed"
            return
        }
    }
    # Copilot, Cursor and Antigravity get a rendered rule: render one now so a
    # path the rule cannot quote stops the run before anything is installed.
    if (@($selected | Where-Object { $_ -in "copilot", "cursor", "antigravity" }).Count -gt 0) {
        $probe = Join-Path ([System.IO.Path]::GetTempPath()) ("agentkit-gateway-" + [guid]::NewGuid().ToString("N"))
        $ok = Write-GatewayRule "cursor" $probe
        Remove-Item -Force -LiteralPath $probe -ErrorAction SilentlyContinue
        if (-not $ok) {
            Invoke-GateRefuse "on-demand cannot render the Copilot, Cursor and Antigravity gateway rule"
            return
        }
    }
}

# Invoke-GateRefuse -- an on-demand precondition failed. A defaulted mode (no
# flag, no saved mode) falls back to -Full and says why; -OnDemand or a saved
# ondemand mode stops before anything is changed.
function Invoke-GateRefuse([string]$Why) {
    if ($script:ModeDefaulted) {
        Write-Warn "installing every skill (-Full): on-demand loading is the default, but $Why. Fix it and re-run with -OnDemand"
        $script:KitMode = "full"
        return
    }
    Write-Err "$Why. Nothing was installed"
    exit 1
}

# Set-DefaultMode -- no flag and no saved mode: ondemand, unless something it
# needs is missing; then -Full, saying why. Test-OnDemandGate has the last word.
function Set-DefaultMode {
    $script:ModeDefaulted = $true
    $script:KitMode = "ondemand"
    $why = ""
    if ($WithExternal -or $WithBoost) {
        $why = "-WithExternal and -WithBoost need network access"
    } elseif (-not (Test-Path -LiteralPath (Join-Path $AgentkitHome "skills\manifest.json"))) {
        $why = "skills\manifest.json is not in this copy (the npm and PyPI packages do not ship it)"
    } elseif (-not (Get-PythonCommand)) {
        $why = "python is not installed"
    } elseif (-not (Test-Path -LiteralPath (Join-Path $AgentkitHome ".git"))) {
        $att = ""
        if (Test-Path -LiteralPath $AttestedFile) { $att = [string](Get-Content -LiteralPath $AttestedFile -Raw -ErrorAction SilentlyContinue) }
        if (-not $att.Trim()) { $why = "this copy is not a git clone and has no attestation (.\install.ps1 attest)" }
    }
    if ($why) { Invoke-GateRefuse $why }
}

# Resolve-Mode -- flag, else the saved $STATE\mode, else on-demand (Set-DefaultMode).
function Resolve-Mode {
    if ($OnDemand) {
        $script:KitMode = "ondemand"
    } elseif ($Full) {
        $script:KitMode = "full"
    } else {
        $m = ""
        if (Test-Path -LiteralPath $ModeFile) {
            $m = Get-Content -LiteralPath $ModeFile -Raw -ErrorAction SilentlyContinue
            if ($null -eq $m) { $m = "" }
            $m = $m.Trim()
        }
        if ($m -eq "full" -or $m -eq "ondemand") { $script:KitMode = $m } else { Set-DefaultMode }
    }
    if ($script:KitMode -eq "ondemand" -and ($WithExternal -or $WithBoost)) {
        Write-Err "-WithExternal and -WithBoost need network access and cannot be used in ondemand mode (use -Full)"
        exit 2
    }
}

if ($Action -eq "attest") { Invoke-Attest; exit 0 }

if (-not (Test-Path $Dist)) {
    Write-Error "dist/ not found under $AgentkitHome -- is this a full clone of the agentkit repo?"
    exit 1
}

if ($Uninstall) { Uninstall-All; exit 0 }
if ($Version) { Show-Version; exit 0 }

Resolve-Mode
if ($Upgrade) { Invoke-Upgrade; exit 0 }

if (-not $Tools) { $Tools = "claude,copilot,cursor,antigravity" }
if ($KitMode -eq "ondemand") { Test-OnDemandGate }
Initialize-State
Invoke-Install
