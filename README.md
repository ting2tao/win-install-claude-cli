# Windows 一键安装 Claude

目标电脑只使用 ZIP 内的文件，可以断网安装 Node.js、npm、Claude Code、Claude Desktop、WebView2 和 CC-Switch。安装器不调用 WinGet、Microsoft Store 或远程安装脚本。Claude 登录、模型调用、自动更新和 Cowork 的虚拟化配置不在安装范围内。

## 在新电脑上安装

1. 在「设置 → 系统 → 系统信息」查看系统类型。Intel / AMD 64 位电脑使用 `Claude-Windows-x64.zip`，ARM64 电脑使用 `Claude-Windows-arm64.zip`。
2. 使用本机管理员账户登录。将可信来源的 ZIP **全部解压**到本地文件夹，保留 `files` 子目录。不要在压缩包内直接运行。
3. 双击 **SETUP.bat**，在 Windows 用户账户控制窗口确认。无需预装 Node、Python、Git 或 WinGet。请勿切换到另一个管理员账户，Claude Desktop 和 CLI 安装到当前用户。
4. 等待检查结束。提示重启时重启电脑，若还有未完成项，再运行一次同一个入口。

需要支持 MSIX 的 Windows 10/11 x64 或 ARM64、Windows PowerShell 5.1 和 Windows Installer。当前 Desktop 要求系统内部版本至少为 19041。系统策略禁止安装 MSIX、禁用 Windows Installer 或缺少可信签名证书时可能无法安装。安装器不会修改这些安全设置。

### 如何检查

重新打开 **CMD** 并执行以下命令。新安装的版本应与 ZIP 里的 `versions.json` 对应。

```cmd
node --version
npm --version
claude --version
```

在开始菜单打开 Claude，在桌面打开 CC-Switch。登录和使用在线服务需要相应账户及网络条件。配置 API 服务时，请按照服务商文档设置用户环境变量，不要将密钥写进安装包。

- **退出码 0** 表示各项检查通过。**3010** 表示需要重启。其他非零值表示有未完成项，请查看窗口内的组件名称和错误。
- 文件缺失、摘要错误或架构不匹配时，安装器会在执行任何安装包前停止。请从可信来源重新获取对应的完整 ZIP。
- 重复运行会保留可用的既有组件，修复缺失的 CC-Switch 快捷方式。该入口用于新机部署，不会强制升级所有旧版或降级现有版本。

## 制作最新安装包

只有打包电脑需要联网，且需要能访问 GitHub、Anthropic、Microsoft、Node.js、npm 和 npmmirror。使用 Python 3.11+、curl、已登录的 GitHub CLI 和 PyYAML。在仓库根目录运行以下命令。

```sh
python3 -m pip install PyYAML
python3 prepare.py
```

使用 `python3 prepare.py --arch x64` 或 `python3 prepare.py --arch arm64` 可只生成一套。将 `dist/` 下对应的 ZIP 交给目标电脑，另行提供同目录下的 ZIP SHA-256 文件 供收件人核对。仓库根目录的脚本是模板，单独拷贝源码或历史 MSI 不能完成安装。打包脚本只读取并下载资源，不会上传文件。

每次运行重新查询版本。离线包固定在**制作时**的版本。要获取新版本，重新打包并使用新的 ZIP。若上游尚未同步、下载中断或校验失败，本次构建会报错，不能将上次的 ZIP 当作本次结果。

| 组件 | 打包依据与安装方式 |
| --- | --- |
| Node.js | 官方最新 LTS 列表与 SHA-256，从国内镜像获取 MSI |
| npm | 官方 latest 与 SHA-512，从国内镜像获取 tgz，使用本地 Node 离线更新 npm，不更改全局镜像源 |
| Claude Code | 官方 latest 指定的 Windows 架构依赖与 SHA-512，从国内镜像获取原生程序，安装到当前用户的 LocalAppData 下并加入用户 PATH |
| Claude Desktop | 核对 Anthropic 最新正式版 MSIX 跳转与微软 WinGet 清单摘要，用 Add-AppxPackage 注册 |
| WebView2 | 微软 WinGet 清单内版本号最高的稳定版独立运行库，已安装时跳过 |
| CC-Switch | GitHub 最新正式版对应架构的 MSI 与发布摘要。先验证 WebView2，再跳过 MSI 内嵌的联网下载步骤 |

安装包文件的 SHA-256 写入生成的 PowerShell 脚本，用于检测损坏或替换。脚本与文件一起被替换时，内部校验不能证明来源，因此要通过可信渠道核对整个 ZIP。不要关闭 Defender 或导入未知证书。

## 验证

```sh
python3 -m unittest discover -s tests
pwsh -NoProfile -File tests/install-claude.tests.ps1
```

上述测试模拟 Windows 安装命令。实际验收需在两个架构的干净 Windows 环境断网解压并运行，重启后核对三个命令、Desktop 注册和两个图形应用，再执行一次检查是否跳过已安装组件。
