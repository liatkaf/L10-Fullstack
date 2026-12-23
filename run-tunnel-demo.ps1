#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateRange(1024,65535)][int]$Port = 8765,
    [string]$PythonPath,
    [string]$CloudflaredPath,
    [ValidateSet('auto','quic','http2')][string]$Protocol = 'auto',
    [switch]$BrowserEvidence,
    [ValidateSet('msedge','chrome')][string]$Browser = 'msedge',
    [ValidateRange(30,300)][int]$StartupSeconds = 120,
    [switch]$LocalOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Native {
    param([string]$Executable, [string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = -1
    $output = @(& { & $Executable @Arguments } 2>&1)
    $code = $global:LASTEXITCODE
    $stdout = ($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    [pscustomobject]@{ Code = $code; Stdout = $stdout }
}

function Find-Python {
    $candidates = if ($PythonPath) { @($PythonPath) } else {
        @(Get-Command python.exe, python3.exe, py.exe -CommandType Application -All -ErrorAction SilentlyContinue |
            ForEach-Object Source) + @(Join-Path $env:APPDATA 'uv/tools/graphifyy/Scripts/python.exe')
    }
    foreach ($candidate in $candidates) {
        if ($candidate -match '\\WindowsApps\\' -or -not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $check = Invoke-Native $candidate @('-I', '-S', '-c', 'import sys; assert sys.version_info >= (3, 8); print(sys.executable)')
        $path = $check.Stdout.Trim()
        if ($check.Code -eq 0 -and [IO.Path]::IsPathRooted($path) -and $path -match '(?i)\.exe$' -and
            (Test-Path -LiteralPath $path -PathType Leaf)) { return $path }
    }
    throw 'Python 3.8 or later could not be located. Pass its executable path with -PythonPath.'
}

function Find-Cloudflared {
    $candidates = if ($CloudflaredPath) { @($CloudflaredPath) } else {
        $paths = @(Get-Command cloudflared.exe -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object Source)
        foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
            if ($base) { $paths += Join-Path $base 'cloudflared/cloudflared.exe' }
        }
        $paths
    }
    foreach ($candidate in $candidates) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $path = (Resolve-Path -LiteralPath $candidate).ProviderPath
        $check = Invoke-Native $path @('--version')
        if ($check.Code -eq 0 -and $check.Stdout -match '\bcloudflared version\b') { return $path }
    }
    throw 'Installed cloudflared could not be located. Pass its executable path with -CloudflaredPath.'
}

function Start-OwnedProcess {
    param([string]$Path, [string[]]$Arguments, [string]$LogName)
    $options = @{
        FilePath = $Path
        ArgumentList = $Arguments
        WorkingDirectory = $root
        WindowStyle = 'Hidden'
        PassThru = $true
        RedirectStandardOutput = Join-Path $runDirectory "$LogName.out"
        RedirectStandardError = Join-Path $runDirectory "$LogName.err"
    }
    Start-Process @options
}

function Stop-OwnedProcess {
    param([Diagnostics.Process]$Process)
    if ($null -eq $Process) { return }
    if (-not $Process.HasExited) {
        try { $Process.Kill() } catch { if (-not $Process.HasExited) { throw } }
    }
    if (-not $Process.WaitForExit(5000)) { throw 'A demo child process did not exit within five seconds.' }
}

function Assert-PortFree {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port)
    try {
        $listener.ExclusiveAddressUse = $true
        $listener.Start()
    } catch {
        throw "TCP port $Port is unavailable on 127.0.0.1. Select another port with -Port."
    } finally {
        $listener.Stop()
    }
}

function Get-RequestFailure {
    param([Exception]$Exception)
    for ($cause = $Exception; $null -ne $cause; $cause = $cause.InnerException) {
        if ($cause -is [Threading.Tasks.TaskCanceledException] -or $cause -is [TimeoutException]) {
            return 'Timeout'
        }
        if ($cause -is [Security.Authentication.AuthenticationException]) { return 'TLS handshake or certificate failure' }
        if ($cause -is [Net.WebException]) {
            switch ([string]$cause.Status) {
                'NameResolutionFailure' { return 'DNS resolution failed' }
                'ProxyNameResolutionFailure' { return 'Proxy DNS resolution failed' }
                'TrustFailure' { return 'TLS certificate validation failed' }
                'SecureChannelFailure' { return 'TLS handshake failed' }
                'Timeout' { return 'Timeout' }
                'ConnectFailure' { return 'Connection failed' }
                'ConnectionClosed' { return 'Connection closed' }
                'ReceiveFailure' { return 'Connection receive failed' }
                'SendFailure' { return 'Connection send failed' }
                'ProxyProhibited' { return 'Proxy connection prohibited' }
            }
        }
        if ($cause -is [Net.Sockets.SocketException]) {
            switch ([string]$cause.SocketErrorCode) {
                { $_ -in @('HostNotFound','NoData','TryAgain','NoRecovery') } { return 'DNS resolution failed' }
                'TimedOut' { return 'Timeout' }
                default { return "Connection failed ($($cause.SocketErrorCode))" }
            }
        }
    }
    'HTTP request failed before a usable response (unclassified)'
}

function Get-PageProbe {
    param([Net.Http.HttpClient]$Client, [string]$Url)
    $response = $null
    $hash = $null
    try {
        $response = $Client.GetAsync($Url).GetAwaiter().GetResult()
        $status = [int]$response.StatusCode
        $body = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $hash = [Security.Cryptography.SHA256]::Create()
        $digest = [BitConverter]::ToString($hash.ComputeHash($body)).Replace('-', '')
        $matchesPage = $status -eq 200 -and $digest -ceq $pageHash -and
            $response.Content.Headers.ContentType -and $response.Content.Headers.ContentType.MediaType -ieq 'text/html'
        $cloudflareError = $status -eq 530 -and
            [Text.Encoding]::UTF8.GetString($body) -match '(?i)\b1033\b|Cloudflare Tunnel error'
        [pscustomobject]@{
            Match = [bool]$matchesPage
            Closed = ($status -in @(404, 410) -or $cloudflareError)
            Summary = if ($cloudflareError) { 'HTTP 530 (Cloudflare Tunnel error)' }
                elseif ($status -eq 200 -and -not $matchesPage) { 'HTTP 200 (page or content type did not match)' }
                else { "HTTP $status" }
        }
    } catch {
        [pscustomobject]@{ Match = $false; Closed = $false; Summary = (Get-RequestFailure $_.Exception) }
    } finally {
        if ($null -ne $hash) { $hash.Dispose() }
        if ($null -ne $response) { $response.Dispose() }
    }
}

function Wait-ForPage {
    param([Net.Http.HttpClient]$Client, [string]$Url, [Diagnostics.Process]$Process, [int]$Attempts)
    for ($i = 1; $i -le $Attempts; $i++) {
        if ($Process.HasExited) { throw "The demo child exited before the page verified (exit $($Process.ExitCode))." }
        $probe = Get-PageProbe $Client $Url
        if ($probe.Match -and -not $Process.HasExited) { return $probe.Summary }
        if ($i -lt $Attempts) { Start-Sleep -Milliseconds 900 }
    }
    throw "The expected page did not verify after $Attempts attempts. Last result: $($probe.Summary)."
}

function Get-TunnelLogState {
    param([string]$Text)
    $url = [regex]::Match($Text, '(?i)https://[a-z0-9-]+\.trycloudflare\.com(?![a-z0-9.-])')
    $registration = [regex]::Match($Text, '(?im)Registered tunnel connection[^\r\n]*\bprotocol=(quic|http2)\b')
    $diagnostics = @(
        if ($Text -match '(?i)no such host|failed to resolve|DNS.{0,60}(fail|error)') { 'cloudflared reported a DNS failure.' }
        if ($Text -match '(?i)failed to dial.{0,45}quic|quic.{0,100}(timeout|timed out|failed)|UDP.{0,60}(fail|blocked|unreach)') { 'cloudflared reported a QUIC/UDP 7844 failure.' }
        if ($Text -match '(?i)dial tcp.{0,120}(timeout|refused|forbidden)|(?:TCP|HTTP2).{0,60}(failed|blocked|refused)') { 'cloudflared reported a TCP/HTTP2 connection failure.' }
        if ($Text -match '(?i)x509|TLS handshake|certificate verify') { 'cloudflared reported a TLS handshake or certificate issue.' }
        if ($Text -match '(?i)switching to fallback protocol http2') { 'cloudflared switched to HTTP/2 (TCP 7844).' }
    )
    [pscustomobject]@{
        Url = if ($url.Success) { $url.Value.ToLowerInvariant() + '/hello.html' } else { '' }
        Registered = $registration.Success
        Transport = $registration.Groups[1].Value.ToLowerInvariant()
        QuicFailure = $diagnostics -contains 'cloudflared reported a QUIC/UDP 7844 failure.'
        Diagnostics = $diagnostics
    }
}

function Wait-TunnelStartup {
    param([Diagnostics.Process]$Process, [string]$LogName)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $announced = $false
    $shown = @{}
    $logs = @((Join-Path $runDirectory "$LogName.out"), (Join-Path $runDirectory "$LogName.err"))
    do {
        $state = Get-TunnelLogState ((Get-Content -LiteralPath $logs -ErrorAction SilentlyContinue) -join "`n")
        if ($state.Url -and -not $announced) {
            Write-Host "Public URL: $($state.Url)"
            Write-Host 'Wait for connector registration before relying on this address.'
            $observations.Add("Temporary public URL reported by cloudflared: $($state.Url)")
            $announced = $true
        }
        foreach ($message in $state.Diagnostics) {
            if (-not $shown.ContainsKey($message)) {
                Write-Host $message
                $observations.Add($message)
                $shown[$message] = $true
            }
        }
        if ($Process.HasExited) {
            $message = "cloudflared exited during startup (exit $($Process.ExitCode))."
            Write-Host $message
            $observations.Add($message)
            break
        }
        if ($state.Url -and $state.Registered) {
            $message = "cloudflared registered using $($state.Transport) on outbound port 7844."
            Write-Host $message
            $observations.Add($message)
            return $state
        }
        Start-Sleep -Seconds 1
    } while ($watch.Elapsed.TotalSeconds -lt $StartupSeconds)
    $state.Registered = $false
    $state
}

function Wait-PublicPage {
    param([Net.Http.HttpClient]$Client, [string]$Url, [Diagnostics.Process]$Process)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $last = ''
    do {
        if ($Process.HasExited) { throw "cloudflared exited before public verification (exit $($Process.ExitCode))." }
        $probe = Get-PageProbe $Client $Url
        if ($probe.Match) { return $probe }
        if ($last -cne $probe.Summary) { Write-Host "Automated HTTPS probe: $($probe.Summary)" }
        $last = $probe.Summary
        Start-Sleep -Seconds 2
    } while ($watch.Elapsed.TotalSeconds -lt 60)
    $probe
}

function Wait-ForClosure {
    param([Net.Http.HttpClient]$Client, [string]$Url)
    $previous = $null
    for ($i = 1; $i -le 16; $i++) {
        $probe = Get-PageProbe $Client $Url
        if ($probe.Closed) {
            if ($null -ne $previous) { return "$previous and $($probe.Summary)" }
            $previous = $probe.Summary
        } else {
            $previous = $null
        }
        if ($i -lt 16) { Start-Sleep -Seconds 2 }
    }
    throw "Closure could not be confirmed with two consecutive unavailable responses. Last result: $($probe.Summary)."
}

function New-ProbeClient {
    param([switch]$Loopback)
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $handler.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
    if ($Loopback) { $handler.UseProxy = $false }
    $client = [Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(5)
    $client.MaxResponseContentBufferSize = 262144
    $client.DefaultRequestHeaders.CacheControl = [Net.Http.Headers.CacheControlHeaderValue]::new()
    $client.DefaultRequestHeaders.CacheControl.NoCache = $true
    return $client
}

function Write-RunEvidence {
    $body = @(
        '', '## Quick Tunnel run', '',
        ('- Experiment started at {0}' -f $started.ToString('o')),
        ('- Experiment ended at {0}' -f [DateTimeOffset]::UtcNow.ToString('o'))
    ) + @($observations | ForEach-Object { "- $_" })
    $text = ($body -join [Environment]::NewLine) + [Environment]::NewLine
    $encoding = [Text.UTF8Encoding]::new($false)
    # Keep a second copy if the main evidence file is locked by an editor.
    [IO.File]::WriteAllText((Join-Path $runDirectory 'TUNNEL-run.md'), $text, $encoding)
    [IO.File]::AppendAllText((Join-Path $root 'TUNNEL.md'), $text, $encoding)
}

$pythonProcess = $null
$tunnelProcess = $null
$localClient = $null
$publicClient = $null
$failed = $false
$liveAttempt = $false
$observations = [Collections.Generic.List[string]]::new()
$started = [DateTimeOffset]::UtcNow
try {
    $step = 'Validate the project and tools'
    Write-Host '[1/5] Checking project files, executables, and the loopback port.'
    $root = (Get-Location).ProviderPath
    if ((Split-Path -Leaf $root) -ine 'L10-Fullstack' -or $root -ne $PSScriptRoot -or
        -not (Test-Path -LiteralPath 'PRD.md' -PathType Leaf)) {
        throw 'Run this script from the L10-Fullstack project root.'
    }
    foreach ($item in @('local', 'local/hello.html', 'dev', 'dev/tunnel-server.py', 'TUNNEL.md')) {
        if ((Get-Item -LiteralPath $item -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Unexpected link in the demo files. Use the reviewed project files.'
        }
    }
    $python = Find-Python
    if (-not $LocalOnly) {
        if ($BrowserEvidence) {
            if (Test-Path -LiteralPath 'screens/04-tunnel-open-browser.png','screens/05-tunnel-closed-browser.png' |
                Where-Object { $_ }) { throw 'A desktop tunnel frame already exists. Preserve or archive the existing run before starting another pair.' }
            $node = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
        }
        if (@(Get-ChildItem Env: | Where-Object { $_.Name -match '^(TUNNEL_|CLOUDFLARED_)' }).Count) {
            throw 'Use a terminal without preconfigured Cloudflare Tunnel environment variables.'
        }
        $cloudflared = Find-Cloudflared
    }
    Assert-PortFree
    Add-Type -AssemblyName System.Net.Http
    $pageHash = (Get-FileHash -LiteralPath 'local/hello.html' -Algorithm SHA256).Hash
    $runRelative = '.phase1-tools/tunnel-' + [guid]::NewGuid().ToString('N')
    $runDirectory = Join-Path $root $runRelative
    $null = New-Item -ItemType Directory -Path $runDirectory -Force
    $localClient = New-ProbeClient -Loopback
    $localUrl = "http://127.0.0.1:$Port/hello.html"

    $step = 'Verify the loopback server'
    Write-Host '[2/5] Starting Python and verifying that only hello.html is served.'
    $pythonProcess = Start-OwnedProcess $python @('-I', '-S', '-B', 'dev/tunnel-server.py', "$Port") 'python'
    $localBefore = Wait-ForPage $localClient $localUrl $pythonProcess 8
    $observations.Add("Loopback $localUrl returned $localBefore with the exact demo page.")
    foreach ($route in @('/', '/index.html', '/PRD.md', '/%2e%2e/PRD.md')) {
        $probe = Get-PageProbe $localClient "http://127.0.0.1:$Port$route"
        if ($probe.Summary -cne 'HTTP 404') { throw 'The loopback server returned an unexpected response for a disallowed path.' }
    }
    Write-Host "Verified $localUrl ($localBefore). Other paths returned HTTP 404."

    if (-not $LocalOnly) {
        $step = 'Verify the public tunnel'
        Write-Host '[3/5] Opening a Quick Tunnel for the single local page.'
        $liveAttempt = $true
        $publicClient = New-ProbeClient
        $isolatedConfig = "$runRelative/empty.yml"
        [IO.File]::WriteAllText((Join-Path $root $isolatedConfig), '{}', [Text.UTF8Encoding]::new($false))
        $tunnelArgs = @('tunnel', '--config', $isolatedConfig, '--no-autoupdate',
            '--metrics', '127.0.0.1:0', '--url', "http://127.0.0.1:$Port", '--protocol')
        Write-Host "Connector startup budget: $StartupSeconds seconds. QUIC uses UDP 7844 and HTTP/2 uses TCP 7844."
        $tunnelProcess = Start-OwnedProcess $cloudflared ($tunnelArgs + $Protocol) 'cloudflared'
        $startup = Wait-TunnelStartup $tunnelProcess 'cloudflared'
        if (-not $startup.Registered -and $Protocol -eq 'auto' -and $startup.QuicFailure) {
            Stop-OwnedProcess $tunnelProcess
            Write-Host 'Trying Cloudflare HTTP/2 once. This may generate a different URL.'
            $observations.Add('The first attempt did not register. Retried over HTTP/2 (TCP 7844).')
            $tunnelProcess = Start-OwnedProcess $cloudflared ($tunnelArgs + 'http2') 'cloudflared-http2'
            $startup = Wait-TunnelStartup $tunnelProcess 'cloudflared-http2'
        }
        if (-not $startup.Registered) {
            throw "cloudflared did not report both a Quick Tunnel URL and a registered connection within the startup budget."
        }
        $publicUrl = $startup.Url
        $manualOpen = $false
        $manualClosed = $false
        if ($BrowserEvidence) {
            $browserOpen = Invoke-Native $node @('dev/capture-evidence.cjs','tunnel-open',$Browser,$publicUrl)
            if ($browserOpen.Code -ne 0) { throw "Desktop browser could not capture the verified open page (exit $($browserOpen.Code))." }
            $open = [pscustomobject]@{ Match = $true; Summary = 'HTTP 200 and exact page in the automated desktop browser' }
        } else {
            $open = Wait-PublicPage $publicClient $publicUrl $tunnelProcess
        }
        $observations.Add("Automated public open check at $([DateTimeOffset]::UtcNow.ToString('o')): $($open.Summary). Verified exact page: $($open.Match).")
        if ($tunnelProcess.HasExited) { throw 'cloudflared exited before the cellular check.' }
        if (-not $open.Match) {
            Write-Host 'The connector registered, but this PC could not verify the public page. Try the cellular check before closing.'
        }
        if (-not $BrowserEvidence) {
            Write-Host "Use cellular data to open $publicUrl and capture screens/04-tunnel-open.png if the Local Station page loads."
            $manualOpen = (Read-Host 'Type YES if the correct page loaded on cellular and you captured it, or press Enter to record it as unconfirmed. This closes the tunnel') -ieq 'YES'
            $observations.Add("Manual cellular open check (user-reported): $(if ($manualOpen) { 'page loaded and screenshot captured' } else { 'unconfirmed' }).")
        }

        $step = 'Close the tunnel and verify the same URL'
        Write-Host '[4/5] Stopping cloudflared and checking that the same public URL is unavailable.'
        Stop-OwnedProcess $tunnelProcess
        $observations.Add("The cloudflared process started by this run exited at $([DateTimeOffset]::UtcNow.ToString('o')).")
        $observations.Add(('Loopback immediately after tunnel shutdown: {0} with the exact demo page.' -f
            (Wait-ForPage $localClient $localUrl $pythonProcess 3)))
        $closureVerified = $false
        if ($BrowserEvidence) {
            $browserClosed = Invoke-Native $node @('dev/capture-evidence.cjs','tunnel-closed',$Browser,$publicUrl)
            $closureVerified = $browserClosed.Code -eq 0
            $observations.Add("Automated desktop closure capture for the same URL: $closureVerified. No cellular observation was made by this run.")
        } else { try {
            $closedStatus = Wait-ForClosure $publicClient $publicUrl
            $closureVerified = $true
            $observations.Add("Automated closure check at $([DateTimeOffset]::UtcNow.ToString('o')): $closedStatus on consecutive requests.")
            Write-Host "Public URL unavailable ($closedStatus)."
        } catch {
            $observations.Add("Automated closure check: inconclusive. $($_.Exception.Message)")
            Write-Host 'This PC could not establish public closure. Check the exact URL again on cellular.'
        } }
        $localAfter = Wait-ForPage $localClient $localUrl $pythonProcess 3
        $observations.Add("Loopback still returned $localAfter with the exact demo page after the public closure check.")
        Write-Host "Local Python page still returns $localAfter."
        $step = 'Finish the demonstration'
        if (-not $BrowserEvidence) {
            Write-Host "Refresh $publicUrl on the same phone and capture screens/05-tunnel-closed.png."
            Write-Host '[5/5] Waiting for the closed-tunnel screenshot before stopping Python.'
            $manualClosed = (Read-Host 'Type YES if the same cellular URL showed an error and you captured it, or press Enter to record it as unconfirmed. This stops Python') -ieq 'YES'
            $observations.Add("Manual cellular closure check (user-reported): $(if ($manualClosed) { 'same URL showed an error and screenshot captured' } else { 'unconfirmed' }).")
        }
        if ((-not $open.Match -and -not $manualOpen) -or (-not $closureVerified -and -not $manualClosed)) {
            throw 'The experiment is incomplete because an open or closed check remains unconfirmed.'
        }
    } else {
        Write-Host 'Local-only check complete. A public tunnel was not started.'
    }
} catch {
    $failed = $true
    $message = if ($_.FullyQualifiedErrorId -eq $_.Exception.Message) { $_.Exception.Message } else {
        'PowerShell {0} at script line {1}. Diagnostic details withheld.' -f $_.Exception.GetType().Name, $_.InvocationInfo.ScriptLineNumber
    }
    Write-Host "Stopped during $step. $message"
    $observations.Add("Stopped during $step. $message")
} finally {
    foreach ($child in @($tunnelProcess, $pythonProcess)) {
        try { Stop-OwnedProcess $child } catch {
            $failed = $true
            $observations.Add('Cleanup could not confirm exit for a demo child process.')
            Write-Host 'Cleanup could not confirm exit for a demo child process.'
        }
    }
    if ($null -ne $pythonProcess -and $pythonProcess.HasExited) {
        $observations.Add("The Python process started by this run exited at $([DateTimeOffset]::UtcNow.ToString('o')).")
    }
    foreach ($client in @($publicClient, $localClient)) {
        if ($null -ne $client) { $client.Dispose() }
    }
    if ($liveAttempt) {
        try {
            Write-RunEvidence
            Write-Host 'Recorded observed results in TUNNEL.md.'
        } catch {
            $failed = $true
            Write-Host "Could not append to TUNNEL.md ($($_.Exception.GetType().Name)). Check $runRelative/TUNNEL-run.md for the per-run copy."
        }
    }
}
if ($failed) { exit 1 }
exit 0
