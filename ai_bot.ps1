$utf8 = New-Object System.Text.UTF8Encoding($false)
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $root) { $root = (Get-Location).Path }
Set-Location -LiteralPath $root
if ((Split-Path -Leaf $root) -eq ".godot") {
    $root = Split-Path -Parent $root
    Set-Location -LiteralPath $root
}

$backupDir = Join-Path $root "_ai_backup"
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir | Out-Null }

function Find-ProjectFile([string]$query) {
    $all = @(Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        $_.FullName -notmatch '\\\.godot\\|\\_ai_backup\\|\\\.git\\'
    })
    $exact = $all | Where-Object { $_.Name -ieq $query } | Select-Object -First 1
    if ($exact) { return $exact }
    return ($all | Where-Object { $_.Name -ilike "*$query*" } | Select-Object -First 1)
}

function Norm-Line([string]$s) {
    return ($s -replace "`t", "    ").TrimEnd()
}

function Run-ReadCommand([string]$cmdLine) {
    $t = $cmdLine.Trim()
    if ($t -eq "#AI_LIST") {
        $files = @(Get-ChildItem -Recurse -Filter *.gd | Where-Object { $_.FullName -notmatch '\\\.godot\\|\\_ai_backup\\' } | Sort-Object Name)
        Write-Host "LIST ($($files.Count) .gd files)" -ForegroundColor Yellow
        return "=== GD FILES ($($files.Count)) ===`n" + (($files | ForEach-Object { $_.Name }) -join "`n")
    }
    elseif ($t -match '^#AI_GET:\s*(.+)$') {
        $names = @($matches[1] -split '[\s,]+' | Where-Object { $_ })
        $chunks = @(); $seen = @{}
        foreach ($n in $names) {
            $f = Find-ProjectFile $n
            if ($f -and -not $seen.ContainsKey($f.FullName)) {
                $seen[$f.FullName] = $true
                $txt = [System.IO.File]::ReadAllText($f.FullName, $utf8)
                $chunks += "=== $($f.Name) ===`n$txt"
            }
        }
        if ($chunks.Count -gt 0) { Write-Host "GET $($chunks.Count) file(s)" -ForegroundColor Yellow }
        return ($chunks -join "`n`n")
    }
    elseif ($t -match '^#AI_LINES:\s*(\S+)\s+(.+)$') {
        $f = Find-ProjectFile $matches[1]
        $spec = $matches[2].Trim()
        if (-not $f) { return "=== $($matches[1]): file not found ===" }
        $lines = [System.IO.File]::ReadAllLines($f.FullName, $utf8)
        $tokens = @($spec -split '[\s,]+' | Where-Object { $_ })
        $ranges = @(); $i = 0
        while ($i -lt $tokens.Count) {
            if ($tokens[$i] -match '^(\d+)-(\d+)$') { $ranges += @{ s = [int]$matches[1]; e = [int]$matches[2] }; $i++ }
            elseif ($tokens[$i] -match '^\d+$' -and ($i + 1) -lt $tokens.Count -and $tokens[$i + 1] -match '^\d+$') { $ranges += @{ s = [int]$tokens[$i]; e = [int]$tokens[$i + 1] }; $i += 2 }
            elseif ($tokens[$i] -match '^(\d+)$') { $ranges += @{ s = [int]$matches[1]; e = [int]$matches[1] }; $i++ }
            else { $i++ }
        }
        $chunks = @("=== $($f.Name) (total $($lines.Count) lines) ===")
        foreach ($r in $ranges) {
            $s = [Math]::Max(1, [Math]::Min($lines.Count, $r.s))
            $e = [Math]::Max($s, [Math]::Min($lines.Count, $r.e))
            $chunks += "--- L$s-$e ---"
            $chunks += (@($lines[($s - 1)..($e - 1)]) -join "`n")
        }
        Write-Host "LINES -> $($f.Name)" -ForegroundColor Yellow
        return ($chunks -join "`n")
    }
    elseif ($t -match '^#AI_GREP:\s*(\S+)\s+(.+)$') {
        $f = Find-ProjectFile $matches[1]
        $pat = $matches[2].Trim()
        if (-not $f) { return "=== $($matches[1]): file not found ===" }
        $lines = [System.IO.File]::ReadAllLines($f.FullName, $utf8)
        try { $rx = [regex]::new($pat, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        catch { $rx = [regex]::new([regex]::Escape($pat), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
        $rawRanges = @()
        for ($idx = 0; $idx -lt $lines.Count; $idx++) {
            if ($rx.IsMatch($lines[$idx])) {
                $rawRanges += @{ s = [Math]::Max(0, $idx - 20); e = [Math]::Min($lines.Count - 1, $idx + 20) }
            }
        }
        $merged = @()
        foreach ($r in $rawRanges) {
            if ($merged.Count -eq 0 -or $r.s -gt ($merged[-1].e + 2)) { $merged += @{ s = $r.s; e = $r.e } }
            else { $merged[-1].e = [Math]::Max($merged[-1].e, $r.e) }
        }
        $chunks = @("=== $($f.Name) GREP [$pat] (total $($lines.Count) lines) ===")
        if ($merged.Count -eq 0) { $chunks += "(no matches)" }
        else {
            foreach ($m in $merged) {
                $chunks += "--- L$($m.s + 1)-$($m.e + 1) ---"
                $chunks += (@($lines[$m.s..$m.e]) -join "`n")
            }
        }
        Write-Host "GREP $($f.Name): $($merged.Count) block(s)" -ForegroundColor Yellow
        return ($chunks -join "`n")
    }
    return ""
}

function Apply-SinglePatch([string]$targetName, [string]$patchBody) {
    $f = Find-ProjectFile $targetName
    if (-not $f) { return "PATCH FAIL: file not found ($targetName)" }
    $orig = [System.IO.File]::ReadAllText($f.FullName, $utf8)
    $eol = if ($orig.Contains("`r`n")) { "`r`n" } else { "`n" }
    $text = $orig -replace "\r\n", "`n"
    $blockRx = [regex]::new('#<<FIND\n([\s\S]*?)\n#==REPLACE\n([\s\S]*?)\n#>>END')
    $matchesCol = $blockRx.Matches($patchBody)
    if ($matchesCol.Count -eq 0) { return "PATCH FAIL: no valid blocks in $($f.Name)" }

    $bNum = 0
    foreach ($m in $matchesCol) {
        $bNum++
        $find = $m.Groups[1].Value
        $rep = $m.Groups[2].Value
        $idx = $text.IndexOf($find, [System.StringComparison]::Ordinal)
        if ($idx -ge 0) {
            $text = $text.Substring(0, $idx) + $rep + $text.Substring($idx + $find.Length)
        } else {
            $fLines = @($text -split "`n")
            $qLines = @($find -split "`n")
            $foundAt = -1
            if ($qLines.Count -gt 0 -and $fLines.Count -ge $qLines.Count) {
                for ($li = 0; $li -le ($fLines.Count - $qLines.Count); $li++) {
                    $allEq = $true
                    for ($qi = 0; $qi -lt $qLines.Count; $qi++) {
                        if ((Norm-Line $fLines[$li + $qi]) -ne (Norm-Line $qLines[$qi])) { $allEq = $false; break }
                    }
                    if ($allEq) { $foundAt = $li; break }
                }
            }
            if ($foundAt -ge 0) {
                $before = if ($foundAt -gt 0) { @($fLines[0..($foundAt - 1)]) } else { @() }
                $afterStart = $foundAt + $qLines.Count
                $after = if ($afterStart -lt $fLines.Count) { @($fLines[$afterStart..($fLines.Count - 1)]) } else { @() }
                $repArr = @($rep -split "`n")
                $text = (@($before + $repArr + $after)) -join "`n"
            } else {
                return "PATCH FAIL on block #$bNum in $($f.Name)"
            }
        }
    }
    Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $backupDir ($f.Name + ".bak")) -Force
    $final = $text -replace "`n", $eol
    [System.IO.File]::WriteAllText($f.FullName, $final, $utf8)
    Write-Host "PATCHED $bNum block(s) -> $($f.Name)" -ForegroundColor Magenta
    return ""
}

Write-Host "AI Batch Bot READY in: $root" -ForegroundColor Cyan
Write-Host "Batch: multiple #AI_PATCH: / #AI_PUT: / #AI_LINES: / #AI_GREP: in one copy!" -ForegroundColor Green

$lastClip = ""
while ($true) {
    Start-Sleep -Milliseconds 300
    try {
        $clip = Get-Clipboard -Raw -ErrorAction Stop
        if ([string]::IsNullOrEmpty($clip) -or $clip -eq $lastClip) { continue }

        $rawNorm = ($clip -replace "\r\n", "`n")
        $linesNoFence = @($rawNorm -split "`n" | Where-Object { $_ -notmatch '^\s*```' })
        $cleanNorm = ($linesNoFence -join "`n")

        if ($cleanNorm -match '(?m)^\s*#AI_(PATCH|PUT):') {
            $sections = [regex]::Split($cleanNorm, '(?m)(?=^\s*#AI_(?:PATCH|PUT):)')
            $errors = @(); $applied = 0
            foreach ($sec in $sections) {
                $st = $sec.Trim()
                if ($st -match '^#AI_PUT:\s*(\S+)\n([\s\S]*)$') {
                    $f = Find-ProjectFile $matches[1].Trim()
                    if ($f) {
                        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $backupDir ($f.Name + ".bak")) -Force
                        $orig = [System.IO.File]::ReadAllText($f.FullName, $utf8)
                        $eol = if ($orig.Contains("`r`n")) { "`r`n" } else { "`n" }
                        $final = ($matches[2] -replace "`n", $eol)
                        [System.IO.File]::WriteAllText($f.FullName, $final, $utf8)
                        Write-Host "PUT -> $($f.Name)" -ForegroundColor Green
                        $applied++
                    } else { $errors += "PUT FAIL: file not found ($($matches[1].Trim()))" }
                }
                elseif ($st -match '^#AI_PATCH:\s*(\S+)\n([\s\S]*)$') {
                    $err = Apply-SinglePatch $matches[1].Trim() $matches[2]
                    if ($err) { $errors += $err } else { $applied++ }
                }
            }
            if ($errors.Count -gt 0) {
                $errOut = "=== BOT PATCH ERRORS ===`n" + ($errors -join "`n")
                Write-Host $errOut -ForegroundColor Red
                [Console]::Beep(300, 280)
                $lastClip = $errOut
                Set-Clipboard -Value $errOut
            } elseif ($applied -gt 0) {
                [Console]::Beep(1000, 90); [Console]::Beep(1200, 90); [Console]::Beep(1400, 120)
                $lastClip = $clip
            }
            continue
        }

        $readCmds = @($linesNoFence | Where-Object { $_ -match '^\s*#AI_(LIST|GET:|LINES:|GREP:)' })
        if ($readCmds.Count -gt 0) {
            $outParts = @()
            foreach ($rc in $readCmds) {
                $res = Run-ReadCommand $rc
                if ($res) { $outParts += $res }
            }
            if ($outParts.Count -gt 0) {
                $out = ($outParts -join "`n`n")
                $lastClip = $out
                Set-Clipboard -Value $out
                [Console]::Beep(1000, 120)
            } else { $lastClip = $clip }
        }
    } catch {
        Start-Sleep -Milliseconds 200
    }
}
