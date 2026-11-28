# End-to-end test of JAMBOREE's command-line mode, with the real script and no mocking:
#   JAMBOREE.ps1 -Headless 1 -Command JamboreeDoctor
# It must run the function, print its report, return 0 and never open the GUI (a GUI would block until the
# timeout). Run by .github/workflows/check.yml on Windows PowerShell 5.1, or locally:
#   powershell -ExecutionPolicy Bypass -File .github\scripts\Test-Headless.ps1

param([string]$Path = (Join-Path $PSScriptRoot '..\..\JAMBOREE.ps1'))

$Path = (Resolve-Path -Path $Path).Path
$dir = Join-Path $env:TEMP ('jamboree-headless-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
Copy-Item -Path $Path -Destination $dir
$stdoutFile = Join-Path $dir 'stdout.txt'
$stderrFile = Join-Path $dir 'stderr.txt'

$arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$dir\JAMBOREE.ps1`"", '-Headless', '1', '-Command', 'JamboreeDoctor')
$proc = Start-Process -FilePath powershell.exe -ArgumentList $arguments -WorkingDirectory $dir -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile -NoNewWindow -PassThru
$null = $proc.Handle   # keeps the exit code readable after the process ends
if (-not $proc.WaitForExit(180000)) {
    $proc.Kill()
    Write-Host '::error::JAMBOREE did not finish within 180 seconds in headless mode (did the GUI open?)'
    exit 1
}

$stdout = Get-Content -Path $stdoutFile -Raw -ErrorAction SilentlyContinue
$stderr = Get-Content -Path $stderrFile -Raw -ErrorAction SilentlyContinue
Write-Host '----- stdout -----'
Write-Host $stdout
if ($stderr) {
    Write-Host '----- stderr -----'
    Write-Host $stderr
}

$failed = $false
function Assert-That {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { Write-Host "PASS: $Name" }
    else { Write-Host "::error::FAIL: $Name"; $script:failed = $true }
}
Assert-That ($proc.ExitCode -eq 0) "headless run exits with code 0 (was $($proc.ExitCode))"
Assert-That ("$stdout" -match 'Executing: JamboreeDoctor') '-Command JamboreeDoctor found exactly that function'
Assert-That ("$stdout" -match 'JAMBOREE doctor:') 'the Doctor started'
Assert-That ("$stdout" -match 'Doctor: ') 'the Doctor reached its summary line'
Assert-That ("$stdout" -match 'Headless: not opening the GUI') '-Headless 1 skips the GUI'
Assert-That (("$stdout$stderr") -notmatch 'is not recognized as the name of a cmdlet') 'no call to a command that does not exist'
Assert-That (("$stdout$stderr") -notmatch 'ParserError') 'no parser errors'

Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
if ($failed) { exit 1 }
Write-Host 'Headless smoke test passed'
