# === НАСТРОЙКИ / SETTINGS ===
# Укажите нужные расширения файлов (например: @("*.gd") для Godot, @("*.cs") для Unity, @("*.cpp", "*.h") для Unreal)
$extensions = @("*.gd")
$ignoreFolders = '\\\.godot\\|\\\.git\\|\\Library\\|\\Temp\\|\\Binaries\\|\\Intermediate\\|\\node_modules\\|\\_ai_backup\\'
# =============================

$utf8 = New-Object System.Text.UTF8Encoding($false)
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $root) { $root = (Get-Location).Path }
Set-Location -LiteralPath $root

function Get-ProjectFiles {
    Get-ChildItem -Recurse -Include $extensions -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch $ignoreFolders } |
        Sort-Object Name
}

$firstFile = Get-ProjectFiles | Select-Object -First 1
$scriptDir = if ($firstFile) { $firstFile.DirectoryName } else { $root }

Write-Host "Universal AI Bridge READY in: $root" -ForegroundColor Cyan
Write-Host ("Watching extensions: " + ($extensions -join ", ")) -ForegroundColor Cyan
Write-Host "Supports: #AI_LIST | #AI_GET: | #AI_PUT:" -ForegroundColor Green

$lastClip = ""
while ($true) {
    Start-Sleep -Milliseconds 300
    try {
        $clip = Get-Clipboard -Raw -ErrorAction Stop
        if ([string]::IsNullOrEmpty($clip) -or $clip -eq $lastClip) { continue }
        $trim = $clip.Trim()

        if ($trim.StartsWith("#AI_LIST")) {
            $files = @(Get-ProjectFiles)
            $out = "=== PROJECT FILES (" + $files.Count + ") ===n" + (($files | ForEach-Object { $_.Name }) -join "n")
            $lastClip = $out
            Set-Clipboard -Value $out
            [Console]::Beep(900, 120)
            Write-Host ("Sent file list (" + $files.Count + " files)") -ForegroundColor Yellow
        }
        elseif ($trim.StartsWith("#AI_GET:")) {
            $arg = $trim.Substring(8).Trim()
            $files = @(Get-ProjectFiles)
            $picked = @()
            if ($arg -eq "ALL") { $picked = $files }
            else {
                $tokens = @($arg -split '[,;\s]+' | Where-Object { $_ -ne "" })
                foreach ($f in $files) {
                    foreach ($t in $tokens) {
                        if ($f.Name -ieq $t -or $f.Name -like "*$t*") { $picked += $f; break }
                    }
                }
            }
            if ($picked.Count -gt 0) {
                $nl = [Environment]::NewLine
                $parts = foreach ($f in $picked) { $nl + "=== " + $f.Name + " ===" + $nl + (Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8) }
                $out = $parts -join $nl
                $lastClip = $out
                Set-Clipboard -Value $out
                [Console]::Beep(1100, 150)
                Write-Host ("Copied " + $picked.Count + " files to clipboard!") -ForegroundColor Green
            } else {
                [Console]::Beep(400, 200)
                Write-Host ("Not found: " + $arg) -ForegroundColor Red
                $lastClip = $clip
            }
        }
        elseif ($trim.StartsWith("#AI_PUT:")) {
            $lastClip = $clip
            $parts = $trim -split "r?n", 2
            $fname = [System.IO.Path]::GetFileName($parts[0].Substring(8).Trim())
            $code = if ($parts.Count -gt 1) { $parts[1] } else { "" }
            if ($fname -and $code.Length -gt 20) {
                $existing = Get-ChildItem -Recurse -Filter $fname -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch $ignoreFolders } | Select-Object -First 1
                $dest = if ($existing) { $existing.FullName } else { Join-Path $scriptDir $fname }
                if (Test-Path $dest) {
                    $bakDir = Join-Path $root "_ai_backup"
                    if (-not (Test-Path $bakDir)) {
                        New-Item -ItemType Directory -Path $bakDir | Out-Null
			[System.IO.File]::WriteAllText((Join-Path $bakDir ".gdignore"), "", $utf8)
                    }
                    Copy-Item -LiteralPath $dest -Destination (Join-Path $bakDir ($fname + ".bak")) -Force
                }
                [System.IO.File]::WriteAllText($dest, $code, $utf8)
                [Console]::Beep(880, 90); [Console]::Beep(1320, 140)
                Write-Host ("SAVED TO PROJECT: " + $dest) -ForegroundColor Magenta
            } else {
                [Console]::Beep(400, 200)
                Write-Host ("Bad #AI_PUT payload for: " + $fname) -ForegroundColor Red
            }
        }
        else { $lastClip = $clip }
    } catch { Start-Sleep -Milliseconds 400 }
}