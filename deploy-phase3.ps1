#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^(?:[a-fA-F0-9]{32})?$')][string]$AccountId = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    # Native commands update the global automatic variable in PowerShell 5.1.
    $global:LASTEXITCODE = -1
    $output = @(& { & $Executable @Arguments } 2>&1)
    $code = $global:LASTEXITCODE
    # In Windows PowerShell 5.1, redirected native stderr arrives as ErrorRecord objects.
    $stdout = ($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    $stderr = ($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } |
        ForEach-Object { $_.Exception.Message }) -join "`n"
    [pscustomobject]@{ Code = $code; Stdout = $stdout; Stderr = $stderr }
}

function Get-NativeFailure {
    param($Result)
    $diagnostic = "$($Result.Stderr)`n$($Result.Stdout)"
    $status = [regex]::Match($diagnostic, '(?i)\bHTTP(?:\s+status)?\s*[:=]?\s*([45][0-9]{2})\b')
    $apiCode = [regex]::Match($diagnostic, '\[code:\s*([0-9]{4,9})\]')
    $systemCode = [regex]::Match($diagnostic, '\b(EACCES|EPERM|ENOENT|EAI_AGAIN|ENOTFOUND|ECONNREFUSED|ECONNRESET|ETIMEDOUT|ERR_ASSERTION|ERR_MODULE_NOT_FOUND|EUSAGE|EBADENGINE)\b')
    $details = @("exit $($Result.Code)")
    if ($Result.Code -eq -1) { $details += 'native command did not start' }
    if ($status.Success) { $details += "HTTP $($status.Groups[1].Value)" }
    if ($apiCode.Success) { $details += "Cloudflare code $($apiCode.Groups[1].Value)" }
    if ($systemCode.Success) { $details += $systemCode.Value }
    $details -join ', '
}

function Invoke-Checked {
    param([string]$Executable, [string[]]$Arguments, [string]$Failure)
    $result = Invoke-Native $Executable $Arguments
    if ($result.Code -ne 0) { throw "$Failure ($(Get-NativeFailure $result))." }
    $result.Stdout
}

function Invoke-Wrangler {
    param([string[]]$Arguments, [string]$Failure)
    Invoke-Checked $node (@($cli) + $Arguments) $Failure
}

function Convert-WranglerJson {
    param([string]$Text, [string]$Command)
    # Some CLI output contains ANSI styling or a banner around the stdout payload.
    $clean = [regex]::Replace($Text, ([string][char]27 + '\[[0-?]*[ -/]*[@-~]'), '').Trim()
    try {
        $data = ConvertFrom-Json -InputObject $clean
    } catch {
        $frame = [regex]::Match($clean, '(?ms)^[ \t]*(?<json>\{.*\}|\[.*\])[ \t]*\r?$')
        if (-not $frame.Success) { throw "Wrangler $Command did not return JSON on stdout." }
        try {
            $data = ConvertFrom-Json -InputObject $frame.Groups['json'].Value
        } catch {
            throw "Wrangler $Command returned malformed JSON on stdout."
        }
    }
    return ,$data
}

function Convert-WranglerIdentity {
    param([string]$Text)
    $identity = Convert-WranglerJson $Text 'whoami'
    if ($identity -isnot [pscustomobject] -or -not $identity.PSObject.Properties['loggedIn'] -or
        $identity.loggedIn -isnot [bool]) {
        throw 'Wrangler whoami did not return an authentication status.'
    }
    $identity
}

