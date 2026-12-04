<#
.SYNOPSIS
    WINFORGE - Script de automacao pos-formatacao para Windows 10/11
.DESCRIPTION
    Script interativo para instalacao resiliente de programas via Winget (com fallback),
    atualizacao de drivers, perfis predefinidos, tweaks de otimizacao, debloat inteligente,
    configuracao de DNS, limpeza pos-formatacao e desinstalador com limpeza segura.
.AUTHOR
    Glaycon Oliveira
.LINK
    https://glaycon.github.io
.VERSION
    2.2.7
#>
param(
    [switch]$TestMode
)

$Script:WinForgeVersion = "v2.2.7"
$Script:RepoOwner       = "Glaycon"
$Script:RepoName        = "WinForge"
$Script:RawBaseUrl      = "https://raw.githubusercontent.com/$($Script:RepoOwner)/$($Script:RepoName)/main"
$Script:SelfPath        = $PSCommandPath
$Script:LogDir          = Join-Path $env:TEMP "WinForge"
$Script:LogFile         = Join-Path $Script:LogDir "winforge.log"
$Script:PresetPath      = Join-Path $env:ProgramData "WinForge\preset.json"
$Script:WingetReady     = $false
$Script:WingetUpdated   = $false
$Script:RemoteChecked   = $false
$Script:UpdateAvailable = $null

# ============================================================
#  CONFIGURACAO INICIAL
# ============================================================

# Garante TLS 1.2+ para downloads em instalacoes limpas do Windows 10/11
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}

if (-not $TestMode) {
    # Garante que o script usa UTF-8 para exibir acentos corretamente
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $OutputEncoding = [System.Text.Encoding]::UTF8
    } catch { }

    # Forca o fundo do terminal para PRETO absoluto
    try {
        $Host.UI.RawUI.BackgroundColor = "Black"
        $Host.UI.RawUI.ForegroundColor = "White"
        [Console]::BackgroundColor = [System.ConsoleColor]::Black
        [Console]::ForegroundColor = [System.ConsoleColor]::White
        [Console]::Clear()
    } catch {
        Clear-Host
    }

    # Ajusta o tamanho da janela do console para exibir o menu sem rolagem nem quebras
    try {
        if ($Host.Name -eq "ConsoleHost") {
            $rawUI = $Host.UI.RawUI
            $rawUI.WindowTitle = "WINFORGE $Script:WinForgeVersion - Glaycon Oliveira"
            $buf = $rawUI.BufferSize
            if ($buf.Width -lt 100)  { $buf.Width = 100 }
            if ($buf.Height -lt 500) { $buf.Height = 500 }
            $rawUI.BufferSize = $buf

            $win = $rawUI.WindowSize
            if ($win.Width -lt 100) { $win.Width = 100 }
            if ($win.Height -lt 46) { $win.Height = 46 }
            $rawUI.WindowSize = $win
        }
    } catch { }

    try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force } catch { }
}

# ============================================================
#  VALIDACAO: ADMINISTRADOR
# ============================================================
function Test-Administrator {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal   = [Security.Principal.WindowsPrincipal]$currentUser
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not $TestMode -and -not (Test-Administrator)) {
    Write-Host ""
    Write-Host "  [AVISO] Este script precisa ser executado como Administrador!" -ForegroundColor Yellow
    Write-Host "  Solicitando elevacao via UAC..." -ForegroundColor Cyan

    $elevatePath = $null
    if ($Script:SelfPath -and (Test-Path $Script:SelfPath)) {
        $elevatePath = $Script:SelfPath
    } else {
        # Executado em memoria (irm | iex): salva copia em TEMP para poder elevar com -File
        try {
            if (-not (Test-Path $Script:LogDir)) { New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null }
            $tempScript = Join-Path $Script:LogDir "WinForge.ps1"
            Invoke-WebRequest -Uri "$($Script:RawBaseUrl)/WinForge.ps1?v=$(Get-Date -Format 'yyyyMMddHHmmss')" `
                -OutFile $tempScript -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
            $elevatePath = $tempScript
        } catch {
            Write-Host "  [ERRO] Nao foi possivel preparar a copia para elevacao: $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    if ($elevatePath) {
        $psExe = (Get-Process -Id $PID).Path
        if (-not $psExe) { $psExe = "powershell.exe" }
        try {
            Start-Process -FilePath $psExe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$elevatePath`"" -Verb RunAs -ErrorAction Stop
            Write-Host "  [OK] WinForge aberto em nova janela como Administrador!" -ForegroundColor Green
            if ($Script:SelfPath) { exit 0 } else { return }
        } catch {
            Write-Host "  [ERRO] Elevacao cancelada pelo usuario ou bloqueada pelo UAC." -ForegroundColor Red
        }
    } else {
        Write-Host "  Clique com o botao direito no PowerShell e escolha 'Executar como administrador'." -ForegroundColor Yellow
    }

    Write-Host ""
    Read-Host "  Pressione ENTER para sair"
    if ($Script:SelfPath) { exit 1 } else { return }
}

# ============================================================
#  LOGGING & UTILITARIOS DE SISTEMA
# ============================================================
function Write-WinForgeLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "OK", "WARN", "ERROR")]
        [string]$Level = "INFO"
    )
    try {
        if (-not (Test-Path $Script:LogDir)) {
            New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null
        }
        $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Add-Content -Path $Script:LogFile -Value "[$ts] [$Level] $Message" -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Test-WinForgeUpdate {
    if ($Script:RemoteChecked -or -not $Script:SelfPath) { return }
    $Script:RemoteChecked = $true
    try {
        $resp = Invoke-WebRequest -Uri "$($Script:RawBaseUrl)/WinForge.ps1?t=$(Get-Date -Format 'yyyyMMddHHmm')" `
            -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
        if ($resp.Content -match '\$Script:WinForgeVersion\s*=\s*"([^"]+)"') {
            $remoteVer = $matches[1].Trim()
            if ($remoteVer -ne $Script:WinForgeVersion) {
                $Script:UpdateAvailable = $remoteVer
            }
        }
    } catch { }
}

function Update-WinForgeSelf {
    Show-Section "ATUALIZAR WINFORGE"
    if (-not $Script:SelfPath -or -not (Test-Path $Script:SelfPath)) {
        Write-Host "  [INFO] Executando em memoria (irm/iex); ja utiliza a versao mais recente." -ForegroundColor Cyan
        return
    }
    Write-Host "  Baixando versao mais recente de $($Script:RawBaseUrl)/WinForge.ps1 ..." -ForegroundColor White
    try {
        $tmpFile = Join-Path $Script:LogDir "WinForge.new.ps1"
        if (-not (Test-Path $Script:LogDir)) { New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null }
        Invoke-WebRequest -Uri "$($Script:RawBaseUrl)/WinForge.ps1?v=$(Get-Date -Format 'yyyyMMddHHmmss')" `
            -OutFile $tmpFile -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        Copy-Item -Path $tmpFile -Destination $Script:SelfPath -Force
        Remove-Item -Path $tmpFile -Force -ErrorAction SilentlyContinue
        Write-Host "  [OK] WinForge atualizado! Reiniciando..." -ForegroundColor Green
        Start-Sleep -Seconds 1
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($Script:SelfPath)`"" -Verb RunAs
        exit 0
    } catch {
        Write-Host "  [ERRO] Falha ao atualizar WinForge: $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Invoke-RestorePointPrompt {
    param([string]$ActionLabel)
    Write-Host "  [SEGURANCA] Deseja criar um Ponto de Restauracao antes de $ActionLabel?" -ForegroundColor Yellow
    $ans = (Read-Host "  Criar Ponto de Restauracao? [S/N] (padrao: N)").Trim().ToUpper()
    if ($ans -ne "S") { return }

    Write-Host "  Criando ponto de restauracao do sistema..." -ForegroundColor Cyan
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description "WinForge - $ActionLabel" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
        Write-Host "  [OK] Ponto de restauracao criado com sucesso!" -ForegroundColor Green
        Write-WinForgeLog "Ponto de restauracao criado: $ActionLabel" "OK"
    } catch {
        Write-Host "  [AVISO] Nao foi possivel criar ponto de restauracao: $($_.Exception.Message)" -ForegroundColor DarkYellow
        Write-WinForgeLog "Falha ao criar ponto de restauracao ($ActionLabel): $($_.Exception.Message)" "WARN"
    }
    Write-Host ""
}

# ============================================================
#  FUNCOES DE INTERFACE
# ============================================================
function Show-Header {
    try {
        $Host.UI.RawUI.BackgroundColor = "Black"
        $Host.UI.RawUI.ForegroundColor = "White"
        [Console]::BackgroundColor = [System.ConsoleColor]::Black
        [Console]::ForegroundColor = [System.ConsoleColor]::White
        [Console]::Clear()
    } catch {
        Clear-Host
    }
    Write-Host ""
    Write-Host "  ======================================================================" -ForegroundColor Cyan
    Write-Host "                                 WINFORGE" -ForegroundColor Yellow
    Write-Host "                 Seu canivete suico para pos-formatacao!" -ForegroundColor DarkYellow
    Write-Host "                    https://glaycon.github.io" -ForegroundColor DarkCyan
    Write-Host "                              $Script:WinForgeVersion" -ForegroundColor DarkGray
    if ($Script:UpdateAvailable) {
        Write-Host "          [!] Nova versao disponivel: $($Script:UpdateAvailable) (digite U no menu)" -ForegroundColor Green
    }
    Write-Host "  ======================================================================" -ForegroundColor Cyan
}

function Show-Menu {
    Test-WinForgeUpdate
    Show-Header
    Write-Host ""
    Write-Host "    --- 1. PROGRAMAS & DRIVERS ---" -ForegroundColor Magenta
    Write-Host "    [1]  Todos os Programas (Apps, IA, Dev, Jogos, ArtCraft)" -ForegroundColor White
    Write-Host "    [2]  Atualizar Drivers pelo Windows Update" -ForegroundColor White
    Write-Host "    [3]  Instalar Driver Booster - 5FE72-E7316-160EB-F0A4D" -ForegroundColor White
    Write-Host "    [16] Fix Driver Booster" -ForegroundColor White
    Write-Host "    [15] Suite ArtCraft (17 Apps Open Source - storytold)" -ForegroundColor White
    Write-Host ""
    Write-Host "    --- 2. PERFIS PREDEFINIDOS ---" -ForegroundColor Magenta
    Write-Host "    [4]  Perfil Basico / Home" -ForegroundColor White
    Write-Host "    [5]  Perfil Gamer" -ForegroundColor White
    Write-Host "    [6]  Perfil Desenvolvedor / Tech" -ForegroundColor White
    Write-Host ""
    Write-Host "    --- 3. OTIMIZACAO & MANUTENCAO ---" -ForegroundColor Magenta
    Write-Host "    [7]  Tweaks de Otimizacao & Desempenho" -ForegroundColor White
    Write-Host "    [8]  Debloat (Remover Apps Nativos e Bloatware)" -ForegroundColor White
    Write-Host "    [9]  Otimizacao de Rede (Cloudflare, Google, AdGuard ou DHCP)" -ForegroundColor White
    Write-Host "    [10] Extras (Menu Classico Win11, Extensoes/Ocultos)" -ForegroundColor White
    Write-Host "    [11] Desinstalar Programas (busca + limpeza segura)" -ForegroundColor White
    Write-Host "    [12] Criar Atalho na Area de Trabalho (Fixar no PC)" -ForegroundColor White
    Write-Host "    [13] Atualizar Todos os Programas Instalados (Winget)" -ForegroundColor White
    Write-Host "    [14] Limpeza Pos-Formatacao (Temp, Update Cache, Lixeira)" -ForegroundColor White
    Write-Host ""
    Write-Host "  ----------------------------------------------------------------------" -ForegroundColor DarkGray
    if ($Script:UpdateAvailable) {
        Write-Host "    [U]  Atualizar WinForge para $($Script:UpdateAvailable)" -ForegroundColor Yellow
    }
    Write-Host "    [88] Visitar GitHub (https://glaycon.github.io)" -ForegroundColor Green
    Write-Host "    [0]  Sair" -ForegroundColor Red
    Write-Host "  ======================================================================" -ForegroundColor Cyan
    Write-Host ""
}

function Pause-AndReturn {
    Write-Host ""
    Write-Host "  Pressione qualquer tecla para voltar ao menu..." -ForegroundColor DarkGray
    $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
}

function Show-Section {
    param([string]$Title)
    Show-Header
    Write-Host ""
    Write-Host "  >> $Title" -ForegroundColor Cyan
    Write-Host "  ----------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host ""
}

# ============================================================
#  MOTOR PERMANENTE DE INSTALACAO (Winget + Auto-Cura + Fallback)
# ============================================================

function Get-WingetErrorMessage {
    param([int]$ExitCode)
    switch ($ExitCode) {
        0            { return "Instalado com sucesso" }
        -1978335189  { return "Ja instalado e atualizado" }
        3010         { return "Instalado (requer reinicializacao)" }
        1641         { return "Instalado (reinicializacao iniciada)" }
        -1978335212  { return "Pacote nao encontrado no repositorio Winget" }
        -1978335226  { return "Falha ao baixar ou hash invalido (link do fabricante)" }
        -1978335216  { return "Erro de rede ou servidor indisponivel" }
        -1978335205  { return "Instalador recusou modo silencioso ou falhou" }
        -1978335215  { return "Nenhum instalador compativel para esta arquitetura" }
        default      { return "Codigo de erro Winget: $ExitCode" }
    }
}

function Ensure-WingetReady {
    if ($Script:WingetReady) { return $true }

    $cmd = Get-Command winget -ErrorAction SilentlyContinue
    if ($cmd) {
        $Script:WingetReady = $true
        return $true
    }

    Write-Host "  [AVISO] Winget nao encontrado. Tentando instalar App Installer oficial..." -ForegroundColor Yellow
    Write-WinForgeLog "Winget ausente; tentando baixar via aka.ms/getwinget" "WARN"
    try {
        if (-not (Test-Path $Script:LogDir)) { New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null }
        $msixPath = Join-Path $Script:LogDir "Microsoft.DesktopAppInstaller.msixbundle"
        Invoke-WebRequest -Uri "https://aka.ms/getwinget" -OutFile $msixPath -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
        Add-AppxPackage -Path $msixPath -ErrorAction Stop
        Remove-Item $msixPath -Force -ErrorAction SilentlyContinue

        if (Get-Command winget -ErrorAction SilentlyContinue) {
            Write-Host "  [OK] Winget instalado com sucesso!" -ForegroundColor Green
            Write-WinForgeLog "Winget instalado com sucesso" "OK"
            $Script:WingetReady = $true
            return $true
        }
    } catch {
        Write-Host "  [ERRO] Falha ao instalar Winget automaticamente: $($_.Exception.Message)" -ForegroundColor Red
        Write-WinForgeLog "Falha ao instalar Winget: $($_.Exception.Message)" "ERROR"
    }
    return $false
}

function Invoke-WingetWithProgress {
    param(
        [string]$PackageId,
        [string]$PackageName,
        [string]$Source = "winget",
        [switch]$Force,
        [string[]]$SuppressProcesses = @()
    )

    $barLen  = 30
    $filled  = [char]0x2588
    $empty   = [char]0x2591
    $spinner = @([char]0x280B, [char]0x2819, [char]0x2839, [char]0x2838, [char]0x283C,
                 [char]0x2834, [char]0x2826, [char]0x2827, [char]0x2807, [char]0x280F)

    $phases = @(
        @{ Limit=15; Msg="Verificando pacote...  "; Speed=150 }
        @{ Limit=50; Msg="Baixando arquivo...    "; Speed=100 }
        @{ Limit=85; Msg="Instalando...          "; Speed=90  }
        @{ Limit=98; Msg="Finalizando...         "; Speed=180 }
    )

    if (-not (Test-Path $Script:LogDir)) { New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null }
    $outFile = Join-Path $Script:LogDir "wg_out_$([guid]::NewGuid().ToString('N').Substring(0,8)).txt"
    $errFile = Join-Path $Script:LogDir "wg_err_$([guid]::NewGuid().ToString('N').Substring(0,8)).txt"

    $argList = @(
        "install", "--id", $PackageId, "--exact",
        "--silent", "--accept-source-agreements", "--accept-package-agreements", "--disable-interactivity"
    )
    if ($Source) {
        $argList += @("--source", $Source)
    }
    if ($Force) {
        $argList += "--force"
    }

    try {
        $proc = Start-Process -FilePath "winget" -ArgumentList $argList `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile `
            -PassThru -WindowStyle Hidden -ErrorAction Stop
        # Em PowerShell 5.1, acessar .Handle garante que .ExitCode seja preenchido apos WaitForExit()
        $null = $proc.Handle
    } catch {
        return [PSCustomObject]@{ ExitCode = -1; Output = $_.Exception.Message }
    }

    $pct         = 0
    $spinIdx     = 0
    $phaseIdx    = 0
    $doneDetectedAt = $null

    try {
        while (-not $proc.HasExited) {
            if ($SuppressProcesses.Count -gt 0) {
                Get-Process -Name $SuppressProcesses -ErrorAction SilentlyContinue |
                    Stop-Process -Force -ErrorAction SilentlyContinue
            }

            $currentPhase = $phases[$phaseIdx]
            if ($pct -ge $currentPhase.Limit -and $phaseIdx -lt ($phases.Count - 1)) {
                $phaseIdx++
                $currentPhase = $phases[$phaseIdx]
            }

            $step = Get-Random -Minimum 1 -Maximum 4
            if ($pct -ge ($currentPhase.Limit - 5)) { $step = 1 }
            $pct = [math]::Min($pct + $step, $currentPhase.Limit)

            $filledCount = [math]::Round(($pct / 100) * $barLen)
            $emptyCount  = $barLen - $filledCount
            $barStr      = ([string]::new($filled, $filledCount)) + ([string]::new($empty, $emptyCount))
            $barColor    = if ($pct -lt 40) { 'Cyan' } elseif ($pct -lt 75) { 'Yellow' } else { 'Green' }
            $spin        = $spinner[$spinIdx % $spinner.Count]
            $pctLabel    = "$pct%".PadLeft(4)

            Write-Host "`r  $spin [" -NoNewline -ForegroundColor DarkGray
            Write-Host $barStr      -NoNewline -ForegroundColor $barColor
            Write-Host "] " -NoNewline -ForegroundColor DarkGray
            Write-Host $pctLabel    -NoNewline -ForegroundColor White
            Write-Host "  $($currentPhase.Msg)" -NoNewline -ForegroundColor DarkGray

            # Evita travamento em 98% caso um processo filho segure o descritor apos o Winget concluir
            if ($pct -ge 98 -and (Test-Path $outFile)) {
                $curOut = Get-Content $outFile -Raw -ErrorAction SilentlyContinue
                if ($curOut -match 'Instalado com|Successfully installed') {
                    if (-not $doneDetectedAt) { $doneDetectedAt = Get-Date }
                    elseif (((Get-Date) - $doneDetectedAt).TotalSeconds -ge 3) {
                        break
                    }
                }
            }

            Start-Sleep -Milliseconds $currentPhase.Speed
            $spinIdx++
        }

        if (-not $proc.HasExited) {
            $null = $proc.WaitForExit(2000)
        }
        $clearLine = " " * 84
        Write-Host "`r$clearLine`r" -NoNewline

        $combinedOut = ""
        if (Test-Path $outFile) { $combinedOut += (Get-Content $outFile -Raw -ErrorAction SilentlyContinue) }
        if (Test-Path $errFile) { $combinedOut += "`n" + (Get-Content $errFile -Raw -ErrorAction SilentlyContinue) }

        $exitCode = if ($proc.HasExited -and $null -ne $proc.ExitCode) {
            [int]$proc.ExitCode
        } elseif ($combinedOut -match 'Instalado com|Successfully installed') {
            0
        } else {
            -1
        }

        return [PSCustomObject]@{
            ExitCode = $exitCode
            Output   = $combinedOut.Trim()
        }
    } finally {
        Remove-Item $outFile, $errFile -Force -ErrorAction SilentlyContinue
    }
}

function Resolve-GitHubReleaseMsi {
    param(
        [string]$RepoSlug,
        [string]$AssetPrefix
    )
    $latestUrl = "https://github.com/$RepoSlug/releases/latest"
    $req = [System.Net.HttpWebRequest]::Create($latestUrl)
    $req.AllowAutoRedirect = $false
    $req.Timeout = 10000
    $req.UserAgent = "WinForge/$($Script:WinForgeVersion)"
    $resp = $req.GetResponse()
    $loc = $resp.Headers["Location"]
    $resp.Close()

    if ($loc -match '/tag/v?([^/]+)$') {
        $ver = $matches[1]
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "windows-arm64.msi" } else { "windows-x64.msi" }
        return "https://github.com/$RepoSlug/releases/download/v$ver/$AssetPrefix-$ver-$arch"
    }
    throw "Nao foi possivel resolver a versao mais recente de $RepoSlug"
}

