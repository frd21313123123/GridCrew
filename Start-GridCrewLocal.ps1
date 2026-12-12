# Local test profile only. The regular server still uses its own ServerConfig.toml.
# Paths point to this computer. Do not redistribute the server or its key.
[CmdletBinding()]
param([switch]$CheckOnly,[switch]$ClientOnly,[switch]$ServerOnly,[switch]$KSeries,[switch]$Tyres)
$ErrorActionPreference = 'Stop'
$settingsFile = Join-Path $PSScriptRoot 'GridCrew.local.json'
if (-not (Test-Path -LiteralPath $settingsFile -PathType Leaf)) {
    throw 'Copy GridCrew.local.example.json to GridCrew.local.json and set Profile, Server and Game. See DAYTONA_RU.md.'
}
$paths = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
$fullRepair = $paths.FullRepair -is [bool] -and $paths.FullRepair
foreach ($keyName in @('Profile','Server','Game')) {
    if ($paths.$keyName -isnot [string] -or $paths.$keyName -notmatch '^[A-Za-z]:[\\/]' -or
        $paths.$keyName -match '["\r\n]') {throw "Set $keyName to a local absolute directory."}
}
$root = $paths.Profile.TrimEnd('\','/')
if ($root -match '\s') {throw 'Use a profile path without spaces, e.g. C:\GridCrewDrive.'}
$server = $paths.Server
$game = $paths.Game
$launcher = Join-Path $root 'Launcher'
$hostExe = Join-Path $server 'BeamMP-Server.exe'
$gameExe = Join-Path $game 'Bin64\BeamNG.drive.x64.exe'
$bridgeExe = Join-Path $launcher 'BeamMP-Launcher.exe'
$serverLog = Join-Path $server 'Server.log'
$configPath = Join-Path $server 'ServerConfig.toml'
foreach ($file in @($hostExe,$gameExe,$bridgeExe,$configPath,
    "$server\Resources\Client\GridCrew.zip","$server\Resources\Server\GridCrewServer\main.lua",
    "$root\current\lua\ge\extensions\gridcrewLocal.lua")) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing $file" }
}

function Start-GridCrewTestServer {
    if (Get-Process -Name 'BeamMP-Server' -ErrorAction SilentlyContinue) {
        throw 'A server is already open. Use exit in its console before starting this local test.'
    }
    # Keep the key off the command line. Never pass it to the game or launcher.
    $cfg = Get-Content -LiteralPath $configPath -Raw
    $key = [regex]::Match($cfg,'(?m)^\s*AuthKey\s*=\s*"([^"]+)"').Groups[1].Value
    if (-not $key) {throw 'Configure BeamMP Server authentication before use.'}
    $parameters = @{
        BEAMMP_AUTH_KEY=$key
        BEAMMP_PROVIDER_DISABLE_CONFIG='1'
        BEAMMP_PROVIDER_IP_ENV=$null
        BEAMMP_PROVIDER_PORT_ENV=$null
        BEAMMP_IP='::ffff:127.0.0.1'
        BEAMMP_PORT='30814'
        BEAMMP_PRIVATE='true'
        BEAMMP_LOG_CHAT='false'
        BEAMMP_ALLOW_GUESTS='true'
        BEAMMP_MAX_PLAYERS='8'
        BEAMMP_MAX_CARS='10'
        BEAMMP_MAP='levels/daytonaspeedway/info.json'
        BEAMMP_NAME='GridCrew Daytona'
        GRIDCREW_FULL_REPAIR=$(if ($fullRepair) {'1'} else {$null})
    }
    $previous = @{}
    try {
        foreach ($name in $parameters.Keys) {
            $previous[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
            [Environment]::SetEnvironmentVariable($name,$parameters[$name],'Process')
        }
        $proc = Start-Process -FilePath $hostExe -WorkingDirectory $server -WindowStyle Normal -PassThru
    } finally {
        foreach ($name in $previous.Keys) {
            [Environment]::SetEnvironmentVariable($name,$previous[$name],'Process')
        }
    }
    Write-Output "Daytona server PID $($proc.Id)"
    for ($i=0; $i -lt 240; $i++) {
        if ($proc.HasExited) {throw 'Server stopped. Check its console or Server.log.'}
        if ((Test-Path -LiteralPath $serverLog) -and (Get-Item -LiteralPath $serverLog).LastWriteTime -ge $proc.StartTime) {
            $lines = Get-Content -LiteralPath $serverLog -Tail 160
            if ($lines -match 'ALL SYSTEMS STARTED SUCCESSFULLY') {
                if (-not ($lines -match 'Listening on ::ffff:127\.0\.0\.1 port 30814') -or
                    -not ($lines -match '\[GridCrew\] Daytona / NASCAR / 24 gates / 12 boxes')) {
                    throw 'Check the listening address and GridCrew in the server console.'
                }
                if ($fullRepair -and -not ($lines -match '\[GridCrew\] Full repair / 60 s /')) {
                    throw 'GridCrew did not enable the requested full repair. Check the installed plugin and its config.json.'
                }
                Write-Output 'GridCrew is ready on 127.0.0.1:30814.'
                return
            }
        }
        Start-Sleep -Seconds 1
    }
    throw 'The server is taking longer than usual. Check the console.'
}

function Start-GridCrewTestClient {
    if (Get-Process -Name 'BeamNG.drive.x64' -ErrorAction SilentlyContinue) {throw 'Close the running game first.'}
    # Prime only this profile's launcher cache. Otherwise BeamNG can see
    # the client ZIP halfway through its first local download.
    $resources = Join-Path $launcher 'Resources'
    if (Test-Path -LiteralPath $resources -PathType Container) {
        $archive = Join-Path $server 'Resources\Client\GridCrew.zip'
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
        $copy = Join-Path $resources ("GridCrew-" + $hash.Substring(0,8).ToLowerInvariant() + ".zip")
        if (-not (Test-Path -LiteralPath $copy)) {
            [IO.File]::Copy($archive, $copy, $false)
        }
        if ((Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -ne $hash) {
            throw 'Different GridCrew archive in the dedicated launcher cache. Check the cached file before retrying.'
        }
    }
    $bridgePath = (Get-Item -LiteralPath $bridgeExe).FullName
    $running = Get-Process -Name 'BeamMP-Launcher' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $bridgeExe -or $_.Path -eq $bridgePath }
    if (-not $running) {
        $running = Start-Process -FilePath $bridgeExe -WindowStyle Hidden -WorkingDirectory $launcher -ArgumentList "--no-launch --no-update --port 4456 --user-path $root" -PassThru
        Start-Sleep -Seconds 3
        if ($running.HasExited) {throw 'Private BeamMP launcher failed. Check its Launcher.log.'}
    }
    Write-Output "Local launcher PID $($running.Id)"
    $argsGame = "-userpath $root\ -nosubmitcrashreport -nocmdlistener -flushLogErrors -lua extensions.load('gridcrewLocal')"
    if ($Tyres) {$argsGame += ";extensions.gridcrewLocal.selectETK(true)"}
    elseif ($KSeries) {$argsGame += ";extensions.gridcrewLocal.selectETK()"}
    $client = Start-Process -FilePath $gameExe -WorkingDirectory $game -WindowStyle Normal -ArgumentList $argsGame -PassThru
    Write-Output "BeamNG.drive PID $($client.Id)"
}

if ($CheckOnly) {Write-Output 'Files ready.'; return}
if ($ServerOnly -and $ClientOnly) {throw 'Select one mode only.'}
if (-not $ClientOnly) {Start-GridCrewTestServer}
if (-not $ServerOnly) {Start-GridCrewTestClient}
