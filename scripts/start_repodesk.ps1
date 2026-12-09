param(
    [ValidateRange(1, 65535)]
    [int]$BackendPort = 8000,
    [ValidateRange(1, 65535)]
    [int]$FrontendPort = 3000,
    [switch]$SkipDocker
)

$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot
$backendDirectory = Join-Path $projectRoot "backend"
$frontendDirectory = Join-Path $projectRoot "frontend"
$dataDirectory = Join-Path $projectRoot ".data"
$pythonPath = Join-Path $backendDirectory ".venv\Scripts\python.exe"
$backendOutputLog = Join-Path $dataDirectory "repodesk-backend.out.log"
$backendErrorLog = Join-Path $dataDirectory "repodesk-backend.err.log"
$frontendOutputLog = Join-Path $dataDirectory "repodesk-frontend.out.log"
$frontendErrorLog = Join-Path $dataDirectory "repodesk-frontend.err.log"
$pidFile = Join-Path $dataDirectory "repodesk-pids.json"

if (-not (Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
    throw "backend/.venv is missing. Install backend/requirements.txt first."
}
if (-not (Test-Path -LiteralPath (Join-Path $frontendDirectory "node_modules") -PathType Container)) {
    throw "frontend/node_modules is missing. Run npm install in frontend first."
}

New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null

if (-not $SkipDocker) {
    docker info *> $null
    if ($LASTEXITCODE -ne 0) {
        $dockerDesktop = "C:\Program Files\Docker\Docker\Docker Desktop.exe"
        if (Test-Path -LiteralPath $dockerDesktop) {
            Start-Process -FilePath $dockerDesktop -WindowStyle Hidden
        }
        for ($attempt = 0; $attempt -lt 90; $attempt += 1) {
            docker info *> $null
            if ($LASTEXITCODE -eq 0) { break }
            Start-Sleep -Seconds 2
        }
    }
    docker info *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "Docker engine is not ready."
    }
    Push-Location $projectRoot
    try {
        docker compose up -d postgres etcd minio milvus
        if ($LASTEXITCODE -ne 0) {
            throw "docker compose failed."
        }
    }
    finally {
        Pop-Location
    }
}

$env:HF_ENDPOINT = "https://hf-mirror.com"
$env:HF_HUB_DISABLE_XET = "1"
$env:HF_HUB_DISABLE_SYMLINKS_WARNING = "1"
$env:NO_PROXY = "localhost,127.0.0.1,hf-mirror.com,huggingface.co"
$env:NEXT_PUBLIC_API_BASE_URL = "http://127.0.0.1:$BackendPort"

$backendProcess = $null
$frontendProcess = $null

try {
    $backendAlreadyReady = $false
    try {
        $existingHealth = Invoke-RestMethod -Uri "http://127.0.0.1:$BackendPort/health" -TimeoutSec 2
        $backendAlreadyReady = $existingHealth.status -eq "ok"
    }
    catch {}

    if (-not $backendAlreadyReady) {
        $backendProcess = Start-Process `
            -FilePath $pythonPath `
            -ArgumentList @("-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", "$BackendPort") `
            -WorkingDirectory $backendDirectory `
            -RedirectStandardOutput $backendOutputLog `
            -RedirectStandardError $backendErrorLog `
            -WindowStyle Hidden `
            -PassThru

        $backendReady = $false
        for ($attempt = 0; $attempt -lt 90; $attempt += 1) {
            if ($backendProcess.HasExited) {
                throw "Backend exited early. Check $backendErrorLog."
            }
            try {
                $health = Invoke-RestMethod -Uri "http://127.0.0.1:$BackendPort/health" -TimeoutSec 2
                if ($health.status -eq "ok") {
                    $backendReady = $true
                    break
                }
            }
            catch {}
            Start-Sleep -Seconds 2
        }
        if (-not $backendReady) {
            throw "Backend did not become ready. Check $backendErrorLog."
        }
    }

    $frontendAlreadyReady = $false
    try {
        $existingPage = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$FrontendPort" -TimeoutSec 2
        $frontendAlreadyReady = $existingPage.StatusCode -eq 200
    }
    catch {}

    if (-not $frontendAlreadyReady) {
        $frontendProcess = Start-Process `
            -FilePath "npm.cmd" `
            -ArgumentList @("run", "dev", "--", "-p", "$FrontendPort") `
            -WorkingDirectory $frontendDirectory `
            -RedirectStandardOutput $frontendOutputLog `
            -RedirectStandardError $frontendErrorLog `
            -WindowStyle Hidden `
            -PassThru

        $frontendReady = $false
        for ($attempt = 0; $attempt -lt 120; $attempt += 1) {
            if ($frontendProcess.HasExited) {
                throw "Frontend exited early. Check $frontendErrorLog."
            }
            try {
                $page = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$FrontendPort" -TimeoutSec 2
                if ($page.StatusCode -eq 200) {
                    $frontendReady = $true
                    break
                }
            }
            catch {}
            Start-Sleep -Seconds 1
        }
        if (-not $frontendReady) {
            throw "Frontend did not become ready. Check $frontendErrorLog."
        }
    }

    $pids = [ordered]@{
        backend = if ($backendProcess) { $backendProcess.Id } else { $null }
        frontend = if ($frontendProcess) { $frontendProcess.Id } else { $null }
    }
    $pids | ConvertTo-Json | Set-Content -LiteralPath $pidFile -Encoding UTF8

    Write-Host "RepoDesk is running:"
    Write-Host "  Frontend: http://127.0.0.1:$FrontendPort"
    Write-Host "  Backend:  http://127.0.0.1:$BackendPort"
    Write-Host "  API docs: http://127.0.0.1:$BackendPort/docs"
    if ($backendProcess) {
        Write-Host "  Backend PID:  $($backendProcess.Id)"
        Write-Host "  Backend log:  $backendErrorLog"
    }
    if ($frontendProcess) {
        Write-Host "  Frontend PID: $($frontendProcess.Id)"
        Write-Host "  Frontend log: $frontendErrorLog"
    }
}
catch {
    if ($frontendProcess -and -not $frontendProcess.HasExited) {
        Stop-Process -Id $frontendProcess.Id -ErrorAction SilentlyContinue
    }
    if ($backendProcess -and -not $backendProcess.HasExited) {
        Stop-Process -Id $backendProcess.Id -ErrorAction SilentlyContinue
    }
    throw
}
