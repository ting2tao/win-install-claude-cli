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

function Assert-Throws($Block, $Scenario) {
    try { & $Block } catch { return }
    throw "Expected failure: $Scenario"
}

Assert-Equal 'arm64' (Get-BundleArch 'ARM64') 'Native ARM'
Assert-Equal 'x64' (Get-BundleArch 'AMD64') 'Native x64'
Assert-Throws { Get-BundleArch 'x86' } 'No 32-bit fallback'
$script:reboot = $false
Assert-InstallExit 0 'Node'
Assert-Equal $false $script:reboot 'No reboot'
Assert-InstallExit 3010 'Node'
Assert-Equal $true $script:reboot 'Reboot requested'
Assert-Throws { Assert-InstallExit 1603 'Node' } 'Real MSI failure'
$hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash
Assert-File $installer $hash
Assert-Throws { Assert-File $installer ('0' * 64) } 'Reject tampered package'
Assert-Throws { Assert-File "$installer.missing" $hash } 'Reject missing package'
if ($ast.Extent.Text -match 'https?://|Invoke-WebRequest|Invoke-RestMethod|winget\.exe|npm config set') {
    throw 'Unexpected network or registry operation'
}

$script:desktop = $false
$script:count = 0
function Get-ItemProperty { $script:legacy }
function Get-AppxPackage {
    if ($script:desktop) {
        [pscustomobject]@{PackageFamilyName=$script:family; Status='Ok';Version='19.9903.1.0'}
    }
}
function Add-AppxPackage { $script:count++; $script:desktop = $script:register }
$script:family = 'Claude_pzs8sxrjxfjjc'
$script:register = $false
Assert-Throws { Ensure-ClaudeDesktop 'Claude.msix' } 'MSIX must register'
$script:register = $true
Ensure-ClaudeDesktop 'Claude.msix'
Ensure-ClaudeDesktop 'Claude.msix'
$script:family = 'AnthropicPBC.Claude_fnn82j28hfe8t'
Ensure-ClaudeDesktop 'Claude.msix'
Assert-Equal 2 $script:count 'Skip existing Desktop for both package families'

$script:desktop = $false
$script:legacy = [pscustomobject]@{DisplayName='Claude'; Publisher='Anthropic, PBC'; DisplayVersion='1.2.3'; InstallLocation=$PSScriptRoot}
function Test-Path($LiteralPath) { return ($LiteralPath -like '*Claude.exe') }
Ensure-ClaudeDesktop 'Claude.msix'
Assert-Equal 2 $script:count 'Skip verified legacy Desktop'
Remove-Item Function:Test-Path
$script:legacy = $null

$script:found = $false
function Find-CcSwitchExecutable { if ($script:found) { 'CC-Switch.exe' } }
function Install-Msi($Path, $Options) { $script:count++; $script:options = $Options }
function Set-CcShortcut { $script:shortcuts++ }
$script:shortcuts = 0
Assert-Throws { Ensure-CcSwitch 'cc.msi' } 'Missing exe after MSI'
Assert-Equal $true ($script:options -match 'WVRTINSTALLED=1') 'Disable CC-Switch bootstrapper'
$script:found = $true
Ensure-CcSwitch 'cc.msi'
Assert-Equal 3 $script:count 'Skip existing CC Switch'
Assert-Equal 1 $script:shortcuts 'Repair shortcut'
$bundle = [pscustomobject]@{Arch='x64'; MinimumBuild=19041; Hashes=@{}}
Assert-Throws { Assert-Bundle $bundle '.' 'arm64' 22621 } 'Wrong ZIP architecture'
Assert-Throws { Assert-Bundle $bundle '.' 'x64' 17763 } 'Unsupported Windows'
$script:wvInstalled = $false
$script:wvCount = 0
function Test-WebView { $script:wvInstalled }
function Start-Process {
    $script:wvCount++
    if ($script:canInstall) { $script:wvInstalled = $true }
    return @{ ExitCode = 0 }
}
Assert-Throws { Ensure-WebView 'local.exe' } 'No WebView2 registration'
$script:canInstall = $true
Ensure-WebView 'local.exe'
Ensure-WebView 'local.exe'
Assert-Equal 2 $script:wvCount 'Re-use verified runtime'

$script:versions = @{'node.exe'='v26.15.0'; 'npm.cmd'='12.2.3'; 'claude.exe'='2.1.346 (Claude Code)'}
function Read-Version($Command) { $script:versions[$Command] }
$expected = @{Node='v26.15.0'; npm='12.2.3'}
Ensure-Node '.' $expected
Ensure-ClaudeCode '.' '2.1.346' 'unused'
Assert-Equal 3 $script:count 'Skip existing Node'
$script:versions['node.exe'] = $null
function Install-Msi($Path, $Options) {
    $script:count++
    $script:versions['node.exe'] = 'v26.15.0'
    Assert-InstallExit 3010 'Node'
}
$script:reboot = $false
$oldPath = $env:Path
try { Ensure-Node '.' $expected } finally { $env:Path = $oldPath }
Assert-Equal 4 $script:count 'New Node runs once'
Assert-Equal $true $script:reboot '3010 does not interrupt version checks'
$script:versions['claude.exe'] = $null
$script:cliCopies = 0
$script:pathChanges = 0
function Copy-Item($LiteralPath, $Destination, [switch]$Force) {
    $script:cliCopies++
    $script:versions['claude.exe'] = '2.1.346 (Claude Code)'
}
function Assert-File($Path, $Expected) {
    Assert-Equal 'expected' $Expected 'Verify copied executable'
}
if (-not ($functions.Name -contains 'Add-ClaudePath')) { throw 'Require separate PATH helper' }
function Add-ClaudePath { $script:pathChanges++ }
$previousLocal = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
try {
    Ensure-ClaudeCode '.' '2.1.346' 'expected'
    Ensure-ClaudeCode '.' '2.1.346' 'expected'
    Assert-Equal 1 $script:cliCopies 'Missing CLI installed exactly once'
    Assert-Equal 1 $script:pathChanges 'Missing CLI path added once'
} finally {
    if (Test-Path -LiteralPath $env:LOCALAPPDATA) {
        Remove-Item -LiteralPath $env:LOCALAPPDATA -Recurse -Force
    }
    $env:LOCALAPPDATA = $previousLocal
}
Write-Host 'Installer behavior tests passed'
