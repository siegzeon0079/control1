<#
.SYNOPSIS
    Packages the Teacher Console (server.py + index.html) into a standalone Windows executable.
#>
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Get-Command pyinstaller -ErrorAction SilentlyContinue)) {
    Write-Error "PyInstaller not found. Activate your venv and run: pip install pyinstaller"
}

Write-Host "Building ClassroomConsole.exe with PyInstaller..." -ForegroundColor Cyan

pyinstaller `
    --noconfirm `
    --clean `
    --onefile `
    --name ClassroomConsole `
    --add-data "index.html;." `
    --collect-submodules zeroconf `
    --hidden-import uvicorn.logging `
    --hidden-import uvicorn.loops.auto `
    --hidden-import uvicorn.protocols.http.auto `
    --hidden-import uvicorn.protocols.websockets.auto `
    --hidden-import uvicorn.lifespan.on `
    server.py

if ($LASTEXITCODE -ne 0) {
    throw "PyInstaller build failed with exit code $LASTEXITCODE"
}

Write-Host "Build complete: $PSScriptRoot\dist\ClassroomConsole.exe" -ForegroundColor Green
