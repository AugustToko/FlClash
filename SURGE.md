# 从 Surge 迁移到 FlClash

FlClash 使用 Mihomo 决定实际路由。下表以 Surge 官方手册中的操作为参照，说明公开构建能完成哪些工作，以及如何核对结果。不同内核的策略选择、DNS 和网络接管行为可能有差异。

## 导入配置

打开**自定义配置**，选择**导入**，再选文件或 URL。先在空白配置中试用。替换现有配置会改变它的策略组、规则和设置。URL 在这里用于读取本次导入的内容，后续更新源配置时需要重新导入。

> **远程 `RULE-SET` 仅支持 Mihomo 兼容资源。** 导入器只转换主配置 `[Rule]` 和内联 `[Ruleset 名称]` 中的 `DEST-PORT`、`PROTOCOL`、`SRC-IP` 等语法。[远程规则集](core/rule_set.go)由内核单独加载，无法解析的 classical 条目可能只记警告并被跳过。下载成功后也应抽查关键规则的命中结果。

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
| [连接和流量统计](https://manual.nssurge.com/tools/dashboard.html) | 在**请求 → 连接**打开**流量排行**。先筛选，再按主机、策略或进程分组，按总流量、下载、上传或连接数排序。 | 点开某组查看连接或按其他维度继续拆分，再打开单条详情。各组数值之和应等于上层合计。没有进程信息的流量计入“未知”。 |
| [网络日志](https://manual.nssurge.com/tools/logbook.html) | [网络事件日志](lib/common/network_logbook.dart)最多保留 7 天和 500 条事件。 | 核对网络切换时间和相关事件。该日志没有保存每条连接的逐日或逐月流量。 |
| [HTTP 处理](https://manual.nssurge.com/http/overview.html)与[脚本](https://manual.nssurge.com/scripting/overview.html) | 公开内核可在显式开启的会话中[被动观察有限元数据](core/patches/README.md)。配置脚本可以变换配置对象。 | 首个明文 HTTP/1 事务仅记录有限字段，TLS 只观察握手元数据。过期记录不能被迟到的响应恢复。公开构建的 `rsFeature` 为 `false`，不提供 HTTPS 解密、正文改写或 Surge 的请求和响应脚本。 |
| [平台差异](https://manual.nssurge.com/getting-started/platform-differences.html)与[网络环境](https://manual.nssurge.com/features/subnet-settings.html) | Android 通过 VPN 服务接管流量，桌面支持系统代理和 [TUN](https://wiki.metacubex.one/en/config/inbound/tun/)。可按可用权限读取 Wi-Fi 名称并应用按需设置。 | 在目标系统实测授权、切换网络与停止后的恢复。当前发布目标为 Android、Windows、macOS 和 Linux，不含 iOS、tvOS，也未实现 Surge 网关和 DHCP 管理。 |

### 流量口径

排行在打开或手动刷新时，从当前连接日志按开始时间取最近最多 2,000 条符合筛选条件的连接。每个连接 ID 只计一次，使用采样时已经累计的上传和下载字节。分组内的连接沿用这份快照，打开实时详情后计数可能继续增长。

主机缺失时采用目标 IP。策略优先使用命中规则指定的目标，缺失时依次使用指定代理和代理链最外层名称。各维度都保留未知值。已经从日志移除的历史连接不计入新快照。按设备、网卡或日历时段统计需要额外采集与存储，不能从这个排行推算。

## 回归验证

完成[项目依赖与工具链准备](.agents/commands.md)后，在仓库根目录运行以下检查。第一组覆盖导入、配置更新与排行交互，第二组覆盖路由预览、DNS 关联和被动观察的保留边界。

```sh
flutter test test/common/surge_profile_test.dart test/common/mitm_module_test.dart \
  test/providers/custom_import_test.dart \
  test/providers/profile_update_test.dart test/models/profile_save_test.dart \
  test/features/traffic_ranking_test.dart test/views/traffic_ranking_test.dart \
  test/views/requests_test.dart
bash tool/apply_core_patches.sh
make core-test
```
