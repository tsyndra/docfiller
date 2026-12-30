param(
    [Parameter(Mandatory = $true)][string]$LocalVersion,
    [Parameter(Mandatory = $true)][string]$TargetDir,
    [string]$RunningPath = "",
    [string]$ReleaseApi = "https://api.github.com/repos/tsyndra/docfiller/releases/latest",
    [string]$UpdateUrl = "https://github.com/tsyndra/docfiller/releases/latest/download/DocFiller.zip"
)

$ErrorActionPreference = "Stop"
$statusPath = Join-Path $TargetDir "update_status.txt"

function Write-Status([string]$Text) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($statusPath, $Text, $utf8)
}

function Version-Number([string]$Value) {
    $clean = ($Value -replace "^v", "").Trim()
    $parts = $clean.Split(".")
    $major = 0
    $minor = 0
    if ($parts.Length -ge 1) { [void][int]::TryParse($parts[0], [ref]$major) }
    if ($parts.Length -ge 2) { [void][int]::TryParse($parts[1], [ref]$minor) }
    return ($major * 1000) + $minor
}

try {
    $headers = @{ "User-Agent" = "DocFiller" }
    $release = Invoke-RestMethod -Uri $ReleaseApi -Headers $headers -TimeoutSec 20
    $remoteTag = [string]$release.tag_name
    if (-not $remoteTag) {
        throw "в релизе нет номера версии"
    }
    $remoteVersion = $remoteTag -replace "^v", ""
    if ((Version-Number $remoteVersion) -le (Version-Number $LocalVersion)) {
        Write-Status "SAME $remoteVersion"
        exit 0
    }

    $zipPath = Join-Path $env:TEMP "DocFiller.zip"
    $unpack = Join-Path $env:TEMP "DocFiller-unpack"
    if (Test-Path $unpack) { Remove-Item $unpack -Recurse -Force }
    Invoke-WebRequest -Uri $UpdateUrl -Headers $headers -OutFile $zipPath -UseBasicParsing -TimeoutSec 60
    Expand-Archive -Path $zipPath -DestinationPath $unpack -Force

    $source = Get-ChildItem $unpack -Directory | Select-Object -First 1
    if (-not $source) { $source = Get-Item $unpack }

    $files = @("DocFiller.ahk", "fetch_articles.py", "requirements.txt", "README.md", "update.ps1", "config.ini")
    foreach ($name in $files) {
        $from = Join-Path $source.FullName $name
        if (-not (Test-Path $from)) { continue }
        if ($name -eq "config.ini" -and (Test-Path (Join-Path $TargetDir "config.ini"))) {
            $newVersion = (Select-String -Path $from -Pattern "^version\s*=" | Select-Object -First 1).Line
            if ($newVersion) {
                $localConfig = Join-Path $TargetDir "config.ini"
                $text = Get-Content $localConfig -Raw -Encoding UTF8
                if ($text -match "(?m)^version\s*=.*$") {
                    $text = [regex]::Replace($text, "(?m)^version\s*=.*$", $newVersion.Trim(), 1)
                } else {
                    $text = $text.TrimEnd() + "`r`n" + $newVersion.Trim() + "`r`n"
                }
                Set-Content -Path $localConfig -Value $text -Encoding UTF8
            }
            continue
        }
        Copy-Item $from (Join-Path $TargetDir $name) -Force
    }

    $exeSource = Join-Path $source.FullName "DocFiller.exe"
    if ($RunningPath -like "*.exe" -and (Test-Path $exeSource)) {
        $staged = "$RunningPath.new"
        Copy-Item $exeSource $staged -Force
        $swap = Join-Path $TargetDir "update_swap.cmd"
        $runningCmd = $RunningPath.Replace("%", "%%")
        $stagedCmd = $staged.Replace("%", "%%")
        @"
@echo off
timeout /t 2 /nobreak >nul
move /Y "$stagedCmd" "$runningCmd"
start "" "$runningCmd"
del "%~f0"
"@ | Set-Content -Path $swap -Encoding ASCII
        Write-Status "UPDATED_EXE $remoteVersion"
        exit 0
    }

    Write-Status "UPDATED $remoteVersion"
    exit 0
}
catch {
    Write-Status ("ERR " + $_.Exception.Message)
    exit 1
}
