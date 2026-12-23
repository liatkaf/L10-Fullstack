#requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$slug = 'liatkaf/L10-Fullstack'
$url = "https://github.com/$slug"
$cloneUrl = "$url.git"
$approved = @('.gitignore', 'PRD.md', 'TASKS.md', 'PROMPTS.md', 'README.md',
    'diagram.md', 'ai-usage.md', 'finish-phase1.ps1')
$report = [ordered]@{
    Project = 'L10-Fullstack'
    Repository = $url
    Account = 'Pending'
    RemoteInspection = 'Pending'
    Visibility = 'Pending'
    Audit = 'Pending'
    Commit = 'Pending'
    Origin = 'Pending'
    Push = 'Pending'
    RemoteFiles = 'Pending'
    Synchronization = 'Pending'
    WorkingTree = 'Pending'
    NpmRegistry = 'Pending'
    Result = 'Incomplete'
}

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    # Capture both streams so CLI diagnostics cannot print credentials.
    $ErrorActionPreference = 'Continue'
    # Windows PowerShell updates the global automatic variable for native commands.
    # Reset that same variable so a launch failure cannot reuse an earlier exit code.
    $global:LASTEXITCODE = -1
    $output = @(& { & $Executable @Arguments } 2>&1)
    $code = $global:LASTEXITCODE
    [pscustomobject]@{
        Code = $code
        Text = ($output | ForEach-Object { [string]$_ }) -join "`n"
    }
}

function Invoke-Checked {
    param([string]$Executable, [string[]]$Arguments, [string]$Failure)
    $result = Invoke-Native $Executable $Arguments
    if ($result.Code -ne 0) {
        throw "$Failure (exit $($result.Code))."
    }
    $result.Text
}

function Assert-PathSet {
    param([string[]]$Actual, [string[]]$Expected)
    if ($Actual.Count -ne $Expected.Count) { throw 'Unexpected Git file set.' }
    foreach ($path in $Actual) {
        if ($Expected -cnotcontains $path) { throw 'Unexpected Git file set.' }
    }
}

function Assert-NoCredential {
    param([string]$Content, [string]$Path)
    foreach ($pattern in $patterns) {
        if ($Content -match $pattern) { throw "Potential credential in $Path. Matched text withheld." }
    }
}

function Assert-PublicRepository {
    param($Repository)
    if ($Repository.full_name -cne $slug -or $Repository.html_url -cne $url -or
        $Repository.clone_url -cne $cloneUrl -or $Repository.visibility -cne 'public' -or
        $Repository.private -ne $false -or $Repository.archived -ne $false -or
        $Repository.fork -ne $false -or $Repository.permissions.push -ne $true) {
        throw 'The existing repository does not match the requested public project or is not writable.'
    }
}

