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
Write-Host "OK: $file parses with no errors (system code page: $([System.Text.Encoding]::Default.WebName))"

# 1b. Windows PowerShell 5.1 reads a .ps1 without a byte-order mark in the PC's ANSI code page. On a
#     Western-locale PC that is Windows-1252, where UTF-8 punctuation such as an em dash ends in byte
#     0x94, which decodes to a curly quote that PowerShell treats as the end of a string. The script can
#     still parse, but as different code, so compare the tokens of both readings, not just the errors.
$utf8Tokens = $null
$utf8Errors = $null
$cp1252Tokens = $null
$cp1252Errors = $null
[System.Management.Automation.Language.Parser]::ParseInput([System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false)), [ref]$utf8Tokens, [ref]$utf8Errors) | Out-Null
[System.Management.Automation.Language.Parser]::ParseInput([System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::GetEncoding(1252)), [ref]$cp1252Tokens, [ref]$cp1252Errors) | Out-Null
if ($cp1252Errors.Count -gt 0) {
    foreach ($e in $cp1252Errors) {
        Write-Host "::error file=$file,line=$($e.Extent.StartLineNumber)::When read as Windows-1252: $($e.Message)"
    }
    exit 1
}
$tokenCount = [Math]::Min($utf8Tokens.Count, $cp1252Tokens.Count)
for ($i = 0; $i -lt $tokenCount; $i++) {
    if ($utf8Tokens[$i].Kind -ne $cp1252Tokens[$i].Kind) {
        Write-Host "::error file=$file,line=$($utf8Tokens[$i].Extent.StartLineNumber)::Read as Windows-1252 (how Windows PowerShell 5.1 reads a .ps1 without a BOM) this line is different code: a non-ASCII character changes where a string ends ($($utf8Tokens[$i].Kind) vs $($cp1252Tokens[$i].Kind))"
        exit 1
    }
}
if ($utf8Tokens.Count -ne $cp1252Tokens.Count) {
    Write-Host "::error file=$file::Read as Windows-1252 the script has $($cp1252Tokens.Count) tokens instead of $($utf8Tokens.Count)"
    exit 1
}
Write-Host "OK: $file reads as the same code in UTF-8 and Windows-1252 ($($utf8Tokens.Count) tokens)"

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
