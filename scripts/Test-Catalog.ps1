<#
.SYNOPSIS
    Valida a integridade do catalogo e links do WinForge.
.DESCRIPTION
    Verifica sintaxe AST dos scripts PowerShell, sincronizacao entre WinForge.ps1 e catalog.json,
    existencia de todos os IDs no repositorio Winget e disponibilidade HTTP das URLs de instaladores e fallbacks.
#>
param(
    [switch]$SkipHttpCheck,
    [switch]$StrictUrls
)

$ErrorActionPreference = "Continue"
$repoRoot = Split-Path -Parent $PSScriptRoot

Write-Host "=== 1. Validacao Sintatica (PowerShell AST) ===" -ForegroundColor Cyan
$scripts = @(
    (Join-Path $repoRoot "install.ps1"),
    (Join-Path $repoRoot "WinForge.ps1"),
    (Join-Path $repoRoot "scripts\Test-Catalog.ps1")
)
foreach ($sf in $scripts) {
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($sf, [ref]$null, [ref]$errors) | Out-Null
    if ($errors -and $errors.Count -gt 0) {
        Write-Host "[FAIL] Erro de sintaxe em $sf" -ForegroundColor Red
        $errors | ForEach-Object { Write-Host "  Linha $($_.Extent.StartLineNumber): $($_.Message)" -ForegroundColor Red }
        exit 1
    }
    Write-Host "[OK] AST valido: $(Split-Path $sf -Leaf)" -ForegroundColor Green
}

Write-Host ""
Write-Host "=== 2. Carregando Catalogo e Verificando Sincronizacao ===" -ForegroundColor Cyan
. (Join-Path $repoRoot "WinForge.ps1") -TestMode
$embedded = @(Get-DefaultProgramCatalog)
$artCraft = @(Get-ArtCraftCatalog)
$jsonPath = Join-Path $repoRoot "catalog.json"

if (-not (Test-Path $jsonPath)) {
    Write-Host "[FAIL] catalog.json nao encontrado." -ForegroundColor Red
    exit 1
}

$jsonObj = (Get-Content $jsonPath -Raw -Encoding UTF8).TrimStart([char]0xFEFF) | ConvertFrom-Json
$jsonCatalog = if ($jsonObj -is [System.Array]) { $jsonObj } else { @($jsonObj.Items) }
if ($embedded.Count -ne $jsonCatalog.Count) {
    Write-Host "[FAIL] Dessincronizacao: WinForge.ps1 tem $($embedded.Count) itens e catalog.json tem $($jsonCatalog.Count)." -ForegroundColor Red
    exit 1
}
Write-Host "[OK] Catalogo sincronizado ($($embedded.Count) essenciais + $($artCraft.Count) ArtCraft)." -ForegroundColor Green

# Inclui pacotes extras dos perfis e Driver Booster que nao estao no catalogo principal
$extraPackages = @(
    [PSCustomObject]@{ Name="Driver Booster (IObit)";    WingetId="IObit.DriverBooster";       Source="winget"; FallbackTarget="https://www.iobit.com/en/driver-booster.php" }
    [PSCustomObject]@{ Name="DirectX Runtime";           WingetId="Microsoft.DirectX";         Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="VC++ Redist 2015-2022 x64"; WingetId="Microsoft.VCRedist.2015+.x64"; Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="VC++ Redist 2015-2022 x86"; WingetId="Microsoft.VCRedist.2015+.x86"; Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="Visual Studio Code";        WingetId="Microsoft.VisualStudioCode"; Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="Git";                       WingetId="Git.Git";                   Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="Node.js LTS";               WingetId="OpenJS.NodeJS.LTS";         Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="Docker Desktop";            WingetId="Docker.DockerDesktop";      Source="winget"; FallbackTarget="" }
    [PSCustomObject]@{ Name="PowerShell 7";              WingetId="Microsoft.PowerShell";      Source="winget"; FallbackTarget="" }
)

$allToTest = @($embedded) + @($artCraft) + @($extraPackages)
$seenKeys = [System.Collections.Generic.HashSet[string]]::new()
$uniqueToTest = foreach ($item in $allToTest) {
    $key = "$($item.Source)::$($item.WingetId)"
    if ($seenKeys.Add($key)) { $item }
}
$missingIds = @()
$brokenUrls = @()

