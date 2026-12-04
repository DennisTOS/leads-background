# leads-background update script v2 (Windows / PowerShell) - hardened
#
# Security features:
#   1. Atomic write: download to temp -> validate -> Move-Item replace (never leaves a truncated file)
#   2. Content validation: SKILL.md must start with --- and contain name: leads-background
#   3. Hash verification: if SHA256SUMS is reachable (primary source only), downloads are verified
#   4. Mirrors are opt-in (-AllowMirror); .sh / .ps1 executables are NEVER fetched from mirrors
#   5. Automatic backup before overwrite (keeps latest 3 .bak files)
#   6. Script updates itself LAST (downloads to .new, replaced at the very end)
#   7. Single-target failure no longer aborts the remaining targets
#   8. TLS 1.2 forced; optional -Proxy parameter (system proxy is used by default)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File update.ps1              update all installed Agents
#   powershell -ExecutionPolicy Bypass -File update.ps1 -q           quiet mode
#   powershell -ExecutionPolicy Bypass -File update.ps1 codex        update only the specified Agent
#   powershell -ExecutionPolicy Bypass -File update.ps1 -dir C:\custom\path
#   powershell -ExecutionPolicy Bypass -File update.ps1 -AllowMirror allow third-party mirrors
#   powershell -ExecutionPolicy Bypass -File update.ps1 -Proxy http://127.0.0.1:7890
#   powershell -ExecutionPolicy Bypass -File update.ps1 -NoBackup    skip backups (not recommended)
param(
    [switch]$q,
    [switch]$AllowMirror,
    [switch]$NoBackup,
    [string]$Proxy = "",
    [string]$dir = "",
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Agents
)

$ErrorActionPreference = "Stop"
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

$Repo = "DennisTOS/leads-background"
$Branch = "main"
$Base = "https://raw.githubusercontent.com/$Repo/$Branch"

$AgentDirs = @{
    "workbuddy" = "$env:USERPROFILE\.workbuddy\skills\leads-background"
    "codex"     = "$env:USERPROFILE\.codex\skills\leads-background"
    "claude"    = "$env:USERPROFILE\.claude\skills\leads-background"
    "cursor"    = "$env:USERPROFILE\.cursor\skills\leads-background"
}

# candidate sources: primary first; mirrors only when -AllowMirror
$CandidateBases = @($Base)
if ($AllowMirror) {
    $CandidateBases += @("https://ghproxy.com/$Base", "https://ghproxy.net/$Base", "https://mirror.ghproxy.com/$Base")
}

$Targets = @()
if ($dir) { $Targets += $dir }
if ($Agents) {
    foreach ($a in $Agents) {
        if ($AgentDirs.ContainsKey($a)) { $Targets += $AgentDirs[$a] }
        else { Write-Host "WARNING: unknown Agent: $a (available: $($AgentDirs.Keys -join ', '))" -ForegroundColor Yellow }
    }
}
if ($Targets.Count -eq 0) {
    foreach ($name in $AgentDirs.Keys) {
        if (Test-Path $AgentDirs[$name]) { $Targets += $AgentDirs[$name] }
    }
    if ($Targets.Count -eq 0) { $Targets += $AgentDirs["workbuddy"] }
}

function Info($m) { if (-not $q) { Write-Host $m } }

function Invoke-Download($url, $dest) {
    $params = @{ Uri = $url; OutFile = $dest; UseBasicParsing = $true; ErrorAction = "Stop"; TimeoutSec = 60 }
    if ($Proxy) { $params["Proxy"] = $Proxy }
    Invoke-WebRequest @params
}

function Is-ExecutableFile($f) { return ($f -like "*.sh") -or ($f -like "*.ps1") }

function Validate-Content($f, $path) {
    $len = (Get-Item $path).Length
    if ($len -lt 100) {
        Write-Host "  WARNING: $f too small ($len bytes), likely truncated - write aborted" -ForegroundColor Yellow
        return $false
    }
    if ($f -eq "SKILL.md") {
        $head = Get-Content $path -TotalCount 20 -ErrorAction SilentlyContinue
        if (-not ($head -and $head[0] -eq "---")) {
            Write-Host "  ERROR: SKILL.md does not start with --- (frontmatter missing) - write aborted" -ForegroundColor Red
            return $false
        }
        if (-not ($head -join "`n" -match "name:\s*leads-background")) {
            Write-Host "  ERROR: SKILL.md missing 'name: leads-background' - write aborted" -ForegroundColor Red
            return $false
        }
    }
    if ($f -like "*.sh") {
        $first = Get-Content $path -TotalCount 1 -ErrorAction SilentlyContinue
        if (-not ($first -and $first.StartsWith("#!/usr/bin/env bash"))) {
            Write-Host "  ERROR: $f shebang invalid - write aborted" -ForegroundColor Red
            return $false
        }
    }
    return $true
}

function Backup-File($path) {
    if ($NoBackup) { return }
    if (-not (Test-Path $path)) { return }
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
    $bak = "$path.bak.$ts"
    try {
        Copy-Item -Path $path -Destination $bak -Force -ErrorAction Stop
        Info "  BACKUP: $(Split-Path $bak -Leaf)"
        # keep only latest 3 backups
        $old = Get-ChildItem -Path "$path.bak.*" -ErrorAction SilentlyContinue |
               Sort-Object LastWriteTime -Descending | Select-Object -Skip 3
        foreach ($o in $old) { Remove-Item $o.FullName -Force -ErrorAction SilentlyContinue }
    } catch {
        Write-Host "  WARNING: backup failed for $path (continuing)" -ForegroundColor Yellow
    }
}

