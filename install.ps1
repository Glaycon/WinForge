#
# LAUNCHER REMOTO - WINFORGE
# Autor: Glaycon Oliveira | https://glaycon.github.io
#
# Como usar no PowerShell (como Administrador):
#   irm bit.ly/winforge | iex
#
# ou URL direta:
#   irm https://raw.githubusercontent.com/Glaycon/WinForge/main/install.ps1 | iex
#

# Define a politica de execucao e TLS 1.2 para a sessao atual (importante em Windows 10 limpo)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

# Forca fundo PRETO absoluto no console
try {
    $Host.UI.RawUI.BackgroundColor = "Black"
    $Host.UI.RawUI.ForegroundColor = "White"
    [Console]::BackgroundColor = [System.ConsoleColor]::Black
    [Console]::ForegroundColor = [System.ConsoleColor]::White
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::Clear()
} catch {
    Clear-Host
}

# URL do script principal no GitHub (branch main com cache-busting)
$ScriptUrl = "https://raw.githubusercontent.com/Glaycon/WinForge/main/WinForge.ps1?v=$(Get-Date -Format 'yyyyMMddHHmmss')"

# Diretorio temporario de destino
$TempDir    = "$env:TEMP\WinForge"
$ScriptPath = "$TempDir\WinForge.ps1"

Write-Host ""
Write-Host "  ======================================================================" -ForegroundColor Cyan
Write-Host "                WINFORGE  -  POS-FORMATACAO AUTOMATICA" -ForegroundColor Yellow
Write-Host "                   Desenvolvido por Glaycon Oliveira" -ForegroundColor DarkYellow
Write-Host "  ======================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Baixando o WinForge de: $ScriptUrl" -ForegroundColor White
Write-Host ""

# Cria o diretorio temporario se necessario
if (-not (Test-Path $TempDir)) {
    New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
}

# Baixa o script principal
try {
    Invoke-WebRequest -Uri $ScriptUrl -OutFile $ScriptPath -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
    Write-Host "  [OK] WinForge baixado com sucesso!" -ForegroundColor Green
}
catch {
    Write-Host "  [ERRO] Nao foi possivel baixar o WinForge." -ForegroundColor Red
    Write-Host "  Verifique sua conexao e tente novamente." -ForegroundColor DarkYellow
    Write-Host "  Detalhe: $($_.Exception.Message)" -ForegroundColor DarkGray
    Write-Host ""
    Read-Host "  Pressione ENTER para sair"
    exit 1
}

# Executa o script principal baixado
Write-Host "  Iniciando o menu principal..." -ForegroundColor Cyan
Write-Host ""
Start-Sleep -Seconds 1

# Verifica se esta sendo executado como Administrador antes de prosseguir
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    Write-Host "  [AVISO] O WinForge precisa de privilegios de Administrador!" -ForegroundColor Red
    Write-Host "  Solicitando permissoes de Administrador..." -ForegroundColor Yellow
    Start-Sleep -Seconds 1

    $psExe = (Get-Process -Id $PID).Path
    if (-not $psExe) { $psExe = "powershell.exe" }

    try {
        Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`"" -Verb RunAs -ErrorAction Stop
        Write-Host "  [OK] WinForge aberto em nova janela como Administrador!" -ForegroundColor Green
        return
    } catch {
        Write-Host "  [ERRO] Elevacao cancelada ou bloqueada pelo UAC: $($_.Exception.Message)" -ForegroundColor Red
        Read-Host "  Pressione ENTER para sair"
        return
    }
}

# Executa diretamente se ja for admin
& $ScriptPath
