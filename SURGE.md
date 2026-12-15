# 从 Surge 迁移到 FlClash

FlClash 使用 Mihomo 决定实际路由。下表以 Surge 官方手册中的操作为参照，说明当前实现能完成哪些工作，以及如何核对结果。不同内核的策略选择、DNS 和网络接管行为可能有差异。

## 导入配置

### 一次性导入到自定义配置

打开**自定义配置**，选择**导入**，再选文件或 URL。先在空白配置中试用。替换现有配置会改变它的策略组、规则和设置。URL 在这里用于读取本次导入的内容，后续更新源配置时需要重新导入。

Surge 配置引用的远程 `RULE-SET` 按原生 Surge 文本读取，不含策略名的条件与内联 `[Ruleset 名称]` 使用同一转换规则，包括 `DEST-PORT`、`PROTOCOL`、`SRC-IP`。远程 `DOMAIN-SET` 支持一行一个域名：裸域名精确匹配，前导点匹配根域和所有子域；空行、`#` 和 `//` 注释会被忽略。首次导入或缓存缺失时，会先下载、转换并让内核逐条校验，全部通过后才写入自定义配置；已有同来源缓存优先复用，可手动刷新。后续手动更新、自动更新和恢复缓存继续走同一路径；下载或校验失败保留上次可用资源。错误提示给出行号，不展示带凭据的源文本。每份规则集最多 16 MiB、10 万行。

资源列表会标注 `Surge RULE-SET` 或 `Surge DOMAIN-SET`，不同来源格式使用独立缓存。同一份导入配置不能把相同 URL 同时当作两种格式使用。升级前未标记来源的资源保留原有行为，需要重新导入 Surge 配置才能启用转换。常规 Mihomo 资源仍按原有逻辑识别 domain、ipcidr、classical 和 MRS；Surge 来源必须是相应格式的原生文本，不能直接混用 YAML 或 MRS。规则语法转换不代表两个内核对所有条件的判断都相同，关键策略仍应使用规则预览和实际连接记录核对。

两种远程集合均支持 `update-interval=<秒>`，默认 86400 秒，负数关闭自动刷新。在资源的**选项**里可以修改周期及开关，手动刷新始终可用。自动更新仍受 FlClash 的资源自动更新总开关控制，在现有定期巡检时判断是否到期，并非按秒唤醒的计时器；填 0 表示每次巡检都可刷新。同一配置重复引用同一来源时使用首次定义的周期，不同配置若使用不同周期会保留独立资源。

当前转换采用整份严格校验。Surge 原生允许忽略部分无效行并提示警告，FlClash 遇到无效行会拒绝发布新缓存并保留旧数据；这一行为是明确的兼容差异。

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
- `[General]` 可设置 DNS 上游、`always-real-ip`、代理测速地址和超时。`[Host]` 支持指定解析器、`server:syslib` 别名及多个上游，也可使用 `DOMAIN-SET:https://… = server:…` 引用域名集合并与路由规则共享资源。`*.example.test` 转换后匹配任意深度子域但不匹配根域；不支持等价转换的通配模式会被拒绝。固定 IP、别名和 DNS 脚本映射仍不在本次导入范围。

### 持续更新的 Surge 订阅

打开**配置 → 添加配置 → Surge 订阅**，输入 HTTP(S) 地址。没有托管头的原生 Surge 文本也可以订阅；支持的配置子集与上面的导入器一致。首次添加会转换节点、策略组、DNS 和规则，并下载关联的 RULE-SET、DOMAIN-SET。转换后的离线快照内嵌所有规则集，不向全局资源列表添加条目；DOMAIN-SET 使用 Mihomo 的 domain 匹配结构，保留裸域精确匹配及前导点的根域与子域语义。

首行可包含以下托管头。地址必须与添加时填写的订阅地址一致；不接受由配置替换源地址、嵌套包含或 `strict=true`。

```ini
#!MANAGED-CONFIG https://example.test/profile.conf interval=3600 strict=false
```

首次添加采用 `interval`（单位为秒，默认 86400）；后续可在编辑页面修改周期和开关，源配置不会覆盖用户的选择。自动同步在现有巡检中判断配置是否到期，并检查每个关联集合的 `update-interval`。负数保留已缓存的集合，零表示每次配置同步时刷新；手动同步会重新获取全部关联集合。刷新不会清除本地扩展、脚本关联或策略选择。转换文件只读，本地修改请使用**扩展**。