Write-Host "leads-background update script v2 (hardened)"
Write-Host "  repo: $Repo ($Branch)"
Write-Host "  targets: $($Targets -join '; ')"
if ($AllowMirror) {
    Write-Host "  WARNING: third-party mirrors allowed; executables still come from the primary source only" -ForegroundColor Yellow
}
if ($Proxy) { Write-Host "  proxy: $Proxy" }

# try to fetch SHA256SUMS (primary source only)
$Sums = $null
try {
    $sumsTmp = [System.IO.Path]::GetTempFileName()
    Invoke-Download "$Base/SHA256SUMS" $sumsTmp
    if ((Get-Item $sumsTmp).Length -gt 0) {
        $Sums = @{}
        foreach ($line in (Get-Content $sumsTmp)) {
            if ($line -match "^([0-9a-fA-F]{64})\s+\.?\/?(.+)$") { $Sums[$matches[2].Trim()] = $matches[1].ToLower() }
        }
        Info "  HASH: SHA256SUMS loaded, hash verification enabled"
    }
    Remove-Item $sumsTmp -Force -ErrorAction SilentlyContinue
} catch {
    Info "  HASH: SHA256SUMS unavailable - falling back to size + content-signature validation"
}

# script itself goes last
$files = @("SKILL.md", "README.md", "CHANGELOG.md", "lint.sh", "update.sh", "update.ps1")
$overallChanged = $false
$failed = $false
$SelfPairs = @()

foreach ($target in $Targets) {
    Write-Host ""
    Write-Host "==> $target"
    $changed = $false
    try {
        New-Item -ItemType Directory -Force -Path $target | Out-Null
    } catch {
        Write-Host "  ERROR: cannot create directory $target - skipped" -ForegroundColor Red
        $failed = $true
        continue
    }

    foreach ($f in $files) {
        $localPath = Join-Path $target $f
        $oldSize = 0
        if (Test-Path $localPath) { $oldSize = (Get-Item $localPath).Length }

        $tmpFile = [System.IO.Path]::GetTempFileName()
        $dlOk = $false
        foreach ($cb in $CandidateBases) {
            if (($cb -ne $Base) -and (Is-ExecutableFile $f)) { continue }
            try {
                Invoke-Download "$cb/$f" $tmpFile
                $dlOk = $true
                break
            } catch {}
        }

        if (-not $dlOk) {
            Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
            Write-Host "  ERROR: $f download failed (primary unreachable; use -AllowMirror to try third-party mirrors)" -ForegroundColor Red
            continue
        }

        if (-not (Validate-Content $f $tmpFile)) {
            Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
            continue
        }

        if ($Sums -and $Sums.ContainsKey($f)) {
            $actual = (Get-FileHash $tmpFile -Algorithm SHA256).Hash.ToLower()
            $expect = $Sums[$f]
            if ($expect -and ($expect -ne $actual)) {
                Write-Host "  ALERT: $f hash mismatch (expected $($expect.Substring(0,12))..., got $($actual.Substring(0,12))...) - write refused" -ForegroundColor Red
                Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
                continue
            }
        }

        if ((Test-Path $localPath) -and ((Get-FileHash $tmpFile).Hash -eq (Get-FileHash $localPath).Hash)) {
            Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
            Info "  OK: $f already up to date ($oldSize bytes), skipped"
            continue
        }

        if ($f -eq "update.ps1") {
            $newPath = "$localPath.new"
            try {
                Move-Item -Force $tmpFile $newPath -ErrorAction Stop
                Backup-File $localPath
                Write-Host "  DOWNLOAD: $f staged as update.ps1.new, will be swapped at the end"
                $SelfPairs += ,@($newPath, $localPath)
                $changed = $true
            } catch {
                Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
                Write-Host "  ERROR: cannot stage $f - skipped" -ForegroundColor Red
            }
            continue
        }

        Backup-File $localPath
        try {
            Move-Item -Force $tmpFile $localPath -ErrorAction Stop
            $newSize = (Get-Item $localPath).Length
            Write-Host "  OK: $f updated ($oldSize -> $newSize bytes)"
            $changed = $true
        } catch {
            Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
            Write-Host "  ERROR: cannot write $f (permission?) - original file kept" -ForegroundColor Red
        }
    }

    if ($changed) {
        Write-Host "  $target updated. Restart the corresponding Agent conversation to load the new version."
        $overallChanged = $true
    } else {
        Info "  $target all up to date."
    }
}

# swap the script itself last
if ($SelfPairs.Count -gt 0) {
    Write-Host ""
    foreach ($p in $SelfPairs) {
        try {
            Move-Item -Force $p[0] $p[1] -ErrorAction Stop
            Write-Host "SELF: update.ps1 replaced with latest version: $($p[1]) (effective next run)"
        } catch {
            Write-Host "WARNING: could not replace update.ps1. Run manually: Move-Item -Force `"$($p[0])`" `"$($p[1])`"" -ForegroundColor Yellow
        }
    }
}

Write-Host ""
if ($failed) {
    Write-Host "WARNING: some targets failed. Review the errors above and retry." -ForegroundColor Yellow
    exit 2
}
if (-not $overallChanged) {
    Info "All targets are up to date, nothing to do."
}
