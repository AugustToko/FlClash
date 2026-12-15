# 从 Surge 迁移到 FlClash

FlClash 使用 Mihomo 决定实际路由。下表以 Surge 官方手册中的操作为参照，说明公开构建能完成哪些工作，以及如何核对结果。不同内核的策略选择、DNS 和网络接管行为可能有差异。

## 导入配置

打开**自定义配置**，选择**导入**，再选文件或 URL。先在空白配置中试用。替换现有配置会改变它的策略组、规则和设置。URL 在这里用于读取本次导入的内容，后续更新源配置时需要重新导入。

Surge 配置引用的远程 `RULE-SET` 按原生 Surge 文本读取，不含策略名的条件与内联 `[Ruleset 名称]` 使用同一转换规则，包括 `DEST-PORT`、`PROTOCOL`、`SRC-IP`。首次导入或缓存缺失时，会先下载、转换并让内核逐条校验，全部通过后才写入自定义配置；已有同来源缓存优先复用，可手动刷新。后续手动更新、自动更新和恢复缓存继续走同一路径；下载或校验失败保留上次可用资源。错误提示给出行号，不展示带凭据的源文本。每份规则集最多 16 MiB、10 万行。

资源列表会标注 Surge 来源，同一 URL 的 Surge 与 Mihomo 资源使用不同缓存。升级前未标记来源的资源保留原有行为，需要重新导入 Surge 配置才能启用转换。常规 Mihomo 资源仍按原有逻辑识别 domain、ipcidr、classical 和 MRS；Surge 来源必须是 Surge 规则文本，不能混用 YAML 或 MRS。规则语法转换不代表两个内核对所有条件的判断都相同，关键策略仍应使用规则预览和实际连接记录核对。

客户端要求内核明确回执已经逐条校验；连接不支持该协议的旧内核时，会拒绝发布新缓存并保留旧资源。升级时应同时更新客户端和随应用提供的内核。

可用下面的最小配置检查规则顺序。导入后在规则预览中输入 `media.example.test` 应命中第一条，输入 `other.example.test` 应命中最后一条。预览无需访问这些域名。

```ini
[Rule]
DOMAIN-SUFFIX,media.example.test,REJECT
FINAL,DIRECT
```

[导入器](lib/common/surge_profile.dart)支持下列配置子集。遇到不支持的选项时，按提示的行号和配置段检查源文件。请勿在公开问题中粘贴带账号、密码或签名 URL 的配置。

- `[Rule]` 必须以唯一的 `FINAL` 收尾。导入时它会转成 `MATCH`。其他规则保持原顺序，可引用 `[Ruleset 名称]`、内置的 `LAN` 和 `SYSTEM` 或远程规则集。
- `[Proxy]` 支持 HTTP(S)、SOCKS5、SOCKS5-TLS、SS、Trojan、VMess、VLESS 和 Hysteria 2 的部分参数。`[Proxy Group]` 可导入 `select`、`url-test`、`fallback` 和启用 `persistent=true` 的 `load-balance`。后者使用一致性哈希。
- FlClash 生成配置时按策略组收集节点。为保留只在规则中引用或尚未分组的节点，导入器会把它们加入隐藏的手选组 `Surge`，遇到重名时依次使用 `Surge 2`、`Surge 3` 等名称。
- `[General]` 可设置 DNS 上游、`always-real-ip`、代理测速地址和超时。`[Host]` 支持 `corp.example.test = server:system` 这类指定解析器的条目。

## 能力与验收

