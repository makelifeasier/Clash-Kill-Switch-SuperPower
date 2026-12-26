# 权限、数据与清理边界

本文描述本分支的 RC1 设计。正式版 v1.9.0 的行为以该标签为准。测试状态与设计目标须分开核对。

## 哪些进程需要权限

- 安装与维护需要管理员权限，以便管理受保护目录、服务、计划任务、核心备份和恢复。托盘读取本地模式、节点、接口、监听者和规则，按用户操作提交设置。Claude Desktop Protection 仅有可选打开入口，独立管理。
- MihomoAppGuard 仍以 LocalSystem 管理 WFP、应用身份、DNS、授权及子进程。降权限于[专用代理](service/AppGuard.RestrictedProxy.cs)。服务获取当前控制台登录用户令牌，把受限令牌放到服务会话。非服务测试宿主用自身身份。禁用管理员组授权，去掉非必要特权，校验用户、受限 SID、完整性不高于中等和有效特权。保留目录遍历所需的 SeChangeNotifyPrivilege。无可用用户或检查失败时不能改用 SYSTEM 启动代理。
- 创建时以挂起状态直接加入关闭即结束的 Job，显式继承只读配置输入和空设备句柄。恢复主线程前复核真实令牌与 Job 成员资格。停止未确认时拒绝继续切换。参见 [Windows 受限令牌](https://learn.microsoft.com/en-us/windows/win32/api/securitybaseapi/nf-securitybaseapi-createrestrictedtoken)、[控制台身份](https://learn.microsoft.com/en-us/windows/win32/api/wtsapi32/nf-wtsapi32-wtsqueryusertoken)及[进程属性](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute)。

## 可访问和留存的数据

| 位置 | 用途和边界 |
| --- | --- |
| 安装目录、服务、任务及卸载注册项 | 程序、运行入口和维护元数据。代理不应能改程序或机器策略 |
| %ProgramData%\MihomoKillSwitch 下的 app-policy.json、protected、pending | 应用路径、策略、待处理配置及恢复材料。可能含预期出口、上游与凭据，按敏感信息保管。保留到替换、恢复或清理 |
| protected-run | 专用配置通过标准输入读取。登录会话可读 dedicated-interlock.json 关闭标记。随机 cache 目录给本次登录和受限标记授予必要权限，停机或恢复时按 .owned 记录清理。登录会话也可访问该缓存。写入限制不能隔离该用户所有可读文件 |
| HKLM\SOFTWARE\ClashKillSwitch\Privacy 及浏览器、IPv6 对应设置 | 按选项保存接管和恢复状态。退出托盘后仍可能生效。详见[策略清单](PRIVACY.md) |

## 何时联网

更新查询、安装包和获授权的核心下载访问 GitHub 或 Pages，接收方可见来源 IP、时间、客户端和版本相关请求路径。手动探活请求 Cloudflare，未保护时基线可能直连。代理连接其配置首跳，可见目的主机及端口。可选应用 HTTPS 核验服务看到该次出口、时间、路径及查询参数，勿在 URL 写入秘密。第三方保留期限由其决定。见[隐私说明](release/PRIVACY-NOTICE.md)。

开发版「一键诊断」和普通权限 `-Diagnose` 只读本地状态。通过服务状态命令及本机控制管道读取配置、TUN 路由、应用状态和浏览器管理记录。托盘还可通过已核验核心读取全局选择，并使用已有的浏览器本机审计。仅明确选择复制时写入脱敏文本到剪贴板。不会提交节点、地址、错误文本或公网请求。手动恢复 TUN 使用独立确认和既有临时阻断流程，确认前后核对原选择。关闭模式和托盘会话另行提示直连风险。

安装程序在文件准备前后、关闭托盘后、停服务后、服务重新登记后、登记收据后及回退后复查常驻状态。原本待命要求完整的持久和启动过滤器。常驻子层出现额外过滤器时拒绝按待命处理，包括动态镜像、部分许可或无法归属的额外键。检查不删除这些对象，离散读回无法替代升级全过程的独立收包证据。

[严格核验](service/AppGuard.Strict.cs)只适用于选择该功能的应用。从上次探测开始计时，目标间隔 2 秒，同一时刻只执行一次核验。观测请求超时预算最多 3 秒，看门狗可在请求返回前撤权。成功结果从请求开始时算 6 秒有效，同时检查单调时间与 UTC。异常撤销许可并停止代理。恢复需两次新鲜、匹配同一预期出口的核验，并检查首跳、监听者和规则。调度、规则操作和代理停止都可能耗时。观测站走 A、业务走 B 时可持续漏检。固定所有目的地的最终出口依赖上游约束，确认业务收包需要独立接收端逐条记录。见[出口对照](tests/public/RC1-EXIT.md)。

## 清理和报告

先恢复已接管的浏览器、IPv6 与核心设置，再使用[维护程序](installer/Maintenance.cs)卸载。核对服务、任务、过滤器、进程、备份和策略是否恢复。遇到占用、陌生文件、链接或所有权不明时保留现场并检查提示，不递归删除未知数据。用户保存的诊断副本、系统事件、第三方软件和独立项目需各自管理。托盘复制摘要按允许字段输出，不包含任意错误原文。参见[私下报告流程](SECURITY.md)。
