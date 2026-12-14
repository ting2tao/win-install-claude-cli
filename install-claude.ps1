#requires -Version 5.1
param([string]$OriginalSid)
$ErrorActionPreference = 'Stop'
$script:reboot = $false

function Get-BundleArch($Native) {
    switch ($Native) {
        'AMD64' { return 'x64' }
        'ARM64' { return 'arm64' }
        default { throw "不支持的 Windows 架构：$Native" }
    }
}

function Assert-File($Path, $Expected) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "缺少文件，请完整解压：$Path" }
    if ($Expected -notmatch '^[a-f0-9]{64}$' -or
        (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Expected) {
        throw "文件校验失败，请重新获取完整安装包：$Path"
    }
}

function Assert-InstallExit([int]$Code, $Name) {
    if ($Code -eq 3010) {
        $script:reboot = $true
        Write-Warning "$Name 安装成功，需重启 Windows。"
    } elseif ($Code -ne 0) {
        throw "$Name 安装失败，退出码 $Code"
    }
}

function Install-Msi($Path, $Options = '') {
    $proc = Start-Process "$env:SystemRoot\System32\msiexec.exe" -Wait -PassThru -ArgumentList (
        '/i "{0}" /qn /norestart {1}' -f $Path, $Options)
    Assert-InstallExit $proc.ExitCode $Path
}

function Read-Version($Command) {
    $app = Get-Command $Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($app) {
        $text = & $app.Source --version 2>$null
        if ($LASTEXITCODE -eq 0 -and $text) { return ($text -join ' ').Trim() }
    }
}

function Ensure-Node($Folder, $Versions) {
    $node = Read-Version 'node.exe'
    $npm = Read-Version 'npm.cmd'
    $newNode = -not ($node -match '^v(\d+)\.' -and [int]$Matches[1] -ge 22 -and $npm)
    if ($newNode) {
        Install-Msi (Join-Path $Folder 'Node.msi')
        $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path','User')
        $node = Read-Version 'node.exe'
        if ($node -ne $Versions.Node) { throw "Node.js 版本验证失败，检测到 $node" }
        $npm = Read-Version 'npm.cmd'
    }
    if (-not $npm) { throw '无法运行 npm.cmd' }
    # Only update npm inside the bundled Node installation. Keep the MSI's npm/npx launchers.
    if ($node -eq $Versions.Node -and [version]$npm -lt [version]$Versions.npm) {
        $dir = Join-Path $env:ProgramFiles 'nodejs'
        if ((Get-Command node.exe -CommandType Application).Source -ne (Join-Path $dir 'node.exe')) {
            throw '检测到其他 Node.js 路径，未改动第三方版本管理器。'
        }
        & "$dir\node.exe" "$dir\node_modules\npm\bin\npm-cli.js" install --global --prefix $dir --offline --no-bin-links --ignore-scripts --no-audit --no-fund --no-update-notifier (Join-Path $Folder 'npm.tgz')
        if ($LASTEXITCODE -ne 0) { throw 'npm 离线更新失败' }
        $npm = Read-Version 'npm.cmd'
        if ($npm -ne $Versions.npm) { throw "npm 版本验证失败：$npm" }
    }
    Write-Host "Node.js $node / npm $npm"
}

function Add-ClaudePath($dir) {
    $userPath = [Environment]::GetEnvironmentVariable('Path','User')
    if (($userPath -split ';') -notcontains $dir) {
        [Environment]::SetEnvironmentVariable('Path', ("$userPath;$dir").Trim(';'), 'User')
    }
    $env:Path += ";$dir"
}