| Surge 参照 | FlClash 公开构建 | 如何核对或识别边界 |
| --- | --- | --- |
| [规则](https://manual.nssurge.com/rules/overview.html)与[规则集](https://manual.nssurge.com/rules/ruleset.html) | [Mihomo 规则](https://wiki.metacubex.one/en/config/rules/)支持按域名、地址、端口、协议、进程等分流。离线预览能跟踪逻辑条件、子表以及本地 LAN 地址判断。 | 用已知源地址与目标地址分别预览。缺少必要输入或需要在线判断时，应提示无法确定。实际连接详情中的命中记录用于核对线上结果。 |
| [策略组](https://manual.nssurge.com/policy-groups/overview.html) | 支持手选、测速、故障切换和负载均衡的部分导入选项。具体行为由 [Mihomo 策略组](https://wiki.metacubex.one/en/config/proxy-groups/)决定。 | 检查组成员、测速地址、间隔和选中的出口。测速结果不能复现 [Smart](https://manual.nssurge.com/policy-groups/smart.html) 根据站点和真实连接表现作出的选择。 |
| [DNS](https://manual.nssurge.com/dns/overview.html)与[加密解析](https://manual.nssurge.com/dns/encrypted-dns.html) | 可分别配置引导解析和加密上游。诊断支持默认、系统、代理和直连解析器，连接详情可关联 DNS 记录。 | 对比查询类型、解析器、缓存和结果。过期的地址映射或存在歧义的查询不应被归到连接上。用[当前内核的 DNS 选项](https://wiki.metacubex.one/en/config/dns/)核对生效配置。 |
| [托管配置](https://manual.nssurge.com/profile/managed-profile.html)与[模块](https://manual.nssurge.com/profile/module.html) | 常规订阅按 FlClash 的更新逻辑下载和校验。自定义配置可导入上面的 Surge 子集。 | 较早发起的下载即使最后完成，也不能覆盖较新的选择或恢复已删除的配置。Surge 的远程包含、模块覆盖顺序和脚本参数不在转换范围。 |
| [连接和流量统计](https://manual.nssurge.com/tools/dashboard.html) | 在**请求 → 连接**打开**流量排行**查看当前快照；通过时钟按钮进入**历史流量**并开启本地记录，可查看今天、本月和上月，按主机、策略或进程分组、拆分。 | 快照可追到单条连接，历史只保存累计字节。未知值与超出容量的“其他”均计入合计。历史记录跨重启保存，未观测时段不补算，尚无设备或网卡维度。 |
| [网络日志](https://manual.nssurge.com/tools/logbook.html) | [网络事件日志](lib/common/network_logbook.dart)最多保留 7 天和 500 条事件。 | 核对网络切换时间和相关事件。该日志没有保存每条连接的逐日或逐月流量。 |
| [HTTP 处理](https://manual.nssurge.com/http/overview.html)与[脚本](https://manual.nssurge.com/scripting/overview.html) | 可被动观察有限 HTTP/1 与 TLS 握手元数据，并在**工具 → HTTP 本地映射**配置静态应答。配置脚本仍用于变换配置对象。 | 本地映射只处理来自本机显式 HTTP 代理的 GET/HEAD；不等于 Surge 的完整 HTTP 引擎。`rsFeature` 仍为 `false`，不提供 HTTPS 解密、正文改写或请求和响应脚本。 |
| [平台差异](https://manual.nssurge.com/getting-started/platform-differences.html)与[网络环境](https://manual.nssurge.com/features/subnet-settings.html) | Android 通过 VPN 服务接管流量，桌面支持系统代理和 [TUN](https://wiki.metacubex.one/en/config/inbound/tun/)。可按可用权限读取 Wi-Fi 名称并应用按需设置。 | 在目标系统实测授权、切换网络与停止后的恢复。当前发布目标为 Android、Windows、macOS 和 Linux，不含 iOS、tvOS，也未实现 Surge 网关和 DHCP 管理。 |

### 流量口径

排行在打开或手动刷新时，从当前连接日志按开始时间取最近最多 2,000 条符合筛选条件的连接。每个连接 ID 只计一次，使用采样时已经累计的上传和下载字节。分组内的连接沿用这份快照，打开实时详情后计数可能继续增长。

主机缺失时采用目标 IP。策略优先使用命中规则指定的目标，缺失时依次使用指定代理和代理链最外层名称。各维度都保留未知值。已经从日志移除的历史连接不计入新快照。

**历史流量**使用独立的 `traffic-history.sqlite`，默认关闭。开启后根据内核连接事件的累计计数变化记账，不读取快照来回填历史；重复样本和较低的迟到样本不会重复累计。增量按本机收到样本的日期归属，今天、本月和上月均使用本地日历。重启、内核断连或 Android 界面暂停期间缺失的数据不推算补齐；恢复后的已有连接建立新基线。

统计保留当前月及上月，每天最多 512 个命名的主机、策略和进程组合，超出的组合或超过 255 字符的键并入“其他”；单份报表最多显示 512 个命名分组，并保留总计与“其他”的对应关系。最多跟踪 20,000 个连接基线，超过时淘汰旧基线以限制内存。数据每 15 秒批量写入，切后台、查看报表和正常退出会尝试提前刷新；退出刷新最多等待 250 ms，以免数据库故障阻塞代理核心关闭。强制结束或存储故障可能丢失尚未写入的增量。记录文件不进入常规配置备份，可在历史页面清空并保留开关，清除全部应用数据会删除该文件。

### HTTP 本地映射

打开**工具 → HTTP 本地映射**，添加 HTTP URL、状态码、内容类型和响应正文，再开启功能。修改通过现有 `CoreOptions` 热更新链路发送，停用保留规则但清除内核的活动映射，无需重启 VPN。

例如为 `http://example.test/api` 配置状态 `200`、内容类型 `application/json`、正文 `{"ok":true}`，经 FlClash 的 HTTP 或 mixed 端口发出 GET 请求时，内核在完成代理认证后直接返回应答，不访问上游。也支持 HEAD，只返回响应头。

- 精确比较主机、端口和转义后的路径；主机大小写、HTTP 默认端口和等价 IPv6 写法会归一。路径大小写和百分号转义保持精确，不支持正则或通配 URL。
- 规则 URL 不得含凭据、查询参数或片段；请求中的查询参数被忽略，因此 `/api?a=1` 与 `/api?a=2` 命中相同规则。
- 仅处理来自 loopback 的显式 HTTP 代理请求，不处理 HTTPS、CONNECT、Upgrade、请求正文、POST、TUN、SOCKS 或局域网客户端。
- 状态码支持 200–299（204、205 除外）及 400–599。最多 64 条规则，UTF-8 正文每条不超过 64 KiB、合计不超过 256 KiB；不读取任意本地文件，不执行脚本。
- 响应带有 `no-store`、`nosniff` 和禁止脚本的沙盒策略；HTML 可用于静态内容。整组规则先完成校验再原子替换，任何非法项都会保留原来的活动配置。

恢复备份时，字段类型损坏的整组映射会被清空并停用；字段类型正确但 URL、状态码等不合规的规则会保留供修正，并保持停用。编辑器保留输入原文，超出限制时拒绝保存，避免截断正文或把错误状态码变成另一个有效响应。长正文在输入框内滚动；保存被拒绝时，页面会回到错误提示。

[Surge Map Local](https://manual.nssurge.com/http/map-local.html) 还支持正则匹配、文件或远程资源、二进制数据、自定义响应头和 MITM 后的 HTTPS。这些能力尚未实现，Surge `[Map Local]` 段也不会自动导入为这里的规则。

## 回归验证

完成[项目依赖与工具链准备](.agents/commands.md)后，在仓库根目录运行以下检查。重点用例覆盖远程规则转换和缓存发布、计数增量与持久化、HTTP 代理真实链路、设置热更新以及交互；共享模型变更还需要项目全量测试。

```sh
flutter test test/common/surge_profile_test.dart test/common/mitm_module_test.dart \
  test/providers/custom_import_test.dart \
  test/providers/profile_update_test.dart test/models/profile_save_test.dart \
  test/providers/setup_action_test.dart \
  test/providers/clash_providers_action_test.dart \
  test/database/migration_v1_to_v2_test.dart \
  test/common/traffic_history_test.dart test/views/traffic_history_test.dart \
  test/models/http_map_local_test.dart test/views/http_map_local_test.dart \
  test/features/traffic_ranking_test.dart test/views/traffic_ranking_test.dart \
  test/views/requests_test.dart
bash tool/apply_core_patches.sh
make core-test
```
