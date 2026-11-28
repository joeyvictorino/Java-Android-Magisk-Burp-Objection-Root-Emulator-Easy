# Runs JAMBOREE's own download-verification, update, release-cooldown and -Command code and checks the results.
# Run by .github/workflows/check.yml on Windows PowerShell 5.1, or locally:
#   powershell -ExecutionPolicy Bypass -File .github\scripts\Test-Jamboree.ps1
#
# JAMBOREE.ps1 opens a GUI when it runs, so it cannot be dot-sourced. The functions under test are cut out of
# the script with the PowerShell parser, so the tests run the code that ships, not a copy of it.

param([string]$Path = (Join-Path $PSScriptRoot '..\..\JAMBOREE.ps1'))

$ErrorActionPreference = 'Stop'
$Path = (Resolve-Path -Path $Path).Path
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)

$functionNames = @(
    'Write-Message', 'downloadFile', 'Get-SidecarSha256', 'Get-GitHubReleaseAsset',
    'Get-MinReleaseAgeDays', 'Get-PipCooldownArgs', 'Get-NpmCooldownArgs',
    'Find-JamboreeFunction', 'Get-NewUrlHosts', 'Test-JamboreeUpdateFile'
)
foreach ($name in $functionNames) {
    $def = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
    if (-not $def) {
        Write-Host "::error::function $name was not found in $Path"
        exit 1
    }
    . ([scriptblock]::Create($def.Extent.Text))
}

$script:failures = 0
function Assert-That {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { Write-Host "PASS: $Name" }
    else { Write-Host "::error::FAIL: $Name"; $script:failures++ }
}

