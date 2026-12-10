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

function Find-GdFile([string]$query) {
    $all = @(Get-ChildItem -Recurse -Filter *.gd -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\\.godot\\|\\_ai_backup\\' })
    $exact = $all | Where-Object { $_.Name -ieq $query } | Select-Object -First 1
    if ($exact) { return $exact }
    return ($all | Where-Object { $_.Name -ilike "*$query*" } | Select-Object -First 1)
}

function Norm-Line([string]$s) {
    return ($s -replace "`t", "    ").TrimEnd()
}

Write-Host "AI Bot READY in: $root" -ForegroundColor Cyan
Write-Host "Supports: #AI_LIST | #AI_GET: | #AI_LINES: | #AI_GREP: | #AI_PUT: | #AI_PATCH:" -ForegroundColor Green

$lastClip = ""
while ($true) {
    Start-Sleep -Milliseconds 300
    try {
        $clip = Get-Clipboard -Raw -ErrorAction Stop
        if ([string]::IsNullOrEmpty($clip) -or $clip -eq $lastClip) { continue }

        $rawNorm = ($clip -replace "\r\n", "`n")
        $rawLines = @($rawNorm -split "\n")
        if ($rawLines.Count -ge 2 -and $rawLines[0].Trim().StartsWith('```') -and $rawLines[1].Trim().StartsWith("#AI_")) {
            $endIdx = $rawLines.Count - 1
            if ($rawLines[$endIdx].Trim() -eq '```') { $endIdx-- }
            $rawNorm = (@($rawLines[1..$endIdx]) -join "`n")
        }
        $trim = $rawNorm.Trim()

        if ($trim -eq "#AI_LIST") {
            $files = @(Get-ChildItem -Recurse -Filter *.gd | Where-Object { $_.FullName -notmatch '\\\.godot\\|\\_ai_backup\\' } | Sort-Object Name)
            $out = "=== GD FILES ($($files.Count)) ===`n" + (($files | ForEach-Object { $_.Name }) -join "`n")
            $lastClip = $out
            Set-Clipboard -Value $out
            [Console]::Beep(900, 120)
            Write-Host "Sent file list ($($files.Count) files)" -ForegroundColor Yellow
        }
        elseif ($trim -match '^#AI_GET:\s*(.+)$') {
            $names = @($matches[1] -split '[\s,]+' | Where-Object { $_ })
            $chunks = @()
            $seen = @{}
            foreach ($n in $names) {
                $f = Find-GdFile $n
                if ($f -and -not $seen.ContainsKey($f.FullName)) {
                    $seen[$f.FullName] = $true
                    $txt = [System.IO.File]::ReadAllText($f.FullName, $utf8)
                    $chunks += "=== $($f.Name) ===`n$txt"
                }
            }
            if ($chunks.Count -gt 0) {
                $out = $chunks -join "`n`n"
                $lastClip = $out
                Set-Clipboard -Value $out
                [Console]::Beep(950, 120)
                Write-Host "Sent $($chunks.Count) file(s)" -ForegroundColor Yellow
            }
        }
        elseif ($trim -match '^#AI_LINES:\s*(\S+)\s+(.+)$') {
            $f = Find-GdFile $matches[1]
            $spec = $matches[2].Trim()
            if ($f) {
                $lines = [System.IO.File]::ReadAllLines($f.FullName, $utf8)
                $tokens = @($spec -split '[\s,]+' | Where-Object { $_ })
                $ranges = @()
                $i = 0
                while ($i -lt $tokens.Count) {
                    if ($tokens[$i] -match '^(\d+)-(\d+)$') {
                        $ranges += @{ s = [int]$matches[1]; e = [int]$matches[2] }
                        $i++
                    } elseif ($tokens[$i] -match '^\d+$' -and ($i + 1) -lt $tokens.Count -and $tokens[$i + 1] -match '^\d+$') {
                        $ranges += @{ s = [int]$tokens[$i]; e = [int]$tokens[$i + 1] }
                        $i += 2
                    } elseif ($tokens[$i] -match '^(\d+)$') {
                        $ranges += @{ s = [int]$matches[1]; e = [int]$matches[1] }
                        $i++
                    } else { $i++ }
                }
                $chunks = @("=== $($f.Name) (total $($lines.Count) lines) ===")
                foreach ($r in $ranges) {
                    $s = [Math]::Max(1, [Math]::Min($lines.Count, $r.s))
                    $e = [Math]::Max($s, [Math]::Min($lines.Count, $r.e))
                    $chunks += "--- L$s-$e ---"
                    $chunks += (@($lines[($s - 1)..($e - 1)]) -join "`n")
                }
                $out = $chunks -join "`n"
                $lastClip = $out
                Set-Clipboard -Value $out
                [Console]::Beep(1000, 120)
                Write-Host "Sent lines from $($f.Name)" -ForegroundColor Yellow
            }
        }
        elseif ($trim -match '^#AI_GREP:\s*(\S+)\s+(.+)$') {
            $f = Find-GdFile $matches[1]
            $pat = $matches[2].Trim()
            if ($f) {
                $lines = [System.IO.File]::ReadAllLines($f.FullName, $utf8)
                try { $rx = [regex]::new($pat, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }
                catch { $rx = [regex]::new([regex]::Escape($pat), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }

                $rawRanges = @()
                for ($idx = 0; $idx -lt $lines.Count; $idx++) {
                    if ($rx.IsMatch($lines[$idx])) {
                        $rawRanges += @{
                            s = [Math]::Max(0, $idx - 20)
                            e = [Math]::Min($lines.Count - 1, $idx + 20)
                        }
                    }
                }
                $merged = @()
                foreach ($r in $rawRanges) {
                    if ($merged.Count -eq 0 -or $r.s -gt ($merged[-1].e + 2)) {
                        $merged += @{ s = $r.s; e = $r.e }
                    } else {
                        $merged[-1].e = [Math]::Max($merged[-1].e, $r.e)
                    }
                }
                $chunks = @("=== $($f.Name) GREP [$pat] (total $($lines.Count) lines) ===")
                if ($merged.Count -eq 0) {
                    $chunks += "(no matches)"
                } else {
                    foreach ($m in $merged) {
                        $chunks += "--- L$($m.s + 1)-$($m.e + 1) ---"
                        $chunks += (@($lines[$m.s..$m.e]) -join "`n")
                    }
                }
                $out = $chunks -join "`n"
                $lastClip = $out
                Set-Clipboard -Value $out
                [Console]::Beep(1000, 120)
                Write-Host "GREP $($f.Name): $($merged.Count) block(s)" -ForegroundColor Yellow
            }
        }
        elseif ($trim -match '^#AI_PUT:\s*(\S+)\r?\n([\s\S]*)$') {
            $targetName = $matches[1].Trim()
            $body = $matches[2]
            $f = Find-GdFile $targetName
            if ($f) {
                Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $backupDir ($f.Name + ".bak")) -Force
                $orig = [System.IO.File]::ReadAllText($f.FullName, $utf8)
                $eol = if ($orig.Contains("`r`n")) { "`r`n" } else { "`n" }
                $final = ($body -replace "\r\n", "`n") -replace "`n", $eol
                [System.IO.File]::WriteAllText($f.FullName, $final, $utf8)
                $lastClip = $clip
                [Console]::Beep(1000, 100); [Console]::Beep(1200, 120)
                Write-Host "PUT -> $($f.FullName)" -ForegroundColor Green
            }
        }
        elseif ($trim -match '^#AI_PATCH:\s*(\S+)\r?\n([\s\S]*)$') {
            $targetName = $matches[1].Trim()
            $patchBody = $matches[2]
            $f = Find-GdFile $targetName
            if (-not $f) {
                Write-Host "PATCH FAIL: file not found ($targetName)" -ForegroundColor Red
                [Console]::Beep(300, 250)
                $lastClip = $clip
                continue
            }

            $orig = [System.IO.File]::ReadAllText($f.FullName, $utf8)
            $eol = if ($orig.Contains("`r`n")) { "`r`n" } else { "`n" }
            $text = $orig -replace "\r\n", "`n"

            $blockRx = [regex]::new('#<<FIND\n([\s\S]*?)\n#==REPLACE\n([\s\S]*?)\n#>>END')
            $matchesCol = $blockRx.Matches($patchBody)
            if ($matchesCol.Count -eq 0) {
                Write-Host "PATCH FAIL: no valid blocks" -ForegroundColor Red
                [Console]::Beep(300, 250)
                $lastClip = $clip
                continue
            }

            $ok = $true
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
                                if ((Norm-Line $fLines[$li + $qi]) -ne (Norm-Line $qLines[$qi])) {
                                    $allEq = $false
                                    break
                                }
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
                        Write-Host "PATCH FAIL on block #$bNum in $($f.Name)" -ForegroundColor Red
                        $ok = $false
                        break
                    }
                }
            }

            if ($ok) {
                Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $backupDir ($f.Name + ".bak")) -Force
                $final = $text -replace "`n", $eol
                [System.IO.File]::WriteAllText($f.FullName, $final, $utf8)
                [Console]::Beep(1000, 90); [Console]::Beep(1200, 90); [Console]::Beep(1400, 120)
                Write-Host "PATCHED $bNum blocks -> $($f.FullName)" -ForegroundColor Magenta
            } else {
                [Console]::Beep(300, 280)
            }
            $lastClip = $clip
        }
    } catch {
        Start-Sleep -Milliseconds 200
    }
}
