# Read the packaged data and functions without executing the installation entry point.
param([Parameter(Mandatory=$true)][string]$Folder, [Parameter(Mandatory=$true)][string]$Arch)
$ErrorActionPreference = 'Stop'
$installer = Join-Path $Folder 'install-claude.ps1'
$tokens = $null
$errors = $null
$tree = [System.Management.Automation.Language.Parser]::ParseFile($installer, [ref]$tokens, [ref]$errors)
if ($errors) { throw ($errors -join [Environment]::NewLine) }
$definitions = $tree.FindAll({
    param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $n.Name -in 'Assert-Bundle','Assert-File'
}, $false)
foreach ($def in $definitions) { . ([scriptblock]::Create($def.Extent.Text)) }
$json = $tokens | Where-Object Kind -eq HereStringLiteral | Select-Object -First 1
$data = ConvertFrom-Json -InputObject $json.Value
Assert-Bundle $data (Join-Path $Folder 'files') $Arch 22621
$versions = Get-Content -LiteralPath (Join-Path $Folder 'versions.json') -Raw | ConvertFrom-Json
foreach ($name in 'CLI','Desktop','Node','npm','WebView2','CCSwitch') {
    if (-not $versions.$name -or $versions.$name -ne $data.Versions.$name) { throw "Wrong version for $name" }
}
Write-Host "Verified $Arch bundle"
