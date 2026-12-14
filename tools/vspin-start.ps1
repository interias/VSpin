# Desktop shortcut target: game container (port 8088) + native BLE bridge + browser.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$url = 'http://localhost:8088'

function Test-Docker { docker info *> $null; $LASTEXITCODE -eq 0 }

try {
    if (-not (Test-Docker)) {
        Write-Host 'Starte Docker Desktop ...'
        Start-Process "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
        $deadline = (Get-Date).AddMinutes(3)
        while (-not (Test-Docker)) {
            if ((Get-Date) -gt $deadline) { throw 'Docker Desktop antwortet nicht.' }
            Start-Sleep -Seconds 3
        }
    }

    docker start vspin-game-1 *> $null
    if ($LASTEXITCODE -ne 0) {
        docker run -d --name vspin-game-1 -p 127.0.0.1:8088:80 vspin-game
        if ($LASTEXITCODE -ne 0) { throw 'Das Spiel-Image "vspin-game" fehlt oder startet nicht.' }
    }

    # A bridge that already listens on the bus port is reused.
    if (-not (Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue)) {
        Start-Process "$repo\bridge\.venv\Scripts\vspin-bridge.exe" -ArgumentList '--source', 'ble', '--known-trainers'-WorkingDirectory $repo
    }

    Start-Process $url
}
catch {
    Write-Host "VSpin konnte nicht starten: $_" -ForegroundColor Red
    Read-Host 'Enter zum Schliessen'
    exit 1
}
