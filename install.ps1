# Copies every addon in this repo into the game. Asks before overwriting one that's already installed.
# Windows version of install.sh. Works in Windows PowerShell 5.1 and later.
#
#   powershell -ExecutionPolicy Bypass -File install.ps1                      the default install location
#   powershell -ExecutionPolicy Bypass -File install.ps1 "<AddOns folder>"    anywhere else
param([string]$AddOns)

$ErrorActionPreference = 'Stop'

if (-not $AddOns) {
    $game = Join-Path ${env:ProgramFiles(x86)} 'World of Warcraft\_forever_'
    if (-not (Test-Path -LiteralPath $game)) {
        Write-Host "Can't find WoW: Forever at $game"
        Write-Host 'Give the AddOns folder yourself: powershell -ExecutionPolicy Bypass -File install.ps1 "<AddOns folder>"'
        exit 1
    }
    $AddOns = Join-Path $game 'Interface\AddOns'
}
$AddOns = (New-Item -ItemType Directory -Force -Path $AddOns).FullName

$staging = Join-Path $AddOns ('.install.' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $staging | Out-Null

try {
    foreach ($source in Get-ChildItem -LiteralPath $PSScriptRoot -Directory) {
        $name = $source.Name
        if (-not (Test-Path -LiteralPath (Join-Path $source.FullName "$name.toc"))) { continue }

        $target = Join-Path $AddOns $name
        $existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
        if ($existing) {
            $answer = Read-Host "$name is already installed. Overwrite it? [y/N]"
            if (-not ("$answer" -match '^\s*y(es)?\s*$')) {
                Write-Host "Skipped $name"
                continue
            }
        }

        # Copy first, so a failed copy leaves the installed version alone.
        Copy-Item -LiteralPath $source.FullName -Destination $staging -Recurse -Force
        if ($existing) {
            if ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                # A link to a folder elsewhere: remove only the link, not what it points to.
                [IO.Directory]::Delete($target)
            } else {
                Remove-Item -LiteralPath $target -Recurse -Force
            }
        }
        Move-Item -LiteralPath (Join-Path $staging $name) -Destination $target
        Write-Host "Installed $name"
    }
} finally {
    Remove-Item -LiteralPath $staging -Recurse -Force
}

Write-Host 'Done. If the game is running, restart it for new addons and .toc changes; otherwise /reload is enough.'