$tmp = Join-Path $env:TEMP ('jamboree-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$VARCD = $tmp
$job = $null

try {
    # ---- downloadFile: SHA-256 verification against a local web server -----------------------------------
    $goodBytes = [System.Text.Encoding]::ASCII.GetBytes('JAMBOREE test payload ' * 1000)
    $hasher = [System.Security.Cryptography.SHA256]::Create()
    $goodSha = [BitConverter]::ToString($hasher.ComputeHash($goodBytes)) -replace '-', ''
    $files = @{
        '/ready'           = [System.Text.Encoding]::ASCII.GetBytes('ok')
        '/good.bin'        = $goodBytes
        '/good.bin.sha256' = [System.Text.Encoding]::ASCII.GetBytes($goodSha.ToLower() + "  good.bin`n")
    }
    $port = Get-Random -Minimum 30000 -Maximum 39000
    $serverScript = {
        param($port, $files)
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add("http://127.0.0.1:$port/")
        $listener.Start()
        while ($true) {
            $ctx = $listener.GetContext()
            $urlPath = $ctx.Request.Url.AbsolutePath
            if ($urlPath -eq '/stop') { $ctx.Response.Close(); break }
            if ($files.ContainsKey($urlPath)) {
                $bytes = $files[$urlPath]
                $ctx.Response.ContentLength64 = $bytes.Length
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                $ctx.Response.OutputStream.Close()
            }
            else {
                $ctx.Response.StatusCode = 404
                $ctx.Response.Close()
            }
        }
        $listener.Stop()
    }
    $job = Start-Job -ScriptBlock $serverScript -ArgumentList $port, $files
    $base = "http://127.0.0.1:$port"
    $ready = $false
    for ($i = 0; $i -lt 40 -and -not $ready; $i++) {
        try { Invoke-WebRequest -Uri "$base/ready" -UseBasicParsing -TimeoutSec 2 | Out-Null; $ready = $true }
        catch { Start-Sleep -Milliseconds 500 }
    }
    if (-not $ready) {
        Write-Host "::error::the local test web server did not start: $(Receive-Job -Job $job -ErrorAction SilentlyContinue | Out-String)"
        exit 1
    }

    $out = Join-Path $tmp 'good.bin'
    downloadFile "$base/good.bin" $out $goodSha
    Assert-That ((Test-Path $out) -and ((Get-FileHash -Path $out -Algorithm SHA256).Hash -eq $goodSha)) 'downloadFile keeps a download whose SHA-256 matches'
    Remove-Item -Path $out -Force

    downloadFile "$base/good.bin" $out $goodSha.ToLower()
    Assert-That (Test-Path $out) 'downloadFile accepts the SHA-256 in lowercase'
    Remove-Item -Path $out -Force

    $threw = $false
    try { downloadFile "$base/good.bin" $out ('0' * 64) } catch { $threw = $true }
    Assert-That ($threw -and -not (Test-Path $out)) 'downloadFile throws and deletes the file when the SHA-256 does not match'

    downloadFile "$base/good.bin" $out
    Assert-That (Test-Path $out) 'downloadFile still works when no SHA-256 is given'

    Assert-That ((Get-SidecarSha256 "$base/good.bin") -eq $goodSha) 'Get-SidecarSha256 reads the hash from a .sha256 file'
    Assert-That ($null -eq (Get-SidecarSha256 "$base/missing.bin")) 'Get-SidecarSha256 returns nothing when there is no .sha256 file'

    # ---- Get-GitHubReleaseAsset, with GitHub's API replaced by canned data -------------------------------
    $script:fakeRelease = [PSCustomObject]@{
        tag_name = 'v1.2.3'
        assets   = @(
            [PSCustomObject]@{ name = 'tool-win64.zip'; browser_download_url = 'https://example.invalid/tool-win64.zip'; digest = ('sha256:' + ('a' * 64)) },
            [PSCustomObject]@{ name = 'tool.apk'; browser_download_url = 'https://example.invalid/tool.apk'; digest = $null }
        )
    }
    function Invoke-RestMethod {
        param($Method, $Uri, $Headers)
        $script:lastUri = $Uri
        return $script:fakeRelease
    }
    $asset = Get-GitHubReleaseAsset -Repo 'owner/repo' -Like '*.zip'
    Assert-That (($asset.Url -eq 'https://example.invalid/tool-win64.zip') -and ($asset.Sha256 -eq ('a' * 64)) -and ($asset.Tag -eq 'v1.2.3')) 'Get-GitHubReleaseAsset returns the URL, tag and SHA-256 that GitHub publishes'
    Assert-That ($script:lastUri -eq 'https://api.github.com/repos/owner/repo/releases/latest') 'Get-GitHubReleaseAsset asks for the latest release by default'
    $asset = Get-GitHubReleaseAsset -Repo 'owner/repo' -Like '*.apk'
    Assert-That (($asset.Url -eq 'https://example.invalid/tool.apk') -and ($null -eq $asset.Sha256)) 'Get-GitHubReleaseAsset returns no SHA-256 when GitHub published none'
    $asset = Get-GitHubReleaseAsset -Repo 'owner/repo' -Like '*.zip' -Tag '17.9.10'
    Assert-That ($script:lastUri -eq 'https://api.github.com/repos/owner/repo/releases/tags/17.9.10') 'Get-GitHubReleaseAsset asks for a given tag'
    $threw = $false
    try { Get-GitHubReleaseAsset -Repo 'owner/repo' -Like '*.msi' | Out-Null } catch { $threw = $true }
    Assert-That $threw 'Get-GitHubReleaseAsset throws when no asset matches'

    # ---- release cooldown ---------------------------------------------------------------------------------
    $savedAge = $env:JAMBOREE_MIN_RELEASE_AGE_DAYS
    try {
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = $null
        Assert-That ((Get-MinReleaseAgeDays) -eq 3) 'the release cooldown is 3 days by default'
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = '7'
        Assert-That ((Get-MinReleaseAgeDays) -eq 7) 'JAMBOREE_MIN_RELEASE_AGE_DAYS sets the cooldown'
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = '0'
        Assert-That ((Get-MinReleaseAgeDays) -eq 0) 'JAMBOREE_MIN_RELEASE_AGE_DAYS=0 turns the cooldown off'
        Assert-That ((Get-NpmCooldownArgs) -eq '') 'no npm option when the cooldown is off'
        Assert-That ((Get-PipCooldownArgs -PythonExe (Join-Path $tmp 'python.exe')) -eq '') 'no pip option when the cooldown is off'
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = 'abc'
        Assert-That ((Get-MinReleaseAgeDays) -eq 3) 'a value that is not a number falls back to 3 days'
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = '-1'
        Assert-That ((Get-MinReleaseAgeDays) -eq 3) 'a negative value falls back to 3 days'

        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = '3'
        $npmArgs = Get-NpmCooldownArgs
        $isDate = $npmArgs -match '^ --before=(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z) $'
        Assert-That $isDate 'npm gets --before=<UTC date>'
        if ($isDate) {
            $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
            $before = [datetime]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture, $styles)
            $ageDays = ([datetime]::UtcNow - $before).TotalDays
            Assert-That (($ageDays -gt 2.99) -and ($ageDays -lt 3.01)) "the npm cutoff is 3 days ago ($([math]::Round($ageDays, 4)) days)"
        }
        Assert-That ((Get-PipCooldownArgs -PythonExe (Join-Path $tmp 'python.exe')) -eq '') 'no pip option when there is no python to ask'
        $python = Get-Command python -ErrorAction SilentlyContinue
        if ($python) {
            $pipArgs = Get-PipCooldownArgs -PythonExe $python.Source
            Write-Host "pip option on this machine: '$pipArgs'"
            Assert-That (($pipArgs -eq '') -or ($pipArgs -eq ' --uploaded-prior-to P3D ')) 'pip gets --uploaded-prior-to P3D, or nothing when this pip is too old'
        }
    }
    finally {
        $env:JAMBOREE_MIN_RELEASE_AGE_DAYS = $savedAge
    }

    # ---- -Command matching ---------------------------------------------------------------------------------
    $candidates = @('StartBurp', 'StartBurpPro', 'StartBurpSocks', 'StartZAP', 'JamboreeDoctor')
    Assert-That (@(Find-JamboreeFunction -Name 'StartBurp' -Candidates $candidates).Count -eq 1) '-Command StartBurp runs only StartBurp, not every function that contains it'
    Assert-That (@(Find-JamboreeFunction -Name 'startburp' -Candidates $candidates).Count -eq 1) '-Command ignores letter case'
    Assert-That (@(Find-JamboreeFunction -Name 'burp' -Candidates $candidates).Count -eq 3) '-Command burp lists all three Burp functions so the caller can refuse'
    Assert-That (@(Find-JamboreeFunction -Name 'zap' -Candidates $candidates).Count -eq 1) '-Command accepts a partial name that matches one function'
    Assert-That (@(Find-JamboreeFunction -Name 'nothing' -Candidates $candidates).Count -eq 0) '-Command finds nothing for an unknown name'

    # ---- update checks ------------------------------------------------------------------------------------
    $hosts = @(Get-NewUrlHosts -OldText 'a https://github.com/x http://127.0.0.1:8080/y' -NewText 'a https://GitHub.com/z https://evil.example.org/p http://127.0.0.1:9/q')
    Assert-That (($hosts.Count -eq 1) -and ($hosts[0] -eq 'evil.example.org')) 'Get-NewUrlHosts reports only hosts the old script did not contain'
    Assert-That (@(Get-NewUrlHosts -OldText 'https://a.example/x' -NewText 'https://a.example/y').Count -eq 0) 'Get-NewUrlHosts reports nothing when no host is new'

    $validText = @'
$Global:VerNum = 'JAMBOREE 9.9.9'
Write-Host 'ok'
'@
    $noVersionText = @'
Write-Host 'ok'
'@
    $syntaxErrorText = @'
$Global:VerNum = 'JAMBOREE 9.9.9'
function {
'@
    $f = Join-Path $tmp 'update.ps1'
    Set-Content -Path $f -Value $validText -Encoding UTF8
    $r = Test-JamboreeUpdateFile -Path $f
    Assert-That ($r.Ok -and ($r.Version -eq 'JAMBOREE 9.9.9') -and ($r.Sha256 -match '^[0-9A-F]{64}$')) 'Test-JamboreeUpdateFile accepts a script with a version line that parses'
    Set-Content -Path $f -Value $noVersionText -Encoding UTF8
    $r = Test-JamboreeUpdateFile -Path $f
    Assert-That ((-not $r.Ok) -and ($r.Reason -match 'version')) 'Test-JamboreeUpdateFile rejects a script with no version line'
    Set-Content -Path $f -Value $syntaxErrorText -Encoding UTF8
    $r = Test-JamboreeUpdateFile -Path $f
    Assert-That ((-not $r.Ok) -and ($r.Reason -match 'syntax')) 'Test-JamboreeUpdateFile rejects a script with a syntax error'
    Set-Content -Path $f -Value '' -Encoding UTF8
    $r = Test-JamboreeUpdateFile -Path $f
    Assert-That (-not $r.Ok) 'Test-JamboreeUpdateFile rejects an empty file'
    $r = Test-JamboreeUpdateFile -Path (Join-Path $tmp 'does-not-exist.ps1')
    Assert-That (-not $r.Ok) 'Test-JamboreeUpdateFile rejects a file that does not exist'

    $r = Test-JamboreeUpdateFile -Path $Path
    $realVersion = [regex]::Match((Get-Content -Path $Path -Raw), '\$Global:VerNum\s*=\s*''([^'']*)''').Groups[1].Value
    Assert-That ($r.Ok -and ($r.Version -eq $realVersion)) "the real JAMBOREE.ps1 passes its own update check ($realVersion)"
}
finally {
    if ($job) {
        try { Invoke-WebRequest -Uri "http://127.0.0.1:$port/stop" -UseBasicParsing -TimeoutSec 2 | Out-Null } catch { }
        Stop-Job -Job $job -ErrorAction SilentlyContinue
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:failures -gt 0) {
    Write-Host "::error::$($script:failures) check(s) failed"
    exit 1
}
Write-Host 'All checks passed'