function Confirm-WranglerInstallation {
    $verify = @'
const fs = require('node:fs');
const pinned = process.argv[1];
let lock, installed;
try { lock = JSON.parse(fs.readFileSync('package-lock.json', 'utf8')); }
catch { process.exit(21); }
try { installed = JSON.parse(fs.readFileSync('node_modules/wrangler/package.json', 'utf8')); }
catch { process.exit(22); }
const root = lock?.packages?.[''];
const entry = lock?.packages?.['node_modules/wrangler'];
if (root?.devDependencies?.wrangler !== pinned || entry?.version !== pinned ||
    entry.resolved !== 'https://registry.npmjs.org/wrangler/-/wrangler-' + pinned + '.tgz' ||
    !/^sha512-[A-Za-z0-9+/=]+$/.test(entry.integrity)) process.exit(23);
if (installed?.name !== 'wrangler' || installed.version !== pinned) process.exit(24);
if (installed.bin?.wrangler?.replace(/^\.\//, '') !== 'bin/wrangler.js') process.exit(25);
'@
    $verification = Invoke-Native $node @('-e', $verify, $pinned)
    switch ($verification.Code) {
        0 { break }
        21 { throw 'Node.js could not read package-lock.json as valid JSON.' }
        22 { throw 'Node.js could not read the installed Wrangler package manifest.' }
        23 { throw 'The lockfile pin, npm tarball URL, or integrity entry does not match Wrangler in package.json.' }
        24 { throw 'The installed Wrangler package name or version does not match package.json.' }
        25 { throw 'The installed package does not declare the expected Wrangler entry point.' }
        default { throw "Node.js could not verify the Wrangler installation ($(Get-NativeFailure $verification))." }
    }
    # The package metadata is authoritative. The CLI may decorate its version output.
    $null = Invoke-Wrangler @('--version') 'The installed Wrangler CLI could not run'
}

function Get-PagesProject {
    $json = Invoke-Wrangler @('pages', 'project', 'list', '--json') 'Could not inspect Pages projects'
    $projects = Convert-WranglerJson $json 'pages project list'
    if ($projects -isnot [array]) { throw 'Wrangler pages project list returned an unexpected JSON shape.' }
    foreach ($project in $projects) {
        if ($project.'Project Name' -ceq $pagesName) { return $project }
    }
    return $null
}

function Get-PagesUrl {
    param($Project)
    if ($null -eq $Project -or $Project.'Git Provider' -cne 'No') {
        throw 'Expected a Direct Upload Pages project.'
    }
    $domains = @($Project.'Project Domains' -split ',\s*' | Where-Object { $_ -cmatch '^[a-z0-9-]+\.pages\.dev$' })
    if ($domains.Count -ne 1) { throw 'Expected exactly one canonical pages.dev domain from Cloudflare.' }
    "https://$($domains[0])"
}

function Save-State {
    [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
}

$report = [ordered]@{
    Wrangler = 'Pending'
    Lockfile = 'Pending'
    Authentication = 'Pending'
    LocalTests = 'Pending'
    Worker = 'Pending'
    WorkerSmoke = 'Pending'
    Pages = 'Pending'
    ProductionSmoke = 'Pending'
    Browser = 'Manual or separate browser test pending'
    Result = 'Incomplete'
}
$oldAccount = $env:CLOUDFLARE_ACCOUNT_ID
$oldMetrics = $env:WRANGLER_SEND_METRICS
$failed = $false
try {
    $step = 'validate the project'
    Write-Host '[1/8] Validating project files and the Pages upload set.'
    $root = (Get-Location).ProviderPath
    if ((Split-Path -Leaf $root) -ine 'L10-Fullstack' -or $root -ne $PSScriptRoot) {
        throw 'Run this script from the L10-Fullstack project root.'
    }
    $manifest = Get-Content -LiteralPath package.json -Raw | ConvertFrom-Json
    $workerConfig = Get-Content -LiteralPath worker/wrangler.json -Raw | ConvertFrom-Json
    if ($manifest.name -cne 'liat-ai-mission-control' -or $workerConfig.name -cne 'liat-mission-api' -or
        $workerConfig.main -cne 'worker.js' -or $workerConfig.workers_dev -ne $true) {
        throw 'Project manifests do not match the expected Worker deployment.'
    }
    foreach ($key in $workerConfig.PSObject.Properties.Name) {
        if ($key -cnotin @('name', 'main', 'compatibility_date', 'workers_dev', 'preview_urls', 'send_metrics')) {
            throw 'Unexpected Worker configuration field. Review before deploying.'
        }
    }
    $site = Get-Item -LiteralPath site
    $assets = @(Get-ChildItem -LiteralPath site -Force)
    if (($site.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $assets.Count -ne 4) {
        throw 'Expected the four reviewed static files in a regular site directory.'
    }
    foreach ($asset in $assets) {
        if ($asset.PSIsContainer -or ($asset.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $asset.Name -cnotin @('index.html', 'style.css', 'app.js', 'config.js')) {
            throw 'Unexpected file in site. Review the production upload set.'
        }
    }
    if (@(Get-ChildItem -LiteralPath @('.', 'worker') -Force -File |
        Where-Object { $_.Name -match '^(\.env(?:\.|$)|\.dev\.vars(?:\.|$))' }).Count) {
        throw 'This project deploys without local environment or secret files. Move them out before running.'
    }
    if ($env:CLOUDFLARE_API_TOKEN -or $env:CLOUDFLARE_API_KEY -or $env:CF_API_TOKEN -or $env:CF_API_KEY) {
        throw 'Use a terminal without Cloudflare API credential environment variables for browser OAuth.'
    }
    $env:CLOUDFLARE_ACCOUNT_ID = $null
    $env:WRANGLER_SEND_METRICS = 'false'
    $workerName = $workerConfig.name
    $pagesName = 'liat-ai-mission-control'
    $workerPattern = '^https://' + [regex]::Escape($workerName) + '\.[a-z0-9-]+\.workers\.dev$'
    $node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
    $cli = Join-Path $root 'node_modules/wrangler/bin/wrangler.js'
    $pinned = $manifest.devDependencies.wrangler
    if ($pinned -notmatch '^4\.\d+\.\d+$') { throw 'Expected an exact Wrangler 4 version in package.json.' }

    $step = 'run local tests'
    Write-Host '[2/8] Running the local API and dashboard tests.'
    $null = Invoke-Checked $node @('--test', 'tests/api.test.mjs', 'tests/frontend.test.mjs') 'Local tests failed'
    $report.LocalTests = '24 tests passed'

    $step = 'install or verify the pinned Wrangler and lockfile'
    Write-Host "[3/8] Checking project-local Wrangler $pinned and package-lock.json."
    $hasLock = Test-Path -LiteralPath package-lock.json -PathType Leaf
    if (-not $hasLock -or -not (Test-Path -LiteralPath $cli -PathType Leaf)) {
        $npm = (Get-Command npm.cmd -CommandType Application | Select-Object -First 1).Source
        $install = if ($hasLock) { 'ci' } else { 'install' }
        Write-Host 'Installing Wrangler because the local CLI or lockfile is missing.'
        $null = Invoke-Checked $npm @($install, '--include=dev', '--package-lock', '--registry=https://registry.npmjs.org/',
            '--fetch-retries=0', '--fetch-timeout=30000') 'Could not install local Wrangler from the npm registry'
    } else {
        Write-Host 'Using the existing Wrangler installation and lockfile.'
    }
    Confirm-WranglerInstallation
    $report.Wrangler = $pinned
    $report.Lockfile = 'package-lock.json verified'

    $step = 'authenticate with Cloudflare and validate the selected account'
    Write-Host '[4/8] Checking Cloudflare OAuth and account access.'
    $auth = Invoke-Native $node @($cli, 'whoami', '--json')
    try {
        $identity = Convert-WranglerIdentity $auth.Stdout
    } catch {
        if ($auth.Code -ne 0) { throw "Cloudflare authentication lookup failed ($(Get-NativeFailure $auth))." }
        throw
    }
    if ($auth.Code -ne 0 -and $identity.loggedIn) {
        throw "Cloudflare authentication lookup failed ($(Get-NativeFailure $auth))."
    }
    if ($identity.loggedIn -eq $false) {
        Write-Host 'Approve Wrangler in the Cloudflare browser window to continue.'
        $null = Invoke-Wrangler @('login') 'Cloudflare browser OAuth failed'
        $identity = Convert-WranglerIdentity (Invoke-Wrangler @('whoami', '--json') 'Could not verify Cloudflare login')
    }
    if ($identity.loggedIn -ne $true) { throw 'Cloudflare login is required.' }
    $accounts = @($identity.accounts | Where-Object { $_.id -match '^[a-f0-9]{32}$' })
    if ($accounts.Count -eq 0) { throw 'Wrangler did not return an accessible Cloudflare account.' }
    if (-not $AccountId) {
        if ($accounts.Count -eq 1) {
            $AccountId = $accounts[0].id
        } else {
            for ($i = 0; $i -lt $accounts.Count; $i++) { Write-Host ('{0}. {1}' -f ($i + 1), $accounts[$i].name) }
            $choice = 0
            if (-not [int]::TryParse((Read-Host 'Choose the account number for this assignment'), [ref]$choice) -or
                $choice -lt 1 -or $choice -gt $accounts.Count) { throw 'No valid Cloudflare account was selected.' }
            $AccountId = $accounts[$choice - 1].id
        }
    }
    if ($accounts.id -notcontains $AccountId) { throw 'The selected account is outside the authenticated account list.' }
    $AccountId = $AccountId.ToLowerInvariant()
    $env:CLOUDFLARE_ACCOUNT_ID = $AccountId
    $report.Authentication = 'Cloudflare login and account membership verified'

    $step = 'inspect Cloudflare resource ownership'
    Write-Host '[5/8] Checking existing Worker and Pages resources before any deployment.'
    $statePath = Join-Path $root '.wrangler/phase3-deployment.json'
    $null = New-Item -Path (Split-Path -Parent $statePath) -ItemType Directory -Force
    $state = [ordered]@{ account = $AccountId; worker = ''; pages = '' }
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        $saved = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
        if ($saved.account -cne $AccountId) { throw 'The deployment record belongs to a different Cloudflare account.' }
        $state.worker = $saved.worker
        $state.pages = $saved.pages
    }
    $pagesProject = Get-PagesProject
    if ($pagesProject) {
        $pagesUrl = Get-PagesUrl $pagesProject
        if ($state.pages -cne $pagesUrl) { throw 'The Pages name is already in use by a project this script did not create.' }
    }
    $workerArgs = @('--config', 'worker/wrangler.json')
    $workerProbe = Invoke-Native $node (@($cli, 'deployments', 'list', '--json') + $workerArgs)
    if ($workerProbe.Code -eq 0) {
        if ($state.worker -cnotmatch $workerPattern) { throw 'The Worker name is already in use by a resource this script did not deploy.' }
        $null = Invoke-Checked $node @('tests/production.mjs', $state.worker) 'Existing Worker identity or response did not verify'
    } elseif ("$($workerProbe.Stderr)`n$($workerProbe.Stdout)" -notmatch '\[code:\s*10007\]') {
        throw "Could not confirm whether the Worker name is available ($(Get-NativeFailure $workerProbe))."
    }

    $step = 'deploy and verify the Worker'
    Write-Host '[6/8] Deploying the Worker and checking its public API.'
    $deployment = Invoke-Wrangler (@('deploy', '--strict') + $workerArgs) 'Worker deployment failed. Confirm the account has a workers.dev subdomain'
    $workerUrls = @([regex]::Matches($deployment, 'https://[a-z0-9-]+\.[a-z0-9-]+\.workers\.dev(?![a-z0-9.-])') |
        ForEach-Object Value | Where-Object { $_ -cmatch $workerPattern } | Select-Object -Unique)
    if ($workerUrls.Count -ne 1) { throw 'Wrangler did not return a single production workers.dev URL.' }
    $workerUrl = $workerUrls[0]
    $report.Worker = $workerUrl
    $state.worker = $workerUrl
    Save-State
    $null = Invoke-Checked $node @('tests/production.mjs', $workerUrl) 'Public Worker smoke tests failed'
    $report.WorkerSmoke = 'Public JSON, six missions, three errors, and request metadata verified'

    $step = 'configure the verified Worker URL in the frontend'
    Write-Host '[7/8] Setting the verified Worker URL and deploying Pages to production main.'
    $configPath = Join-Path $root 'site/config.js'
    $config = [IO.File]::ReadAllText($configPath)
    $declaration = [regex]::new("(?m)^export const productionWorkerOrigin = '[^'\r\n]*';")
    if ($declaration.Matches($config).Count -ne 1) { throw 'Expected exactly one production endpoint declaration in site/config.js.' }
    [IO.File]::WriteAllText($configPath, $declaration.Replace($config, "export const productionWorkerOrigin = '$workerUrl';", 1),
        [Text.UTF8Encoding]::new($false))

    $step = 'create or reuse the Pages project and deploy production main'
    if (-not $pagesProject) {
        $null = Invoke-Wrangler @('pages', 'project', 'create', $pagesName, '--production-branch', 'main') 'Could not create the Pages project'
        $pagesUrl = Get-PagesUrl (Get-PagesProject)
        $state.pages = $pagesUrl
        Save-State
    }
    $report.Pages = $pagesUrl
    $null = Invoke-Wrangler @('pages', 'deploy', 'site', '--project-name', $pagesName, '--branch', 'main', '--commit-dirty=true') 'Cloudflare Pages upload failed'

    $step = 'verify both public services and write the release report'
    Write-Host '[8/8] Running public smoke tests and writing the release report.'
    $null = Invoke-Checked $node @('tests/production.mjs', $workerUrl, $pagesUrl) 'Production smoke tests failed'
    $report.ProductionSmoke = 'Public Pages HTML/assets, exact Worker configuration, six missions, three errors, and Pages CORS verified'
    $timestamp = [DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss') + ' UTC'
    $release = @"
# Phase 3 deployment

- Verified at $timestamp
- Cloudflare Pages production site on main at $pagesUrl/
- Cloudflare Worker at $workerUrl/
- Project-local Wrangler $pinned with verified package-lock.json
- Local automated tests passed
- Anonymous production requests verified Pages HTML and assets, exact Worker configuration, six missions, three invalid requests, request metadata, and Pages CORS.
- Live browser rendering and the Quick Tunnel are outside this automated deployment report.
"@
    [IO.File]::WriteAllText((Join-Path $root 'DEPLOYMENT.md'), $release, [Text.UTF8Encoding]::new($false))
    $report.Result = 'Production deployment verified. See DEPLOYMENT.md.'
} catch {
    $failed = $true
    $report.Result = "Stopped during $step"
    # Display only explicitly authored failures. Native diagnostics can contain private details.
    if ($_.FullyQualifiedErrorId -eq $_.Exception.Message -and $_.Exception -is [System.Management.Automation.RuntimeException]) {
        $report['Failure'] = $_.Exception.Message
    } else {
        $report['Failure'] = 'PowerShell {0} at script line {1}. Private diagnostic text withheld.' -f
            $_.Exception.GetType().Name, $_.InvocationInfo.ScriptLineNumber
    }
} finally {
    $env:CLOUDFLARE_ACCOUNT_ID = $oldAccount
    $env:WRANGLER_SEND_METRICS = $oldMetrics
    foreach ($entry in $report.GetEnumerator()) { Write-Host ('{0}: {1}' -f $entry.Key, $entry.Value) }
}
if ($failed) { exit 1 }
exit 0
