# Clash Kill Switch 发行操作

本目录用于 Windows 11 x64 本地组装、核验和提交前复核。没有发布凭据，所有命令只生成本地文件。渠道要求见[商店评估](STORE.md)，公开数据说明见[隐私说明](PRIVACY-NOTICE.md)。

> **复核 v1.8.0**　[版本标签](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v1.8.0)与发布的项目源码 ZIP 固定了实测包的 149 个输入文件。请在干净的标签检出目录复核原始候选集合。主分支另含正式的[验收报告](../docs/acceptance/v1.8.0.zh-CN.md)、中英文指南和官网模板。不要用主分支的新文档重新构建后当作已验收的安装包。下载回读时按第 4 节分别核验。

## 1. 固定候选包

- 使用同一次离线构建的 `setup-check.exe`、`payload`、`verify-offline.json`、摘要和测试二进制。保留完整构建目录。实机结果、独立接收端和测试系统记录保存在仓库外。
- 核对 [version.json](version.json) 中的安装包、内置核心、对应源码、签名目录和产品源码摘要。只有重新审查和验收后的版本才更新这些值。文件清单 [source-files.txt](source-files.txt) 采用 UTF-8，每行一个仓库相对路径，按 Unicode 序排列。新增或删除文件时先审查清单差异。严禁打包本机配置、密钥或原始测试日志。
- [Windows 工作流](../.github/workflows/windows.yml)负责构建、离线回归和生成本次 CI 构建的来源证明。只有摘要完全一致时，该证明才可引用到最终资产。预览、CI 成功与正式发布资格分别记录。
- 本版签名目录保留已核验的旧版下载记录，过期时间为 2027-04-16 04:04:57 UTC。对精确匹配的 Clash Verge Rev 2.6.0 官方核心，代码优先使用本版内置核心。旧目录中 2.6.0 的摘要对应另一份核心，两者不能互换。更新目录请遵循[独立核准流程](../core/UPDATES.md)，不要覆盖旧资产。

## 2. 一次组装与预览

在项目根目录的 Windows PowerShell 5.1 中运行。使用独立工作目录，下面给出示例路径。Python 采用 3.11 或更高版本及标准库。每次使用全新的输出目录。候选目录只需包含已确定名称的安装器和对应核心源码包。

```powershell
$work = 'D:\Release'
$stage = "$work\v180"
$python = (Get-Command python.exe).Source
& $python -I -B .\tools\distribution.py --candidate "$work\candidate" --catalog "$work\catalog\core-v1.json" --output $stage
if ($LASTEXITCODE) { throw 'Assembly failed' }
$common = @{ Stage=$stage; OfflineDirectory="$work\build"; PythonPath=$python }
& .\tools\Test-Distribution.ps1 @common -ReportDirectory "$work\preview"
& $python -I -B .\tools\test_distribution.py --stage $stage --offline "$work\build"
if ($LASTEXITCODE) { throw 'Distribution regression failed' }
```

| 输出 | 用法 |
| --- | --- |
| `dist` | 只允许 5 个附件。EXE、项目源码 ZIP、核心对应源码、签名目录及包含前四项的 SHA256SUMS.txt |
| `docs` | 仅含待替换的七份公开文档，按相对路径覆盖到单独的主分支发布副本 |
| `site` | 中英文页面、图片、样式、交互、站点地图、签名目录。发布时按路径同步，保留站点现有域名及搜索验证文件 |
| `release-notes.md` | 中英文 GitHub Release 正文。公开前加入最终验收结论 |
| 单独报告目录 | 发行状态、内置文件列表和签名明细。禁止当作安装附件上传 |

项目源码 ZIP 保留实测候选的原始构建输入。安装包内的英文 README 与隐私指南也保留构建当时的内容，含旧稳定下载入口或预览字样。对外文档另行生成，以免修改已验收的字节。版本标签应指向通过检查的源码快照，主分支文档在附件确认后再同步。来源复核以版本标签和相同工作树为准。源码 ZIP 固定条目顺序、时间和属性，文件内容逐字节保留，签出时改变行尾会影响 ZIP 摘要。

## 3. 正式渠道检查

使用最终安装器的独立公网矩阵记录和匹配版本的 TLC。脚本重新运行 [Invoke-Assurance](../formal/Invoke-Assurance.ps1)，不会采信手改的 summary.json。检查需要真实测试端和独立接收端记录。使用同一工作树和与预览相同的 `$common` 参数。

```powershell
$proof = @{
    TlaJar="$work\tla2tools.jar"
    GuestLog="$work\private\guest.jsonl"
    WitnessLog="$work\private\witness.jsonl"
}
& .\tools\Test-Distribution.ps1 @common @proof -Channel GitHub -ReportDirectory "$work\github"
```

- `Preview` 永远保留 `releaseEligible=false`。只检查候选文件、签名状态、离线记录和同步，不能批准发布。
- `GitHub` 仅在同一份 EXE 的 25 组离线记录、激活单测、4 个模型、11 个反例、66 项公网证据反例、启动期和完整公网判定均满足要求后，才提供技术放行结果。仍需维护者审阅验收范围、签名披露和发布授权。
- `Store` 还检查全部可执行文件的 Authenticode 状态。本机有效签名只能进入人工复核，商店资格由微软审核。
- 如果安装器、打包内容、测试程序或保护实现变化，重新固定摘要、构建及验收。修改文案和截图后需重新组装并复核发布集合。

## 4. 公开前与公开后复核

1. 核对双方实际版本、安装器 SHA-256、原核心恢复路径、未覆盖边界和中英文说明。确认 Git 工作树及源码 ZIP 的文件一致，使用维护者签名提交和版本标签。发布权限独立确认。
2. 先建立待审阅的 Release，上传完整附件并下载回读，逐项核对。只有验证成功后才切换稳定版和官网。以实测安装器为准，CI 重建包单独留存。相同版本 URL 下不替换文件。
3. 从 GitHub 回读 5 个附件到独立目录，逐一核对摘要和原始候选集合。GitHub 自动生成的源码包不计入这 5 个附件。标签中的 `distribution.py --verify` 只用于原始候选集合。正式文档、官网和 Release 正文另与已签名的主分支和站点提交逐文件比较。使用主分支 `tools\Test-ReleaseSync.ps1` 指定版本、回读附件、站点和 `-DocumentationDirectory` 再做交叉核对。
4. 核对 GitHub 最新正式版、标签、主分支、两种语言的下载与校验、隐私和恢复链接、六张产品截图、两张分享图、独立专项入口及签名目录。任何不一致均保留原稳定入口并记录差异。若旧目录已过期，按签名目录流程更新，不跳过过期校验。

上线后可在 Actions 手动运行 [Verify public downloads and website](../.github/workflows/release-sync.yml)。该任务从公开链接下载全部五个附件，与验收报告中的 SHA-256 对照，再核对 Latest、安装器版本、中英文下载入口、官网图片及签名目录。任务只读，不运行下载的安装器。
