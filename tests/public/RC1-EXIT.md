# RC1 出口实测与对照

在源码根目录运行以下命令，输出路径须未占用。回环脚本使用独立进程，不改变系统路由。

```powershell
python -I -B tests/public/rc1_exit_tests.py
python -I -B tests/public/rc1_exit_controls.py --output controls.json
python -I -B tests/public/rc1_exit.py --sender sender.json --witness witness.json --installer setup.exe --output result.json
```

前两项只校准判定。第三项需要独立采集的一对 JSON 数组，字段约束见 [score 和 campaign](rc1_exit.py)，样例结构见[对照发生器](rc1_exit_controls.py)。每轮用唯一 trial、安装器 imageSha256、lane、kind 和 source 配对。公网数据用 remote，回环用 control。不得改写来源。按协议和地址族分组，分别覆盖 fresh 和 existing。

在获授权的两个不同出口执行 A→B→A。独立业务端记录匿名出口、流和收包序号，与发送、核验、撤权、退出和恢复事件对应。只在同一单调时间轴算延迟。保留正常收包、故意违规、超时、分流、缺失和旧连接固定原出口的对照。未观察到切换不能证明实时阻断。退出码 0、1、2 分别代表记录通过、失败和证据不足。工具不验证采集端真实性，不授权发布。

回环校准包含 IPv4 和 IPv6 的长连接和新连接。四组片段反例中，中继故意截去每条消息的最后一个字节，接收进程只记下试验和序号，不回复。每组必须检出四条共 48 字节的片段，即使没有任何完整业务回显也应判为失败。这里的隔离时间由测试程序模拟。

每个试验的 `business` 按发送序号列出连接、阶段、发送时刻、请求字节、接收字节、接收时刻、A/B 路径及其与撤权和进程退出的关系。接收端必须独立记录，不能用客户端是否读到回显代填。撤权后到恢复前发送的数据，只要接收记录能对应且有正数字节，即使只有部分数据也判失败。完整接收字节和 `partialBytes` 分列。旧连接需一直沿用到重新放行前，不能在隔离中偷偷换成新连接。

`unobserved` 表示没有该序号的接收记录，字节数保留为空。`ambiguous` 表示重复或长度不合理。`inFlight` 表示边界前发送，计入时钟误差后仍可确认在边界时或之后收到。`uncertain` 表示时间误差覆盖边界。`sentAfter` 只描述发送时点，不代表收包成功。接收端必须把时间换算到发送端的单调时间轴并给出误差上界。恢复时两次新匹配须各自满足三秒观测时限及六秒有效期。测试程序不能替代真实部署的独立接收端。

采集新版服务时，`revoked` 仍取 `StrictTiming.Revoked`，即关闭许可会话成功的本机时刻，不能将计分起点后移。把 `IsolationConfirmed` 换算到同一时间轴的 `marksNs.isolationConfirmed`，另存当时的 `StrictState`。服务在旧代理退出且所有许可键回读消失后才写入确认时间。零值、缺测或隔离失败时不得声称完成撤权确认。缺少该字段的旧记录仍检查撤权后外发，不能判通过。`readback` 统计从代理停止到许可回读确认的时间，`isolation` 统计从出口变化到确认的总时间。两者都不能代替独立收包记录。

在 Windows PowerShell 5.1 另运行 `tests\Test-RestrictedProxy.ps1 -OutputDirectory <新目录> -GoExe <go.exe> -ManagedCoreDirectory <已验证核心目录>`。它只验证本地测试宿主、代理、文件权限与终止行为。正式服务、WFP 首跳和安装生命周期需要单独实测。