function Ensure-ClaudeCode($Folder, $Version, $Hash) {
    $current = Read-Version 'claude.exe'
    if (-not $current) { $current = Read-Version 'claude.cmd' }
    if ($current -match '\(Claude Code\)') { Write-Host "已安装 $current"; return }
    $dir = Join-Path $env:LOCALAPPDATA 'Programs\ClaudeCode'
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $dest = Join-Path $dir 'claude.exe'
    Copy-Item -LiteralPath (Join-Path $Folder 'claude.exe') -Destination $dest -Force
    Assert-File $dest $Hash
    Add-ClaudePath $dir
    $current = Read-Version 'claude.exe'
    if ($current -ne "$Version (Claude Code)") { throw "Claude Code 版本验证失败：$current" }
    Write-Host $current
}

function Get-RegisteredApps {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
              'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    Get-ItemProperty -Path $keys -ErrorAction SilentlyContinue
}

function Get-ClaudeDesktop {
    Get-AppxPackage -Name '*Claude' | Where-Object {
        $_.PackageFamilyName -in @('Claude_pzs8sxrjxfjjc','AnthropicPBC.Claude_fnn82j28hfe8t') -and
            $_.Status -eq 'Ok'
    } | Select-Object -First 1
}

function Find-LegacyDesktop {
    $legacy = Get-RegisteredApps | Where-Object {
        $_.PSChildName -eq 'AnthropicClaude' -or
            ($_.DisplayName -in @('Claude','Claude Desktop') -and $_.Publisher -like 'Anthropic*')
    }
    foreach ($app in $legacy) {
        foreach ($dir in $app.InstallLocation, "$env:LOCALAPPDATA\AnthropicClaude", "$env:LOCALAPPDATA\Claude") {
            if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'Claude.exe') -PathType Leaf)) {
                return $app
            }
        }
    }
}

function Ensure-ClaudeDesktop($Path, $ExpectedVersion) {
    $app = Get-ClaudeDesktop
    if (-not $app) {
        $legacy = Find-LegacyDesktop
        if ($legacy) { Write-Host "Claude Desktop $($legacy.DisplayVersion)"; return }
        Add-AppxPackage -Path $Path -ErrorAction Stop
        $app = Get-ClaudeDesktop
        if (-not $app) { throw 'Claude Desktop 未在当前用户下正确注册' }
        if ($ExpectedVersion -and [version]$app.Version -lt [version]$ExpectedVersion) {
            throw "Claude Desktop 版本验证失败：$($app.Version)"
        }
    }
    Write-Host "Claude Desktop $($app.Version)"
}

function Test-WebView {
    $key = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    foreach ($base in 'HKLM:\SOFTWARE\WOW6432Node','HKCU:\SOFTWARE') {
        $pv = (Get-ItemProperty -LiteralPath "$base\$key" -Name pv -ErrorAction SilentlyContinue).pv
        if ($pv -and [version]$pv -gt [version]'0.0.0.0') { return $true }
    }
    return $false
}

function Ensure-WebView($Path) {
    if (-not (Test-WebView)) {
        $proc = Start-Process $Path -ArgumentList '/silent /install' -Wait -PassThru
        Assert-InstallExit $proc.ExitCode 'WebView2'
        if (-not (Test-WebView)) { throw 'WebView2 未注册，已停止 CC-Switch 安装' }
    }
    Write-Host 'WebView2 已就绪'
}

function Find-CcSwitchExecutable {
    $locations = Get-RegisteredApps |
        Where-Object { $_.DisplayName -match '^CC[- ]?Switch$' } | Select-Object -ExpandProperty InstallLocation -ErrorAction SilentlyContinue
    $dirs = @("$env:ProgramFiles\CC Switch", "$env:ProgramFiles\CC-Switch",
              "$env:LOCALAPPDATA\Programs\CC Switch", "$env:LOCALAPPDATA\Programs\CC-Switch") + @($locations)
    foreach ($dir in $dirs) {
        if (-not $dir) { continue }
        $exe = Join-Path $dir 'cc-switch.exe'
        if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    }
}