$failed = $false
try {
    $step = 'Validate the workspace'
    $root = (Get-Location).ProviderPath
    if ((Split-Path -Leaf $root) -cne 'L10-Fullstack' -or
        (Split-Path -Parent $PSCommandPath) -ne $root) {
        throw 'Run this script from the L10-Fullstack project root.'
    }
    $git = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $top = Invoke-Checked $git @('rev-parse', '--show-toplevel') 'Could not identify the Git root'
    if ([IO.Path]::GetFullPath($top) -ne $root) { throw 'The current folder is not the Git root.' }
    $branch = Invoke-Checked $git @('symbolic-ref', '--short', 'HEAD') 'Could not identify the current branch'
    if ($branch -cne 'main') { throw 'The checked-out branch must be main.' }

    $step = 'Authenticate GitHub CLI'
    $standardGh = Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'
    $gh = if (Test-Path -LiteralPath $standardGh -PathType Leaf) {
        $standardGh
    } else {
        (Get-Command gh.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
    $account = Invoke-Checked $gh @('api', '--hostname', 'github.com', 'user', '--jq', '.login') 'GitHub CLI authentication failed'
    if ($account -cne 'liatkaf') { throw 'GitHub CLI must authenticate as liatkaf.' }
    $report.Account = $account

    $step = 'Inspect Git configuration and remote repository'
    $remotes = Invoke-Checked $git @('remote') 'Could not list Git remotes'
    $hasOrigin = ($remotes -split '\r?\n') -ccontains 'origin'
    $expandedUrl = Invoke-Checked $git @('ls-remote', '--get-url', $cloneUrl) 'Could not check Git URL rewriting'
    if ($expandedUrl -cne $cloneUrl) { throw 'Git rewrites the expected GitHub URL.' }
    if ($hasOrigin) {
        $fetchUrl = Invoke-Checked $git @('remote', 'get-url', '--all', 'origin') 'Could not inspect origin fetch URL'
        $pushUrl = Invoke-Checked $git @('remote', 'get-url', '--push', '--all', 'origin') 'Could not inspect origin push URL'
        if ($fetchUrl -cnotin @($url, $cloneUrl) -or $pushUrl -cnotin @($url, $cloneUrl)) {
            throw 'Origin has an unexpected fetch URL, push URL, or multiple URLs.'
        }
    }
    $localHead = Invoke-Native $git @('rev-parse', '--verify', '--quiet', 'HEAD')
    if ($localHead.Code -notin @(0, 1)) { throw 'Could not inspect local HEAD.' }
    $hasCommit = $localHead.Code -eq 0

    $lookup = Invoke-Native $gh @('api', '--hostname', 'github.com', "repos/$slug")
    $exists = $lookup.Code -eq 0
    $remoteHasMain = $false
    if ($exists) {
        $repo = $lookup.Text | ConvertFrom-Json
        Assert-PublicRepository $repo
        $refs = Invoke-Checked $git @('ls-remote', '--refs', $cloneUrl) 'Could not inspect the public repository refs'
        if ($refs) {
            if ($repo.default_branch -cne 'main' -or -not $hasCommit -or
                $refs -cne "$($localHead.Text)`trefs/heads/main") {
                throw 'Remote history does not match the local Phase 1 commit. Existing history was preserved.'
            }
            $remoteHasMain = $true
            $report.RemoteInspection = 'Existing public main matches local HEAD'
        } else {
            $report.RemoteInspection = 'Existing public repository has no advertised refs'
        }
    } elseif ($lookup.Text -match '(?m)^gh: .*\(HTTP 404\)\s*$') {
        $report.RemoteInspection = 'GitHub CLI returned HTTP 404'
    } else {
        throw 'GitHub repository lookup failed without a confirmed HTTP 404.'
    }

    $step = 'Audit approved files and local Git state'
    $patterns = @(
        'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}',
        '(?:AKIA|ASIA)[A-Z0-9]{16}|sk-[A-Za-z0-9_-]{20,}|AIza[A-Za-z0-9_-]{35}',
        '-----BEGIN [A-Z ]*PRIVATE KEY-----',
        '(?im)^\s*(?:[\w-]*(?:api[_-]?key|secret|password|token))\s*[:=]\s*["'']?[A-Za-z0-9_./+=-]{12,}',
        'https?://[^\s/:@]+:[^\s/@]+@'
    )
    foreach ($path in $approved) {
        $file = Get-Item -LiteralPath $path -Force
        if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a regular project file at $path."
        }
        Assert-NoCredential ([IO.File]::ReadAllText($file.FullName)) $path
    }
    $sensitivePaths = @('cloudflared.exe', 'local/cloudflared.exe', '.env', 'worker/.dev.vars', '.cloudflared/cert.pem')
    $ignored = Invoke-Checked $git (@('check-ignore', '--no-index', '--') + $sensitivePaths) 'Could not verify ignore rules'
    Assert-PathSet @($ignored -split '\r?\n') $sensitivePaths
    $tracked = Invoke-Checked $git @('ls-files') 'Could not inspect the Git index'
    $trackedPaths = @($tracked -split '\r?\n' | Where-Object { $_ })
    foreach ($path in $trackedPaths) {
        if ($approved -cnotcontains $path.TrimEnd("`r")) { throw 'The Git index contains an unapproved path.' }
    }
    $report.Audit = 'Approved files scanned and required exclusions verified'

    $step = 'Create or verify the local Phase 1 commit'
    if ($hasCommit) {
        $history = Invoke-Checked $git @('rev-list', '--count', 'HEAD') 'Could not inspect local history'
        if ($history -ne '1') { throw 'Local main contains additional history that requires manual review.' }
        $null = Invoke-Checked $git @('diff', '--quiet', 'HEAD', '--') 'Tracked files differ from the existing local commit'
    } else {
        # Use the GitHub account ID from the authenticated API for the noreply address.
        $accountId = Invoke-Checked $gh @('api', '--hostname', 'github.com', 'user', '--jq', '.id') 'Could not read the GitHub account ID'
        if ($accountId -notmatch '^\d+$') { throw 'GitHub returned an invalid account ID.' }
        $email = "$accountId+$account@users.noreply.github.com"
        $localName = Invoke-Native $git @('config', '--local', '--get', 'user.name')
        $localEmail = Invoke-Native $git @('config', '--local', '--get', 'user.email')
        if ($localName.Code -notin @(0, 1) -or $localEmail.Code -notin @(0, 1)) {
            throw 'Could not read the repository-local identity.'
        }
        if (-not $localName.Text) {
            $null = Invoke-Checked $git @('config', '--local', 'user.name', 'Liat Kafezider') 'Could not set local Git name'
        }
        if ($localEmail.Text -cne $email) {
            $null = Invoke-Checked $git @('config', '--local', 'user.email', $email) 'Could not set the local Git noreply email'
        }
        $null = Invoke-Checked $git (@('add', '--') + $approved) 'Could not stage the approved files'
        $index = Invoke-Checked $git @('ls-files') 'Could not verify staged paths'
        Assert-PathSet @($index -split '\r?\n') $approved
        $null = Invoke-Checked $git @('diff', '--cached', '--check') 'Staged content failed Git whitespace checks'
        foreach ($path in $approved) {
            $blob = Invoke-Checked $git @('cat-file', 'blob', ":${path}") 'Could not read a staged blob'
            Assert-NoCredential $blob $path
        }
        $null = Invoke-Checked $git @('commit', '-m', 'Initialize L10 Full Stack project') 'Could not create the initial commit'
    }
    $sha = Invoke-Checked $git @('rev-parse', '--verify', 'HEAD') 'Could not verify the local commit'
    $report.Commit = $sha
    $files = Invoke-Checked $git @('ls-tree', '-r', '--name-only', $sha) 'Could not list committed files'
    Assert-PathSet @($files -split '\r?\n') $approved
    foreach ($path in $approved) {
        $entry = Invoke-Checked $git @('ls-tree', $sha, '--', $path) 'Could not read a committed tree entry'
        if ($entry -notmatch '^100(?:644|755) blob [0-9a-f]+\t') { throw 'A committed project file is not a regular file.' }
        $blob = Invoke-Checked $git @('cat-file', 'blob', "${sha}:${path}") 'Could not read a committed blob'
        Assert-NoCredential $blob $path
    }
    $status = Invoke-Checked $git @('status', '--porcelain', '--untracked-files=all') 'Could not verify the working tree'
    if ($status) { throw 'The working tree has additional changes. Review git status before publishing.' }
    $report.WorkingTree = 'Clean'

    $step = 'Create or verify the GitHub repository'
    if (-not $exists) {
        $null = Invoke-Checked $gh @('repo', 'create', $slug, '--public', '--description', "Liat's AI Mission Control") 'Could not create the public GitHub repository'
    }
    $repoJson = Invoke-Checked $gh @('api', '--hostname', 'github.com', "repos/$slug") 'Could not verify GitHub repository metadata'
    Assert-PublicRepository ($repoJson | ConvertFrom-Json)
    $report.Visibility = 'Public (GitHub API)'

    $step = 'Configure origin and push main'
    if (-not $hasOrigin) {
        $null = Invoke-Checked $git @('remote', 'add', 'origin', $cloneUrl) 'Could not configure origin'
    }
    $report.Origin = 'Verified GitHub project URL'
    if (-not $remoteHasMain) {
        $refs = Invoke-Checked $git @('ls-remote', '--refs', $cloneUrl) 'Could not recheck remote refs before pushing'
        if ($refs) { throw 'Remote refs appeared after inspection. Review the remote before pushing.' }
    }
    # Command-scoped credential helper avoids changing global Git configuration.
    $helperPath = $gh.Replace('\', '/').Replace("'", "'\''")
    $helper = "!'$helperPath' auth git-credential"
    $null = Invoke-Checked $git @('-c', 'credential.helper=', '-c', "credential.helper=$helper",
        'push', '--no-force', '--no-follow-tags', '--set-upstream', 'origin', 'refs/heads/main:refs/heads/main') 'Push to main failed'
    $report.Push = 'Succeeded'

    $step = 'Verify the published repository without credentials'
    $curl = (Get-Command curl.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $publicJson = Invoke-Checked $curl @('--disable', '--fail', '--silent', '--show-error', '--max-time', '30',
        "https://api.github.com/repos/$slug") 'Anonymous repository lookup failed'
    $public = $publicJson | ConvertFrom-Json
    if ($public.full_name -cne $slug -or $public.html_url -cne $url -or $public.private -ne $false -or
        $public.visibility -cne 'public' -or $public.default_branch -cne 'main') {
        throw 'Anonymous GitHub metadata did not confirm the public repository and default branch.'
    }
    $report.Visibility = 'Public and readable anonymously'
    $headJson = Invoke-Checked $curl @('--disable', '--fail', '--silent', '--show-error', '--max-time', '30',
        "https://api.github.com/repos/$slug/git/ref/heads/main") 'Anonymous remote main lookup failed'
    $remoteHead = ($headJson | ConvertFrom-Json).object.sha
    $upstream = Invoke-Checked $git @('rev-parse', '--verify', '@{upstream}') 'Could not verify the local upstream'
    if ($remoteHead -cne $sha -or $upstream -cne $sha) { throw 'Local main, upstream, and GitHub main do not match.' }
    $report.Synchronization = 'Local main, upstream, and GitHub main match'
    $treeSha = Invoke-Checked $git @('rev-parse', 'HEAD^{tree}') 'Could not identify the local commit tree'
    $treeJson = Invoke-Checked $curl @('--disable', '--fail', '--silent', '--show-error', '--max-time', '30',
        "https://api.github.com/repos/$slug/git/trees/${treeSha}?recursive=1") 'Anonymous remote tree lookup failed'
    $remoteTree = $treeJson | ConvertFrom-Json
    if ($remoteTree.truncated -or $remoteTree.sha -cne $treeSha) { throw 'GitHub did not return the complete committed tree.' }
    Assert-PathSet @($remoteTree.tree | ForEach-Object { $_.path }) $approved
    $report.RemoteFiles = $approved -join ', '
    $report.Result = 'GitHub setup verified'

    $step = 'Test npm registry connectivity'
    $npm = Get-Command npm.cmd -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($npm) {
        $ping = Invoke-Native $npm.Source @('ping', '--registry=https://registry.npmjs.org/', '--fetch-retries=0', '--fetch-timeout=15000')
        $report.NpmRegistry = if ($ping.Code -eq 0) { 'Reachable' } else { "Ping failed (exit $($ping.Code))" }
    } else {
        $report.NpmRegistry = 'npm.cmd unavailable'
    }
} catch {
    $failed = $true
    $report.Result = "Stopped during $step"
    # Explicit validation failures are safe to report. Suppress uncaught native,
    # provider, and parsing diagnostics, which can include private input.
    if ($_.FullyQualifiedErrorId -eq $_.Exception.Message -and $_.Exception -is [System.Management.Automation.RuntimeException]) {
        $report['Failure'] = $_.Exception.Message
    }
} finally {
    Write-Host ''
    Write-Host 'Phase 1 execution report'
    foreach ($item in $report.GetEnumerator()) {
        Write-Host ('{0}: {1}' -f $item.Key, $item.Value)
    }
}
if ($failed) { exit 1 }
exit 0