function Install-FromDirectUrl {
    param(
        [string]$Url,
        [string]$PackageName,
        [string]$InstallerArgs = "",
        [string[]]$SuppressProcesses = @()
    )
    if (-not (Test-Path $Script:LogDir)) { New-Item -ItemType Directory -Path $Script:LogDir -Force | Out-Null }
    $ext = if ($Url -match '\.msi(\?|$)') { ".msi" } else { ".exe" }
    $dlPath = Join-Path $Script:LogDir "dl_$([guid]::NewGuid().ToString('N').Substring(0,8))$ext"
    try {
        $localAsset = $null
        if ($Script:SelfPath -and $Url -match '/assets/([^/?]+)$') {
            $candidate = Join-Path (Split-Path $Script:SelfPath -Parent) "assets\$($matches[1])"
            if (Test-Path $candidate) { $localAsset = $candidate }
        }
        if ($localAsset) {
            Write-Host "  [~] Usando instalador local ($($matches[1]))..." -ForegroundColor Cyan
            Copy-Item -Path $localAsset -Destination $dlPath -Force
        } else {
            Write-Host "  [~] Baixando instalador oficial..." -ForegroundColor Cyan
            Invoke-WebRequest -Uri $Url -OutFile $dlPath -UseBasicParsing -TimeoutSec 120 -ErrorAction Stop
        }
        Write-Host "  [~] Instalando $PackageName em modo silencioso..." -ForegroundColor Cyan
        if ($ext -eq ".msi") {
            $p = Start-Process msiexec.exe -ArgumentList "/i `"$dlPath`" /qn /norestart" -PassThru -WindowStyle Hidden -ErrorAction Stop
        } else {
            $p = Start-Process $dlPath -ArgumentList $InstallerArgs -PassThru -WindowStyle Hidden -ErrorAction Stop
        }
        $null = $p.Handle
        while (-not $p.HasExited) {
            if ($SuppressProcesses.Count -gt 0) {
                Get-Process -Name $SuppressProcesses -ErrorAction SilentlyContinue |
                    Stop-Process -Force -ErrorAction SilentlyContinue
            }
            Start-Sleep -Milliseconds 150
        }
        $code = if ($null -eq $p.ExitCode) { 0 } else { [int]$p.ExitCode }
        return $code
    } finally {
        Remove-Item $dlPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-PackageInstall {
    param(
        [string]$PackageId,
        [string]$PackageName,
        [string]$Source = "winget",
        [string]$FallbackMode = "None",
        [string]$FallbackTarget = "",
        [string]$FallbackArgs = "",
        [switch]$Force,
        [string[]]$SuppressProcesses = @()
    )

    $barLen  = 30
    $filled  = [char]0x2588
    $empty   = [char]0x2591
    $fullBar = [string]::new($filled, $barLen)
    $errBar  = [string]::new($empty, $barLen)

    Write-Host "  Programa : $PackageName" -ForegroundColor White
    Write-Host "  ID       : $PackageId ($Source)" -ForegroundColor DarkGray

    # Instalacao direta via GitHub Release (ex: ArtCraft Launcher)
    if ($Source -eq "github") {
        try {
            $prefix = if ($FallbackArgs) { $FallbackArgs } else { ($PackageId -split '/')[-1] }
            $msiUrl = Resolve-GitHubReleaseMsi -RepoSlug $PackageId -AssetPrefix $prefix
            $code = Install-FromDirectUrl -Url $msiUrl -PackageName $PackageName
            if ($code -in @(0, 3010, 1641)) {
                $msg = Get-WingetErrorMessage -ExitCode $code
                Write-Host "  " -NoNewline
                Write-Host ([char]0x2714) -NoNewline -ForegroundColor Green
                Write-Host " [$fullBar] 100%  $msg" -ForegroundColor Green
                Write-Host ""
                Write-WinForgeLog "Sucesso (GitHub MSI): $PackageName -> $msiUrl" "OK"
                return [PSCustomObject]@{ Name=$PackageName; Status="Success"; Message=$msg; FallbackTarget="" }
            }
            Write-WinForgeLog "Falha GitHub MSI ($PackageName): cod $code" "ERROR"
        } catch {
            Write-WinForgeLog "Falha GitHub MSI ($PackageName): $($_.Exception.Message)" "ERROR"
        }
        Write-Host "  " -NoNewline
        Write-Host ([char]0x2718) -NoNewline -ForegroundColor Red
        Write-Host " [$errBar]  Falha ao instalar via GitHub Releases." -ForegroundColor Red
        if ($FallbackTarget) { Write-Host "  [DICA] Link oficial alternativo: $FallbackTarget" -ForegroundColor DarkYellow }
        Write-Host ""
        return [PSCustomObject]@{ Name=$PackageName; Status="Failed"; Message="Falha no download GitHub"; FallbackTarget=$FallbackTarget }
    }

    # Instalacao direta de versao especifica hospedada no repositorio ou URL fixa (ex: AnyDesk 9.0.17)
    if ($Source -eq "direct") {
        try {
            $code = Install-FromDirectUrl -Url $PackageId -PackageName $PackageName -InstallerArgs $FallbackArgs
            if ($code -in @(0, 3010, 1641)) {
                $msg = Get-WingetErrorMessage -ExitCode $code
                Write-Host "  " -NoNewline
                Write-Host ([char]0x2714) -NoNewline -ForegroundColor Green
                Write-Host " [$fullBar] 100%  $msg" -ForegroundColor Green
                Write-Host ""
                Write-WinForgeLog "Sucesso (Direct): $PackageName -> $PackageId" "OK"
                return [PSCustomObject]@{ Name=$PackageName; Status="Success"; Message=$msg; FallbackTarget="" }
            }
            Write-WinForgeLog "Falha Direct ($PackageName): cod $code" "ERROR"
        } catch {
            Write-WinForgeLog "Falha Direct ($PackageName): $($_.Exception.Message)" "ERROR"
        }
        Write-Host "  " -NoNewline
        Write-Host ([char]0x2718) -NoNewline -ForegroundColor Red
        Write-Host " [$errBar]  Falha ao instalar versao especifica." -ForegroundColor Red
        if ($FallbackTarget) { Write-Host "  [DICA] Link oficial alternativo: $FallbackTarget" -ForegroundColor DarkYellow }
        Write-Host ""
        return [PSCustomObject]@{ Name=$PackageName; Status="Failed"; Message="Falha no instalador direto"; FallbackTarget=$FallbackTarget }
    }

    if (-not (Ensure-WingetReady)) {
        Write-Host "  [ERRO] Winget indisponivel no sistema." -ForegroundColor Red
        return [PSCustomObject]@{ Name=$PackageName; Status="Failed"; Message="Winget indisponivel"; FallbackTarget=$FallbackTarget }
    }

    # Tentativa 1 via Winget
    $res = Invoke-WingetWithProgress -PackageId $PackageId -PackageName $PackageName -Source $Source -Force:$Force -SuppressProcesses $SuppressProcesses
    $successCodes = @(0, -1978335189, 3010, 1641)

    # Auto-cura: se falhou e ainda nao atualizamos as fontes do Winget nesta sessao, atualiza e tenta novamente
    if (($successCodes -notcontains $res.ExitCode) -and (-not $Script:WingetUpdated)) {
        Write-Host "  [~] Atualizando catalogo do Winget e tentando novamente..." -ForegroundColor DarkYellow
        Write-WinForgeLog "Executando winget source update apos falha de $PackageId (cod $($res.ExitCode))" "WARN"
        $null = Start-Process winget -ArgumentList "source update --disable-interactivity" -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue
        $Script:WingetUpdated = $true
        $res = Invoke-WingetWithProgress -PackageId $PackageId -PackageName $PackageName -Source $Source -Force:$Force -SuppressProcesses $SuppressProcesses
    }

    if ($successCodes -contains $res.ExitCode) {
        $msg = Get-WingetErrorMessage -ExitCode $res.ExitCode
        Write-Host "  " -NoNewline
        Write-Host ([char]0x2714) -NoNewline -ForegroundColor Green
        Write-Host " [" -NoNewline -ForegroundColor DarkGray
        Write-Host $fullBar -NoNewline -ForegroundColor Green
        Write-Host "] 100%  $msg" -ForegroundColor Green
        Write-Host ""
        Write-WinForgeLog "Sucesso: $PackageName ($PackageId) -> $msg" "OK"

        $status = if ($res.ExitCode -eq -1978335189) { "AlreadyInstalled" } elseif ($res.ExitCode -in @(3010, 1641)) { "RebootRequired" } else { "Success" }
        return [PSCustomObject]@{ Name=$PackageName; Status=$status; Message=$msg; FallbackTarget="" }
    }

    # Tentativa de Fallback (DirectUrl / Choco)
    if ($FallbackMode -eq "DirectUrl" -and $FallbackTarget) {
        Write-Host "  [~] Winget falhou ($($res.ExitCode)). Tentando fallback oficial direto..." -ForegroundColor Yellow
        try {
            $code = Install-FromDirectUrl -Url $FallbackTarget -PackageName $PackageName -InstallerArgs $FallbackArgs -SuppressProcesses $SuppressProcesses
            if ($code -in @(0, 3010, 1641)) {
                Write-Host "  " -NoNewline
                Write-Host ([char]0x2714) -NoNewline -ForegroundColor Green
                Write-Host " [$fullBar] 100%  Instalado via fallback oficial!" -ForegroundColor Green
                Write-Host ""
                Write-WinForgeLog "Sucesso via fallback DirectUrl: $PackageName" "OK"
                return [PSCustomObject]@{ Name=$PackageName; Status="Success"; Message="Instalado via fallback"; FallbackTarget="" }
            }
        } catch {
            Write-WinForgeLog "Fallback DirectUrl falhou para $PackageName : $($_.Exception.Message)" "ERROR"
        }
    }
    elseif (Get-Command choco -ErrorAction SilentlyContinue) {
        if ($FallbackMode -eq "Choco" -and $FallbackTarget) {
            Write-Host "  [~] Tentando instalar via Chocolatey..." -ForegroundColor Yellow
            $p = Start-Process choco -ArgumentList "install $FallbackTarget -y --no-progress" -Wait -PassThru -WindowStyle Hidden -ErrorAction SilentlyContinue
            if ($p -and $p.ExitCode -eq 0) {
                Write-Host "  " -NoNewline
                Write-Host ([char]0x2714) -NoNewline -ForegroundColor Green
                Write-Host " [$fullBar] 100%  Instalado via Chocolatey!" -ForegroundColor Green
                Write-Host ""
                return [PSCustomObject]@{ Name=$PackageName; Status="Success"; Message="Instalado via Chocolatey"; FallbackTarget="" }
            }
        }
    }

    $reason = Get-WingetErrorMessage -ExitCode $res.ExitCode
    Write-Host "  " -NoNewline
    Write-Host ([char]0x2718) -NoNewline -ForegroundColor Red
    Write-Host " [" -NoNewline -ForegroundColor DarkGray
    Write-Host $errBar -NoNewline -ForegroundColor Red
    Write-Host "]  Falha! $reason" -ForegroundColor Red
    if ($FallbackTarget) {
        Write-Host "  [DICA] Link oficial alternativo: $FallbackTarget" -ForegroundColor DarkYellow
    }
    Write-Host ""
    Write-WinForgeLog "Falha: $PackageName ($PackageId) | Cod: $($res.ExitCode) | $reason | Out: $($res.Output)" "ERROR"

    return [PSCustomObject]@{
        Name           = $PackageName
        Status         = "Failed"
        Message        = $reason
        FallbackTarget = $FallbackTarget
    }
}

# ============================================================
#  CATALOGO DE PROGRAMAS ESSENCIAIS (embutido + remoto opcional)
# ============================================================
function Get-DefaultProgramCatalog {
    $anyDeskDir = if (${env:ProgramFiles(x86)}) { "${env:ProgramFiles(x86)}\AnyDesk" } else { "$env:ProgramFiles\AnyDesk" }
    return @(
        # --- NAVEGADORES ---
        [PSCustomObject]@{ Id=1;  Category="NAVEGADORES";                    Name="Google Chrome";           WingetId="Google.Chrome";                   Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.google.com/chrome/";          MatchPattern="Google Chrome" }
        [PSCustomObject]@{ Id=2;  Category="NAVEGADORES";                    Name="Mozilla Firefox";         WingetId="Mozilla.Firefox";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.mozilla.org/firefox/new/";    MatchPattern="Mozilla Firefox" }
        [PSCustomObject]@{ Id=3;  Category="NAVEGADORES";                    Name="Brave Browser";           WingetId="Brave.Brave";                     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://brave.com/download/";             MatchPattern="Brave" }
        [PSCustomObject]@{ Id=4;  Category="NAVEGADORES";                    Name="Opera GX";                WingetId="Opera.OperaGX";                   Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.opera.com/gx";                MatchPattern="Opera GX" }

        # --- DOCUMENTOS & PDF ---
        [PSCustomObject]@{ Id=5;  Category="DOCUMENTOS & PDF";               Name="Foxit PDF Reader";        WingetId="Foxit.FoxitReader";               Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.foxit.com/downloads/";        MatchPattern="Foxit PDF Reader" }
        [PSCustomObject]@{ Id=6;  Category="DOCUMENTOS & PDF";               Name="Adobe Acrobat Reader";    WingetId="Adobe.Acrobat.Reader.64-bit";     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://get.adobe.com/reader/";           MatchPattern="Adobe Acrobat" }
        [PSCustomObject]@{ Id=7;  Category="DOCUMENTOS & PDF";               Name="Sumatra PDF (Leve)";      WingetId="SumatraPDF.SumatraPDF";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.sumatrapdfreader.org/download-free-pdf-viewer"; MatchPattern="SumatraPDF" }
        [PSCustomObject]@{ Id=8;  Category="DOCUMENTOS & PDF";               Name="LibreOffice";             WingetId="TheDocumentFoundation.LibreOffice"; Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://www.libreoffice.org/download/";  MatchPattern="LibreOffice" }

        # --- COMPACTADORES & TEXTO ---
        [PSCustomObject]@{ Id=9;  Category="COMPACTADORES & TEXTO";          Name="7-Zip";                   WingetId="7zip.7zip";                       Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.7-zip.org/download.html";     MatchPattern="7-Zip" }
        [PSCustomObject]@{ Id=10; Category="COMPACTADORES & TEXTO";          Name="WinRAR";                  WingetId="RARLab.WinRAR";                   Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.win-rar.com/download.html";   MatchPattern="WinRAR" }
        [PSCustomObject]@{ Id=11; Category="COMPACTADORES & TEXTO";          Name="PeaZip";                  WingetId="Giorgiotani.Peazip";              Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://peazip.github.io/";               MatchPattern="PeaZip" }
        [PSCustomObject]@{ Id=12; Category="COMPACTADORES & TEXTO";          Name="Notepad++";               WingetId="Notepad++.Notepad++";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://notepad-plus-plus.org/downloads/"; MatchPattern="Notepad\+\+" }

        # --- MIDIA & AUDIO ---
        [PSCustomObject]@{ Id=13; Category="MIDIA & AUDIO";                  Name="VLC Media Player";        WingetId="VideoLAN.VLC";                    Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.videolan.org/vlc/";           MatchPattern="VLC media player" }
        [PSCustomObject]@{ Id=14; Category="MIDIA & AUDIO";                  Name="MPC-HC (K-Lite)";         WingetId="clsid2.mpc-hc";                   Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/clsid2/mpc-hc/releases"; MatchPattern="MPC-HC" }
        [PSCustomObject]@{ Id=15; Category="MIDIA & AUDIO";                  Name="Spotify";                 WingetId="Spotify.Spotify";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.spotify.com/download/windows/"; MatchPattern="Spotify" }
        [PSCustomObject]@{ Id=16; Category="MIDIA & AUDIO";                  Name="OBS Studio (Gravacao)";   WingetId="OBSProject.OBSStudio";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://obsproject.com/download";         MatchPattern="OBS Studio" }

        # --- COMUNICACAO & SUPORTE REMOTO ---
        [PSCustomObject]@{ Id=17; Category="COMUNICACAO & SUPORTE REMOTO";   Name="WhatsApp";                WingetId="9NKSQGP7F2NH";                    Source="msstore"; FallbackMode="WebPage"; FallbackTarget="https://www.whatsapp.com/download";       MatchPattern="WhatsApp" }
        [PSCustomObject]@{ Id=18; Category="COMUNICACAO & SUPORTE REMOTO";   Name="Telegram";                WingetId="Telegram.TelegramDesktop";        Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://desktop.telegram.org/";           MatchPattern="Telegram Desktop" }
        [PSCustomObject]@{ Id=19; Category="COMUNICACAO & SUPORTE REMOTO";   Name="Discord";                 WingetId="Discord.Discord";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://discord.com/download";            MatchPattern="Discord" }
        [PSCustomObject]@{ Id=20; Category="COMUNICACAO & SUPORTE REMOTO";   Name="Zoom";                    WingetId="Zoom.Zoom";                       Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://zoom.us/download";                MatchPattern="Zoom" }
        [PSCustomObject]@{ Id=21; Category="COMUNICACAO & SUPORTE REMOTO";   Name="Microsoft Teams";         WingetId="Microsoft.Teams";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.microsoft.com/microsoft-teams/download-app"; MatchPattern="Microsoft Teams" }
        [PSCustomObject]@{ Id=22; Category="COMUNICACAO & SUPORTE REMOTO";   Name="AnyDesk (v5.4.2)";        WingetId="$($Script:RawBaseUrl)/assets/AnyDesk-5.4.2.exe"; Source="direct"; FallbackMode="WebPage"; FallbackTarget="https://anydesk.com/pt/downloads/windows"; FallbackArgs="--install `"$anyDeskDir`" --silent --start-with-win --create-desktop-icon --create-shortcuts"; MatchPattern="AnyDesk" }
        [PSCustomObject]@{ Id=23; Category="COMUNICACAO & SUPORTE REMOTO";   Name="TeamViewer";              WingetId="TeamViewer.TeamViewer";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.teamviewer.com/download/windows/"; MatchPattern="TeamViewer" }

        # --- JOGOS & LAUNCHERS ---
        [PSCustomObject]@{ Id=24; Category="JOGOS & LAUNCHERS";              Name="Steam";                   WingetId="Valve.Steam";                     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://store.steampowered.com/about/";   MatchPattern="^Steam$" }
        [PSCustomObject]@{ Id=25; Category="JOGOS & LAUNCHERS";              Name="Epic Games Launcher";     WingetId="EpicGames.EpicGamesLauncher";     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://store.epicgames.com/download";    MatchPattern="Epic Games Launcher" }
        [PSCustomObject]@{ Id=26; Category="JOGOS & LAUNCHERS";              Name="Xbox App (PC)";           WingetId="9MV0B5HZVK9Z";                    Source="msstore"; FallbackMode="WebPage"; FallbackTarget="https://www.xbox.com/apps/xbox-app-for-pc"; MatchPattern="^Xbox$" }
        [PSCustomObject]@{ Id=27; Category="JOGOS & LAUNCHERS";              Name="EA App";                  WingetId="ElectronicArts.EADesktop";        Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.ea.com/ea-app";               MatchPattern="EA app" }
        [PSCustomObject]@{ Id=28; Category="JOGOS & LAUNCHERS";              Name="Roblox";                  WingetId="Roblox.Roblox";                   Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.roblox.com/download";         MatchPattern="Roblox Player" }

        # --- DIAGNOSTICO & MANUTENCAO ---
        [PSCustomObject]@{ Id=29; Category="DIAGNOSTICO & MANUTENCAO";       Name="Everything (Busca)";      WingetId="voidtools.Everything";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.voidtools.com/downloads/";    MatchPattern="Everything" }
        [PSCustomObject]@{ Id=30; Category="DIAGNOSTICO & MANUTENCAO";       Name="PowerToys";               WingetId="Microsoft.PowerToys";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/microsoft/PowerToys/releases"; MatchPattern="PowerToys" }
        [PSCustomObject]@{ Id=31; Category="DIAGNOSTICO & MANUTENCAO";       Name="CPU-Z";                   WingetId="CPUID.CPU-Z";                     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.cpuid.com/softwares/cpu-z.html"; MatchPattern="CPU-Z" }
        [PSCustomObject]@{ Id=32; Category="DIAGNOSTICO & MANUTENCAO";       Name="GPU-Z";                   WingetId="TechPowerUp.GPU-Z";               Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.techpowerup.com/download/techpowerup-gpu-z/"; MatchPattern="GPU-Z" }
        [PSCustomObject]@{ Id=33; Category="DIAGNOSTICO & MANUTENCAO";       Name="CrystalDiskInfo (SSD)";   WingetId="CrystalDewWorld.CrystalDiskInfo"; Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://crystalmark.info/en/software/crystaldiskinfo/"; MatchPattern="CrystalDiskInfo" }
        [PSCustomObject]@{ Id=34; Category="DIAGNOSTICO & MANUTENCAO";       Name="TreeSize Free (Espaco)";  WingetId="JAMSoftware.TreeSize.Free";       Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.jam-software.com/treesize_free"; MatchPattern="TreeSize Free" }
        [PSCustomObject]@{ Id=35; Category="DIAGNOSTICO & MANUTENCAO";       Name="Revo Uninstaller";        WingetId="RevoUninstaller.RevoUninstaller"; Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.revouninstaller.com/revo-uninstaller-free-download/"; MatchPattern="Revo Uninstaller" }
        [PSCustomObject]@{ Id=36; Category="DIAGNOSTICO & MANUTENCAO";       Name="HWMonitor (Temps)";       WingetId="CPUID.HWMonitor";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.cpuid.com/softwares/hwmonitor.html"; MatchPattern="HWMonitor" }
        [PSCustomObject]@{ Id=37; Category="DIAGNOSTICO & MANUTENCAO";       Name="MSI Afterburner";         WingetId="Guru3D.Afterburner";              Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.msi.com/Landing/afterburner/graphics-cards"; MatchPattern="MSI Afterburner" }

        # --- DESIGN & CRIACAO (SUITE ARTCRAFT) ---
        [PSCustomObject]@{ Id=38; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="ArtCraft Launcher (Suite)"; WingetId="storytold/craft-launcher";    Source="github";  FallbackMode="GitHubReleaseMsi"; FallbackArgs="artcraft-launcher"; FallbackTarget="https://github.com/storytold/craft-launcher/releases"; MatchPattern="ArtCraft Launcher" }
        [PSCustomObject]@{ Id=39; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="PhotoCraft (Fotos)";      WingetId="ArtCraft.PhotoCraft";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/photocraft/releases"; MatchPattern="PhotoCraft" }
        [PSCustomObject]@{ Id=40; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="VectorCraft (Vetor)";     WingetId="ArtCraft.VectorCraft";          Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/vectorcraft/releases"; MatchPattern="VectorCraft" }
        [PSCustomObject]@{ Id=41; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="FilmCraft (Video)";       WingetId="ArtCraft.FilmCraft";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/filmcraft/releases"; MatchPattern="FilmCraft" }
        [PSCustomObject]@{ Id=42; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="PdfCraft (PDF)";          WingetId="ArtCraft.PdfCraft";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/pdfcraft/releases"; MatchPattern="PdfCraft" }
        [PSCustomObject]@{ Id=43; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="WordCraft (Texto)";       WingetId="ArtCraft.WordCraft";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/wordcraft/releases"; MatchPattern="WordCraft" }
        [PSCustomObject]@{ Id=44; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="GridCraft (Planilhas)";   WingetId="ArtCraft.GridCraft";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/gridcraft/releases"; MatchPattern="GridCraft" }
        [PSCustomObject]@{ Id=45; Category="DESIGN & CRIACAO (ARTCRAFT)";    Name="CadCraft (CAD)";          WingetId="ArtCraft.CadCraft";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/cadcraft/releases"; MatchPattern="CadCraft" }

        # --- IA & ASSISTENTES ---
        [PSCustomObject]@{ Id=46; Category="IA & ASSISTENTES";               Name="Antigravity (Agente IA)"; WingetId="Google.Antigravity";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://antigravity.google/";               MatchPattern="Antigravity"; Description="IDE e agente de IA do Google para codar e automatizar" }
        [PSCustomObject]@{ Id=47; Category="IA & ASSISTENTES";               Name="Claude (IA Anthropic)";   WingetId="Anthropic.Claude";               Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://claude.ai/download";                MatchPattern="Claude";      Description="App desktop oficial da IA Claude" }
        [PSCustomObject]@{ Id=48; Category="IA & ASSISTENTES";               Name="ChatGPT (IA OpenAI)";     WingetId="OpenAI.ChatGPT";                 Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://openai.com/chatgpt/download/";      MatchPattern="ChatGPT";     Description="App desktop oficial do ChatGPT" }
        [PSCustomObject]@{ Id=49; Category="IA & ASSISTENTES";               Name="Ollama (IA Local)";       WingetId="Ollama.Ollama";                  Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://ollama.com/download";               MatchPattern="Ollama";      Description="Roda modelos de IA offline direto no seu PC" }

        # --- DESENVOLVIMENTO & IDES ---
        [PSCustomObject]@{ Id=50; Category="DESENVOLVIMENTO & IDES";         Name="VS Code (Editor)";        WingetId="Microsoft.VisualStudioCode";     Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://code.visualstudio.com/";            MatchPattern="Visual Studio Code"; Description="Editor de codigo leve da Microsoft" }
        [PSCustomObject]@{ Id=51; Category="DESENVOLVIMENTO & IDES";         Name="Cursor (IDE com IA)";     WingetId="Anysphere.Cursor";               Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.cursor.com/";                 MatchPattern="Cursor";      Description="Editor baseado no VS Code com IA integrada" }
        [PSCustomObject]@{ Id=52; Category="DESENVOLVIMENTO & IDES";         Name="Visual Studio 2026 Comm."; WingetId="Microsoft.VisualStudio.Community"; Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://visualstudio.microsoft.com/";      MatchPattern="Visual Studio Community 2026|Visual Studio 2026"; Description="IDE completa da Microsoft (versao 2026)" }
        [PSCustomObject]@{ Id=53; Category="DESENVOLVIMENTO & IDES";         Name="Visual Studio 2022 Comm."; WingetId="Microsoft.VisualStudio.2022.Community"; Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://visualstudio.microsoft.com/"; MatchPattern="Visual Studio Community 2022|Visual Studio 2022"; Description="IDE completa da Microsoft (versao 2022)" }
        [PSCustomObject]@{ Id=54; Category="DESENVOLVIMENTO & IDES";         Name="Android Studio (Apps)";   WingetId="Google.AndroidStudio";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://developer.android.com/studio";      MatchPattern="Android Studio"; Description="IDE oficial do Google para criar apps Android" }
        [PSCustomObject]@{ Id=55; Category="DESENVOLVIMENTO & IDES";         Name="Git (Controle Versao)";   WingetId="Git.Git";                        Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://git-scm.com/downloads";             MatchPattern="^Git";        Description="Sistema de controle de versoes" }
        [PSCustomObject]@{ Id=56; Category="DESENVOLVIMENTO & IDES";         Name="Python 3.12";             WingetId="Python.Python.3.12";             Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.python.org/downloads/";         MatchPattern="Python 3\.12"; Description="Interpretador da linguagem Python" }
        [PSCustomObject]@{ Id=57; Category="DESENVOLVIMENTO & IDES";         Name="Node.js LTS";             WingetId="OpenJS.NodeJS.LTS";              Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://nodejs.org/";                       MatchPattern="Node\.js";     Description="Ambiente JavaScript no servidor" }
        [PSCustomObject]@{ Id=58; Category="DESENVOLVIMENTO & IDES";         Name="Docker Desktop";          WingetId="Docker.DockerDesktop";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.docker.com/products/docker-desktop/"; MatchPattern="Docker Desktop"; Description="Gerenciador de containers" }

        # --- PRODUTIVIDADE, PRINTS & DESIGN ---
        [PSCustomObject]@{ Id=59; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Canva (Design Online)";   WingetId="Canva.Canva";                    Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.canva.com/download/windows/";   MatchPattern="Canva";       Description="Criacao de artes, posts e apresentacoes" }
        [PSCustomObject]@{ Id=60; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Figma (UI Design)";       WingetId="Figma.Figma";                    Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.figma.com/downloads/";          MatchPattern="Figma";       Description="Design de interfaces e prototipos" }
        [PSCustomObject]@{ Id=61; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Lightshot (Print Folha)"; WingetId="Skillbrains.Lightshot";          Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://app.prntscr.com/";                  MatchPattern="Lightshot";   Description="Print rapido leve com icone da folhinha/pena" }
        [PSCustomObject]@{ Id=62; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="ShareX (Print e Video)";  WingetId="ShareX.ShareX";                  Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://getsharex.com/";                    MatchPattern="ShareX";      Description="Captura de tela avancada, GIF e gravacao" }
        [PSCustomObject]@{ Id=63; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Notion (Notas/Projetos)"; WingetId="Notion.Notion";                  Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.notion.so/desktop";             MatchPattern="Notion";      Description="Organizacao de notas, tarefas e projetos" }
        [PSCustomObject]@{ Id=64; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Obsidian (Notas Locais)"; WingetId="Obsidian.Obsidian";              Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://obsidian.md/download";              MatchPattern="Obsidian";    Description="Bloco de notas avancado em Markdown offline" }
        [PSCustomObject]@{ Id=65; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="Bitwarden (Senhas)";      WingetId="Bitwarden.Bitwarden";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://bitwarden.com/download/";           MatchPattern="Bitwarden";   Description="Cofre seguro e gratuito de senhas" }
        [PSCustomObject]@{ Id=66; Category="PRODUTIVIDADE, PRINTS & DESIGN"; Name="LocalSend (Enviar Wi-Fi)"; WingetId="LocalSend.LocalSend";           Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://localsend.org/download";            MatchPattern="LocalSend";   Description="Envia arquivos entre PC e celular pelo Wi-Fi" }

        # --- STREAMING, VIDEO & TORRENT ---
        [PSCustomObject]@{ Id=67; Category="STREAMING, VIDEO & TORRENT";     Name="IPTVnator (Player IPTV)"; WingetId="4gray.iptvnator";                Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://github.com/4gray/iptvnator/releases"; MatchPattern="IPTVnator";   Description="Reprodutor de listas M3U/IPTV gratuito" }
        [PSCustomObject]@{ Id=68; Category="STREAMING, VIDEO & TORRENT";     Name="Stremio (Filmes/Series)"; WingetId="Stremio.Stremio";                Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.stremio.com/downloads";         MatchPattern="Stremio";     Description="Central de streaming e catalogo com addons" }
        [PSCustomObject]@{ Id=69; Category="STREAMING, VIDEO & TORRENT";     Name="Audacity (Editor Audio)"; WingetId="Audacity.Audacity";              Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.audacityteam.org/download/";    MatchPattern="Audacity";    Description="Gravador e editor gratuito de audio" }
        [PSCustomObject]@{ Id=70; Category="STREAMING, VIDEO & TORRENT";     Name="HandBrake (Conv. Video)"; WingetId="HandBrake.HandBrake";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://handbrake.fr/downloads.php";        MatchPattern="HandBrake";   Description="Conversor e compressor de videos MP4/MKV" }
        [PSCustomObject]@{ Id=71; Category="STREAMING, VIDEO & TORRENT";     Name="qBittorrent (Torrents)";  WingetId="qBittorrent.qBittorrent";        Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.qbittorrent.org/download";      MatchPattern="qBittorrent"; Description="Cliente torrent limpo, leve e sem anuncios" }

        # --- SISTEMA & MANUTENCAO EXTRA ---
        [PSCustomObject]@{ Id=72; Category="SISTEMA & MANUTENCAO EXTRA";     Name="Rufus (Pendrive Boot)";   WingetId="Rufus.Rufus";                    Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://rufus.ie/pt_BR/";                   MatchPattern="Rufus";       Description="Cria pendrives bootaveis de Windows/Linux" }
        [PSCustomObject]@{ Id=73; Category="SISTEMA & MANUTENCAO EXTRA";     Name="WizTree (Analisa Disco)"; WingetId="AntibodySoftware.WizTree";       Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://diskanalyzer.com/download";         MatchPattern="WizTree";     Description="Mostra o que ocupa espaco no HD/SSD em segundos" }
        [PSCustomObject]@{ Id=74; Category="SISTEMA & MANUTENCAO EXTRA";     Name="BleachBit (Limpeza PC)";  WingetId="BleachBit.BleachBit";            Source="winget";  FallbackMode="WebPage"; FallbackTarget="https://www.bleachbit.org/download";        MatchPattern="BleachBit";   Description="Limpeza profunda de cache e temporarios" }
    )
}

function Get-ArtCraftCatalog {
    return @(
        # --- LAUNCHER & ENGINE ---
        [PSCustomObject]@{ Id=1;  Category="LAUNCHER & ENGINE";              Name="ArtCraft Launcher";       WingetId="storytold/craft-launcher";      Source="github"; FallbackMode="GitHubReleaseMsi"; FallbackArgs="artcraft-launcher"; FallbackTarget="https://github.com/storytold/craft-launcher/releases"; MatchPattern="ArtCraft Launcher" }
        [PSCustomObject]@{ Id=2;  Category="LAUNCHER & ENGINE";              Name="ArtCraft (Engine)";       WingetId="ArtCraft.ArtCraft";             Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/artcraft/releases"; MatchPattern="^ArtCraft$" }
        [PSCustomObject]@{ Id=3;  Category="LAUNCHER & ENGINE";              Name="Craft Anything";          WingetId="ArtCraft.CraftAnything";        Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/craft-anything/releases"; MatchPattern="Craft Anything" }

        # --- IMAGEM, DESIGN & 3D ---
        [PSCustomObject]@{ Id=4;  Category="IMAGEM, DESIGN & 3D";            Name="PhotoCraft (Fotos)";      WingetId="ArtCraft.PhotoCraft";           Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/photocraft/releases"; MatchPattern="PhotoCraft" }
        [PSCustomObject]@{ Id=5;  Category="IMAGEM, DESIGN & 3D";            Name="LightCraft (RAW/Foto)";   WingetId="ArtCraft.LightCraft";           Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/lightcraft/releases"; MatchPattern="LightCraft" }
        [PSCustomObject]@{ Id=6;  Category="IMAGEM, DESIGN & 3D";            Name="VectorCraft (Vetor)";     WingetId="ArtCraft.VectorCraft";          Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/vectorcraft/releases"; MatchPattern="VectorCraft" }
        [PSCustomObject]@{ Id=7;  Category="IMAGEM, DESIGN & 3D";            Name="DesignCraft (Layout)";    WingetId="ArtCraft.DesignCraft";          Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/designcraft/releases"; MatchPattern="DesignCraft" }
        [PSCustomObject]@{ Id=8;  Category="IMAGEM, DESIGN & 3D";            Name="CadCraft (CAD 2D/3D)";    WingetId="ArtCraft.CadCraft";             Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/cadcraft/releases"; MatchPattern="CadCraft" }
        [PSCustomObject]@{ Id=9;  Category="IMAGEM, DESIGN & 3D";            Name="MaterialCraft (Nodes)";   WingetId="ArtCraft.MaterialCraft";        Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/materialcraft/releases"; MatchPattern="MaterialCraft" }
        [PSCustomObject]@{ Id=10; Category="IMAGEM, DESIGN & 3D";            Name="TextureCraft (3D Paint)"; WingetId="ArtCraft.TextureCraft";         Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/texturecraft/releases"; MatchPattern="TextureCraft" }

        # --- VIDEO & AUDIO ---
        [PSCustomObject]@{ Id=11; Category="VIDEO & AUDIO";                  Name="FilmCraft (Video)";       WingetId="ArtCraft.FilmCraft";            Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/filmcraft/releases"; MatchPattern="FilmCraft" }
        [PSCustomObject]@{ Id=12; Category="VIDEO & AUDIO";                  Name="EffectCraft (Motion)";    WingetId="ArtCraft.EffectCraft";          Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/effectcraft/releases"; MatchPattern="EffectCraft" }
        [PSCustomObject]@{ Id=13; Category="VIDEO & AUDIO";                  Name="SoundCraft (DAW/Audio)";  WingetId="ArtCraft.SoundCraft";           Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/soundcraft/releases"; MatchPattern="SoundCraft" }

        # --- ESCRITORIO & PDF ---
        [PSCustomObject]@{ Id=14; Category="ESCRITORIO & PDF";               Name="PdfCraft (PDF)";          WingetId="ArtCraft.PdfCraft";             Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/pdfcraft/releases"; MatchPattern="PdfCraft" }
        [PSCustomObject]@{ Id=15; Category="ESCRITORIO & PDF";               Name="WordCraft (Texto)";       WingetId="ArtCraft.WordCraft";            Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/wordcraft/releases"; MatchPattern="WordCraft" }
        [PSCustomObject]@{ Id=16; Category="ESCRITORIO & PDF";               Name="GridCraft (Planilhas)";   WingetId="ArtCraft.GridCraft";            Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/gridcraft/releases"; MatchPattern="GridCraft" }
        [PSCustomObject]@{ Id=17; Category="ESCRITORIO & PDF";               Name="DeckCraft (Slides)";      WingetId="ArtCraft.DeckCraft";            Source="winget"; FallbackMode="WebPage"; FallbackTarget="https://github.com/storytold/deckcraft/releases"; MatchPattern="DeckCraft" }
    )
}

function Load-ProgramCatalog {
    $embedded = Get-DefaultProgramCatalog
    $localVer = [version]($Script:WinForgeVersion.TrimStart('v'))
    # So sobrescreve o catalogo embutido se o catalog.json remoto tiver versao estritamente mais nova
    try {
        $resp = Invoke-WebRequest -Uri "$($Script:RawBaseUrl)/catalog.json?t=$(Get-Date -Format 'yyyyMMddHHmm')" `
            -UseBasicParsing -TimeoutSec 3 -ErrorAction Stop
        $parsed = $resp.Content.TrimStart([char]0xFEFF) | ConvertFrom-Json
        if ($parsed -and $parsed.Version -and $parsed.Items) {
            $remoteVer = [version](([string]$parsed.Version).TrimStart('v'))
            if ($remoteVer -gt $localVer -and $parsed.Items.Count -ge 10) {
                return @($parsed.Items)
            }
        }
    } catch { }
    return $embedded
}

$Script:ProgramCatalog = Get-DefaultProgramCatalog

# ============================================================
#  AUXILIARES DO MENU DE PROGRAMAS (Selecao multipla + Instalados)
# ============================================================
function ConvertFrom-SelectionInput {
    param(
        [string]$InputText,
        [int[]]$ValidIds
    )
    $result = New-Object 'System.Collections.Generic.List[int]'
    if ([string]::IsNullOrWhiteSpace($InputText)) { return @() }

    $validSet = [System.Collections.Generic.HashSet[int]]::new($ValidIds)
    $tokens = $InputText.Trim() -split '[,\s;]+'

    foreach ($tok in $tokens) {
        if ([string]::IsNullOrWhiteSpace($tok)) { continue }
        if ($tok -match '^(\d+)-(\d+)$') {
            $start = [int]$matches[1]
            $end   = [int]$matches[2]
            if ($start -gt $end) { $tmp = $start; $start = $end; $end = $tmp }
            for ($n = $start; $n -le $end; $n++) {
                if ($validSet.Contains($n) -and -not $result.Contains($n)) {
                    $result.Add($n)
                }
            }
        } else {
            $num = 0
            if ([int]::TryParse($tok, [ref]$num) -and $validSet.Contains($num) -and -not $result.Contains($num)) {
                $result.Add($num)
            }
        }
    }
    return @($result)
}

function Get-InstalledNamesFast {
    $regPaths = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $names = @()
    foreach ($rp in $regPaths) {
        $names += Get-ItemProperty $rp -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName } |
            Select-Object -ExpandProperty DisplayName
    }
    return $names
}

function Get-CatalogInstalledMap {
    param([array]$Catalog)
    $installedNames = Get-InstalledNamesFast
    $map = @{}
    foreach ($item in $Catalog) {
        $pat = if ($item.MatchPattern) { $item.MatchPattern } else { [regex]::Escape($item.Name) }
        $found = $false
        foreach ($n in $installedNames) {
            if ($n -match $pat) { $found = $true; break }
        }
        $map[$item.Id] = $found
    }
    return $map
}

function Show-ProgramSelectionMenu {
    param(
        [string]$MenuTitle = "TODOS OS PROGRAMAS",
        [array]$Catalog,
        [System.Collections.Generic.HashSet[int]]$Selected,
        [hashtable]$InstalledMap,
        [string]$Filter = ""
    )

    Show-Header
    Write-Host ""
    Write-Host "  $MenuTitle  -  Marque por numero, lista (1,5,9) ou faixa (1-4)" -ForegroundColor Cyan
    if ($Filter) {
        Write-Host "  Filtro ativo: '$Filter'  (digite F e Enter vazio ou L para limpar)" -ForegroundColor Yellow
    }
    Write-Host "  ================================================================================================" -ForegroundColor DarkGray

    $installedSquare = [char]0x25A0

    function Write-CatalogCell {
        param([PSCustomObject]$Item, [bool]$TrailingNewline)
        $isSel  = $Selected.Contains($Item.Id)
        $isInst = $InstalledMap -and $InstalledMap[$Item.Id]
        $box    = if ($isSel) { "[X]" } elseif ($isInst) { "[$installedSquare]" } else { "[ ]" }
        $color  = if ($isSel) { "DarkYellow" } elseif ($isInst) { "DarkGreen" } else { "White" }
        $idStr  = $Item.Id.ToString().PadLeft(2)
        $label  = $Item.Name
        if ($label.Length -gt 32) { $label = $label.Substring(0,32) }
        $nameCol = $label.PadRight(33)

        Write-Host "    $box "  -NoNewline -ForegroundColor $color
        Write-Host "($idStr)" -NoNewline -ForegroundColor DarkGray
        if ($TrailingNewline) {
            Write-Host " $nameCol" -ForegroundColor $color
        } else {
            Write-Host " $nameCol" -NoNewline -ForegroundColor $color
        }
    }

    if ($Catalog.Count -eq 0) {
        Write-Host ""
        Write-Host "  Nenhum programa encontrado para o filtro '$Filter'." -ForegroundColor DarkYellow
        Write-Host ""
    } else {
        $grouped = $Catalog | Group-Object Category
        foreach ($group in $grouped) {
            $catName = " $($(([string]$group.Name).Trim())) "
            $padLen  = [math]::Max(0, 94 - $catName.Length - 2)
            $line    = [string]::new([char]0x2500, $padLen)

            Write-Host "  " -NoNewline
            Write-Host $catName -NoNewline -ForegroundColor Cyan
            Write-Host $line -ForegroundColor DarkGray

            $items = $group.Group
            for ($i = 0; $i -lt $items.Count; $i += 2) {
                $left  = $items[$i]
                $right = if (($i + 1) -lt $items.Count) { $items[$i+1] } else { $null }

                Write-CatalogCell -Item $left -TrailingNewline:($null -eq $right)
                if ($right) {
                    Write-CatalogCell -Item $right -TrailingNewline:$true
                }
            }
        }
    }

    Write-Host "  ================================================================================================" -ForegroundColor DarkGray
    Write-Host "  Legenda: " -NoNewline -ForegroundColor DarkGray
    Write-Host "[$installedSquare] = Ja instalado no PC" -NoNewline -ForegroundColor DarkGreen
    Write-Host "   |   " -NoNewline -ForegroundColor DarkGray
    Write-Host "[X] = Marcado para instalar" -ForegroundColor DarkYellow

    $selCount = $Selected.Count
    if ($selCount -gt 0) {
        Write-Host "  >> $selCount programa(s) selecionado(s)." -ForegroundColor Yellow
    } else {
        Write-Host "  >> Nenhum programa selecionado." -ForegroundColor DarkGray
    }
    Write-Host ""

    Write-Host "  " -NoNewline
    Write-Host " NUM/FAIXA " -NoNewline -BackgroundColor DarkCyan    -ForegroundColor Black
    Write-Host " Marcar  " -NoNewline -ForegroundColor Cyan
    Write-Host " F " -NoNewline -BackgroundColor DarkCyan    -ForegroundColor White
    Write-Host " Filtrar  " -NoNewline -ForegroundColor Cyan
    Write-Host " A " -NoNewline -BackgroundColor DarkYellow  -ForegroundColor Black
    Write-Host " Todos  " -NoNewline -ForegroundColor Yellow
    Write-Host " D " -NoNewline -BackgroundColor DarkGreen   -ForegroundColor Black
    Write-Host " Limpar  " -NoNewline -ForegroundColor Green
    Write-Host " S/C " -NoNewline -BackgroundColor DarkBlue   -ForegroundColor White
    Write-Host " Preset  " -NoNewline -ForegroundColor Blue
    Write-Host " I " -NoNewline -BackgroundColor DarkMagenta -ForegroundColor White
    Write-Host " Instalar  " -NoNewline -ForegroundColor Magenta
    Write-Host " 0 " -NoNewline -BackgroundColor DarkRed     -ForegroundColor White
    Write-Host " Voltar" -ForegroundColor Red
    Write-Host ""
}

# ============================================================
#  SELETOR REUTILIZAVEL DE CATALOGO (Opcoes [1] e [15])
# ============================================================
function Start-CatalogSelectionMenu {
    param(
        [string]$MenuTitle,
        [array]$Catalog,
        [string]$PresetPath
    )

    $selected     = [System.Collections.Generic.HashSet[int]]::new()
    $installedMap = Get-CatalogInstalledMap -Catalog $Catalog
    $validIds     = @($Catalog | ForEach-Object { $_.Id })
    $filter       = ""

    while ($true) {
        $displayCatalog = if ($filter) {
            $rx = [regex]::Escape($filter)
            @($Catalog | Where-Object {
                $_.Name -match $rx -or
                $_.Category -match $rx -or
                ($_.Description -and $_.Description -match $rx)
            })
        } else {
            $Catalog
        }

        Show-ProgramSelectionMenu -MenuTitle $MenuTitle -Catalog $displayCatalog -Selected $selected -InstalledMap $installedMap -Filter $filter
        $choice = (Read-Host "  Opcao (ex: 1,9,28 | 1-4 | F filtrar)").Trim().ToUpper()

        switch ($choice) {
            "0" { return }

            "F" {
                Write-Host "  Digite parte do nome, categoria ou descricao (vazio limpa): " -NoNewline -ForegroundColor Yellow
                $filter = (Read-Host "").Trim()
            }

            "L" {
                $filter = ""
            }

            "A" {
                foreach ($p in $displayCatalog) { $null = $selected.Add($p.Id) }
            }

            "D" {
                $selected.Clear()
            }

            "S" {
                if ($selected.Count -eq 0) {
                    Write-Host "  [!] Marque ao menos 1 programa antes de salvar o preset." -ForegroundColor Red
                    Start-Sleep -Seconds 2
                    continue
                }
                try {
                    $dir = Split-Path $PresetPath -Parent
                    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                    @($selected) | ConvertTo-Json | Set-Content -Path $PresetPath -Encoding UTF8
                    Write-Host "  [OK] Preset salvo em: $PresetPath" -ForegroundColor Green
                } catch {
                    Write-Host "  [ERRO] Falha ao salvar preset: $($_.Exception.Message)" -ForegroundColor Red
                }
                Start-Sleep -Seconds 2
            }

            "C" {
                if (-not (Test-Path $PresetPath)) {
                    Write-Host "  [!] Nenhum preset salvo encontrado em $PresetPath" -ForegroundColor DarkYellow
                    Start-Sleep -Seconds 2
                    continue
                }
                try {
                    $ids = Get-Content $PresetPath -Raw | ConvertFrom-Json
                    $selected.Clear()
                    foreach ($id in $ids) {
                        if ($validIds -contains [int]$id) { $null = $selected.Add([int]$id) }
                    }
                    Write-Host "  [OK] Preset carregado ($($selected.Count) itens)." -ForegroundColor Green
                } catch {
                    Write-Host "  [ERRO] Falha ao carregar preset: $($_.Exception.Message)" -ForegroundColor Red
                }
                Start-Sleep -Seconds 1
            }

            "I" {
                if ($selected.Count -eq 0) {
                    Write-Host "  [!] Nenhum programa selecionado!" -ForegroundColor Red
                    Start-Sleep -Seconds 2
                    continue
                }

                Show-Header
                Write-Host ""
                Write-Host "  INSTALANDO PROGRAMAS SELECIONADOS" -ForegroundColor Cyan
                Write-Host "  ----------------------------------------------------------------------" -ForegroundColor DarkGray
                Write-Host ""

                $toInstall = @($Catalog | Where-Object { $selected.Contains($_.Id) })
                $total     = $toInstall.Count
                $current   = 0
                $results   = @()

                foreach ($prog in $toInstall) {
                    $current++
                    Write-Host "  [$current/$total] " -NoNewline -ForegroundColor DarkGray
                    $res = Invoke-PackageInstall -PackageId $prog.WingetId -PackageName $prog.Name `
                        -Source $prog.Source -FallbackMode $prog.FallbackMode `
                        -FallbackTarget $prog.FallbackTarget -FallbackArgs $prog.FallbackArgs
                    $results += [PSCustomObject]@{ Prog=$prog; Result=$res }
                    if ($res.Status -ne "Failed") {
                        $null = $selected.Remove($prog.Id)
                    }
                }

                $okCount   = @($results | Where-Object { $_.Result.Status -ne "Failed" }).Count
                $failItems = @($results | Where-Object { $_.Result.Status -eq "Failed" })

                Write-Host "  ======================================================================" -ForegroundColor Cyan
                Write-Host "  RESUMO: $okCount/$total processado(s) com sucesso | Falhas: $($failItems.Count)" -ForegroundColor $(if ($failItems.Count -eq 0) { "Green" } else { "Yellow" })
                Write-Host "  Log salvo em: $Script:LogFile" -ForegroundColor DarkGray
                Write-Host "  ======================================================================" -ForegroundColor Cyan

                $fallbacks = @($failItems | Where-Object { $_.Result.FallbackTarget })
                if ($fallbacks.Count -gt 0) {
                    Write-Host ""
                    $openAns = (Read-Host "  Deseja abrir a(s) pagina(s) oficial(is) dos itens que falharam? [S/N]").Trim().ToUpper()
                    if ($openAns -eq "S") {
                        foreach ($fb in $fallbacks) {
                            Start-Process $fb.Result.FallbackTarget
                        }
                    }
                }

                $installedMap = Get-CatalogInstalledMap -Catalog $Catalog
                Write-Host ""
                Write-Host "  Pressione qualquer tecla para voltar a selecao..." -ForegroundColor DarkGray
                $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
            }

            default {
                $parsedIds = @(ConvertFrom-SelectionInput -InputText $choice -ValidIds $validIds)
                if ($parsedIds.Count -gt 0) {
                    foreach ($id in $parsedIds) {
                        if ($selected.Contains($id)) {
                            $null = $selected.Remove($id)
                        } else {
                            $null = $selected.Add($id)
                        }
                    }
                } else {
                    Write-Host "  [!] Comando ou numero invalido." -ForegroundColor Red
                    Start-Sleep -Seconds 1
                }
            }
        }
    }
}

function Install-EssentialPrograms {
    $Script:ProgramCatalog = Load-ProgramCatalog
    Start-CatalogSelectionMenu -MenuTitle "TODOS OS PROGRAMAS" -Catalog $Script:ProgramCatalog -PresetPath $Script:PresetPath
}

function Install-ArtCraftSuite {
    $artCraftCatalog = Get-ArtCraftCatalog
    $artPreset = Join-Path (Split-Path $Script:PresetPath -Parent) "artcraft-preset.json"
    Start-CatalogSelectionMenu -MenuTitle "SUITE ARTCRAFT (OPEN SOURCE)" -Catalog $artCraftCatalog -PresetPath $artPreset
}

# ============================================================
#  OPCAO [2] - ATUALIZAR DRIVERS VIA WINDOWS UPDATE
# ============================================================
function Update-DriversWindowsUpdate {
    Show-Section "ATUALIZAR DRIVERS VIA WINDOWS UPDATE"

    Write-Host "  Verificando modulo PSWindowsUpdate..." -ForegroundColor White

    if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
        Write-Host "  Modulo PSWindowsUpdate nao encontrado. Instalando..." -ForegroundColor Yellow
        try {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction SilentlyContinue | Out-Null
            Install-Module -Name PSWindowsUpdate -Force -AllowClobber -Scope CurrentUser -ErrorAction Stop
            Write-Host "  [OK] Modulo PSWindowsUpdate instalado." -ForegroundColor Green
        } catch {
            Write-Host "  [ERRO] Nao foi possivel instalar PSWindowsUpdate: $($_.Exception.Message)" -ForegroundColor Red
            return
        }
    } else {
        Write-Host "  [OK] Modulo PSWindowsUpdate ja esta disponivel." -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "  Buscando e instalando drivers via Windows Update..." -ForegroundColor White
    Write-Host "  (Isso pode levar alguns minutos...)" -ForegroundColor DarkGray
    Write-Host ""

    try {
        Import-Module PSWindowsUpdate -Force
        Get-WindowsUpdate -Category "Drivers" -Install -AutoReboot:$false -AcceptAll -Verbose
        Write-Host ""
        Write-Host "  [CONCLUIDO] Atualizacao de drivers finalizada!" -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] Falha ao atualizar drivers: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ============================================================
#  OPCAO [3] - DRIVER BOOSTER
# ============================================================
function Install-DriverBooster {
    Show-Section "INSTALAR DRIVER BOOSTER"

    $suppressProcs = @("DriverBooster", "PubMonitor")

    function Find-DriverBoosterExe {
        $dirs = @("${env:ProgramFiles(x86)}\IObit\Driver Booster", "$env:ProgramFiles\IObit\Driver Booster") |
            Where-Object { $_ -and (Test-Path $_) }
        if (-not $dirs) { return $null }
        return (Get-ChildItem -Path $dirs -Recurse -Filter "DriverBooster.exe" -ErrorAction SilentlyContinue | Select-Object -First 1)
    }

    $needsForce = ($null -eq (Find-DriverBoosterExe))
    if ($needsForce) {
        Write-Host "  [INFO] Executavel nao detectado no disco; garantindo instalacao completa..." -ForegroundColor DarkGray
    }

    $null = Invoke-PackageInstall -PackageId "IObit.DriverBooster" -PackageName "Driver Booster (IObit)" `
        -FallbackMode "DirectUrl" -FallbackTarget "https://cdn.iobit.com/dl/driver_booster_setup.exe" `
        -FallbackArgs "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-" -Force:$needsForce -SuppressProcesses $suppressProcs

    # Se o Winget retornou "Ja instalado" mas o .exe ainda nao existe no disco (registro orfao), instala direto via CDN oficial
    if (-not (Find-DriverBoosterExe)) {
        Write-Host "  [~] Registro antigo impediu o Winget; executando instalador oficial direto..." -ForegroundColor Yellow
        try {
            $code = Install-FromDirectUrl -Url "https://cdn.iobit.com/dl/driver_booster_setup.exe" `
                -PackageName "Driver Booster (IObit)" -InstallerArgs "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-" `
                -SuppressProcesses $suppressProcs
            if ($code -in @(0, 3010, 1641)) {
                Write-Host "  [OK] Driver Booster reinstalado diretamente pelo instalador oficial!" -ForegroundColor Green
                Write-WinForgeLog "Driver Booster reinstalado via CDN direto (cod $code)" "OK"
            } else {
                Write-Host "  [ERRO] Instalador direto retornou codigo $code." -ForegroundColor Red
                Write-WinForgeLog "Driver Booster CDN direto retornou cod $code" "ERROR"
            }
        } catch {
            Write-Host "  [ERRO] Falha no instalador direto: $($_.Exception.Message)" -ForegroundColor Red
            Write-WinForgeLog "Driver Booster CDN direto falhou: $($_.Exception.Message)" "ERROR"
        }
    }

    # Garante supressao caso algum processo atrasado abra logo apos o termino do setup
    for ($s = 0; $s -lt 4; $s++) {
        Get-Process -Name $suppressProcs -ErrorAction SilentlyContinue |
            Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
    Write-Host "  [INFO] Execucao automatica em segundo plano suprimida." -ForegroundColor DarkGray
}

# ============================================================
#  OPCAO [16] - FIX DRIVER BOOSTER
# ============================================================
function Invoke-FixDriverBooster {
    <#
    .SYNOPSIS
        Remove o arquivo lang.dat do Driver Booster 14.1.0.
    #>
    Show-Section "FIX DRIVER BOOSTER"
    $langFile = "C:\Program Files (x86)\IObit\Driver Booster\14.1.0\lang.dat"

    if (Test-Path -LiteralPath $langFile) {
        try {
            Remove-Item -LiteralPath $langFile -Force -ErrorAction Stop
            Write-Host "  [OK] Arquivo removido: $langFile" -ForegroundColor Green
            Write-WinForgeLog "Fix Driver Booster: arquivo removido ($langFile)" "OK"
        } catch {
            Write-Host "  [ERRO] Falha ao remover o arquivo: $($_.Exception.Message)" -ForegroundColor Red
            Write-WinForgeLog "Fix Driver Booster: falha ao remover ($langFile): $($_.Exception.Message)" "ERROR"
        }
    } else {
        Write-Host "  [AVISO] Arquivo nao encontrado: $langFile" -ForegroundColor Yellow
        Write-WinForgeLog "Fix Driver Booster: arquivo nao encontrado ($langFile)" "WARN"
    }
}

# ============================================================
#  OPCOES [4], [5], [6] - PERFIS PREDEFINIDOS
# ============================================================
function Install-ProfilePackages {
    param(
        [string]$Title,
        [string]$Subtitle,
        [array]$Packages
    )
    Show-Section $Title
    Write-Host "  $Subtitle" -ForegroundColor White
    Write-Host ""

    $idx = 0
    foreach ($pkg in $Packages) {
        $idx++
        Write-Host "  [$idx/$($Packages.Count)] " -NoNewline -ForegroundColor DarkGray
        $src = if ($pkg.Source) { $pkg.Source } else { "winget" }
        $fbMode = if ($pkg.FallbackMode) { $pkg.FallbackMode } else { "None" }
        $fbTarget = if ($pkg.FallbackTarget) { $pkg.FallbackTarget } else { "" }
        $null = Invoke-PackageInstall -PackageId $pkg.Id -PackageName $pkg.Name -Source $src -FallbackMode $fbMode -FallbackTarget $fbTarget
    }

    Write-Host "  [CONCLUIDO] $Title finalizado! (Log: $Script:LogFile)" -ForegroundColor Green
}

function Install-ProfileBasic {
    Install-ProfilePackages -Title "PERFIL BASICO / HOME" -Subtitle "Instalando pacote para uso domestico..." -Packages @(
        @{ Id="Google.Chrome";    Name="Google Chrome" }
        @{ Id="7zip.7zip";        Name="7-Zip" }
        @{ Id="VideoLAN.VLC";     Name="VLC Media Player" }
        @{ Id="Spotify.Spotify";  Name="Spotify" }
        @{ Id="9NKSQGP7F2NH";     Name="WhatsApp (Microsoft Store)"; Source="msstore" }
    )
}

function Install-ProfileGamer {
    Install-ProfilePackages -Title "PERFIL GAMER" -Subtitle "Instalando pacote Gamer..." -Packages @(
        @{ Id="Microsoft.DirectX";            Name="DirectX Runtime" }
        @{ Id="Microsoft.VCRedist.2015+.x64"; Name="VC++ Redist 2015-2022 x64" }
        @{ Id="Microsoft.VCRedist.2015+.x86"; Name="VC++ Redist 2015-2022 x86" }
        @{ Id="Valve.Steam";                  Name="Steam" }
        @{ Id="Discord.Discord";              Name="Discord" }
        @{ Id="EpicGames.EpicGamesLauncher";  Name="Epic Games Launcher" }
        @{ Id="Guru3D.Afterburner";           Name="MSI Afterburner" }
        @{ Id="Roblox.Roblox";                Name="Roblox" }
    )
}

function Install-ProfileDev {
    Install-ProfilePackages -Title "PERFIL DESENVOLVEDOR / TECH" -Subtitle "Instalando pacote Desenvolvedor..." -Packages @(
        @{ Id="Microsoft.VisualStudioCode"; Name="Visual Studio Code" }
        @{ Id="Git.Git";                    Name="Git" }
        @{ Id="OpenJS.NodeJS.LTS";          Name="Node.js LTS" }
        @{ Id="Docker.DockerDesktop";       Name="Docker Desktop" }
        @{ Id="Microsoft.PowerShell";       Name="PowerShell 7" }
    )
}

# ============================================================
#  OPCAO [7] - TWEAKS DE OTIMIZACAO E DESEMPENHO
# ============================================================
function Apply-PerformanceTweaks {
    Show-Section "TWEAKS DE OTIMIZACAO E DESEMPENHO"
    Invoke-RestorePointPrompt -ActionLabel "Tweaks de Otimizacao"

    Write-Host "  [1/4] Ativando plano de energia Alto Desempenho..." -ForegroundColor White
    try {
        powercfg -setactive SCHEME_MIN
        Write-Host "  [OK] Plano Alto Desempenho ativado." -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] Falha ao alterar plano de energia: $($_.Exception.Message)" -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "  [2/4] Desativando telemetria do Windows..." -ForegroundColor White
    try {
        $dcPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"
        if (-not (Test-Path $dcPath)) { New-Item -Path $dcPath -Force | Out-Null }
        Set-ItemProperty -Path $dcPath -Name "AllowTelemetry" -Value 0 -Type DWord -Force -ErrorAction Stop

        Stop-Service -Name "DiagTrack" -Force -ErrorAction SilentlyContinue
        Set-Service  -Name "DiagTrack" -StartupType Disabled -ErrorAction SilentlyContinue
        Stop-Service -Name "dmwappushsvc" -Force -ErrorAction SilentlyContinue
        Set-Service  -Name "dmwappushsvc" -StartupType Disabled -ErrorAction SilentlyContinue

        Write-Host "  [OK] Telemetria desativada." -ForegroundColor Green
    } catch {
        Write-Host "  [AVISO] Alguns itens de telemetria nao puderam ser desativados: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }

    Write-Host ""
    Write-Host "  [3/4] Desativando Cortana..." -ForegroundColor White
    try {
        $cortanaPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"
        if (-not (Test-Path $cortanaPath)) { New-Item -Path $cortanaPath -Force | Out-Null }
        Set-ItemProperty -Path $cortanaPath -Name "AllowCortana" -Value 0 -Type DWord -Force
        Write-Host "  [OK] Cortana desativada via politica." -ForegroundColor Green
    } catch {
        Write-Host "  [AVISO] Nao foi possivel desativar Cortana: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }

    Write-Host ""
    Write-Host "  [4/4] Ajustando efeitos visuais para melhor desempenho..." -ForegroundColor White
    try {
        $vePath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
        if (-not (Test-Path $vePath)) { New-Item -Path $vePath -Force | Out-Null }
        Set-ItemProperty -Path $vePath -Name "VisualFXSetting" -Value 2 -Type DWord -Force -ErrorAction SilentlyContinue
        Write-Host "  [OK] Efeitos visuais ajustados." -ForegroundColor Green
    } catch {
        Write-Host "  [AVISO] Nao foi possivel ajustar efeitos visuais." -ForegroundColor DarkYellow
    }

    Write-WinForgeLog "Tweaks de desempenho aplicados" "OK"
    Write-Host ""
    Write-Host "  [CONCLUIDO] Tweaks de otimizacao aplicados!" -ForegroundColor Green
}

# ============================================================
#  OPCAO [8] - DEBLOAT INTELIGENTE
# ============================================================
function Remove-Bloatware {
    Show-Section "DEBLOAT - REMOCAO DE BLOATWARE"
    Invoke-RestorePointPrompt -ActionLabel "Debloat"

    $keepXboxAns = (Read-Host "  Preservar recursos Xbox / Game Pass? [S/N] (Recomendado: S)").Trim().ToUpper()
    $preserveXbox = ($keepXboxAns -ne "N")
    Write-Host ""

    $bloatwareList = @(
        "*Microsoft.549981C3F5F10*"         # Cortana
        "*Microsoft.MicrosoftSolitaireCollection*"
        "*Microsoft.MicrosoftMahjong*"
        "*Microsoft.MicrosoftJigsaw*"
        "*Microsoft.ZuneMusic*"
        "*Microsoft.ZuneVideo*"
        "*Microsoft.BingWeather*"
        "*Microsoft.BingNews*"
        "*Microsoft.BingFinance*"
        "*Microsoft.BingSports*"
        "*Microsoft.GetHelp*"
        "*Microsoft.Getstarted*"
        "*Microsoft.MicrosoftOfficeHub*"
        "*Microsoft.Office.OneNote*"
        "*Microsoft.OneConnect*"
        "*Microsoft.People*"
        "*Microsoft.Print3D*"
        "*Microsoft.SkypeApp*"
        "*Microsoft.Todos*"
        "*Microsoft.WindowsFeedbackHub*"
        "*Microsoft.WindowsMaps*"
        "*Microsoft.WindowsSoundRecorder*"
        "*Microsoft.YourPhone*"
        "*king.com.CandyCrush*"
        "*king.com.BubbleWitch*"
        "*Facebook.Facebook*"
        "*Clipchamp.Clipchamp*"
        "*MicrosoftTeams*"
        "*Microsoft.Messaging*"
        "*Microsoft.MixedReality.Portal*"
    )

    if (-not $preserveXbox) {
        $bloatwareList += @(
            "*Microsoft.XboxApp*"
            "*Microsoft.XboxGameCallableUI*"
            "*Microsoft.XboxGameOverlay*"
            "*Microsoft.XboxGamingOverlay*"
            "*Microsoft.XboxIdentityProvider*"
            "*Microsoft.XboxSpeechToTextOverlay*"
        )
    } else {
        Write-Host "  [INFO] Componentes Xbox preservados para jogos/Game Pass." -ForegroundColor Cyan
        Write-Host ""
    }

    $removedCount = 0
    $skippedCount = 0

    foreach ($app in $bloatwareList) {
        $packages = Get-AppxPackage -AllUsers -Name $app -ErrorAction SilentlyContinue
        if ($packages) {
            foreach ($pkg in $packages) {
                Write-Host "  Removendo: $($pkg.Name)" -ForegroundColor Yellow
                try {
                    Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
                    $removedCount++
                } catch {
                    Write-Host "  [AVISO] Nao foi possivel remover $($pkg.Name)" -ForegroundColor DarkYellow
                    $skippedCount++
                }
            }
        }

        $provPkg = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
                   Where-Object { $_.DisplayName -like $app }
        if ($provPkg) {
            try {
                Remove-AppxProvisionedPackage -Online -PackageName $provPkg.PackageName -ErrorAction Stop | Out-Null
            } catch { }
        }
    }

    Write-WinForgeLog "Debloat finalizado: $removedCount removidos, $skippedCount ignorados (PreserveXbox=$preserveXbox)" "OK"
    Write-Host ""
    Write-Host "  Resultado:" -ForegroundColor White
    Write-Host "  - Removidos : $removedCount pacotes" -ForegroundColor Green
    Write-Host "  - Ignorados : $skippedCount pacotes (ja removidos ou protegidos)" -ForegroundColor DarkYellow
    Write-Host ""
    Write-Host "  [CONCLUIDO] Debloat finalizado!" -ForegroundColor Green
}

# ============================================================
#  OPCAO [9] - OTIMIZACAO DE REDE (DNS selecionavel)
# ============================================================
function Optimize-Network {
    Show-Section "OTIMIZACAO DE REDE - CONFIGURACAO DE DNS"

    Write-Host "  Escolha o provedor DNS para aplicar nas interfaces ativas:" -ForegroundColor White
    Write-Host ""
    Write-Host "    [1] Cloudflare DNS  (1.1.1.1 / 1.0.0.1) - Rapidez e privacidade" -ForegroundColor Cyan
    Write-Host "    [2] Google DNS      (8.8.8.8 / 8.8.4.4) - Estabilidade global" -ForegroundColor Yellow
    Write-Host "    [3] AdGuard DNS     (94.140.14.14 / 94.140.15.15) - Bloqueia anuncios" -ForegroundColor Green
    Write-Host "    [4] Restaurar DNS Automatico (DHCP da operadora/roteador)" -ForegroundColor Magenta
    Write-Host "    [0] Voltar" -ForegroundColor Red
    Write-Host ""

    $dnsChoice = (Read-Host "  Escolha").Trim()
    if ($dnsChoice -eq "0" -or $dnsChoice -eq "") { return }

    $dnsServers = switch ($dnsChoice) {
        "1" { @("1.1.1.1", "1.0.0.1") }
        "2" { @("8.8.8.8", "8.8.4.4") }
        "3" { @("94.140.14.14", "94.140.15.15") }
        "4" { @() }
        default {
            Write-Host "  [!] Opcao invalida." -ForegroundColor Red
            return
        }
    }

    Write-Host ""
    try {
        $adapters = @(Get-NetAdapter | Where-Object { $_.Status -eq "Up" })
        if ($adapters.Count -eq 0) {
            Write-Host "  [AVISO] Nenhuma interface de rede ativa encontrada." -ForegroundColor DarkYellow
        } else {
            foreach ($adapter in $adapters) {
                Write-Host "  Configurando interface: $($adapter.Name) ($($adapter.InterfaceDescription))" -ForegroundColor White
                if ($dnsServers.Count -eq 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                    Write-Host "  [OK] DNS restaurado para DHCP em $($adapter.Name)" -ForegroundColor Green
                } else {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dnsServers -ErrorAction Stop
                    Write-Host "  [OK] DNS $($dnsServers -join ', ') aplicado em $($adapter.Name)" -ForegroundColor Green
                }
            }
        }
    } catch {
        Write-Host "  [ERRO] Nao foi possivel configurar o DNS: $($_.Exception.Message)" -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "  Limpando cache DNS (ipconfig /flushdns)..." -ForegroundColor White
    try {
        ipconfig /flushdns | Out-Null
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        Write-Host "  [OK] Cache DNS limpo com sucesso." -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] Falha ao limpar cache DNS: $($_.Exception.Message)" -ForegroundColor Red
    }

    Write-WinForgeLog "Rede configurada (opcao DNS $dnsChoice)" "OK"
    Write-Host ""
    Write-Host "  [CONCLUIDO] Rede otimizada!" -ForegroundColor Green
}

# ============================================================
#  OPCAO [10] - EXTRAS
# ============================================================
function Apply-Extras {
    Show-Section "EXTRAS - AJUSTES DE REGISTRO"

    $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"

    Write-Host "  [1/3] Habilitando exibicao de extensoes de arquivos..." -ForegroundColor White
    try {
        Set-ItemProperty -Path $advPath -Name "HideFileExt" -Value 0 -Type DWord -Force
        Write-Host "  [OK] Extensoes de arquivos serao exibidas." -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] $($_.Exception.Message)" -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "  [2/3] Habilitando exibicao de arquivos ocultos..." -ForegroundColor White
    try {
        Set-ItemProperty -Path $advPath -Name "Hidden" -Value 1 -Type DWord -Force
        Write-Host "  [OK] Arquivos ocultos serao exibidos." -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] $($_.Exception.Message)" -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "  [3/3] Restaurando menu classico (botao direito) no Windows 11..." -ForegroundColor White
    $win11Version = [System.Environment]::OSVersion.Version
    if ($win11Version.Build -ge 22000) {
        try {
            $regPath = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
            if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
            Set-ItemProperty -Path $regPath -Name "(Default)" -Value "" -Type String -Force
            Write-Host "  [OK] Menu classico restaurado. Reiniciando Explorer..." -ForegroundColor Green
            Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
            Start-Process explorer
            Write-Host "  [OK] Explorer reiniciado." -ForegroundColor Green
        } catch {
            Write-Host "  [ERRO] $($_.Exception.Message)" -ForegroundColor Red
        }
    } else {
        Write-Host "  [INFO] Windows 10 detectado. Menu classico nao se aplica." -ForegroundColor DarkGray
    }

    Write-Host ""
    Write-Host "  [CONCLUIDO] Extras aplicados!" -ForegroundColor Green
}

# ============================================================
#  OPCAO [11] - DESINSTALAR PROGRAMAS (Paginacao + Limpeza Segura)
# ============================================================
function Test-SafeLeftoverPath {
    param([string]$CandidatePath)

    if ([string]::IsNullOrWhiteSpace($CandidatePath)) { return $false }

    $leaf = Split-Path $CandidatePath -Leaf
    if ([string]::IsNullOrWhiteSpace($leaf) -or $leaf.Length -lt 4) { return $false }

    # Lista de pastas compartilhadas de sistema/fabricantes que NUNCA devem ser apagadas automaticamente
    $protectedNames = @(
        "Microsoft", "Windows", "Windows NT", "WindowsApps", "Common Files",
        "Internet Explorer", "Windows Defender", "WindowsPowerShell", "PowerShell",
        "Adobe", "Google", "Mozilla", "Intel", "AMD", "NVIDIA Corporation", "NVIDIA",
        "Oracle", "Java", "ProgramData", "Packages", "Temp", "Programs",
        "Reference Assemblies", "MSBuild", "ModifiableWindowsApps", "Uninstall Information"
    )
    foreach ($p in $protectedNames) {
        if ($leaf -ieq $p) { return $false }
    }

    # Impede apagar pastas raiz do sistema
    $roots = @($env:SystemDrive, $env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData)
    foreach ($r in $roots) {
        if ($r -and ($CandidatePath.TrimEnd('\') -ieq $r.TrimEnd('\'))) { return $false }
    }

    return $true
}

function Find-SafeLeftovers {
    param(
        [string]$AppName,
        [string]$InstallLocation = ""
    )

    $candidates = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $safeName   = ($AppName -replace '[^\w\s\.\-]', '').Trim()
    # Remove sufixo de versao comum do fim do nome (ex: "App 1.2.3", "(x64)")
    $cleanName  = ($safeName -replace '\s+\d+(\.\d+)*$', '').Trim()

    if ($InstallLocation -and (Test-Path $InstallLocation) -and (Test-SafeLeftoverPath $InstallLocation)) {
        $null = $candidates.Add($InstallLocation)
    }

    $baseDirs = @(
        $env:APPDATA
        $env:LOCALAPPDATA
        $env:ProgramFiles
        ${env:ProgramFiles(x86)}
        $env:ProgramData
        (Join-Path $env:LOCALAPPDATA 'Programs')
    ) | Where-Object { $_ -and (Test-Path $_) }

    $namesToCheck = @($safeName, $cleanName) | Where-Object { $_ -and $_.Length -ge 4 } | Select-Object -Unique
    foreach ($base in $baseDirs) {
        foreach ($name in $namesToCheck) {
            $target = Join-Path $base $name
            if ((Test-Path $target) -and (Test-SafeLeftoverPath $target)) {
                $null = $candidates.Add($target)
            }
        }
    }

    return @($candidates)
}

function Uninstall-AnyProgram {

    function Get-InstalledApps {
        $prefetchCache = @{}
        $pfDir = 'C:\Windows\Prefetch'
        if (Test-Path $pfDir) {
            Get-ChildItem $pfDir -Filter '*.pf' -ErrorAction SilentlyContinue | ForEach-Object {
                $exeKey = ($_.Name -split '-')[0].ToUpper()
                if (-not $prefetchCache.ContainsKey($exeKey) -or $_.LastWriteTime -gt $prefetchCache[$exeKey]) {
                    $prefetchCache[$exeKey] = $_.LastWriteTime
                }
            }
        }

        $paths = @(
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )

        $apps = foreach ($path in $paths) {
            Get-ItemProperty $path -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -and $_.DisplayName.Trim() -ne '' } |
                ForEach-Object {
                    $reg = $_

                    $instLabel = '--/--/----'
                    $instRaw   = [datetime]::MinValue
                    if ($reg.InstallDate -match '^\d{8}$') {
                        $d = $reg.InstallDate
                        $instLabel = "$($d.Substring(6,2))/$($d.Substring(4,2))/$($d.Substring(0,4))"
                        try { $instRaw = [datetime]::ParseExact($reg.InstallDate, 'yyyyMMdd', $null) } catch { }
                    }

                    $lastLabel = '--/--/----'
                    $lastRaw   = [datetime]::MinValue
                    $exeGuess  = ''

                    if ($reg.DisplayIcon) {
                        $iconPath = ($reg.DisplayIcon -split ',')[0].Trim('"')
                        $exeGuess = [System.IO.Path]::GetFileNameWithoutExtension($iconPath).ToUpper()
                    }
                    if (-not $exeGuess -and $reg.InstallLocation -and (Test-Path $reg.InstallLocation)) {
                        $exe = Get-ChildItem $reg.InstallLocation -Filter '*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($exe) { $exeGuess = $exe.BaseName.ToUpper() }
                    }

                    if ($exeGuess -and $prefetchCache.ContainsKey($exeGuess)) {
                        $dt = $prefetchCache[$exeGuess]
                        $lastLabel = $dt.ToString('dd/MM/yyyy')
                        $lastRaw   = $dt
                    }

                    $sizeKB = 0
                    if ($reg.EstimatedSize) { try { $sizeKB = [long]$reg.EstimatedSize } catch { } }
                    $sizeLabel = if ($sizeKB -ge 1048576) {
                        "{0:N1} GB" -f ($sizeKB / 1048576)
                    } elseif ($sizeKB -ge 1024) {
                        "{0:N0} MB" -f ($sizeKB / 1024)
                    } elseif ($sizeKB -gt 0) {
                        "{0:N0} KB" -f $sizeKB
                    } else {
                        '--'
                    }

                    [PSCustomObject]@{
                        DisplayName          = $reg.DisplayName
                        DisplayVersion       = $reg.DisplayVersion
                        Publisher            = $reg.Publisher
                        InstallDate          = $instLabel
                        InstallDateRaw       = $instRaw
                        LastUsed             = $lastLabel
                        LastUsedRaw          = $lastRaw
                        EstimatedSizeKB      = $sizeKB
                        SizeLabel            = $sizeLabel
                        InstallLocation      = $reg.InstallLocation
                        UninstallString      = $reg.UninstallString
                        QuietUninstallString = $reg.QuietUninstallString
                    }
                }
        }

        $apps | Sort-Object DisplayName -Unique
    }

    function Show-AppList {
        param(
            [array]$Apps,
            [string]$Filter,
            [string]$SortMode,
            [int]$Page,
            [int]$PageSize
        )
        Show-Header
        Write-Host ""
        Write-Host "  DESINSTALAR PROGRAMAS" -ForegroundColor Red
        Write-Host "  =======================================================================================" -ForegroundColor DarkGray
        Write-Host "  Filtro : " -NoNewline -ForegroundColor DarkGray
        if ($Filter) { Write-Host "'$Filter'" -NoNewline -ForegroundColor Yellow }
        else { Write-Host "(todos)" -NoNewline -ForegroundColor DarkGray }

        $sortTitle = switch ($SortMode) {
            'DATA'    { 'Data (Mais recentes)' }
            'TAMANHO' { 'Tamanho (Maiores)' }
            'USO'     { 'Ultimo Uso (Mais recentes)' }
            default   { 'Nome (A-Z)' }
        }
        $totalPages = [math]::Max(1, [math]::Ceiling($Apps.Count / $PageSize))
        Write-Host "  |  Ordenacao: " -NoNewline -ForegroundColor DarkGray
        Write-Host "[$sortTitle]" -NoNewline -ForegroundColor Cyan
        Write-Host "  |  Pag: $($Page + 1)/$totalPages" -ForegroundColor DarkGray
        Write-Host ""

        $startIdx = $Page * $PageSize
        $endIdx   = [math]::Min($startIdx + $PageSize - 1, $Apps.Count - 1)

        if ($Apps.Count -gt 0) {
            for ($i = $startIdx; $i -le $endIdx; $i++) {
                $app       = $Apps[$i]
                $numLabel  = "[$($i + 1)]".PadRight(6)
                $nameShort = $app.DisplayName
                if ($nameShort.Length -gt 28) { $nameShort = $nameShort.Substring(0,25) + '...' }
                $nameCol   = $nameShort.PadRight(28)
                $ver       = if ($app.DisplayVersion) {
                    $v = $app.DisplayVersion
                    if ($v.Length -gt 10) { $v = $v.Substring(0,10) }
                    $v.PadRight(11)
                } else { ''.PadRight(11) }

                $sizeCol   = ("Tam: " + $app.SizeLabel).PadRight(12)
                $instColor = if ($app.InstallDate -ne '--/--/----') { 'Yellow' } else { 'DarkGray' }
                $useColor  = if ($app.LastUsed    -ne '--/--/----') { 'Cyan'   } else { 'DarkGray' }
                $sizeColor = if ($app.SizeLabel   -ne '--')         { 'Yellow' } else { 'DarkGray' }

                Write-Host "  $numLabel" -NoNewline -ForegroundColor Cyan
                Write-Host $nameCol     -NoNewline -ForegroundColor White
                Write-Host $ver         -NoNewline -ForegroundColor DarkGray
                Write-Host $sizeCol     -NoNewline -ForegroundColor $sizeColor
                Write-Host ' Inst:'     -NoNewline -ForegroundColor DarkGray
                Write-Host $app.InstallDate -NoNewline -ForegroundColor $instColor
                Write-Host ' Uso:'      -NoNewline -ForegroundColor DarkGray
                Write-Host $app.LastUsed -ForegroundColor $useColor
            }
        } else {
            Write-Host "  Nenhum programa encontrado para este filtro." -ForegroundColor DarkYellow
        }

        Write-Host ""
        Write-Host "  =======================================================================================" -ForegroundColor DarkGray
        Write-Host "  Total: $($Apps.Count) programa(s) encontrado(s)" -ForegroundColor White
        Write-Host ""

        Write-Host "  " -NoNewline
        Write-Host " NUM " -NoNewline -BackgroundColor DarkCyan    -ForegroundColor Black
        Write-Host " Selecionar  " -NoNewline -ForegroundColor Cyan
        Write-Host " N/P " -NoNewline -BackgroundColor DarkBlue    -ForegroundColor White
        Write-Host " Prox/Ant  " -NoNewline -ForegroundColor Blue
        Write-Host " F " -NoNewline -BackgroundColor DarkYellow  -ForegroundColor Black
        Write-Host " Filtrar  " -NoNewline -ForegroundColor Yellow
        Write-Host " O " -NoNewline -BackgroundColor DarkMagenta -ForegroundColor White
        Write-Host " Ordenar  " -NoNewline -ForegroundColor Magenta
        Write-Host " L " -NoNewline -BackgroundColor DarkGreen   -ForegroundColor Black
        Write-Host " Limpar  " -NoNewline -ForegroundColor Green
        Write-Host " 0 " -NoNewline -BackgroundColor DarkRed     -ForegroundColor White
        Write-Host " Voltar" -ForegroundColor Red
        Write-Host ""
    }

    $filter   = ''
    $sortMode = 'NOME'
    $page     = 0
    $pageSize = 18

    Write-Host ""
    Write-Host "  Carregando lista de programas instalados..." -ForegroundColor DarkGray
    $allApps = @(Get-InstalledApps)

    while ($true) {
        $filtered = if ($filter) {
            @($allApps | Where-Object { $_.DisplayName -match [regex]::Escape($filter) })
        } else {
            $allApps
        }

        $sorted = switch ($sortMode) {
            'DATA'    { @($filtered | Sort-Object { $_.InstallDateRaw } -Descending) }
            'TAMANHO' { @($filtered | Sort-Object { $_.EstimatedSizeKB } -Descending) }
            'USO'     { @($filtered | Sort-Object { $_.LastUsedRaw } -Descending) }
            default   { @($filtered | Sort-Object DisplayName) }
        }

        $totalPages = [math]::Max(1, [math]::Ceiling($sorted.Count / $pageSize))
        if ($page -ge $totalPages) { $page = $totalPages - 1 }
        if ($page -lt 0) { $page = 0 }

        Show-AppList -Apps $sorted -Filter $filter -SortMode $sortMode -Page $page -PageSize $pageSize

        $userChoice = (Read-Host '  Opcao').Trim().ToUpper()

        switch ($userChoice) {
            '0' { return }
            'N' { if ($page -lt ($totalPages - 1)) { $page++ } }
            'P' { if ($page -gt 0) { $page-- } }
            'F' {
                Write-Host '  Digite parte do nome para filtrar: ' -NoNewline -ForegroundColor Yellow
                $filter = (Read-Host '').Trim()
                $page = 0
            }
            'O' {
                Write-Host ""
                Write-Host "  Ordenar por: [1] Nome (A-Z) | [2] Data de Instalacao | [3] Tamanho | [4] Ultimo Uso" -ForegroundColor Magenta
                $sOpt = (Read-Host '  Escolha o criterio (1-4)').Trim()
                switch ($sOpt) {
                    '1' { $sortMode = 'NOME' }
                    '2' { $sortMode = 'DATA' }
                    '3' { $sortMode = 'TAMANHO' }
                    '4' { $sortMode = 'USO' }
                    default { Write-Host "  Opcao invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
                }
                $page = 0
            }
            'L' { $filter = ''; $sortMode = 'NOME'; $page = 0 }
            default {
                $num = 0
                if ([int]::TryParse($userChoice, [ref]$num) -and $num -ge 1 -and $num -le $sorted.Count) {
                    $chosen = $sorted[$num - 1]

                    Show-Header
                    Write-Host ""
                    Write-Host "  CONFIRMAR DESINSTALACAO" -ForegroundColor Red
                    Write-Host "  ----------------------------------------------------------------------" -ForegroundColor DarkGray
                    Write-Host ""
                    Write-Host "  Programa : " -NoNewline -ForegroundColor White
                    Write-Host $chosen.DisplayName -ForegroundColor Yellow
                    Write-Host "  Versao   : " -NoNewline -ForegroundColor White
                    Write-Host $(if ($chosen.DisplayVersion) { $chosen.DisplayVersion } else { 'desconhecida' }) -ForegroundColor DarkGray
                    Write-Host "  Editor   : " -NoNewline -ForegroundColor White
                    Write-Host $(if ($chosen.Publisher) { $chosen.Publisher } else { 'desconhecido' }) -ForegroundColor DarkGray
                    Write-Host "  Local    : " -NoNewline -ForegroundColor White
                    Write-Host $(if ($chosen.InstallLocation) { $chosen.InstallLocation } else { 'nao identificado' }) -ForegroundColor DarkGray
                    Write-Host ""
                    Write-Host "  " -NoNewline
                    Write-Host " 1 " -NoNewline -BackgroundColor DarkYellow -ForegroundColor Black
                    Write-Host "  Remover somente o programa" -ForegroundColor Yellow
                    Write-Host "  " -NoNewline
                    Write-Host " 2 " -NoNewline -BackgroundColor DarkRed    -ForegroundColor White
                    Write-Host "  Remover programa + limpar pastas residuais (com confirmacao)" -ForegroundColor Red
                    Write-Host "  " -NoNewline
                    Write-Host " 0 " -NoNewline -BackgroundColor DarkGray   -ForegroundColor White
                    Write-Host "  Cancelar" -ForegroundColor DarkGray
                    Write-Host ""

                    $confirmOpt = (Read-Host '  Escolha').Trim()
                    if ($confirmOpt -ne '1' -and $confirmOpt -ne '2') {
                        Write-Host "  Operacao cancelada." -ForegroundColor DarkGray
                        Start-Sleep -Seconds 1
                        continue
                    }

                    $doCleanup = ($confirmOpt -eq '2')
                    if ($doCleanup) {
                        Write-Host ""
                        Invoke-RestorePointPrompt -ActionLabel "Desinstalacao de $($chosen.DisplayName)"
                    }

                    Show-Header
                    Write-Host ""
                    Write-Host "  DESINSTALANDO: $($chosen.DisplayName)" -ForegroundColor Red
                    Write-Host "  ----------------------------------------------------------------------" -ForegroundColor DarkGray
                    Write-Host ""

                    $uninstallOk = $false
                    Write-Host "  [1/3] Tentando desinstalar via winget..." -ForegroundColor White
                    $wingetProc = Start-Process winget -ArgumentList (
                        "uninstall --name `"$($chosen.DisplayName)`" --silent --accept-source-agreements --purge --force"
                    ) -PassThru -WindowStyle Hidden -ErrorAction SilentlyContinue

                    if ($wingetProc) {
                        $null = $wingetProc.Handle
                        $wingetProc.WaitForExit()
                        $uninstallOk = ($wingetProc.ExitCode -eq 0)
                        if ($uninstallOk) { Write-Host "  [OK] Removido via Winget." -ForegroundColor Green }
                    }

                    if (-not $uninstallOk) {
                        Write-Host "  [2/3] Tentando via desinstalador nativo..." -ForegroundColor White
                        $uStr = if ($chosen.QuietUninstallString) { $chosen.QuietUninstallString } else { $chosen.UninstallString }
                        if ($uStr) {
                            try {
                                if ($uStr -match '^msiexec') {
                                    $msiArgs = ($uStr -replace 'msiexec\.exe', '').Trim() + ' /quiet /norestart'
                                    Start-Process msiexec -ArgumentList $msiArgs -Wait -WindowStyle Hidden
                                } else {
                                    Start-Process cmd -ArgumentList "/c `"$uStr`"" -Wait -WindowStyle Hidden
                                }
                                Write-Host "  [OK] Desinstalador nativo executado." -ForegroundColor Green
                                $uninstallOk = $true
                            } catch {
                                Write-Host "  [AVISO] Nao foi possivel executar o desinstalador nativo." -ForegroundColor DarkYellow
                            }
                        } else {
                            Write-Host "  [AVISO] Nenhum desinstalador encontrado no registro." -ForegroundColor DarkYellow
                        }
                    }

                    if ($doCleanup) {
                        Write-Host ""
                        Write-Host "  [3/3] Procurando pastas residuais seguras..." -ForegroundColor White
                        $leftovers = @(Find-SafeLeftovers -AppName $chosen.DisplayName -InstallLocation $chosen.InstallLocation)
                        if ($leftovers.Count -gt 0) {
                            Write-Host "  Pastas encontradas:" -ForegroundColor Yellow
                            foreach ($lf in $leftovers) { Write-Host "   - $lf" -ForegroundColor DarkYellow }
                            Write-Host ""
                            $delAns = (Read-Host "  Confirma a exclusao permanente das pastas acima? [S/N]").Trim().ToUpper()
                            if ($delAns -eq 'S') {
                                $removed = 0
                                foreach ($lf in $leftovers) {
                                    try {
                                        Remove-Item $lf -Recurse -Force -ErrorAction Stop
                                        Write-Host "  [LIMPO] $lf" -ForegroundColor Green
                                        $removed++
                                    } catch {
                                        Write-Host "  [SKIP]  $lf (em uso ou sem permissao)" -ForegroundColor DarkGray
                                    }
                                }
                                Write-WinForgeLog "Leftovers removidos para $($chosen.DisplayName): $removed/$($leftovers.Count)" "OK"
                            } else {
                                Write-Host "  [INFO] Exclusao de pastas residuais cancelada." -ForegroundColor DarkGray
                            }
                        } else {
                            Write-Host "  [OK] Nenhuma pasta residual encontrada." -ForegroundColor DarkGray
                        }
                    }

                    Write-Host ""
                    Write-Host "  ============================================================" -ForegroundColor Cyan
                    Write-Host "  [CONCLUIDO] Processo finalizado para $($chosen.DisplayName)!" -ForegroundColor Green
                    Write-Host "  ============================================================" -ForegroundColor Cyan
                    Write-Host ""
                    Write-Host "  Pressione qualquer tecla para voltar a lista..." -ForegroundColor DarkGray
                    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')

                    Write-Host "  Atualizando lista..." -ForegroundColor DarkGray
                    $allApps = @(Get-InstalledApps)
                } else {
                    Write-Host "  [!] Numero invalido." -ForegroundColor Red
                    Start-Sleep -Seconds 1
                }
            }
        }
    }
}

# ============================================================
#  OPCAO [12] - CRIAR ATALHO NA AREA DE TRABALHO
# ============================================================
function Create-DesktopShortcut {
    Show-Section "CRIAR ATALHO NA AREA DE TRABALHO"

    $targetDir = "$env:ProgramData\WinForge"
    if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }

    if ($Script:SelfPath -and (Test-Path $Script:SelfPath)) {
        Copy-Item -Path $Script:SelfPath -Destination "$targetDir\WinForge.ps1" -Force
        Write-Host "  [OK] Script copiado para $targetDir\WinForge.ps1" -ForegroundColor Green
    } else {
        Write-Host "  Baixando versao permanente do GitHub..." -ForegroundColor Yellow
        try {
            Invoke-WebRequest -Uri "$($Script:RawBaseUrl)/WinForge.ps1" `
                -OutFile "$targetDir\WinForge.ps1" -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
            Write-Host "  [OK] Script baixado para $targetDir\WinForge.ps1" -ForegroundColor Green
        } catch {
            Write-Host "  [AVISO] Nao foi possivel baixar o script permanente: $($_.Exception.Message)" -ForegroundColor DarkYellow
        }
    }

    $desktopPath  = [Environment]::GetFolderPath("Desktop")
    $shortcutPath = "$desktopPath\WinForge.lnk"

    try {
        $wshShell = New-Object -ComObject WScript.Shell
        $shortcut = $wshShell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath       = "powershell.exe"
        $shortcut.Arguments        = "-NoProfile -ExecutionPolicy Bypass -File `"$targetDir\WinForge.ps1`""
        $shortcut.WorkingDirectory = $targetDir
        $shortcut.Description      = "WinForge - Pos-Formatacao Automatica para Windows 10/11"
        $shortcut.IconLocation     = "$env:SystemRoot\System32\shell32.dll,15"
        $shortcut.Save()

        # Define flag para rodar como Administrador (Byte 21 = 0x20)
        $bytes = [System.IO.File]::ReadAllBytes($shortcutPath)
        $bytes[21] = $bytes[21] -bor 0x20
        [System.IO.File]::WriteAllBytes($shortcutPath, $bytes)

        Write-Host ""
        Write-Host "  ============================================================" -ForegroundColor Cyan
        Write-Host "  [CONCLUIDO] Atalho 'WinForge' criado na Area de Trabalho!" -ForegroundColor Green
        Write-Host "  [PATH] $shortcutPath" -ForegroundColor DarkGray
        Write-Host "  ============================================================" -ForegroundColor Cyan
    } catch {
        Write-Host "  [ERRO] Nao foi possivel criar o atalho: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ============================================================
#  OPCAO [13] - ATUALIZAR TODOS OS PROGRAMAS
# ============================================================
function Update-AllPrograms {
    Show-Section "ATUALIZAR TODOS OS PROGRAMAS (WINGET)"
    if (-not (Ensure-WingetReady)) { return }

    Write-Host "  Verificando e atualizando todos os programas suportados..." -ForegroundColor White
    Write-Host "  (Isso pode levar alguns minutos conforme o numero de atualizacoes)" -ForegroundColor DarkGray
    Write-Host ""

    try {
        & winget upgrade --all --silent --accept-source-agreements --accept-package-agreements --disable-interactivity
        Write-Host ""
        Write-Host "  [CONCLUIDO] Verificacao/atualizacao concluida!" -ForegroundColor Green
        Write-WinForgeLog "winget upgrade --all executado" "OK"
    } catch {
        Write-Host "  [ERRO] Falha ao atualizar programas: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ============================================================
#  OPCAO [14] - LIMPEZA POS-FORMATACAO
# ============================================================
function Invoke-PostFormatCleanup {
    Show-Section "LIMPEZA POS-FORMATACAO (TEMP, UPDATE CACHE, LIXEIRA)"

    $freedBytes = [long]0
    $targets = @(
        @{ Label="Arquivos temporarios do usuario (%TEMP%)"; Path=$env:TEMP }
        @{ Label="Arquivos temporarios do Windows (Windows\Temp)"; Path="$env:SystemRoot\Temp" }
        @{ Label="Cache de instalacao do Windows Update"; Path="$env:SystemRoot\SoftwareDistribution\Download" }
    )

    foreach ($t in $targets) {
        if (Test-Path $t.Path) {
            Write-Host "  Limpando: $($t.Label)..." -ForegroundColor Yellow
            $items = Get-ChildItem -Path $t.Path -Force -ErrorAction SilentlyContinue
            foreach ($it in $items) {
                # Preserva a pasta de log do WinForge atual
                if ($it.FullName -ieq $Script:LogDir) { continue }
                try {
                    if (-not $it.PSIsContainer) { $freedBytes += $it.Length }
                    Remove-Item -Path $it.FullName -Recurse -Force -ErrorAction Stop
                } catch { }
            }
            Write-Host "  [OK] $($t.Label) limpo." -ForegroundColor Green
        }
    }

    Write-Host "  Esvaziando Lixeira..." -ForegroundColor Yellow
    try {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-Host "  [OK] Lixeira esvaziada." -ForegroundColor Green
    } catch {
        Write-Host "  [AVISO] Nao foi possivel esvaziar a lixeira." -ForegroundColor DarkYellow
    }

    $freedMB = [math]::Round($freedBytes / 1MB, 2)
    Write-Host ""
    Write-Host "  [CONCLUIDO] Limpeza finalizada (~$freedMB MB de arquivos diretos liberados)!" -ForegroundColor Green
    Write-WinForgeLog "Limpeza pos-formatacao executada (~$freedMB MB)" "OK"
}

# ============================================================
#  OPCAO [88] - ABRIR GITHUB
# ============================================================
function Open-GitHub {
    Show-Section "ABRINDO GITHUB"
    Write-Host "  Abrindo https://glaycon.github.io no navegador padrao..." -ForegroundColor White
    try {
        Start-Process "https://glaycon.github.io"
        Write-Host "  [OK] Pagina aberta com sucesso!" -ForegroundColor Green
    } catch {
        Write-Host "  [ERRO] Nao foi possivel abrir o navegador: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ============================================================
#  LOOP PRINCIPAL DO MENU
# ============================================================
function Start-MainMenu {
    while ($true) {
        Show-Menu
        $choice = (Read-Host "  Digite o numero da opcao desejada").Trim().ToUpper()

        switch ($choice) {
            "1"  { Install-EssentialPrograms }
            "2"  { Update-DriversWindowsUpdate; Pause-AndReturn }
            "3"  { Install-DriverBooster;        Pause-AndReturn }
            "4"  { Install-ProfileBasic;         Pause-AndReturn }
            "5"  { Install-ProfileGamer;         Pause-AndReturn }
            "6"  { Install-ProfileDev;           Pause-AndReturn }
            "7"  { Apply-PerformanceTweaks;      Pause-AndReturn }
            "8"  { Remove-Bloatware;             Pause-AndReturn }
            "9"  { Optimize-Network;             Pause-AndReturn }
            "10" { Apply-Extras;                 Pause-AndReturn }
            "11" { Uninstall-AnyProgram }
            "12" { Create-DesktopShortcut;       Pause-AndReturn }
            "13" { Update-AllPrograms;           Pause-AndReturn }
            "14" { Invoke-PostFormatCleanup;     Pause-AndReturn }
            "15" { Install-ArtCraftSuite }
            "16" { Invoke-FixDriverBooster;      Pause-AndReturn }
            "U"  { Update-WinForgeSelf;          Pause-AndReturn }
            "88" { Open-GitHub;                  Pause-AndReturn }
            "0"  {
                Show-Header
                Write-Host ""
                Write-Host "  Ate logo! Script encerrado por $env:USERNAME." -ForegroundColor Cyan
                Write-Host "  Desenvolvido por Glaycon Oliveira | https://glaycon.github.io" -ForegroundColor DarkYellow
                Write-Host ""
                exit 0
            }
            default {
                Write-Host ""
                Write-Host "  [!] Opcao invalida. Digite um numero do menu acima." -ForegroundColor Red
                Start-Sleep -Seconds 2
            }
        }
    }
}

# ============================================================
#  PONTO DE ENTRADA
# ============================================================
if (-not $TestMode) {
    Start-MainMenu
}