function Set-CcShortcut($Exe) {
    $path = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'CC-Switch.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($path)
    if ($link.TargetPath -ne $Exe) {
        $link.TargetPath = $Exe
        $link.WorkingDirectory = Split-Path $Exe
        $link.Save()
    }
    if (-not (Test-Path -LiteralPath $path) -or $shell.CreateShortcut($path).TargetPath -ne $Exe) {
        throw 'CC-Switch 快捷方式创建失败'
    }
}

function Ensure-CcSwitch($Path) {
    $exe = Find-CcSwitchExecutable
    if (-not $exe) {
        Install-Msi $Path 'WVRTINSTALLED=1 CREATEDESKTOPSHORTCUT=0'
        $exe = Find-CcSwitchExecutable
        if (-not $exe) { throw 'CC-Switch MSI 返回成功，但未找到程序' }
    }
    Set-CcShortcut $exe
    Write-Host "CC-Switch $exe"
}

function Assert-Bundle($Bundle, $Folder, $Arch, $Build) {
    if ($Arch -ne $Bundle.Arch) { throw "架构不匹配，请使用 $Arch 安装包" }
    if ($Build -lt $Bundle.MinimumBuild) { throw "Windows 版本过低，需要内部版本 $($Bundle.MinimumBuild) 或以上" }
    foreach ($name in 'Node.msi','npm.tgz','claude.exe','Claude.msix','WebView2.exe','CC-latest.msi') {
        Write-Host "校验 $name ..."
        Assert-File (Join-Path $Folder $name) $Bundle.Hashes.$name
    }
}

try {
    $json = @'
__BUNDLE_JSON__
'@
    if ($json -notmatch '^\{') { throw '这是打包模板。请完整解压 dist 下适合本机架构的 ZIP，再双击 SETUP.bat。' }
    $bundle = ConvertFrom-Json -InputObject $json
    $folder = Join-Path $PSScriptRoot 'files'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        if ($OriginalSid) { throw '未获得管理员权限' }
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -OriginalSid {1}' -f $PSCommandPath, $identity.User.Value
        $process = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -ArgumentList $arguments -Wait -PassThru
        exit $process.ExitCode
    }
    if ($OriginalSid -and $OriginalSid -ne $identity.User.Value) {
        throw '请用同一个管理员账户登录并运行，避免把应用装到其他用户。'
    }
    $native = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE
    $build = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber
    Assert-Bundle $bundle $folder (Get-BundleArch $native) ([int]$build)
    $env:npm_config_offline = 'true'
    $env:npm_config_update_notifier = 'false'
    $env:DISABLE_AUTOUPDATER = '1'
    $env:CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = '1'
    $steps = [ordered]@{
        'Node.js / npm' = { Ensure-Node $folder $bundle.Versions }
        'Claude Code' = { Ensure-ClaudeCode $folder $bundle.Versions.CLI $bundle.Hashes.'claude.exe' }
        'Claude Desktop' = { Ensure-ClaudeDesktop (Join-Path $folder 'Claude.msix') $bundle.Versions.Desktop }
        'WebView2 / CC-Switch' = {
            Ensure-WebView (Join-Path $folder 'WebView2.exe')
            Ensure-CcSwitch (Join-Path $folder 'CC-latest.msi')
        }
    }
    $failures = @()
    foreach ($name in $steps.Keys) {
        Write-Host "检查并安装 $name ..." -ForegroundColor Cyan
        try { & $steps[$name] } catch {
            $failures += "$name - $($_.Exception.Message)"
            Write-Host $failures[-1] -ForegroundColor Red
        }
    }
    if ($script:reboot) { Write-Warning '请重启 Windows，若有未完成项请重启后重新运行 SETUP.bat。' }
    if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
    Write-Host '安装检查通过。请重新打开 CMD 并运行 claude --version。' -ForegroundColor Green
    if ($script:reboot) { exit 3010 }
    exit 0
} catch {
    Write-Host "安装未完成：$_" -ForegroundColor Red
    if ($OriginalSid) { [void](Read-Host '按回车键关闭此窗口') }
    exit 1
}