Write-Host ""
Write-Host "=== 3. Validando $($uniqueToTest.Count) Pacotes Unicos (Winget + GitHub Releases) ===" -ForegroundColor Cyan

foreach ($pkg in $uniqueToTest) {
    if ($pkg.Source -eq "github") {
        try {
            $prefix = if ($pkg.FallbackArgs) { $pkg.FallbackArgs } else { ($pkg.WingetId -split '/')[-1] }
            $msiUrl = Resolve-GitHubReleaseMsi -RepoSlug $pkg.WingetId -AssetPrefix $prefix
            if (-not $SkipHttpCheck) {
                $req = [System.Net.HttpWebRequest]::Create($msiUrl)
                $req.Method = "HEAD"
                $req.Timeout = 8000
                $resp = $req.GetResponse()
                $code = [int]$resp.StatusCode
                $resp.Close()
                Write-Host "[OK] $($pkg.WingetId) -> GitHub MSI (HTTP $code)" -ForegroundColor Green
            } else {
                Write-Host "[OK] $($pkg.WingetId) -> $msiUrl" -ForegroundColor Green
            }
        } catch {
            Write-Host "[FAIL] $($pkg.WingetId) -> $($_.Exception.Message)" -ForegroundColor Red
            $missingIds += $pkg
        }
        continue
    }

    if ($pkg.Source -eq "direct") {
        if ($pkg.WingetId -match '/assets/([^/?]+)$') {
            $localAsset = Join-Path $repoRoot "assets\$($matches[1])"
            if (Test-Path $localAsset) {
                Write-Host "[OK] $($pkg.Name) -> asset local ($($matches[1]))" -ForegroundColor Green
                continue
            }
        }
        try {
            $req = [System.Net.HttpWebRequest]::Create($pkg.WingetId)
            $req.Method = "HEAD"
            $req.Timeout = 8000
            $resp = $req.GetResponse()
            $code = [int]$resp.StatusCode
            $resp.Close()
            Write-Host "[OK] $($pkg.Name) -> Direct URL (HTTP $code)" -ForegroundColor Green
        } catch {
            Write-Host "[FAIL] $($pkg.Name) -> $($_.Exception.Message)" -ForegroundColor Red
            $missingIds += $pkg
        }
        continue
    }

    $wgArgs = @("show", "--id", $pkg.WingetId, "--exact", "--accept-source-agreements")
    if ($pkg.Source) { $wgArgs += @("--source", $pkg.Source) }

    $out = & winget @wgArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[FAIL] ID inexistente: $($pkg.Name) [$($pkg.WingetId)]" -ForegroundColor Red
        $missingIds += $pkg
        continue
    }

    if (-not $SkipHttpCheck) {
        $urlLine = $out | Select-String "URL do instalador:|Installer Url:" | Select-Object -First 1
        if ($urlLine) {
            $url = ($urlLine.ToString() -replace '^.*?:\s*', '').Trim()
            try {
                $req = [System.Net.HttpWebRequest]::Create($url)
                $req.Method = "HEAD"
                $req.Timeout = 8000
                $req.UserAgent = "WinGet/1.8"
                $resp = $req.GetResponse()
                $code = [int]$resp.StatusCode
                $resp.Close()
                Write-Host "[OK] $($pkg.WingetId) (HTTP $code)" -ForegroundColor Green
            } catch {
                Write-Host "[WARN] $($pkg.WingetId) -> URL do manifesto falhou ($url): $($_.Exception.Message)" -ForegroundColor Yellow
                $brokenUrls += [PSCustomObject]@{ Package=$pkg.WingetId; Url=$url; Error=$_.Exception.Message }
            }
        } else {
            Write-Host "[OK] $($pkg.WingetId) (Store / sem URL direta)" -ForegroundColor Green
        }
    } else {
        Write-Host "[OK] $($pkg.WingetId)" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "=== Resumo ===" -ForegroundColor Cyan
Write-Host "IDs faltando : $($missingIds.Count)" -ForegroundColor $(if ($missingIds.Count -eq 0) { "Green" } else { "Red" })
Write-Host "URLs com erro: $($brokenUrls.Count)" -ForegroundColor $(if ($brokenUrls.Count -eq 0) { "Green" } else { "Yellow" })

if ($missingIds.Count -gt 0) {
    exit 1
}
if ($StrictUrls -and $brokenUrls.Count -gt 0) {
    exit 2
}
exit 0
