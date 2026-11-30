$ErrorActionPreference = 'Stop'

# Load functions without starting the interactive Windows installer.
$installer = Join-Path $PSScriptRoot '../install-claude.ps1'
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($installer, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors) { throw ($parseErrors -join "`n") }
$functions = $ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
}, $false)
foreach ($definition in $functions) {
    . ([scriptblock]::Create($definition.Extent.Text))
}

function Assert-Equal($Expected, $Actual, $Scenario) {
    if ($Expected -cne $Actual) {
        throw "${Scenario}: expected '$Expected', got '$Actual'"
    }
}

foreach ($name in 'Ensure-ClaudeCode', 'Ensure-ClaudeDesktop', 'Ensure-CcSwitch') {
    if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
        throw "Missing installer behavior: $name"
    }
}

function Write-OK {}
function Write-Info {}
function Write-Warn {}
function Write-Fail {}
function Refresh-Path {}
function Ensure-NpmGlobalPath {}

function claude {}
function winget.exe {}
function Get-AppxPackage {
    param($Name)
    if ($script:appxFamily -and ($script:appxFamily -split '_')[0] -like $Name) {
        [pscustomobject]@{ PackageFamilyName = $script:appxFamily }
    }
}
function Get-ItemProperty { $script:registeredApp }

function Get-CommandText {
    param($Command, $Arguments)
    if ($Command -eq 'claude') {
        if ($script:cliInstalled) { return @{ ExitCode = 0; Text = '2.1.121 (Claude Code)' } }
        return @{ ExitCode = 1; Text = '' }
    }

    $source = $Arguments[[array]::IndexOf($Arguments, '--source') + 1]
    $packageId = @{ msstore = '9P6K58THS811'; winget = 'Anthropic.Claude' }
    Assert-Equal $packageId[$source] $Arguments[2] 'Exact desktop package ID'
    $call = "$($Arguments[0]):$source"
    $script:wingetCalls += $call
    if (-not $script:wingetResults.ContainsKey($call)) { throw "Unexpected WinGet call: $call" }
    if ($Arguments[0] -eq 'install') {
        Assert-Equal $true ($Arguments -contains '--no-upgrade') 'Do not upgrade if app appears after detection'
        if ($script:appxAfterInstall) { $script:appxFamily = $script:appxAfterInstall }
    }
    return @{ ExitCode = $script:wingetResults[$call]; Text = '' }
}

function Install-NpmPackage {
    $script:npmInstallCount++
    $script:cliInstalled = $true
    return $true
}

function Find-CcSwitchExecutable {}
function Test-FileSignature { return $true }
function Start-Process {
    $script:msiInstallCount++
    return @{ ExitCode = 0 }
}

$script:npmInstallCount = 0
$script:cliInstalled = $true
Assert-Equal $true (Ensure-ClaudeCode) 'Existing Claude Code'
Assert-Equal 0 $script:npmInstallCount 'Skip npm install'

$script:cliInstalled = $false
Assert-Equal $true (Ensure-ClaudeCode) 'Missing Claude Code'
Assert-Equal 1 $script:npmInstallCount 'Install Claude Code once'

$script:wingetCalls = @()
$script:wingetResults = @{}
$script:appxFamily = 'Claude_pzs8sxrjxfjjc'
Assert-Equal $true (Ensure-ClaudeDesktop) 'Existing Claude Desktop MSIX'
Assert-Equal '' ($script:wingetCalls -join ',') 'Skip WinGet for existing MSIX'

$script:appxFamily = 'AnthropicPBC.Claude_fnn82j28hfe8t'
Assert-Equal $true (Ensure-ClaudeDesktop) 'Existing Microsoft Store Claude Desktop'
Assert-Equal '' ($script:wingetCalls -join ',') 'Skip both sources for existing Store package'

$script:appxFamily = $null
$script:registeredApp = [pscustomobject]@{ DisplayName = 'Claude'; Publisher = 'Anthropic, PBC' }
Assert-Equal $true (Ensure-ClaudeDesktop) 'Existing Claude Desktop via legacy installer'
Assert-Equal '' ($script:wingetCalls -join ',') 'Skip WinGet for existing legacy install'

$script:registeredApp = $null
$notFound = 0x8A150014
$script:wingetResults = @{ 'list:msstore' = 0 }
Assert-Equal $true (Ensure-ClaudeDesktop) 'Existing Claude Desktop listed by the Store source'
Assert-Equal 'list:msstore' ($script:wingetCalls -join ',') 'Skip desktop install'

$script:wingetCalls = @()
$script:wingetResults = @{ 'list:msstore' = $notFound; 'install:msstore' = 0 }
Assert-Equal $true (Ensure-ClaudeDesktop) 'Install missing Claude Desktop from the Microsoft Store'
Assert-Equal 'list:msstore,install:msstore' ($script:wingetCalls -join ',') 'Use the Microsoft Store first'

$script:wingetCalls = @()
$script:wingetResults['install:msstore'] = 0x8A150061
Assert-Equal $true (Ensure-ClaudeDesktop) 'Desktop installed between check and installation'
Assert-Equal 'list:msstore,install:msstore' ($script:wingetCalls -join ',') 'WinGet skips an app installed concurrently'

$script:wingetCalls = @()
$script:wingetResults = @{ 'list:msstore' = $notFound; 'install:msstore' = 1; 'list:winget' = $notFound; 'install:winget' = 0 }
Assert-Equal $true (Ensure-ClaudeDesktop) 'Use the community source if the Store download fails'
Assert-Equal 'list:msstore,install:msstore,list:winget,install:winget' ($script:wingetCalls -join ',') 'Try both sources in order'

$script:wingetCalls = @()
$script:appxAfterInstall = 'AnthropicPBC.Claude_fnn82j28hfe8t'
Assert-Equal $true (Ensure-ClaudeDesktop) 'Store registered Claude despite reporting an error'
Assert-Equal 'list:msstore,install:msstore' ($script:wingetCalls -join ',') 'Do not install a second package identity'
$script:appxAfterInstall = $null
$script:appxFamily = $null

$script:wingetCalls = @()
$script:wingetResults = @{ 'list:msstore' = 1; 'list:winget' = 0 }
Assert-Equal $true (Ensure-ClaudeDesktop) 'Existing Claude Desktop listed by the community source'
Assert-Equal 'list:msstore,list:winget' ($script:wingetCalls -join ',') 'Skip desktop install if already installed'

$script:wingetCalls = @()
$script:wingetResults['list:winget'] = 1
Assert-Equal $false (Ensure-ClaudeDesktop) 'Both source checks failed'
Assert-Equal 'list:msstore,list:winget' ($script:wingetCalls -join ',') 'Do not install when both checks fail'

$CcSwitchVersion = 'v4.0.9'
$CcSwitchMsiFile = 'CC-Switch-v4.0.9-Windows.msi'
$repoDir = Split-Path $PSScriptRoot
$script:msiInstallCount = 0
$script:registeredApp = [pscustomobject]@{ DisplayName = 'CC Switch'; DisplayVersion = '4.1.0' }
Assert-Equal $true (Ensure-CcSwitch $repoDir) 'Existing CC-Switch'
Assert-Equal 0 $script:msiInstallCount 'Do not reinstall or downgrade CC-Switch'

$script:registeredApp = $null
Assert-Equal $true (Ensure-CcSwitch $repoDir) 'Missing CC-Switch'
Assert-Equal 1 $script:msiInstallCount 'Install CC-Switch once'

Write-Host 'Installer behavior tests passed'
