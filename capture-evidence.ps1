#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$WithTunnel,
    [ValidateSet('msedge','chrome')][string]$Browser = 'msedge',
    [ValidateSet('auto','quic','http2')][string]$Protocol = 'auto',
    [ValidateRange(1024,65535)][int]$Port = 8765
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$failed = $false
function Invoke-EvidenceNative {
    param([string]$Executable, [string[]]$Arguments, [switch]$Quiet)
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = -1
    $output = @(& { & $Executable @Arguments } 2>&1)
    $code = $global:LASTEXITCODE
    if ($code -ne 0) {
        $match = [regex]::Match(($output -join "`n"), '\b(EACCES|ECONNREFUSED|ENOTFOUND|ETIMEDOUT)\b')
        $detail = if ($match.Success) { ", $($match.Value)" } else { '' }
        throw "Evidence command failed (exit $code$detail). Check browser and network availability."
    }
    if (-not $Quiet) { $output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { Write-Host $_ } }
}

try {
    $root = (Get-Location).ProviderPath
    if ($root -ne $PSScriptRoot -or (Split-Path -Leaf $root) -ine 'L10-Fullstack' -or
        -not (Test-Path -LiteralPath 'DEPLOYMENT.md' -PathType Leaf)) {
        throw 'Run this script from the L10-Fullstack project root.'
    }
    foreach ($dir in 'screens','.phase1-tools','.phase1-tools/evidence-browser') {
        if ((Test-Path -LiteralPath $dir) -and
            ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Use regular workspace directories for screenshots and browser tooling.'
        }
    }
    $version = '1.57.0'
    $node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
    $prefix = Join-Path $root '.phase1-tools/evidence-browser'
    $manifest = Join-Path $prefix 'node_modules/playwright/package.json'
    if (-not (Test-Path -LiteralPath $manifest -PathType Leaf) -or
        (Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json).version -cne $version) {
        Write-Host "Installing Playwright $version in the ignored evidence tools folder."
        $npm = (Get-Command npm.cmd -CommandType Application | Select-Object -First 1).Source
        Invoke-EvidenceNative $npm @('install','--prefix',$prefix,'--no-save','--no-package-lock',
            '--registry=https://registry.npmjs.org/','--fetch-retries=0','--fetch-timeout=30000',
            '--cache',(Join-Path $root '.phase1-tools/npm-cache'),"playwright@$version") -Quiet
    }
    if ((Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json).version -cne $version) {
        throw 'The installed Playwright version differs from the evidence tool pin.'
    }
    Write-Host 'Verifying production responses and capturing browser evidence.'
    Invoke-EvidenceNative $node @('dev/capture-evidence.cjs','production',$Browser)
    if ($WithTunnel) {
        Write-Host 'Running the separate Quick Tunnel experiment with desktop browser captures.'
        $powershell = Join-Path $PSHOME 'powershell.exe'
        Invoke-EvidenceNative $powershell @('-NoProfile','-File','run-tunnel-demo.ps1',
            '-BrowserEvidence','-Browser',$Browser,'-Port',"$Port",'-Protocol',$Protocol)
    }
    Write-Host 'Evidence files and capture methods are in screens/. Review them before publication.'
} catch {
    $failed = $true
    if ($_.FullyQualifiedErrorId -eq $_.Exception.Message) { Write-Host $_.Exception.Message }
    else { Write-Host "Capture stopped ($($_.Exception.GetType().Name), line $($_.InvocationInfo.ScriptLineNumber))." }
}
if ($failed) { exit 1 }
exit 0
