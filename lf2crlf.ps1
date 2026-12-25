# ============================================================
# Convert LF line endings to CRLF (Windows) for files with given extensions
#
# Configuration is read from config.yaml in the same directory, organized by
# project name:
#   - root:    project root directory
#   - include: extensions to convert (optional, defaults to all files)
#   - exclude: exclusion rules (optional, gitignore-style)
#
# No external modules required
# (bundled minimal YAML parser that only supports the structure used by config.yaml).
#
# Usage:
#   .\lf2crlf.ps1 -Project <name>        -> list files, prompt for confirmation
#   .\lf2crlf.ps1 -Project <name> -Apply -> convert without prompting
# Omit -Project to list all projects in the config file.
# ============================================================

param(
    [string]$Project,   # Project name (top-level key in config.yaml)
    [switch]$Apply      # Without -Apply, files are only listed and you are prompted
)

# ---------- Minimal YAML parser (supports: top-level keys, indented key: value, - list items) ----------
function Remove-YamlInlineComment([string]$s) {
    $inSingle = $false; $inDouble = $false
    for ($i = 0; $i -lt $s.Length; $i++) {
        $c = $s[$i]
        if ($inSingle) {
            if ($c -eq "'") {
                if (($i + 1) -lt $s.Length -and $s[$i + 1] -eq "'") { $i++; continue }
                $inSingle = $false
            }
        }
        elseif ($inDouble) {
            if ($c -eq '\') { $i++; continue }
            if ($c -eq '"') { $inDouble = $false }
        }
        else {
            if ($c -eq "'") { $inSingle = $true }
            elseif ($c -eq '"') { $inDouble = $true }
            elseif ($c -eq '#') {
                if ($i -eq 0 -or [char]::IsWhiteSpace($s[$i - 1])) {
                    return $s.Substring(0, $i).TrimEnd()
                }
            }
        }
    }
    return $s.TrimEnd()
}

function ConvertFrom-YamlScalar([string]$s) {
    $s = $s.Trim()
    if ($s.Length -ge 2 -and $s[0] -eq "'" -and $s[$s.Length - 1] -eq "'") {
        return ($s.Substring(1, $s.Length - 2) -replace "''", "'")
    }
    if ($s.Length -ge 2 -and $s[0] -eq '"' -and $s[$s.Length - 1] -eq '"') {
        return ($s.Substring(1, $s.Length - 2) -replace '\\"', '"' -replace '\\\\', '\')
    }
    return $s
}

function ConvertFrom-SimpleYaml([string]$Text) {
    $result = [ordered]@{}
    $lines = $Text -split "\r?\n"
    $project = $null
    $listKey = $null

    for ($ln = 0; $ln -lt $lines.Count; $ln++) {
        $lineNo = $ln + 1
        $raw = $lines[$ln]
        if ($ln -eq 0 -and $raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) {
            $raw = $raw.Substring(1)
        }

        $clean = Remove-YamlInlineComment $raw
        if ($clean.Trim() -eq '') { continue }

        $m = [regex]::Match($clean, '^([ \t]*)(.*)$')
        $indentRaw = $m.Groups[1].Value
        $content = $m.Groups[2].Value.TrimEnd()

        if ($indentRaw.Contains("`t")) {
            throw "config.yaml line ${lineNo}: tab indentation is not supported, use spaces."
        }
        $indent = $indentRaw.Length

        # Top level: project name
        if ($indent -eq 0) {
            $listKey = $null
            $km = [regex]::Match($content, '^([^:]+):\s*(.*)$')
            if (-not $km.Success) {
                throw "config.yaml line ${lineNo}: cannot parse '$content', top level must be 'project-name:'."
            }
            $name = ConvertFrom-YamlScalar $km.Groups[1].Value
            if ($km.Groups[2].Value.Trim() -ne '') {
                throw "config.yaml line ${lineNo}: project '$name' must be a mapping; indent root / include / exclude on following lines."
            }
            if ($result.Contains($name)) {
                throw "config.yaml line ${lineNo}: duplicate project '$name'."
            }
            $project = [ordered]@{ root = $null; include = @(); exclude = @() }
            $result[$name] = $project
            continue
        }

        if ($null -eq $project) {
            throw "config.yaml line ${lineNo}: indented content must belong to a project."
        }

        # List item: - xxx
        if ($content.StartsWith('-')) {
            if ($null -eq $listKey) {
                throw "config.yaml line ${lineNo}: list item has no parent field (include / exclude)."
            }
            $item = ConvertFrom-YamlScalar $content.Substring(1)
            if ($item -ne '') {
                $project[$listKey] = @($project[$listKey]) + $item
            }
            continue
        }

        # Nested field: key: value
        $km = [regex]::Match($content, '^([^:]+):\s*(.*)$')
        if (-not $km.Success) {
            throw "config.yaml line ${lineNo}: cannot parse '$content'."
        }
        $key = ConvertFrom-YamlScalar $km.Groups[1].Value
        $val = $km.Groups[2].Value.Trim()

        if ($key -notin @('root', 'include', 'exclude')) {
            throw "config.yaml line ${lineNo}: unknown field '$key' (supported: root / include / exclude)."
        }

        if ($val -eq '') {
            $listKey = $key
            if ($key -eq 'root') { $project[$key] = $null } else { $project[$key] = @() }
        }
        else {
            $listKey = $null
            if ($key -eq 'root') {
                $project[$key] = ConvertFrom-YamlScalar $val
            }
            elseif ($val.StartsWith('[') -and $val.EndsWith(']')) {
                $items = @()
                $inner = $val.Substring(1, $val.Length - 2).Trim()
                if ($inner -ne '') {
                    foreach ($part in ($inner -split ',')) {
                        $v = ConvertFrom-YamlScalar $part
                        if ($v -ne '') { $items += $v }
                    }
                }
                $project[$key] = $items
            }
            else {
                $project[$key] = @((ConvertFrom-YamlScalar $val))
            }
        }
    }

    return $result
}

# ---------- Helpers: .gitignore-style matching ----------
function ConvertTo-RegexString([string]$Glob) {
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Glob.Length
    while ($i -lt $n) {
        $c = $Glob[$i]
        if ($c -eq '*') {
            if (($i + 1) -lt $n -and $Glob[$i + 1] -eq '*') {
                if (($i + 2) -lt $n -and $Glob[$i + 2] -eq '/') {
                    [void]$sb.Append('(?:.*/)?')   # Leading **/ matches zero or more directories
                    $i += 3
                }
                else {
                    [void]$sb.Append('.*')         # Trailing/middle ** matches anything
                    $i += 2
                }
            }
            else {
                [void]$sb.Append('[^/]*')          # * matches any chars except the separator
                $i++
            }
        }
        elseif ($c -eq '?') {
            [void]$sb.Append('[^/]')
            $i++
        }
        else {
            [void]$sb.Append([regex]::Escape([string]$c))
            $i++
        }
    }
    return $sb.ToString()
}

function Get-ParsedExcludePattern([string]$Line) {
    $s = $Line.Trim()
    if ($s -eq '') { return $null }
    if ($s.StartsWith('#')) { return $null }

    $negated = $false
    if ($s.StartsWith('!')) { $negated = $true; $s = $s.Substring(1) }

    $dirOnly = $false
    if ($s.EndsWith('/')) { $dirOnly = $true; $s = $s.Substring(0, $s.Length - 1) }

    $anchored = $false
    if ($s.StartsWith('/')) { $anchored = $true; $s = $s.Substring(1) }

    if ($s -eq '') { return $null }

    return [pscustomobject]@{
        Negated  = $negated
        DirOnly  = $dirOnly
        Anchored = $anchored
        HasSlash = $s.Contains('/')
        Regex    = (ConvertTo-RegexString $s)
    }
}

function Test-RelPathMatch([string]$RelPath, $Pattern) {
    if ([string]::IsNullOrEmpty($RelPath)) { return $false }
    $rx = '^' + $Pattern.Regex + '$'
    if ($Pattern.Anchored -or $Pattern.HasSlash) {
        return $RelPath -match $rx
    }
    foreach ($seg in ($RelPath -split '/')) {
        if ($seg -match $rx) { return $true }
    }
    return $false
}

function Test-IsExcluded([string]$RelPath, [bool]$IsDirectory, [object[]]$Patterns) {
    $excluded = $false
    foreach ($p in $Patterns) {
        $matched = $false
        if ($p.DirOnly) {
            if ($IsDirectory) {
                $matched = Test-RelPathMatch -RelPath $RelPath -Pattern $p
            }
            else {
                $segs = $RelPath -split '/'
                for ($k = 0; $k -lt ($segs.Count - 1); $k++) {
                    $dirPath = ($segs[0..$k] -join '/')
                    if (Test-RelPathMatch -RelPath $dirPath -Pattern $p) { $matched = $true; break }
                }
            }
        }
        else {
            $matched = Test-RelPathMatch -RelPath $RelPath -Pattern $p
        }
        if ($matched) { $excluded = -not $p.Negated }   # Later rules override earlier ones (last match wins)
    }
    return $excluded
}

function Get-RelativePath([string]$Path, [string]$Base) {
    $basePrefix = $Base.TrimEnd('\', '/')
    $p = $Path
    if ($p.StartsWith($basePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        $p = $p.Substring($basePrefix.Length).TrimStart('\', '/')
    }
    return $p -replace '\\', '/'
}

# ---------- Load config file ----------
$ConfigPath = Join-Path $PSScriptRoot 'config.yaml'

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    Write-Error "Config file not found: $ConfigPath"
    return
}

$configText = [System.IO.File]::ReadAllText($ConfigPath, [System.Text.Encoding]::UTF8)
try {
    $config = ConvertFrom-SimpleYaml $configText
}
catch {
    Write-Error $_.Exception.Message
    return
}

$projectNames = @($config.Keys)

if ($projectNames.Count -eq 0) {
    Write-Host "No projects defined in the config file."
    Write-Host "Add a project to $ConfigPath, then run: .\lf2crlf.ps1 -Project <name>"
    return
}

# No -Project specified: list all projects
if ([string]::IsNullOrEmpty($Project)) {
    Write-Host "Available projects:"
    foreach ($name in $projectNames) {
        $r = $config[$name]['root']
        Write-Host ("  {0,-24} {1}" -f $name, $r)
    }
    Write-Host ""
    Write-Host "Usage: .\lf2crlf.ps1 -Project <name> [-Apply]"
    return
}

if ($Project -notin $projectNames) {
    Write-Error "Project '$Project' not found. Available: $($projectNames -join ', ')"
    return
}

$proj = $config[$Project]

# ---------- root ----------
$RootPath = [string]$proj['root']
if ([string]::IsNullOrWhiteSpace($RootPath)) {
    Write-Error "Project '$Project' is missing the 'root' field."
    return
}
if (-not [System.IO.Path]::IsPathRooted($RootPath)) {
    $RootPath = Join-Path $PSScriptRoot $RootPath
}
if (-not (Test-Path -LiteralPath $RootPath -PathType Container)) {
    Write-Error "Project root directory does not exist: $RootPath"
    return
}

# ---------- include (omit to include all files) ----------
$includeVal = $proj['include']
$IncludeExtensions = if ($null -ne $includeVal) { @($includeVal) } else { @() }

$ExtSet = @($IncludeExtensions | ForEach-Object {
    $e = ([string]$_).Trim()
    if ($e -eq '' -or $e -eq '.') { throw "Invalid empty extension in include: '$e'" }
    if (-not $e.StartsWith('.')) { $e = '.' + $e }
    $e.ToLowerInvariant()
} | Sort-Object -Unique)

# ---------- exclude ----------
$excludeLines = if ($null -eq $proj['exclude']) { @() } else { @($proj['exclude']) }
$excludePatterns = @()
foreach ($line in $excludeLines) {
    if ($null -eq $line) { continue }
    $pat = Get-ParsedExcludePattern ([string]$line)
    if ($null -ne $pat) { $excludePatterns += $pat }
}

# ---------- Enumerate candidate files (extension filter + exclude rules) ----------
$files = Get-ChildItem -LiteralPath $RootPath -Recurse -File | Where-Object {
    if ($ExtSet.Count -gt 0 -and -not ($ExtSet -contains $_.Extension.ToLowerInvariant())) { return $false }
    $rel = Get-RelativePath -Path $_.FullName -Base $RootPath
    -not (Test-IsExcluded -RelPath $rel -IsDirectory $false -Patterns $excludePatterns)
}

# Collect files that need conversion (not already pure CRLF)
$pending = New-Object System.Collections.Generic.List[object]

foreach ($file in $files) {
    $path = $file.FullName

    # Read raw bytes and detect encoding by BOM; BOM-less files are read and written as UTF-8 without BOM
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $bomLen = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $bomLen = 3; $encoding = New-Object System.Text.UTF8Encoding($true)
    }
    elseif ($bytes.Length -ge 4 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE -and $bytes[2] -eq 0x00 -and $bytes[3] -eq 0x00) {
        $bomLen = 4; $encoding = New-Object System.Text.UTF32Encoding($false, $true)
    }
    elseif ($bytes.Length -ge 4 -and $bytes[0] -eq 0x00 -and $bytes[1] -eq 0x00 -and $bytes[2] -eq 0xFE -and $bytes[3] -eq 0xFF) {
        $bomLen = 4; $encoding = New-Object System.Text.UTF32Encoding($true, $true)
    }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $bomLen = 2; $encoding = New-Object System.Text.UnicodeEncoding($false, $true)
    }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $bomLen = 2; $encoding = New-Object System.Text.UnicodeEncoding($true, $true)
    }
    else {
        $encoding = New-Object System.Text.UTF8Encoding($false)
    }

    $text = $encoding.GetString($bytes, $bomLen, $bytes.Length - $bomLen)

    # Normalize: CRLF -> LF, stray CR -> LF, then LF -> CRLF
    $newText = $text -replace "`r`n", "`n"
    $newText = $newText -replace "`r", "`n"
    $newText = $newText -replace "`n", "`r`n"

    if ($newText -cne $text) {
        $pending.Add([pscustomobject]@{
            Path     = $path
            Text     = $text
            NewText  = $newText
            Encoding = $encoding
        })
    }
}

# ============ Step 1: list only (dry run) ============
if (-not $Apply) {
    if ($pending.Count -eq 0) {
        Write-Host "Nothing to convert (all matching files already use CRLF)."
        return
    }

    Write-Host "$($pending.Count) file(s) need line-ending conversion (LF -> CRLF):"
    Write-Host "--------------------------------------------------------"
    $i = 0
    $indexWidth = $pending.Count.ToString().Length
    foreach ($p in $pending) {
        $i++
        Write-Host ("[{0,$indexWidth}] {1}" -f $i, $p.Path)
    }
    Write-Host "--------------------------------------------------------"
    Write-Host ""
    $answer = Read-Host "Convert now? [y/n]"
    if ($answer -notmatch '^(?i:y|yes)$') {
        Write-Host "Conversion cancelled."
        return
    }
}

# ============ Step 2: perform conversion ============
if ($pending.Count -eq 0) {
    Write-Host "Nothing to convert. No files were modified."
    return
}

$converted = 0
foreach ($p in $pending) {
    # Write back with original encoding: keep BOM if present, never add one if absent
    [System.IO.File]::WriteAllText($p.Path, $p.NewText, $p.Encoding)
    $converted++
    Write-Host "Converted: $($p.Path)"
}

Write-Host ""
Write-Host "Done: $converted file(s) converted."
