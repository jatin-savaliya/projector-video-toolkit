@echo off
setlocal
title Projector Compatibility Scanner
rem ============================================================
rem  Folder scanner + transcoder for the PANSEBA projector.
rem  Single file: batch launcher on top, PowerShell logic below.
rem  Needs ffmpeg.exe + ffprobe.exe in this folder or in PATH.
rem ============================================================
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath $env:SELF -Raw; $i = $c.IndexOf('#PS'+'START'); Invoke-Expression $c.Substring($i)"
echo.
pause
exit /b

#PSSTART
$ErrorActionPreference = 'Continue'

$VideoExt  = @('.mp4','.mkv','.avi','.mov','.wmv','.flv','.webm','.m4v','.ts','.m2ts','.mts','.mpg','.mpeg','.3gp','.vob','.ogv')
$ScriptDir = Split-Path -Parent $env:SELF

# ---------- What the projector can play (edit if you learn its exact limits) ----------
$MaxWidth   = 1920
$MaxHeight  = 1080
$MaxLevel   = 41                                   # H.264 level 4.1
$OkProfiles = @('Baseline', 'Constrained Baseline', 'Main', 'High')
$OkPixFmts  = @('yuv420p', 'yuvj420p')             # 8-bit only. 10-bit = sound but blank picture.
$HdrTrc     = @('smpte2084', 'arib-std-b67')       # HDR10 / HLG: needs tone-mapping or colours look washed out

