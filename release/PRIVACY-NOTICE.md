# Clash Kill Switch 隐私说明 · Privacy notice

适用于 Windows 11 x64 版。此项目与 Claude Desktop Protection 分开安装和维护。

## 本机处理

为判断保护是否就绪，程序在本机读取代理客户端模式、TUN、节点与路由信息，核验相关程序和网络规则。按用户操作，程序会保存防护设置、应用路径、恢复备份和核心更新信息。可选浏览器与 IPv6 设置会改变本机策略，退出托盘后仍可能生效。请先通过程序恢复已接管的设置。详见[浏览器与 IPv6 说明](../PRIVACY.md)。

## 何时会联网

| 操作 | 接收方与可能看到的资料 |
| --- | --- |
| 检查版本、下载安装包和已授权的核心更新 | GitHub 或 GitHub Pages 可能收到来源 IP、请求路径、时间和客户端版本等正常请求信息。参见 [GitHub 隐私声明](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) |
| 手动探活 | 程序请求 Cloudflare 测试页。接收方可看到请求使用的公网 IP，未开启保护时会进行基线连接 |
| 选用应用出口检测 | 配置的 HTTPS 检测服务可以看到该次请求所用的出口 IP。严格出口核验会重复请求。请只使用信任的服务 |
| 使用代理与 DNS | 代理和 DNS 服务提供者按各自政策处理网络请求。规则命中 DIRECT 时目标可能看到直连地址 |
| 浏览器内置本地检测 | 检测页使用回环地址。该项检测不需要提交候选地址到公网测试站点 |

卸载后可保留个人设置。恢复和清理步骤见[使用与恢复](../installer/使用与应急恢复.md)。需要反馈时可使用[公开问题跟踪](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues)。提交前请去除原始日志、账号、订阅、节点、IP、令牌和本机用户名。

## English

Clash Kill Switch checks local proxy mode, TUN, routes, selected proxies, process identity and network filters. It stores local settings, app paths, recovery data and core update information. Browser and IPv6 changes are optional and can remain active after closing the tray. Restore them through the app before removal. Personal settings may remain after uninstall. See [recovery](../installer/Recovery.md).

Update checks and downloads contact GitHub or GitHub Pages. Ordinary requests may expose the source address, time, requested path and app version. A manual connectivity test contacts Cloudflare and can include an unprotected baseline. Optional application exit checks contact the configured HTTPS observer, repeatedly in strict mode. That service can see the address used for each check. The built-in browser test uses loopback. Proxy and DNS providers have their own policies. DIRECT routes can expose your direct address to a destination.

Claude Desktop Protection is separate. Contact the project through [public issues](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues). Remove sensitive logs, usernames, addresses, subscriptions and credentials before posting.


## Local diagnostics · 本机诊断

When the optional Claude entry is enabled, opening or refreshing the protection history reads the independent companion status locally. This view does not start Claude or its relay. Companion status is excluded from copied reports.

开启 Claude 入口后，打开或刷新拦截与保护记录会在本机读取独立专项的状态。查看时不会启动 Claude 或中继。复制脱敏报告时不包含专项状态。
