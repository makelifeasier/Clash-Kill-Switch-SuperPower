**一键更新从 @TAG@ 开始。** 正在用 v1.8.0 或更早版本？请先[下载 Windows 11 x64 安装器](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@)并运行一次。以后在托盘或「诊断」点击「检查更新」并确认，就能完成下载、校验和安装。

[中文官网与安装指南](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/zh/#setup) · [与其他工具怎么选](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.zh-CN.md#适合我吗) · [验收报告](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/@TAG@.zh-CN.md) · [结果 JSON](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/@TAG@.json)

### 这次解决了什么

- **以前只打开下载页，现在能在托盘完成更新。** 只在你点击时查询 GitHub 最新正式版。确认后核对官网签名清单、GitHub 附件信息和实际下载内容。下载可以取消。
- **安装不会替你关闭防护。** 保护或维护任务占用时，已校验的文件最多在内存保留 30 分钟。先退出敏感应用，按提示处理占用，再点「安装更新」。升级后托盘会重新打开，请确认保护就绪。
- **替换失败可以恢复。** 安装器遇到文件占用时尝试回退，核验通过后重新启动原托盘。还原不完整时保留备份并提示原因。关闭占用程序再重试。
- **各项目独立更新。** 配套核心自动维护继续负责 Clash Verge Rev 的兼容性。可选的 [Claude Desktop Protection](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/zh/#companion) 仍单独安装和更新。

**验收范围**　隔离 Windows 11 上从带更新器的测试前版 v1.8.1 发起升级，测试源使用本地介质和测试签名。确认写入新版文件后触发真实文件占用，回退并核对旧版的 20 个安装文件、服务、托盘、设置和节点，再解除占用重试。正式安装器另经公网双栈及重启待命验收。报告列出实测结果和未覆盖范围。

### One-click updates start with @TAG@

[Download for Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · [Setup guide](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/#setup) · [Test report and limits](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/@TAG@.md)

Run Setup once if you use v1.8.0 or earlier. For future releases, choose **Check for Updates** in the tray or **Check Updates** in Diagnostics and confirm. The updater verifies the signed manifest, the GitHub asset and downloaded bytes, keeps settings and reopens the tray. It never disables protection for you. A verified download can wait in memory for up to 30 minutes. Check protection after upgrading.

A real file lock interrupted replacement during our Windows 11 test. Setup restored the previous version, including 20 verified files and a working tray and service. Retrying after unlocking succeeded. The private v1.8.1 test client used local media and a test signing key with the unmodified @TAG@ target. The report separates this test from public network testing.

**签名说明 · Signing**　Windows 安装器尚无 Authenticode 签名。程序更新使用项目签名清单。The installer lacks Authenticode signing. The project signs the update manifest. [签名政策 · Signing policy](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/SIGNING.md)

<details>
<summary>高级说明 · Checksums and source archives</summary>

[SHA256SUMS.txt](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/SHA256SUMS.txt) · [Project source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SOURCE@) · [Mihomo corresponding source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@CORE_SOURCE@) · [Core catalog](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/core-v1.json)

Installer SHA-256

`@SHA256@`

</details>
