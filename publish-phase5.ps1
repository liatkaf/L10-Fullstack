#requires -Version 5.1
[CmdletBinding()]
param([switch]$EvidenceReviewed, [switch]$AllowMissingTunnelOpen, [switch]$Phase6Audit)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = -1
    $output = @(& { & $Executable @Arguments } 2>&1)
    $code = $global:LASTEXITCODE
    [pscustomobject]@{
        Code = $code
        Stdout = (($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }) -join "`n")
    }
}

function Invoke-Checked {
    param([string]$Executable, [string[]]$Arguments, [string]$Failure)
    $result = Invoke-Native $Executable $Arguments
    if ($result.Code -ne 0) { throw "$Failure (exit $($result.Code))." }
    $result.Stdout
}

function Assert-ApprovedPaths {
    param([string]$Paths, [switch]$Complete)
    $actual = @($Paths -split '\r?\n' | Where-Object { $_ })
    if (@($actual | Where-Object { $_ -cnotin $approved }).Count -or
        ($Complete -and @($approved | Where-Object { $_ -cnotin $actual }).Count)) {
        throw 'The Git file set differs from the approved project paths. Inspect git status.'
    }
}

function Assert-Remote {
    $details = Invoke-Checked $gh @('api', '--hostname', 'github.com', "repos/$slug") 'Could not verify the existing repository'
    $remote = ConvertFrom-Json -InputObject $details
    if ($remote.full_name -cne $slug -or $remote.visibility -cne 'public' -or $remote.private -ne $false -or
        $remote.default_branch -cne 'main' -or $remote.permissions.push -ne $true -or
        $remote.archived -ne $false -or $remote.fork -ne $false) {
        throw 'Expected the existing writable public repository with main as its default branch.'
    }
}

