# Clash Kill Switch 发行操作

本目录用于 Windows 11 x64 本地组装、核验和提交前复核。没有发布凭据，所有命令只生成本地文件。渠道要求见[商店评估](STORE.md)，公开数据说明见[隐私说明](PRIVACY-NOTICE.md)。

> **复核 v1.9.0**　从[签名标签](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v1.9.0)核对源码和安装器。主分支的[验收报告](../docs/acceptance/v1.9.0.zh-CN.md)记录实测包摘要、对应提交和五个附件的摘要。构建输入以签名标签为准。

v1.9.0 原始摘要保留在对应标签的 `release/version.json`。安装器 SHA-256 为 `CBB231F02CA6D6C24F36D2FC74622DC2FCF5E16AE0631F7E3C59F778864250A8`，产品树 SHA-256 为 `ABF83C2C9B9C50174943DA0C7D82761BA52A2B2B9C40E06E83D9525A85701BDC`。v2.0.0 的[验收例外](../docs/acceptance/v2.0.0.zh-CN.md)仅适用于当时的安装器。v2.0.1 须单独构建并核对摘要及验收记录。v2.0.1 尚未使用同一安装包完成双机公网双栈测试、72 小时连续运行测试和完整 RC 验收。

## 1. 固定候选包

- 使用同一次离线构建的 `setup-check.exe`、`payload`、`verify-offline.json`、摘要和测试二进制。保留完整构建目录。实机结果、独立接收端和测试系统记录保存在仓库外。
- 核对 [version.json](version.json) 中的安装包、内置核心、对应源码、签名目录和产品源码摘要。只有重新审查和验收后的版本才更新这些值。检出后每个文件都要与 Git 对象逐字节一致，工作区显示干净仍可能有换行差异。旧工作区遇到不一致时用新的空目录重新检出，保留原有本地改动。文件清单 [source-files.txt](source-files.txt) 采用 UTF-8，每行一个仓库相对路径，按 Unicode 序排列。新增或删除文件时先审查清单差异。严禁打包本机配置、密钥或原始测试日志。
- [Windows 工作流](../.github/workflows/windows.yml)使用固定提交的操作、Windows 2025、Go 1.26.12 和 x64 .NET SDK 10.0.301（运行时 10.0.9）。本地构建使用 Windows PowerShell 5.1。保存构建记录、独立复建摘要和[对照记录](../tests/public/TRANSITIONS.md)。只有签名标签推送生成的证明可以进入正式核验。主分支的 CI 证明、手动运行和本地构建记录均无发布资格。
- 下一版先在干净检出中预构建，核对代码、补丁、依赖、两份最终文件的摘要，再冻结候选提交。第二套环境重新构建并比较安装器、ZIP、各成员、核心及对应源码。变更后重做受影响的验收。未来引入 Authenticode 时须单独保留签名前后的摘要及可核验关联，最终证明与验收都必须覆盖签名后文件。当前工作流没有 Windows 签名步骤。
- v1.9.0 的历史主分支证明只覆盖当时的 CI 文件。复核已发布版请用原签名标签和存档验收。开发目录保留原版摘要，禁止为通过检查而覆盖正式摘要或移动旧标签。
- 本版签名目录保留已核验的旧版下载记录，过期时间为 2027-04-16 04:04:57 UTC。对精确匹配的 Clash Verge Rev 2.6.0 官方核心，代码优先使用本版内置核心。旧目录中 2.6.0 的摘要对应另一份核心，两者不能互换。更新目录请遵循[独立核准流程](../core/UPDATES.md)，不要覆盖旧资产。

## 2. 一次组装与预览

在项目根目录的 Windows PowerShell 5.1 中运行。使用独立工作目录，下面给出示例路径。Python 采用 3.11 或更高版本及标准库。每次使用全新的输出目录。候选目录只需包含已确定名称的安装器和对应核心源码包。

