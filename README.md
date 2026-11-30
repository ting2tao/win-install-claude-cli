# win-install-claude-cli

面向中国大陆网络的 Windows 一键安装脚本，支持 Claude Code CLI、Claude Desktop 和 CC-Switch。重复运行时会跳过已检测到的应用。

## 包含文件

| 文件 | 说明 |
|------|------|
| `SETUP.bat` | 双击运行的启动脚本 |
| `install-claude.ps1` | PowerShell 安装主脚本 |
| `CC-Switch-v4.0.9-Windows.msi` | CC-Switch 桌面客户端安装包 |

## 安装步骤

1. 将 3 个文件放在同一个文件夹
2. 右键 `SETUP.bat` -> **以管理员身份运行**
3. 等待安装完成

## 安装内容

脚本自动完成以下 8 个步骤：

| 步骤 | 内容 |
|------|------|
| 1/8 | 检查 PowerShell 版本（需要 5.1+） |
| 2/8 | 检查管理员权限 |
| 3/8 | 缺少 Node.js 时安装 LTS，低于 22 时升级 |
| 4/8 | 配置 npm 镜像源（npmmirror） |
| 5/8 | 检测 Claude Code CLI，缺少时通过 npm 安装最新版 |
| 6/8 | 检测 Claude Desktop，缺少时优先从 Microsoft Store 安装 |
| 7/8 | 检测 CC-Switch，缺少时安装 4.0.9 并创建桌面快捷方式 |
| 8/8 | 显示安装结果与下一步配置说明 |

## 安全措施

| 措施 | 说明 |
|------|------|
| 安装前确认 | 脚本启动后显示将要安装的内容，用户确认后才继续 |
| MSI 数字签名验证 | Node.js 和 CC-Switch 安装前验证 Authenticode 签名 |
| SHA256 哈希校验 | Node.js 下载后与官方 SHASUMS256 比对，防止文件被篡改 |
| npm registry 锁定 | 强制使用 npmmirror 镜像，避免被劫持到不受信任的源 |

## 网络要求

- Node.js 和 npm 通过 npmmirror 国内镜像下载
- Claude Desktop 通过 Windows 的 App Installer（WinGet）优先从 Microsoft Store 下载。商店渠道失败时，脚本会尝试 WinGet 社区源，后者需要访问 Anthropic 的下载服务器。 [安装 WinGet](https://learn.microsoft.com/windows/package-manager/winget/#install-winget) · [Claude 中国区商店页面](https://apps.microsoft.com/detail/9p6k58ths811?hl=zh-CN&gl=CN)
- CC-Switch 优先使用本地 MSI，未找到时从 GitHub 下载

## 安装后配置

在 Windows 开始菜单打开 **Claude**。使用 Claude 官方服务仍取决于 Anthropic 的地区政策。 [Anthropic 支持地区](https://www.anthropic.com/legal/supported-regions)

使用 API 方式运行 **Claude Code CLI** 时，按需配置 API 密钥和服务地址：

```powershell
# 临时配置（当前会话有效）
$env:ANTHROPIC_API_KEY  = "your-api-key"
$env:ANTHROPIC_BASE_URL = "https://你的中转地址"

# 永久写入用户环境变量
[Environment]::SetEnvironmentVariable("ANTHROPIC_API_KEY", "your-api-key", "User")
[Environment]::SetEnvironmentVariable("ANTHROPIC_BASE_URL", "https://你的中转地址", "User")
```

> 注意：`ANTHROPIC_BASE_URL` 是否带 `/v1` 取决于你的中转服务商。

## 启动 Claude Code

安装并配置好 API 后，可以通过以下方式启动：

1. 按 `Win + R` 打开运行窗口
2. 输入 `cmd`，回车打开命令提示符
3. 输入 `claude`，回车进入交互模式

```cmd
claude
```

进入交互模式后可以直接与 Claude 对话，输入问题后回车即可。

其他常用命令：

```cmd
# 单次提问（不进入交互模式）
claude -p "你好"

# 查看版本
claude --version

# 查看帮助
claude --help
```

## 常见问题

### 执行策略报错

如果遇到"在此系统上禁止运行脚本"，在 PowerShell 中执行：

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
```

### Node.js 安装失败

- 确保以管理员身份运行
- 可手动下载安装：https://npmmirror.com/mirrors/node/

### Claude Code 安装失败

手动执行：

```powershell
npm install -g --include=optional @anthropic-ai/claude-code@latest --registry https://registry.npmmirror.com
```

### Claude Desktop 安装失败

先在 Microsoft Store 安装或更新 **应用安装程序（App Installer）** 后重试。也可以打开商店中的 **Claude** 页面，确认发行方是 **Anthropic, PBC**，然后选择安装。 [Claude 中国区商店页面](https://apps.microsoft.com/detail/9p6k58ths811?hl=zh-CN&gl=CN)

### SETUP 没有后缀

Windows 默认隐藏已知文件类型的扩展名，`SETUP.bat` 显示为 `SETUP` 是正常的，双击即可运行。如需显示后缀：文件资源管理器 -> 查看 -> 显示 -> 文件扩展名。

### 双击 SETUP.bat 窗口闪退

常见原因及解决方法：

| 原因 | 解决方法 |
|------|----------|
| 路径包含空格或中文 | 将文件放在 `C:\tools\` 等简单路径下 |
| PowerShell 被禁用 | 管理员 CMD 运行 `powershell Set-ExecutionPolicy RemoteSigned` |
| 非管理员运行 | 右键 SETUP.bat -> 以管理员身份运行 |
| Windows Defender 拦截 | 将脚本所在目录加入排除项 |

### Volta 用户 npm 安装报错

使用 Volta 管理 Node.js 的用户，如果遇到 npm 参数解析错误，请更新到最新版脚本（已用 `cmd /c` 绕过 PowerShell 5.1 兼容问题）。