主配置正文、关联集合合计下载正文及转换后规则内容分别限制为 16 MiB，最终 YAML 快照限制为 48 MiB。下载后分别验证代理定义、逐条规则及配置语法，再通过受版本保护的临时文件替换；较早完成的请求不能覆盖更新后的来源或已删除的配置。刷新失败保留上次成功的文件和更新时间。编辑来源地址同样先验证再保存，错误信息不回显签名地址或源配置正文。

本地订阅地址和代理凭据仍随配置和常规备份保存。这里的托管模式保留旧快照，不实现 Surge `strict=true` 要求的新鲜配置阻断行为，也不支持 Surge 模块覆盖和请求脚本。配置语法、代理和规则验证不能代替目标平台上的实际代理连接验收。

## 能力与验收

| Surge 参照 | FlClash 当前实现 | 如何核对或识别边界 |
| --- | --- | --- |
| [规则](https://manual.nssurge.com/rules/overview.html)与[规则集](https://manual.nssurge.com/rules/ruleset.html) | [Mihomo 规则](https://wiki.metacubex.one/en/config/rules/)支持按域名、地址、端口、协议、进程等分流。离线预览能跟踪逻辑条件、子表以及本地 LAN 地址判断。 | 用已知源地址与目标地址分别预览。缺少必要输入或需要在线判断时，应提示无法确定。实际连接详情中的命中记录用于核对线上结果。 |
| [策略组](https://manual.nssurge.com/policy-groups/overview.html) | 支持手选、测速、故障切换和负载均衡的部分导入选项。具体行为由 [Mihomo 策略组](https://wiki.metacubex.one/en/config/proxy-groups/)决定。 | 检查组成员、测速地址、间隔和选中的出口。测速结果不能复现 [Smart](https://manual.nssurge.com/policy-groups/smart.html) 根据站点和真实连接表现作出的选择。`persistent=true` 的哈希粒度也不等价：Surge 按目标主机名，当前 Mihomo 按可注册域名。 |
| [DNS](https://manual.nssurge.com/dns/overview.html)与[加密解析](https://manual.nssurge.com/dns/encrypted-dns.html) | 可分别配置引导解析和加密上游。诊断支持默认、系统、代理和直连解析器，连接详情可关联 DNS 记录。 | 对比查询类型、解析器、缓存和结果。过期的地址映射或存在歧义的查询不应被归到连接上。用[当前内核的 DNS 选项](https://wiki.metacubex.one/en/config/dns/)核对生效配置。 |
| [托管配置](https://manual.nssurge.com/profile/managed-profile.html)与[模块](https://manual.nssurge.com/profile/module.html) | **配置 → 添加配置 → Surge 订阅**可持续转换和同步支持的 Surge 子集，缓存关联规则并保留本地扩展。自定义配置仍支持一次性导入。 | 失败保留上次成功的快照；过期下载不能覆盖新来源或删除操作。拒绝 `strict=true`，不支持远程包含、模块覆盖和请求脚本。 |
| [连接和流量统计](https://manual.nssurge.com/tools/cli.html) | 在**请求 → 连接 → 流量排行**按主机、策略、进程或源 IP 查看快照，再点分组继续拆分。点时钟进入**历史流量**，开启本机记录后可查今天、本月和上月。在分组总计旁点导出可保存 JSON。 | 快照可追到单条连接。历史只保存每日分组的上传和下载字节，未观测时段不补算。多个设备可能共用一个源 IP，当前没有稳定的设备标识或网卡维度。 |
| [网络日志](https://manual.nssurge.com/tools/logbook.html) | [网络事件日志](lib/common/network_logbook.dart)最多保留 7 天和 500 条事件。 | 核对网络切换时间和相关事件。该日志没有保存每条连接的逐日或逐月流量。 |
| [HTTP 处理](https://manual.nssurge.com/http/overview.html)与[脚本](https://manual.nssurge.com/scripting/overview.html) | 可被动观察有限 HTTP/1 与 TLS 握手元数据，在**工具 → HTTP URL 重写**配置 302/307 重定向和 403 拦截，并在 **HTTP 本地映射**配置静态应答。 | 仅支持本机显式 HTTP 代理的无正文 GET/HEAD；重写优先于映射。`rsFeature` 仍为 `false`，没有 HTTPS 解密、透明改写或请求和响应脚本。 |
| [平台差异](https://manual.nssurge.com/getting-started/platform-differences.html)与[网络环境](https://manual.nssurge.com/features/subnet-settings.html) | Android 通过 VPN 服务接管流量，桌面支持系统代理和 [TUN](https://wiki.metacubex.one/en/config/inbound/tun/)。可按可用权限读取 Wi-Fi 名称并应用按需设置。 | 在目标系统实测授权、切换网络与停止后的恢复。当前发布目标为 Android、Windows、macOS 和 Linux，不含 iOS、tvOS，也未实现 Surge 网关和 DHCP 管理。 |

### 流量口径

打开或手动刷新排行时，应用从当前连接日志按开始时间选取最近最多 2,000 条符合筛选条件的连接。每个连接 ID 只计一次，使用采样时已累计的上传和下载字节。逐层拆分沿用这份快照。打开实时连接详情后，计数可能继续增长。已从日志移除的连接不会进入新快照。

主机缺失时使用目标 IP。策略优先使用命中规则指定的目标，缺失时依次使用指定代理和代理链最外层名称。**源 IP** 使用内核报告的源地址，端口变化不会拆成多个组。回环地址或共享地址可能对应多个客户端。旧版历史记录、缺少地址及未指定地址的流量归入“未知”，不会根据进程或目标地址推测来源。

**历史流量**使用独立的 `traffic-history.sqlite`，默认关闭。原有用户升级后保留记录开关和历史合计。开启后按内核上报的累计计数变化记录所有观测到的连接，不套用请求页的筛选条件。重复和迟到的较低样本不会重复累计。每天按收到上报时的本地日期记账。重启、内核断连或 Android 界面暂停后，已有连接重新建立基线，缺测时段不补算。

统计仅保留本月及上月。每天最多保留 512 个主机、策略、进程与源 IP 的组合，超出的组合或超过 255 字符的键并入“其他”。每份报表最多列出 512 个命名分组。点按“未知”仍可继续拆分，“其他”已失去明细，只计入总量。应用最多跟踪 20,000 个连接基线，超过时淘汰旧基线。数据每 15 秒批量写入，切后台、查看报表和正常退出时也会尝试写入。退出时最多等待 250 毫秒，强制结束或存储故障可能丢失尚未写入的增量。历史文件不进入常规配置备份。在历史页面清空数据会保留记录开关，清除全部应用数据会删除该文件。

**导出流量报表（JSON）**保存当前页面的采样时间、分组维度、排序指标、逐层筛选条件、合计和各组的上传与下载字节。快照另含连接数和是否筛选过日志，历史另含本地起止日期。导出不会重新采样，也不包含单条连接、源端口或进程路径。保存期间禁止重复提交，取消保存不提示成功；离开页面后完成的保存不会再显示过期提示。所选分组或筛选条件可能含主机名、进程名或源 IP，分享前请检查内容。

### HTTP URL 重写

打开**工具 → HTTP URL 重写**，添加规则并开启。按列表顺序采用第一条匹配规则，未命中再检查 **HTTP 本地映射**。两项可分别开关，停用时保留规则。启用、编辑和排序通过现有热更新链路生效，内核校验两组规则后一起替换。

| 来源 | 动作 | 目标 |
| --- | --- | --- |
| `http://a.test/files/private` | 拦截（403） | 无 |
| `http://a.test/files/*` | 重定向（307） | `https://b.test/archive/$1` |

按此顺序，经本机显式 HTTP 代理请求 `http://a.test/files/private` 会收到空正文的 403。请求 `http://a.test/files/a%2Fb?token=demo` 会收到 307，`Location` 为 `https://b.test/archive/a%2Fb`。将第二条移到第一条前面，原来拦截的路径也会重定向。内核不会访问目标，是否跟随由客户端决定。

- 仅处理本机 HTTP 或 mixed 端口上通过代理认证的无正文 GET 和 HEAD。Host 与绝对 URL 的主机和端口必须一致。HTTPS、CONNECT、Upgrade、TUN、SOCKS 和局域网客户端不在范围内。
- 来源必须是 HTTP URL。主机和端口按本地映射的规则归一化。路径默认精确匹配，末尾可加一个 `*` 匹配任意长度的后缀，包含空串。重定向可选 302 或 307，目标为固定主机的 HTTP 或 HTTPS URL。仅当来源有通配符时，目标路径末尾可用 `$1` 转发匹配到的后缀。路径可能含有隐私信息，请只转发到可信目标。
- 每个 URL 最多 4096 个 ASCII 字符，其他字符需使用百分号编码。配置中不得包含凭据、查询参数或片段。请求查询参数不参与匹配，也不会复制到目标。展开后的目标超长时本地返回 414。
- 最多 64 条规则。重复来源及直接指向自身匹配范围的重定向无法保存。多条规则之间仍需自行避免循环。恢复备份时，数量超限、字段类型错误或未知动作会清空并停用这组规则，其他无效地址会保留供逐条修正。

本功能支持 [Surge URL Rewrite](https://manual.nssurge.com/http/url-rewrite.html) 的部分响应动作。来源采用上述路径匹配语法，不支持完整正则表达式、透明 `header` 重写、网关地址占位符或自动导入 `[URL Rewrite]` 段。HTTPS 目标只出现在重定向响应中，无需解密 HTTPS。

### HTTP 本地映射

打开**工具 → HTTP 本地映射**，添加 HTTP URL、状态码、内容类型和响应正文，再开启功能。修改通过现有 `CoreOptions` 热更新链路发送，停用保留规则但清除内核的活动映射，无需重启 VPN。完整配置和热更新的最终内核写入按顺序提交，提交时读取最新 CoreOptions；配置 YAML 与生效记录使用同一份构建快照。等待管理员授权时发生的端口、DNS 修改会在构建前重新读取，内核确认成功后才更新生效记录，避免较早开始的完整配置覆盖后来的开关操作。

例如为 `http://example.test/api` 配置状态 `200`、内容类型 `application/json`、正文 `{"ok":true}`，经 FlClash 的 HTTP 或 mixed 端口发出 GET 请求时，内核在完成代理认证后直接返回应答，不访问上游。也支持 HEAD，只返回响应头。

- 精确比较主机、端口和转义后的路径；主机大小写、HTTP 默认端口和等价 IPv6 写法会归一。路径大小写和百分号转义保持精确，不支持正则或通配 URL。
- 规则 URL 不得含凭据、查询参数或片段；请求中的查询参数被忽略，因此 `/api?a=1` 与 `/api?a=2` 命中相同规则。
- 仅处理来自 loopback 的显式 HTTP 代理请求，不处理 HTTPS、CONNECT、Upgrade、请求正文、POST、TUN、SOCKS 或局域网客户端。
- 状态码支持 200–299（204、205 除外）及 400–599。最多 64 条规则，UTF-8 正文每条不超过 64 KiB、合计不超过 256 KiB；不读取任意本地文件，不执行脚本。
- 响应带有 `no-store`、`nosniff` 和禁止脚本的沙盒策略；HTML 可用于静态内容。整组规则先完成校验再原子替换，任何非法项都会保留原来的活动配置。

恢复备份时，字段类型损坏的整组映射会被清空并停用；字段类型正确但 URL、状态码等不合规的规则会保留供修正，并保持停用。存在多条坏规则时可逐条修复，修复期间不会自动启用；新增和启用仍要求整组有效。完全相同的条目按选中行编辑和删除，确认期间列表发生变化会要求重新打开，避免改错行。列表按可见范围加载。编辑器保留输入原文，超出限制时拒绝保存，避免截断正文或把错误状态码变成另一个有效响应。长正文在输入框内滚动；保存被拒绝时，页面会回到错误提示。

[Surge Map Local](https://manual.nssurge.com/http/map-local.html) 还支持正则匹配、文件或远程资源、二进制数据、自定义响应头和 MITM 后的 HTTPS。这些能力尚未实现，Surge `[Map Local]` 段也不会自动导入为这里的规则。

## 回归验证

完成[项目依赖与工具链准备](.agents/commands.md)后，在仓库根目录运行以下检查。重点用例覆盖远程规则转换和缓存发布、计数增量与持久化、HTTP 代理真实链路、设置热更新以及交互；共享模型变更还需要项目全量测试。

```sh
flutter test test/common/surge_profile_test.dart test/common/managed_surge_test.dart \
  test/common/mitm_module_test.dart \
  test/providers/custom_import_test.dart \
  test/providers/profile_update_test.dart test/models/profile_save_test.dart \
  test/providers/setup_action_test.dart \
  test/providers/clash_providers_action_test.dart \
  test/providers/resources_action_test.dart test/views/clash_providers_view_test.dart \
  test/database/migration_v1_to_v2_test.dart \
  test/common/traffic_history_test.dart test/views/traffic_history_test.dart \
  test/models/http_map_local_test.dart test/views/http_map_local_test.dart \
  test/models/http_url_rewrite_test.dart test/views/http_url_rewrite_test.dart \
  test/features/traffic_export_test.dart \
  test/features/traffic_ranking_test.dart test/views/traffic_ranking_test.dart \
  test/views/requests_test.dart
bash tool/apply_core_patches.sh
make core-test
```