$slug = 'liatkaf/L10-Fullstack'
$url = "https://github.com/$slug"
$clone = "$url.git"
$screenshots = [ordered]@{
    '01-pages-mobile.jpeg' = 'Public Cloudflare Pages dashboard on a physical phone'
    '02-worker-json.png' = 'Public Cloudflare Worker JSON response'
    '03-mission-response.png' = 'Mission button and Worker response'
    '04-tunnel-open.png' = 'Local Station reachable on cellular at the temporary Quick Tunnel URL'
    '05-tunnel-closed.jpeg' = 'Later 5G incognito check showing the tunnel unavailable, with the address truncated'
}
$optionalScreenshots = [ordered]@{
    '01-pages-mobile-emulated.png' = 'Supplemental desktop browser mobile emulation at 390 x 844 CSS pixels'
    '04-tunnel-open-browser.png' = 'Supplemental automated desktop capture of the open tunnel'
    '05-tunnel-closed-browser.png' = 'Supplemental automated desktop capture of the same tunnel URL after closure'
}
$omission = 'Tunnel-open screenshot missing. The open-page observation remains user-reported.'
$omittedOpen = $AllowMissingTunnelOpen -and -not (Test-Path -LiteralPath 'screens/04-tunnel-open.png' -PathType Leaf)
if ($omittedOpen) { $screenshots.Remove('04-tunnel-open.png') }
$requiredScreenshots = @($screenshots.Keys)
foreach ($name in $optionalScreenshots.Keys) {
    if (Test-Path -LiteralPath "screens/$name" -PathType Leaf) { $screenshots[$name] = $optionalScreenshots[$name] }
}
$textPaths = @(
    '.gitignore', 'DEPLOYMENT.md', 'PROMPTS.md', 'PRD.md', 'README.md', 'TASKS.md', 'TUNNEL.md',
    'ai-usage.md', 'diagram.md', 'finish-phase1.ps1', 'deploy-phase3.ps1', 'run-tunnel-demo.ps1',
    'publish-phase5.ps1', 'capture-evidence.ps1', 'package.json', 'package-lock.json', 'dev/start.mjs', 'dev/tunnel-server.py', 'dev/capture-evidence.cjs',
    'local/index.html', 'local/hello.html', 'screens/README.md', 'site/index.html', 'site/style.css',
    'site/app.js', 'site/config.js', 'tests/api.test.mjs', 'tests/frontend.test.mjs', 'tests/browser.mjs',
    'tests/production.mjs', 'worker/package.json', 'worker/worker.js', 'worker/wrangler.json'
)
if (Test-Path -LiteralPath 'screens/capture-log.md' -PathType Leaf) { $textPaths += 'screens/capture-log.md' }
if ($Phase6Audit) { $textPaths += 'AUDIT.md' }
$approved = $textPaths + @($screenshots.Keys | ForEach-Object { "screens/$_" })
$summary = [ordered]@{ Repository = $url; Evidence = 'Pending'; Authentication = 'Pending'; Audit = 'Pending'; Commit = 'Pending'; Push = 'Pending'; Verification = 'Pending' }
$failed = $false
try {
    $step = 'project and evidence preflight'
    Write-Host '[1/5] Checking the approved project paths and evidence.'
    $root = (Get-Location).ProviderPath
    if ((Split-Path -Leaf $root) -ine 'L10-Fullstack' -or $root -ne $PSScriptRoot) {
        throw 'Run this script from the L10-Fullstack project root.'
    }
    $git = (Get-Command git.exe -CommandType Application | Select-Object -First 1).Source
    $top = Invoke-Checked $git @('rev-parse', '--show-toplevel') 'Could not locate the Git root'
    if ([IO.Path]::GetFullPath($top) -ne $root) { throw 'The current directory is not the Git root.' }
    $missing = @($approved | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
    if ($missing.Count) { throw ('Required reviewed files are missing: ' + ($missing -join ', ')) }
    if (-not $EvidenceReviewed) {
        throw 'Visually review the available originals and confirm the documented omission before using -EvidenceReviewed.'
    }
    if ($omittedOpen -and (-not ([IO.File]::ReadAllText((Join-Path $root 'README.md')).Contains($omission)) -or
        -not ([IO.File]::ReadAllText((Join-Path $root 'TUNNEL.md')).Contains($omission)))) {
        throw 'The tunnel-open omission must be explicitly documented in README.md and TUNNEL.md.'
    }
    foreach ($path in $approved) {
        $item = Get-Item -LiteralPath $path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "An approved path is a filesystem link: $path." }
        $parent = $item.Directory
        while ($parent.FullName -ne $root) {
            if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "An approved directory is a filesystem link: $path." }
            $parent = $parent.Parent
        }
        if ($path -match '^screens/.+\.(png|jpeg)$') {
            if ($item.Length -lt 45 -or $item.Length -gt 10MB) { throw "Unexpected image size: $path." }
            $bytes = [IO.File]::ReadAllBytes($item.FullName)
            $png = [BitConverter]::ToString($bytes, 0, 16) -eq '89-50-4E-47-0D-0A-1A-0A-00-00-00-0D-49-48-44-52'
            $jpeg = [BitConverter]::ToString($bytes, 0, 3) -eq 'FF-D8-FF' -and
                [BitConverter]::ToString($bytes, $bytes.Length - 2, 2) -eq 'FF-D9'
            if (($path.EndsWith('.png') -and -not $png) -or ($path.EndsWith('.jpeg') -and -not $jpeg)) {
                throw "Image signature does not match the file extension: $path."
            }
        }
    }
    $summary.Evidence = "$($requiredScreenshots.Count) required images present and visual/privacy review explicitly confirmed"
    if ($omittedOpen) { $summary.Evidence += '. Tunnel-open omission explicitly accepted.' }
    Assert-ApprovedPaths (Invoke-Checked $git @('ls-files', '--cached', '--others', '--exclude-standard') 'Could not inspect workspace files') -Complete
    $staged = Invoke-Checked $git @('diff', '--cached', '--name-only') 'Could not check the staging area'
    if ($staged) { throw 'The staging area already has changes. Review them before running this script.' }
    $branch = Invoke-Checked $git @('symbolic-ref', '--short', 'HEAD') 'Could not identify the branch'
    if ($branch -cne 'main') { throw 'Check out main before publishing.' }
    foreach ($argsList in @(@('remote','get-url','--all','origin'), @('remote','get-url','--push','--all','origin'))) {
        $remoteUrl = Invoke-Checked $git $argsList 'Could not inspect origin'
        if ($remoteUrl -cnotin @($url,$clone)) { throw 'Origin points somewhere unexpected or has multiple URLs.' }
    }

    $step = 'GitHub authentication and history'
    Write-Host '[2/5] Verifying GitHub authentication, the public repository, and main history.'
    $standardGh = Join-Path $env:ProgramFiles 'GitHub CLI/gh.exe'
    $gh = if (Test-Path -LiteralPath $standardGh -PathType Leaf) { $standardGh } else {
        (Get-Command gh.exe -CommandType Application | Select-Object -First 1).Source
    }
    $account = Invoke-Checked $gh @('api', '--hostname', 'github.com', 'user', '--jq', '.login') 'GitHub authentication failed'
    if ($account -cne 'liatkaf') { throw 'GitHub CLI must authenticate as liatkaf.' }
    Assert-Remote
    $summary.Authentication = 'liatkaf and existing public repository verified'
    $helperPath = $gh.Replace('\', '/').Replace("'", "'\''")
    $authArgs = @('-c', 'credential.helper=', '-c', "credential.helper=!'$helperPath' auth git-credential")
    $null = Invoke-Checked $git ($authArgs + @('fetch', '--no-tags', 'origin', 'refs/heads/main:refs/remotes/origin/main')) 'Could not refresh origin/main'
    $base = Invoke-Checked $git @('rev-parse', 'refs/remotes/origin/main') 'Could not read origin/main'
    $head = Invoke-Checked $git @('rev-parse', 'HEAD') 'Could not read local main'
    $baseline = if ($Phase6Audit) { 'd47ef760c49e7e9a7fd04e27e45823f1815215ef' } else { '164ebfd60a2f2e2067917997b9525b3378df6fb0' }
    $null = Invoke-Checked $git @('merge-base', '--is-ancestor', $baseline, $base) 'The remote does not contain the verified publication baseline'
    $message = if ($Phase6Audit) { 'Document independent L10 submission audit' } else { 'Publish L10 Full Stack application and verified evidence' }
    if ($Phase6Audit) {
        $auditPaths = @('AUDIT.md','README.md','TASKS.md','DEPLOYMENT.md','diagram.md','ai-usage.md',
            'screens/capture-log.md','publish-phase5.ps1')
        $changes = (Invoke-Checked $git @('diff','--name-only',$base) 'Could not inspect Phase 6 changes') + "`n" +
            (Invoke-Checked $git @('ls-files','--others','--exclude-standard') 'Could not inspect untracked Phase 6 files')
        if (@($changes -split '\r?\n' | Where-Object { $_ -and $_ -cnotin $auditPaths }).Count) {
            throw 'Phase 6 publication accepts only the reviewed documentation and publication script changes.'
        }
    }
    $resume = $false
    if ($head -cne $base) {
        $parent = Invoke-Checked $git @('rev-list','--parents','-n','1','HEAD') 'Could not inspect local commit parents'
        $subject = Invoke-Checked $git @('log','-1','--format=%s') 'Could not inspect local commit subject'
        if ($parent -cne "$head $base" -or $subject -cne $message -or
            (Invoke-Checked $git @('status','--porcelain','--untracked-files=all') 'Could not inspect worktree')) {
            throw 'Local and remote histories differ. No merge, rebase, or force-push was attempted.'
        }
        $resume = $true
    }

    $step = 'final audit and local commit'
    Write-Host '[3/5] Auditing the approved files and preparing the publication commit.'
    $pattern = 'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|(AKIA|ASIA)[A-Z0-9]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----|sk-[A-Za-z0-9_-]{20,}|https?://[^\s/:@]+:[^\s/@]+@'
    foreach ($path in $textPaths) {
        if ([IO.File]::ReadAllText((Join-Path $root $path)) -cmatch $pattern) {
            throw "Possible credential in approved file $path. Matched text withheld."
        }
    }
    $node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
    $null = Invoke-Checked $node @('--test','tests/api.test.mjs','tests/frontend.test.mjs') 'Local automated tests did not pass'
    $summary.Audit = 'Approved paths, credential patterns, and local tests checked'
    $readme = Join-Path $root 'README.md'
    $original = [IO.File]::ReadAllText($readme)
    $section = [regex]::new('(?s)<!-- evidence-gallery:start -->.*?<!-- evidence-gallery:end -->')
    if ($section.Matches($original).Count -ne 1) { throw 'The README evidence gallery markers are missing or ambiguous.' }
    $newline = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
    $galleryNote = if ($omittedOpen) { @($omission, '') } else { @() }
    $gallery = (@('<!-- evidence-gallery:start -->', '') + $galleryNote +
        @($screenshots.Keys | ForEach-Object { "![$($screenshots[$_])](screens/$_)" ; '' }) +
        @('<!-- evidence-gallery:end -->')) -join $newline
    $updated = $section.Replace($original, $gallery, 1)
    if ($resume -and $updated -cne $original) { throw 'The existing publication commit lacks the expected screenshot captions.' }
    if ($updated -cne $original) { [IO.File]::WriteAllText($readme, $updated, [Text.UTF8Encoding]::new($false)) }
    if (-not $resume) {
        $null = Invoke-Checked $git (@('add','--') + $approved) 'Could not stage approved project files'
        Assert-ApprovedPaths (Invoke-Checked $git @('ls-files') 'Could not verify staged paths') -Complete
        $null = Invoke-Checked $git @('diff','--cached','--check') 'Staged whitespace check failed'
    }
    # Scan the actual Git blobs after any clean filters, or the ready-to-push commit on retry.
    foreach ($path in $textPaths) {
        $object = if ($resume) { "HEAD:${path}" } else { ":${path}" }
        $blob = Invoke-Checked $git @('cat-file','blob',$object) 'Could not audit an approved Git blob'
        if ($blob -cmatch $pattern) { throw "Possible credential in Git content for $path. Matched text withheld." }
    }
    foreach ($name in $screenshots.Keys) {
        $path = "screens/$name"
        $object = if ($resume) { "HEAD:${path}" } else { ":${path}" }
        $reviewedImage = Invoke-Checked $git @('hash-object','--no-filters','--',$path) 'Could not hash a reviewed screenshot'
        $gitImage = Invoke-Checked $git @('rev-parse','--verify',$object) 'Could not verify the screenshot Git object'
        if ($reviewedImage -cne $gitImage) { throw "Git content differs from the reviewed screenshot $path." }
    }
    $reviewedTree = if ($resume) {
        Invoke-Checked $git @('rev-parse','HEAD^{tree}') 'Could not read the reviewed tree'
    } else {
        Invoke-Checked $git @('write-tree') 'Could not identify the reviewed staged tree'
    }
    if (-not $resume) {
        $delta = Invoke-Native $git @('diff','--cached','--quiet')
        if ($delta.Code -eq 1) {
            $null = Invoke-Checked $git @('commit','-m',$message) 'Could not create the publication commit'
        } elseif ($delta.Code -ne 0) { throw 'Could not inspect staged changes.' }
    }
    $sha = Invoke-Checked $git @('rev-parse','HEAD') 'Could not identify the publication commit'
    $summary.Commit = $sha
    $actualTree = Invoke-Checked $git @('rev-parse','HEAD^{tree}') 'Could not inspect the publication tree'
    if ($actualTree -cne $reviewedTree) { throw 'The resulting commit differs from the audited tree.' }
    Assert-ApprovedPaths (Invoke-Checked $git @('ls-tree','-r','--name-only',$sha) 'Could not verify committed paths') -Complete
    $status = Invoke-Checked $git @('status','--porcelain','--untracked-files=all') 'Could not verify a clean working tree'
    if ($status) { throw 'The working tree is not clean, so publication stopped.' }
    if ($sha -cne $base -and (Invoke-Checked $git @('rev-list','--parents','-n','1',$sha) 'Could not verify commit ancestry') -cne "$sha $base") {
        throw 'The publication commit does not descend directly from the inspected remote main.'
    }

    $step = 'push the reviewed main branch'
    Write-Host '[4/5] Pushing reviewed main without force.'
    $null = Invoke-Checked $git ($authArgs + @('push','--no-force','--no-follow-tags','--set-upstream','origin','refs/heads/main:refs/heads/main')) 'Push failed'
    $summary.Push = 'Succeeded'

    $step = 'anonymous remote verification'
    Write-Host '[5/5] Checking public visibility, the published commit, and synchronization.'
    $curl = (Get-Command curl.exe -CommandType Application | Select-Object -First 1).Source
    $curlArgs = @('--disable','--fail','--silent','--show-error','--max-time','30')
    $meta = (Invoke-Checked $curl ($curlArgs + @("https://api.github.com/repos/$slug")) 'Anonymous repository check failed') | ConvertFrom-Json
    $ref = (Invoke-Checked $curl ($curlArgs + @("https://api.github.com/repos/$slug/git/ref/heads/main")) 'Anonymous main check failed') | ConvertFrom-Json
    $upstream = Invoke-Checked $git @('rev-parse','@{upstream}') 'Could not verify the upstream'
    if ($meta.full_name -cne $slug -or $meta.visibility -cne 'public' -or $meta.private -ne $false -or
        $meta.default_branch -cne 'main' -or $ref.object.sha -cne $sha -or $upstream -cne $sha) {
        throw 'The public repository or published commit did not match the verified local state.'
    }
    if (Invoke-Checked $git @('status','--porcelain','--untracked-files=all') 'Could not verify final working tree') {
        throw 'The working tree changed during publication.'
    }
    $summary.Verification = 'Anonymous GitHub main matches the audited commit and local upstream. Working tree clean.'
} catch {
    $failed = $true
    $summary.Result = "Stopped during $step"
    $summary.Failure = if ($_.FullyQualifiedErrorId -eq $_.Exception.Message) { $_.Exception.Message } else {
        'PowerShell {0} at script line {1}. Diagnostic details withheld.' -f $_.Exception.GetType().Name, $_.InvocationInfo.ScriptLineNumber
    }
} finally {
    foreach ($item in $summary.GetEnumerator()) { Write-Host ('{0}: {1}' -f $item.Key, $item.Value) }
}
if ($failed) { exit 1 }
exit 0
