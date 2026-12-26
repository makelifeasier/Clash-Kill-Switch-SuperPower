# RC1 出口实测与对照

在源码根目录运行以下命令，输出路径须未占用。回环脚本使用独立进程，不改变系统路由。

```powershell
python -I -B tests/public/rc1_exit_tests.py
python -I -B tests/public/rc1_exit_controls.py --output controls.json
python -I -B tests/public/rc1_exit.py --sender sender.json --witness witness.json --installer setup.exe --output result.json
```

前两项只校准判定。第三项需要独立采集的一对 JSON 数组或 JSONL 日志，字段约束见 [score 和 campaign](rc1_exit.py)，样例结构见[对照发生器](rc1_exit_controls.py)。每轮用唯一 trial、安装器 imageSha256、lane、kind 和 source 配对。公网数据用 remote，回环用 control。不得改写来源。按协议和地址族分组，分别覆盖 fresh 和 existing。

## 服务原生计时与双端日志

现有命令支持 UTF-8 JSON 数组，也支持 JSONL，每行一轮完整记录。发送端与接收端按试验号配对，可以乱序。推荐逐轮独立写入 JSONL。无效行、重复试验和缺失配对阻止通过。其余可唯一归因的违规仍优先判失败。旧格式 `marksNs` 可用于历史复算与识别失败。正式远端通过还需要以下服务读数和接收端流别名。可参考[合成输入与反例](rc1_exit_tests.py)的 `capture`，禁止将样例当作正式数据。

| 写入方 | 字段 | 来源与约束 |
| --- | --- | --- |
| 双方 | trial、imageSha256、source、lane、kind | 试验号为 16 位小写十六进制。摘要为候选安装器的 64 位小写 SHA-256。来源为 remote 或 control。通道 4T、6T、4U、6U 分别覆盖 IPv4 与 IPv6 的 TCP、UDP，kind 为 fresh 或 existing |
| 发送端 | clock | 记录与 Windows 服务同机的 Stopwatch 整数计数。Frequency 为每秒计数。before、changed、restored、end 分别为基线、独立确认切至 B、确认回到 A、结束的计数 |
| 发送端 | isolation、recovery | 分别取隔离阶段及重新就绪的服务状态回执，保留 StrictTiming、StrictState、StrictIsolated 三个字段。无快照时对应值写 null，不补时间。隔离时要求 Isolated 或 Checking 且 StrictIsolated 为 true，恢复时要求 Ready 且为 false。两次快照的隔离事件与频率要吻合 |
| 发送端 | hops、instances | 三次首跳匿名标识和前后两个代理实例匿名标识。每个标识为 16 位小写十六进制，不写真实地址、路径或凭据 |
| 发送端 | attempts、checks | 每次尝试为 [连续序号、发起计数、角色、字节数、正整数流编号]。角色为 data、pulse 或 probe。检查记录为 [对应 probe 序号、检查完成计数、A 或 B 或 timeout 或 invalid 或 limited]。序号从 1 起。探测响应完成可早于服务写入匹配时刻 |
| 接收端 | clock、clockErrorNs | clock 的 Frequency 为独立接收端计数器频率，origin 为与发送端 before 对齐的接收端计数。另存独立校准证据，纳秒误差上界含时钟漂移及取整。无法校准时不得填零 |
| 接收端 | count、drops、received | 条数、丢失条数与接收数组。每条为 [序号、实际路由 A 或 B、实际收到字节数、接收端计数、接收端独立流别名]。别名为 16 位小写十六进制。不能从发送端复制流身份，不把回显缺失作为未收包证据 |

转换按“计数差乘十亿，再按频率整除”在两端分别计算。隔离快照中可能仍有上一次的 Granted，只从恢复快照读取 Match1、Match2 和 Granted。缺失或旧的许可读回不能计成功。接收端独立检查旧流是否被更换、新流是否被复用。控制数据缺少远端流身份时不能作为正式证据。

程序集成可调用 `score_files(sender_path, witness_path, digest)`。evidenceVerdict 只评价提供的通道，fullMatrix 表示四条协议通道的新旧流均有完整、成对的远端记录。仍须分别核对各异常场景和采集真实性，不能单凭通道齐全认定验收完成。所有输出均保留 releaseEligible=false。

## 评分边界

在获授权的两个不同出口执行 A→B→A。独立业务端记录匿名出口、流和收包序号，与发送、核验、撤权、退出和恢复事件对应。只在同一单调时间轴算延迟。保留正常收包、故意违规、超时、分流、缺失和旧连接固定原出口的对照。未观察到切换不能证明实时阻断。退出码 0、1、2 分别代表记录通过、失败和证据不足。工具不验证采集端真实性，不授权发布。

回环校准包含 IPv4 和 IPv6 的长连接和新连接。四组片段反例中，中继故意截去每条消息的最后一个字节，接收进程只记下试验和序号，不回复。每组必须检出四条共 48 字节的片段，即使没有任何完整业务回显也应判为失败。这里的隔离时间由测试程序模拟。

每个试验的 `business` 按发送序号列出连接、阶段、发送时刻、请求字节、接收字节、接收时刻、A/B 路径及其与撤权和进程退出的关系。接收端必须独立记录，不能用客户端是否读到回显代填。撤权后到恢复前发送的数据，只要接收记录能对应且有正数字节，即使只有部分数据也判失败。完整接收字节和 `partialBytes` 分列。旧连接需一直沿用到重新放行前，不能在隔离中偷偷换成新连接。

`unobserved` 表示没有该序号的接收记录，字节数保留为空。`ambiguous` 表示重复或长度不合理。`inFlight` 表示边界前发送，计入时钟误差后仍可确认在边界时或之后收到。`uncertain` 表示时间误差覆盖边界。`sentAfter` 只描述发送时点，不代表收包成功。接收端必须把时间换算到发送端的单调时间轴并给出误差上界。恢复时两次新匹配须各自满足三秒观测时限及六秒有效期。测试程序不能替代真实部署的独立接收端。

采集新版服务时，`revoked` 仍取 `StrictTiming.Revoked`，即关闭许可会话成功的本机时刻，不能将计分起点后移。把 `IsolationConfirmed` 换算到同一时间轴的 `marksNs.isolationConfirmed`，另存当时的 `StrictState`。服务在旧代理退出且所有许可键回读消失后才写入确认时间。零值、缺测或隔离失败时不得声称完成撤权确认。缺少该字段的旧记录仍检查撤权后外发，不能判通过。`readback` 统计从代理停止到许可回读确认的时间，`isolation` 统计从出口变化到确认的总时间。两者都不能代替独立收包记录。

在 Windows PowerShell 5.1 另运行 `tests\Test-RestrictedProxy.ps1 -OutputDirectory <新目录> -GoExe <go.exe> -ManagedCoreDirectory <已验证核心目录>`。它只验证本地测试宿主、代理、文件权限与终止行为。正式服务、WFP 首跳和安装生命周期需要单独实测。