function Find-Tool([string]$Name) {
    $local = Join-Path $ScriptDir ($Name + '.exe')
    if (Test-Path -LiteralPath $local) { return $local }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

$ffmpeg  = Find-Tool 'ffmpeg'
$ffprobe = Find-Tool 'ffprobe'
if (-not $ffmpeg -or -not $ffprobe) {
    Write-Host 'ERROR: ffmpeg.exe / ffprobe.exe not found.' -ForegroundColor Red
    Write-Host 'Place them in the same folder as this script, or add their folder to PATH.'
    return
}

# ---------- Stream detection ----------
function Get-Info([string]$Path) {
    $json = (& $ffprobe -v error -show_entries 'stream=index,codec_type,codec_name,profile,pix_fmt,width,height,level,channels,color_transfer:stream_tags=language,title:stream_disposition=attached_pic' -of json $Path 2>$null | Out-String)
    $streams = @()
    try { $streams = @(($json | ConvertFrom-Json).streams) } catch { $streams = @() }
    # first real video stream (skip embedded cover pictures)
    $v = $streams | Where-Object { $_.codec_type -eq 'video' -and -not ($_.disposition -and $_.disposition.attached_pic -eq 1) } | Select-Object -First 1
    $a = @($streams | Where-Object { $_.codec_type -eq 'audio' })
    [pscustomobject]@{ Video = $v; Audio = $a }
}

function Test-Hdr($v) { return ($HdrTrc -contains $v.color_transfer) }

function Get-VideoProblems($v) {
    $p = @()
    if ($v.codec_name -ne 'h264') { $p += ('video codec ' + $v.codec_name) }
    else {
        if ($OkPixFmts -notcontains $v.pix_fmt) {
            $bits = if ($v.pix_fmt -match '1[02]') { ' (10-bit)' } else { '' }
            $p += ('pixel format ' + $v.pix_fmt + $bits)
        }
        if ($v.profile -and $OkProfiles -notcontains $v.profile) { $p += ('H.264 profile ' + $v.profile) }
        if ([int]$v.level -gt $MaxLevel) { $p += ('H.264 level ' + ([int]$v.level / 10)) }
    }
    if ([int]$v.width -gt $MaxWidth -or [int]$v.height -gt $MaxHeight) { $p += ('resolution {0}x{1}' -f $v.width, $v.height) }
    if (Test-Hdr $v) { $p += 'HDR' }
    return $p
}

# Plain AAC (AAC-LC). HE-AAC / AAC+ is not safe on cheap players.
function Test-AudioOk($s) { return ($s.codec_name -eq 'aac' -and $s.profile -eq 'LC') }

function Format-Audio($s) {
    if ($s.codec_name -eq 'aac') { return ('AAC ' + $s.profile) }
    return $s.codec_name
}

function Format-Channels($n) {
    switch ([int]$n) {
        1 { return 'mono' }
        2 { return 'stereo' }
        6 { return '5.1' }
        8 { return '7.1' }
        default { return ('{0} ch' -f $n) }
    }
}

# Returns a list of reasons the file won't play. Empty list = compatible.
function Get-Problems($info, [string]$Ext) {
    $p = @(Get-VideoProblems $info.Video)
    if ($info.Audio.Count -gt 1) { $p += ('{0} audio tracks (projector plays only the first)' -f $info.Audio.Count) }
    foreach ($s in $info.Audio) { if (-not (Test-AudioOk $s)) { $p += ('audio ' + (Format-Audio $s)) } }
    if ($Ext.ToLower() -ne '.mp4') { $p += ('container ' + $Ext.ToLower()) }
    return $p
}

# True while another program (e.g. ffmpeg in another window) has the file open
function Test-InUse([string]$Path) {
    try { $fs = [System.IO.File]::Open($Path, 'Open', 'ReadWrite', 'None'); $fs.Close(); return $false }
    catch { return $true }
}

# ---------- Recheck files already tagged _compatible (older rules missed 10-bit etc.) ----------
function Invoke-Recheck([string]$Folder) {
    $all   = @(Get-ChildItem -LiteralPath $Folder -File | Where-Object { $VideoExt -contains $_.Extension.ToLower() })
    $files = @($all | Where-Object { $_.BaseName -match '(?i)(?<!_not)_compatible$' } | Sort-Object Name)
    if (-not $files.Count) { return }

    Write-Host ('Rechecking {0} file(s) already tagged _compatible...' -f $files.Count)
    $bad = @()
    foreach ($f in $files) {
        $info = Get-Info $f.FullName
        if (-not $info.Video) { continue }
        $p = @(Get-Problems $info $f.Extension)
        if (-not $p.Count) { continue }
        $base = $f.BaseName -replace '(?i)_compatible$', ''
        $orig = $all | Where-Object { $_.BaseName -ieq ($base + '_not_compatible') } | Select-Object -First 1
        $bad += [pscustomobject]@{ File = $f; Problems = $p; Original = $orig; Base = $base }
    }
    if (-not $bad.Count) { Write-Host 'All of them pass.' -ForegroundColor Green; return }

    Write-Host ''
    Write-Host 'These files are tagged _compatible but will NOT play properly:' -ForegroundColor Yellow
    foreach ($b in $bad) {
        Write-Host ('  ' + $b.File.Name)
        Write-Host ('      problem: ' + ($b.Problems -join '; '))
        if ($b.Original) { Write-Host ('      fix    : rename to .failed (delete it yourself later); ' + $b.Original.Name + ' will be offered for transcoding again') }
        else             { Write-Host '      fix    : rename to _not_compatible so it can be transcoded' }
    }
    $ans = Read-Host 'Apply these renames? (y/N)'
    if ($ans -notmatch '^(?i)y') { return }

    foreach ($b in $bad) {
        if ($b.Original) { $target = $b.File.FullName + '.failed' }
        else             { $target = Join-Path $Folder ($b.Base + '_not_compatible' + $b.File.Extension) }
        if (Test-Path -LiteralPath $target) {
            Write-Host ('  skipped, name already taken: ' + (Split-Path -Leaf $target)) -ForegroundColor Yellow
            continue
        }
        try {
            [System.IO.File]::Move($b.File.FullName, $target)
            Write-Host ('  ' + $b.File.Name + ' -> ' + (Split-Path -Leaf $target))
        } catch {
            Write-Host ('  rename failed: ' + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
}

# ---------- Scan: check + rename ----------
function Invoke-Scan([string]$Folder) {
    $files = @(Get-ChildItem -LiteralPath $Folder -File |
        Where-Object { $VideoExt -contains $_.Extension.ToLower() } | Sort-Object Name)
    $r = @{ Total = $files.Count; Skipped = 0; Compatible = 0; NotCompatible = 0; Unreadable = 0; Errors = 0 }
    $i = 0
    foreach ($f in $files) {
        $i++
        if ($f.BaseName -match '(?i)_(not_)?compatible$') { $r.Skipped++; continue }

        Write-Host ('[{0}/{1}] {2} ... ' -f $i, $files.Count, $f.Name) -NoNewline
        $info = Get-Info $f.FullName
        if (-not $info.Video) {
            Write-Host 'UNREADABLE (left untouched)' -ForegroundColor Yellow
            $r.Unreadable++
            continue
        }

        $p       = @(Get-Problems $info $f.Extension)
        $ok      = ($p.Count -eq 0)
        $tag     = if ($ok) { '_compatible' } else { '_not_compatible' }
        $newPath = Join-Path $Folder ($f.BaseName + $tag + $f.Extension)

        if (Test-Path -LiteralPath $newPath) {
            Write-Host 'target name already exists, not renamed' -ForegroundColor Yellow
            $r.Errors++
            continue
        }
        try {
            [System.IO.File]::Move($f.FullName, $newPath)
            if ($ok) {
                Write-Host 'COMPATIBLE' -ForegroundColor Green
                $r.Compatible++
            } else {
                Write-Host ('NOT COMPATIBLE  (' + ($p -join '; ') + ')') -ForegroundColor Red
                $r.NotCompatible++
            }
        } catch {
            Write-Host ('rename failed: ' + $_.Exception.Message) -ForegroundColor Yellow
            $r.Errors++
        }
    }
    return $r
}

# ---------- Files still waiting for transcoding ----------
function Get-Pending([string]$Folder) {
    Get-ChildItem -LiteralPath $Folder -File | Where-Object {
        ($VideoExt -contains $_.Extension.ToLower()) -and
        ($_.BaseName -match '(?i)_not_compatible$') -and
        ($_.BaseName -notmatch '(?i)_underTranscoding_not_compatible$')
    } | Where-Object {
        $b = $_.BaseName -replace '(?i)_not_compatible$', ''
        -not (Test-Path -LiteralPath (Join-Path $Folder ($b + '_compatible.mp4')))
    } | Sort-Object Name
}

# ---------- Ask which audio track to keep (asked up front, before any transcoding) ----------
function Select-AudioTrack($File, $info) {
    if ($info.Audio.Count -le 1) { return 0 }
    Write-Host ''
    Write-Host ('Audio tracks in: ' + $File.Name)
    for ($k = 0; $k -lt $info.Audio.Count; $k++) {
        $s     = $info.Audio[$k]
        $lang  = if ($s.tags.language) { $s.tags.language } else { 'unknown' }
        $title = if ($s.tags.title) { ' - ' + $s.tags.title } else { '' }
        Write-Host ('  {0,2}. {1}{2}  ({3}, {4})' -f ($k + 1), $lang, $title, (Format-Audio $s), (Format-Channels $s.channels))
    }
    while ($true) {
        $sel = (Read-Host 'Number of the track to KEEP (Enter = 1)').Trim()
        if (-not $sel) { return 0 }
        $num = 0
        if ([int]::TryParse($sel, [ref]$num) -and $num -ge 1 -and $num -le $info.Audio.Count) { return ($num - 1) }
        Write-Host 'Invalid number.' -ForegroundColor Yellow
    }
}

# ---------- Transcode one file ----------
function Invoke-Transcode($Job) {
    $File  = $Job.File
    $info  = $Job.Info
    $dir   = $File.DirectoryName
    $base  = $File.BaseName -replace '(?i)_not_compatible$', ''
    $final = Join-Path $dir ($base + '_compatible.mp4')
    $temp  = Join-Path $dir ($base + '_underTranscoding_not_compatible.mp4')

    Write-Host ''
    Write-Host ('=== ' + $File.Name) -ForegroundColor Cyan

    if (Test-Path -LiteralPath $final) {
        Write-Host 'Skipped: a _compatible.mp4 with this name already exists.' -ForegroundColor Yellow
        return
    }

    $v  = $info.Video
    $vp = @(Get-VideoProblems $v)
    if ($vp.Count) {
        # Re-encode to 8-bit H.264 High@4.1, shrink to fit 1920x1080 if larger.
        $vf = "scale=w='min($MaxWidth,iw)':h='min($MaxHeight,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2"
        if (Test-Hdr $v) {
            $vf += ',zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv'
        }
        $vf += ',format=yuv420p'
        $vopts = @('-c:v', 'libx264', '-preset', 'medium', '-crf', '20',
                   '-profile:v', 'high', '-level:v', '4.1', '-pix_fmt', 'yuv420p', '-vf', $vf)
        Write-Host ('Video needs re-encoding (' + ($vp -join '; ') + ') -> 8-bit H.264')
    } else {
        $vopts = @('-c:v', 'copy')
        Write-Host 'Video already playable - copying.'
    }

    $amap  = @()
    $aopts = @()
    if ($info.Audio.Count) {
        $k = $Job.Track
        $s = $info.Audio[$k]
        $amap = @('-map', "0:a:$k")
        if (Test-AudioOk $s) {
            $aopts = @('-c:a', 'copy')
            Write-Host ('Audio track ' + ($k + 1) + ' already plain AAC - copying.')
        } else {
            $aopts = @('-c:a', 'aac', '-b:a', '192k', '-ar', '48000')
            if ([int]$s.channels -gt 2) { $aopts += @('-ac', '2') }
            Write-Host ('Audio track ' + ($k + 1) + ' needs re-encoding: ' + (Format-Audio $s) + ' -> AAC stereo')
        }
        $aopts += @('-disposition:a:0', 'default')
        if ($info.Audio.Count -gt 1) { Write-Host ('Keeping only audio track ' + ($k + 1) + ' of ' + $info.Audio.Count) }
    }

    $ffArgs = @('-hide_banner', '-y', '-i', $File.FullName, '-map', '0:V:0') + $amap +
              $vopts + $aopts + @('-sn', '-dn', '-map_chapters', '-1', '-movflags', '+faststart', $temp)

    Write-Host 'Transcoding... (writing to a temporary name until finished)'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    & $ffmpeg $ffArgs
    $code = $LASTEXITCODE
    $sw.Stop()

    if ($code -eq 0 -and (Test-Path -LiteralPath $temp)) {
        try {
            [System.IO.File]::Move($temp, $final)
            Write-Host ('SUCCESS in {0:N1} min: {1}' -f $sw.Elapsed.TotalMinutes, (Split-Path -Leaf $final)) -ForegroundColor Green
            $left = @(Get-Problems (Get-Info $final) '.mp4')
            if ($left.Count) { Write-Host ('WARNING: output still has: ' + ($left -join '; ')) -ForegroundColor Yellow }
        } catch {
            Write-Host ('Transcode finished but final rename failed: ' + $_.Exception.Message) -ForegroundColor Red
        }
    } else {
        Write-Host 'TRANSCODE FAILED. See the ffmpeg error above.' -ForegroundColor Red
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

# ---------- Main ----------
while ($true) {
    Write-Host ''
    $in = Read-Host 'Paste the full path of the video FOLDER (press Enter to exit)'
    $in = ($in -replace '"', '').Trim()
    if (-not $in) { break }
    if (-not (Test-Path -LiteralPath $in -PathType Container)) {
        Write-Host 'Folder not found.' -ForegroundColor Red
        continue
    }
    $folder = (Resolve-Path -LiteralPath $in).ProviderPath

    # Leftovers from an interrupted transcode (files still being written by another window are left alone)
    $tmp   = @(Get-ChildItem -LiteralPath $folder -File |
        Where-Object { $_.BaseName -match '(?i)_underTranscoding_not_compatible$' })
    $busy  = @($tmp | Where-Object { Test-InUse $_.FullName })
    $left  = @($tmp | Where-Object { $busy -notcontains $_ })
    foreach ($b in $busy) { Write-Host ('In progress in another window, left alone: ' + $b.Name) -ForegroundColor Cyan }
    if ($left.Count) {
        Write-Host ''
        Write-Host 'Incomplete files from an interrupted transcode:' -ForegroundColor Yellow
        foreach ($l in $left) { Write-Host ('  ' + $l.Name) }
        $ans = Read-Host 'Delete these incomplete files? (y/N)'
        if ($ans -match '^(?i)y') {
            foreach ($l in $left) { Remove-Item -LiteralPath $l.FullName -Force -ErrorAction SilentlyContinue }
            Write-Host 'Deleted.'
        }
    }

    Write-Host ''
    Invoke-Recheck $folder

    Write-Host ''
    Write-Host 'Scanning...'
    $r = Invoke-Scan $folder

    Write-Host ''
    Write-Host '---------------- SUMMARY ----------------'
    Write-Host ('Video files in folder        : ' + $r.Total)
    Write-Host ('Skipped (already tagged)     : ' + $r.Skipped)
    Write-Host ('Renamed _compatible          : ' + $r.Compatible)
    Write-Host ('Renamed _not_compatible      : ' + $r.NotCompatible)
    if ($r.Unreadable) { Write-Host ('Unreadable (untouched)       : ' + $r.Unreadable) }
    if ($r.Errors)     { Write-Host ('Rename problems              : ' + $r.Errors) }
    Write-Host '-----------------------------------------'

    # Pick files to transcode
    while ($true) {
        $pending = @(Get-Pending $folder)
        if ($pending.Count -eq 0) {
            Write-Host ''
            Write-Host 'No _not_compatible files waiting for transcoding.' -ForegroundColor Green
            break
        }
        Write-Host ''
        Write-Host 'Files waiting for transcoding:'
        for ($n = 0; $n -lt $pending.Count; $n++) {
            Write-Host ('  {0,3}. {1}  ({2} MB)' -f ($n + 1), $pending[$n].Name, [math]::Round($pending[$n].Length / 1MB, 1))
        }
        $sel = (Read-Host "Enter numbers (e.g. 1,3,5), 'all', or press Enter to skip").Trim()
        if (-not $sel) { break }

        $idx = @()
        if ($sel -ieq 'all') {
            $idx = 1..$pending.Count
        } else {
            $bad = $false
            foreach ($t in @($sel -split '[,\s]+' | Where-Object { $_ })) {
                $num = 0
                if ([int]::TryParse($t, [ref]$num) -and $num -ge 1 -and $num -le $pending.Count) { $idx += $num }
                else { $bad = $true }
            }
            if ($bad -or $idx.Count -eq 0) {
                Write-Host 'Invalid selection, try again.' -ForegroundColor Yellow
                continue
            }
        }

        # Ask all questions first, so the long transcoding can run unattended
        $jobs = @()
        foreach ($num in ($idx | Select-Object -Unique)) {
            $f    = $pending[$num - 1]
            $info = Get-Info $f.FullName
            if (-not $info.Video) { Write-Host ('Skipped, could not read: ' + $f.Name) -ForegroundColor Yellow; continue }
            $jobs += [pscustomobject]@{ File = $f; Info = $info; Track = (Select-AudioTrack $f $info) }
        }
        if ($jobs.Count) {
            Write-Host ''
            Write-Host ('All set. Transcoding {0} file(s) - you can leave it running now.' -f $jobs.Count) -ForegroundColor Green
        }
        foreach ($j in $jobs) { Invoke-Transcode $j }
    }

    Write-Host ''
    $again = Read-Host 'Scan another folder? (y/N)'
    if ($again -notmatch '^(?i)y') { break }
}
