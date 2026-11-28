# Static checks for JAMBOREE.ps1. Run by .github/workflows/check.yml, or locally:
#   powershell -ExecutionPolicy Bypass -File .github\scripts\Check-Jamboree.ps1
#
# 1. JAMBOREE.ps1 parses with no syntax errors (Windows PowerShell 5.1 parser)       -> error
# 2. every command a GUI button runs is a defined function or an available command  -> error
# 3. every other command the script calls is a defined function, cmdlet or program -> warning
#    (external tools such as adb only exist once JAMBOREE has downloaded them)

param([string]$Path = (Join-Path $PSScriptRoot '..\..\JAMBOREE.ps1'))

$Path = (Resolve-Path -Path $Path).Path
$file = Split-Path -Path $Path -Leaf
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$parseErrors)

if ($parseErrors.Count -gt 0) {
    foreach ($e in $parseErrors) {
        Write-Host "::error file=$file,line=$($e.Extent.StartLineNumber)::$($e.Message)"
    }
    exit 1
}
Write-Host "OK: $file parses with no errors"

$defined = @{}
$ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
    ForEach-Object { $defined[$_.Name] = $true }
Write-Host "Found $($defined.Count) function definitions"

function Test-CommandName([string]$Name) {
    return $defined.ContainsKey($Name) -or [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

# 2. GUI buttons are hashtables with Text and Action keys
$failed = $false
$buttons = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) | Where-Object {
    $keys = @($_.KeyValuePairs | ForEach-Object { $_.Item1.Extent.Text.Trim('"', "'") })
    ($keys -contains 'Text') -and ($keys -contains 'Action')
})
foreach ($b in $buttons) {
    $text   = ($b.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim('"', "'") -eq 'Text' }).Item2.Extent.Text
    $action = ($b.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim('"', "'") -eq 'Action' }).Item2
    $calls  = $action.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $calls) {
        $name = $c.GetCommandName()
        if ($name -and -not (Test-CommandName $name)) {
            Write-Host "::error file=$file,line=$($c.Extent.StartLineNumber)::Button $text runs '$name', which is not defined"
            $failed = $true
        }
    }
}
if ($failed) { exit 1 }
Write-Host "OK: all $($buttons.Count) buttons run defined commands"

# 3. everything else: report unknown command names once each
$unknown = @{}
$ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object {
    $name = $_.GetCommandName()
    if ($name -and -not $unknown.ContainsKey($name) -and -not (Test-CommandName $name)) {
        $unknown[$name] = $_.Extent.StartLineNumber
    }
}
foreach ($name in ($unknown.Keys | Sort-Object)) {
    Write-Host "::warning file=$file,line=$($unknown[$name])::'$name' is not a defined function or an installed command"
}
Write-Host "Done: $($unknown.Count) unknown command name(s) reported as warnings"
exit 0