```powershell
$work = 'D:\Release'
$stage = "$work\v201"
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

**v1.8.0 存档说明**　此版安装包和标签保留了构建时的旧说明。对应的 GitHub 发布说明已给出更正。不要覆盖原文件、移动标签或把原始验收结论套用到重打的包。

## 文档同步检查

1. 构建前同步主分支的 README.md、README.zh-CN.md 和 PRIVACY.md。新版本下载、源码、校验地址及中英文隐私版本必须一致。构建脚本先检查内容，再从生成的安装器内读取 payload.zip，比对两份随包文档。检查不执行安装器。
2. 预览检查将发布目录中的三份文档逐字节与源码、对应项目源码 ZIP 及安装器中实际包含的文档比对。运行 `python -I -B .\tools\test_release_documents.py --installer "$work\build\setup-check.exe"` 可复测正确样本及故意制造的缺失、过期和不一致样本。
3. 从已核准的候选提交创建签名标签。取得发布授权后推送该标签并等待 Windows 工作流完成，保持 Release 草稿状态。使用受信 Windows GitHub CLI 和有只读证明权限的账号，对候选目录运行 `tools/Test-BuildProvenance.ps1 -ReleaseDirectory $dir`。检查器验证签发身份、仓库、标签、提交、工作流、托管运行器及同一次运行的两个文件。正式渠道还会验证本地 Git 标签签名及标签的三份文档对象。即使所有下载链接都正确，任一内容不一致也会阻止通过。修正后重新构建受影响的文件并重做对应验收。
4. 稳定版本发布时，Actions 自动从公开地址下载附件，复核标签、主分支、官网及下载内容。手动运行也默认执行完整检查。仅回查历史版公开链接和校验值时才选 `links_only`，该结果不构成发布批准。自动发布事件及本地正式渠道检查不能选择此模式。

## 3. 正式渠道检查

使用最终安装器的独立公网矩阵记录和匹配版本的 TLC。脚本重新运行 [Invoke-Assurance](../formal/Invoke-Assurance.ps1)，不会采信手改的 summary.json。检查需要真实测试端和独立接收端记录。使用同一工作树和与预览相同的 `$common` 参数。

```powershell
$proof = @{
    TlaJar="$work\tla2tools.jar"
    GuestLog="$work\private\guest.jsonl"
    WitnessLog="$work\private\witness.jsonl"
    RcEvidenceDirectory="$work\private\rc"
}
& .\tools\Test-Distribution.ps1 @common @proof -Channel GitHub -ReportDirectory "$work\github"
```

- `Preview` 永远保留 `releaseEligible=false`。只检查候选文件、签名状态、离线记录和同步，不能批准发布。
- `GitHub` 仅在同一份 EXE 的全部固定离线组、激活与补充验收单测、4 个模型、11 个反例、66 项公网证据反例、启动期、完整公网判定和[新增 RC 证据](../formal/README.md)均满足要求后，才提供技术放行结果。仍需维护者审阅验收范围、签名披露和发布授权。
- `Store` 还检查全部可执行文件的 Authenticode 状态。本机有效签名只能进入人工复核，商店资格由微软审核。
- 如果安装器、打包内容、测试程序或保护实现变化，重新固定摘要、构建及验收。修改文案和截图后需重新组装并复核发布集合。

## 4. 公开前与公开后复核

1. 核对双方实际版本、安装器 SHA-256、原核心恢复路径、未覆盖边界和中英文说明。确认 Git 工作树及源码 ZIP 的文件一致，使用维护者签名提交和版本标签。发布权限独立确认。
2. 先建立待审阅的 Release，上传完整附件并下载回读，逐项核对。只有验证成功后才切换稳定版和官网。以实测安装器为准，CI 重建包单独留存。相同版本 URL 下不替换文件。
3. 从 GitHub 回读 5 个附件到独立目录，逐一核对摘要和原始候选集合。GitHub 自动生成的源码包不计入这 5 个附件。标签中的 `distribution.py --verify` 只用于原始候选集合。正式文档、官网和 Release 正文另与已签名的主分支和站点提交逐文件比较。使用主分支 `tools\Test-ReleaseSync.ps1` 指定版本、回读附件、站点和 `-DocumentationDirectory` 再做交叉核对。
4. 核对 GitHub 最新正式版、标签、主分支、两种语言的下载与校验、隐私和恢复链接、六张产品截图、两张分享图、独立专项入口及签名目录。任何不一致均保留原稳定入口并记录差异。若旧目录已过期，按签名目录流程更新，不跳过过期校验。

上线后可在 Actions 手动运行 [Verify public downloads and website](../.github/workflows/release-sync.yml)。该任务从公开链接下载全部五个附件，与验收报告中的 SHA-256 对照，再核对 Latest、发布标题与正文、安装器版本、中英文下载入口、官网静态文件及签名目录。公开记录中的 releaseNotesSha256 按 UTF-8、LF 换行及去除首尾空白计算。siteFiles 记录中英文 HTML 及 13 个静态文件，允许独立续签的 app-v1.json 仅核对签名、期限及对应安装器。官网和说明更新时同步更新记录。任务只读，不运行下载的安装器。

## 程序更新清单（从 v1.9.0 开始）

v1.8.0 仍从「检查更新」打开下载页。首次换装支持一键更新的版本需要手动安装。新托盘不会定期查询程序更新，只有点击「检查更新」并同意升级才会下载安装包。检查更新本身会查询 GitHub 最新正式版。

- 托盘核对官网签名清单及 GitHub 附件大小、SHA-256。下载后和启动前再次校验。只有固定的 Windows x64 安装包可用于升级。程序与配套核心使用同一个项目签名公钥、不同的签名文档类型。两类清单不能互换。Windows 安装器签名仍单独管理。
- 空闲时自动安装，保留设置并重开托盘。保护或维护任务占用时不自动关闭防护，已验证的下载在内存保留最多 30 分钟。用户选择合适的时间退出敏感应用，按原升级条件停止模式保护或让常驻进入待命，再点「安装更新」。升级后确认原保护状态，必要时重新开启。关闭托盘会丢弃待安装文件。
- 本版核对 20 个安装文件和 26 组离线检查。升级测试应包含已发布旧版的手动换装、带更新器的测试前版、文件占用触发的写入后回退和解除占用后重试。测试前版仅在隔离机使用测试密钥和本地载荷，目标安装包必须与最终发行文件逐字节一致。
- 通过 Test-Distribution 的 GitHub 渠道审核后，在持有项目签名密钥的维护者账户运行下面的命令。输出到全新路径，不修改已固定的安装包、校验清单或标签。

```powershell
.\tools\Sign-AppUpdate.ps1 -ReleaseDirectory "$stage\dist" -ReportDirectory "$work\github" -OutputFile "$work\app-v1.json"
```

把签名文件随新版官网一起部署到站点根目录，保留 core-v1.json。等待站点回读一致后再公开对应的稳定版。发布检查会下载 app-v1.json 并核对签名、版本、期限、GitHub 最新附件和实际安装包。发布与站点不同步时，客户端拒绝自动安装。默认有效期 120 天，最长 180 天。到期前用同一份已验收文件和报告续签，并重新检查官网。私钥不进入 CI 或仓库。下版签发前还会核对正式验收报告中的来源、提交和两份最终文件。已发布旧版续签使用其原签名标签和原始验收材料。

[每日监测](../.github/workflows/update-expiry.yml)分别核对站点和实际客户端读取的清单，剩余有效期不超过 30、14、7 天会发出对应级别的 Actions 警告。过期、无效签名或清单错用会导致任务失败。可手动运行 `tools/Test-UpdateExpiry.ps1 -Online`，或用 `-SiteDirectory` 与 `-ReleaseDirectory` 离线检查已下载的清单和文件。续签演练使用临时测试密钥，不能用于生产。
