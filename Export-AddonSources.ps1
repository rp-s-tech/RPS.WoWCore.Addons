#requires -Version 5.1
<#
.SYNOPSIS
Creates a compact ZIP of addon source files for code review and AI analysis.
.DESCRIPTION
Includes only Lua, XML and TOC files. Excludes hidden/service directories,
tests, tools, caches, generated archives, binary assets and symbolic links.
NobleNextDB is a large data catalog, and MogIt/HereBeDragons/UnlimitedChatMessage
are pristine upstream originals that are not owned by NobleNext; all four are
excluded from automatic selection. Pass -Addon explicitly to include one of them
anyway.
This is a source review archive, not an installable addon distribution.
.EXAMPLE
.\Export-AddonSources.ps1
.EXAMPLE
.\Export-AddonSources.ps1 -Addon NobleNextLib,NobleNext,NobleNextDM,NobleNextGM,NobleNextCompat
.EXAMPLE
.\Export-AddonSources.ps1 -Addon NobleNextDB -OutputPath D:\Exports\catalog.zip
.EXAMPLE
.\Export-AddonSources.ps1 -Addon MogIt -OutputPath D:\Exports\mogit-upstream.zip
#>
[CmdletBinding()]
param(
    [string] $SourceRoot,
    [string[]] $Addon,
    [string] $OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $SourceRoot) { $SourceRoot = $PSScriptRoot }
$sourceDirectory = Get-Item -LiteralPath $SourceRoot
if (-not $sourceDirectory.PSIsContainer) { throw 'SourceRoot must be a directory.' }
$sourcePath = $sourceDirectory.FullName
$excludedDirectories = @(
    'tests', 'test', 'fixtures', 'tools', 'dev', 'node_modules',
    '__pycache__', 'venv', 'env', 'cache', 'logs', 'wtf', 'savedvariables',
    'build', 'dist', 'coverage', 'htmlcov', 'archives', 'backups'
)
$extensions = @('.lua', '.xml', '.toc')
# Large generated catalog plus pristine upstream originals: never auto-selected.
# They remain available through an explicit -Addon request.
$automaticExclusions = @('NobleNextDB', 'MogIt', 'NobleNextMogIt', 'HereBeDragons', 'UnlimitedChatMessage')

function Test-SourceDirectory($Directory) {
    return -not ($Directory.Attributes -band [IO.FileAttributes]::ReparsePoint) `
        -and -not $Directory.Name.StartsWith('.') `
        -and $Directory.Name -notin $excludedDirectories
}

if (-not $Addon) {
    $Addon = @(Get-ChildItem -LiteralPath $sourcePath -Directory -Force |
        Where-Object {
            (Test-SourceDirectory $_) -and $_.Name -notin $automaticExclusions -and
            @(Get-ChildItem -LiteralPath $_.FullName -File -Filter '*.toc').Count -gt 0
        } | Select-Object -ExpandProperty Name)
}
if (-not $Addon) { throw 'No addon directories with a TOC were found.' }

$files = [Collections.Generic.List[IO.FileInfo]]::new()
foreach ($name in ($Addon | Sort-Object -Unique)) {
    if ($name -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') {
        throw "Invalid addon directory name: $name"
    }
    $directory = Get-Item -LiteralPath (Join-Path $sourcePath $name)
    if (-not $directory.PSIsContainer -or -not (Test-SourceDirectory $directory)) {
        throw "Not an eligible addon directory: $name"
    }
    if (@(Get-ChildItem -LiteralPath $directory.FullName -File -Filter '*.toc').Count -eq 0) {
        throw "No top-level TOC in addon: $name"
    }
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push($directory)
    while ($pending.Count -gt 0) {
        foreach ($entry in (Get-ChildItem -LiteralPath $pending.Pop().FullName -Force)) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($entry.PSIsContainer) {
                if (Test-SourceDirectory $entry) { $pending.Push($entry) }
            } elseif (-not $entry.Name.StartsWith('.') -and $entry.Extension -in $extensions) {
                $files.Add($entry)
            }
        }
    }
}
if ($files.Count -eq 0) { throw 'No source files selected.' }

if (-not $OutputPath) {
    $OutputPath = Join-Path $sourcePath ('archives\addon-sources-{0}.zip' -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
}
$archivePath = [IO.Path]::GetFullPath($OutputPath)
if ([IO.Path]::GetExtension($archivePath) -ne '.zip') { throw 'OutputPath must end in .zip.' }
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($archivePath)) | Out-Null
# CreateNew protects an existing archive, even when another export runs concurrently.
$stream = [IO.File]::Open($archivePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
$archive = $null
try {
    $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
    foreach ($file in ($files | Sort-Object FullName)) {
        $relative = $file.FullName.Substring($sourcePath.TrimEnd('\', '/').Length + 1).Replace('\', '/')
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $archive, $file.FullName, $relative, [IO.Compression.CompressionLevel]::Optimal
        ) | Out-Null
    }
} catch {
    if ($archive) { $archive.Dispose(); $archive = $null }
    $stream.Dispose()
    Remove-Item -LiteralPath $archivePath
    throw
} finally {
    if ($archive) { $archive.Dispose() }
    $stream.Dispose()
}

[pscustomobject]@{
    Archive = $archivePath
    Addons = ($Addon | Sort-Object -Unique) -join ', '
    Files = $files.Count
    SourceBytes = ($files | Measure-Object Length -Sum).Sum
    ZipBytes = (Get-Item -LiteralPath $archivePath).Length
}
