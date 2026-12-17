# StubGuard

KernelSU 模块：清理**被隐藏应用**在 `Android/data`、`Android/media`、`Android/obb` 下遗留的空 stub 目录。

解决的问题：隐藏类工具把包从 PackageManager 藏掉，但系统（MediaProvider / vold）仍会给这些已安装的包生成空目录。
检测类 App（如 Duck Detector）把「目录存在 + PM 里查不到」判定为 *HMA-style concealment*。
本模块只负责让这些空目录不长期留存——**不隐藏、不伪装、不碰 keybox、不改 mount/SELinux**。

## 安全边界（默认保守）

- 出厂 `mode=observe`：只记录、只计时，不删除。
- 默认 `auto_after_min=1440`：候选集合稳定满 24 小时才自动升 `armed`。
- 可改：30 / 60 / 720 / 1440 分钟；也可 `mode=manual` 只监测、只允许手动清理。
- 删除需要同时满足：路径在三个容器内 / 包命中隐藏清单 / 不在 `exclude.txt` / 目录 `ls -A` 为 0 / 删除前二次确认为空。
- **绝不删除有内容的目录**；有内容一律跳过。

## 规则来源

- `rules/extra.txt`：额外纳入守护的包（月虹清单之外）。
- `rules/exclude.txt`：永不清理的包。
- `rules/maintainers.txt`：维护者设备指纹，命中即自动开启脱敏摘要与上传开关。
- 运行时还会只读合并：月虹 `/data/adb/YH/YH_YC/pkg/QT_packages.txt`、HMA-OSS `config.json` 的包名（`hma_scope=1`）。

## 日志（全本地，JSONL）

- `/data/adb/stubguard/log/<YYYY-MM-DD>.jsonl`：每轮 `ts / mode / cand / del / hash / stable_s`。
- `/data/adb/stubguard/log/cand-last.txt`：最近一轮候选。
- `/data/adb/stubguard/log/deleted-<YYYYMMDD>.log`：实际删除记录。
- `/data/adb/stubguard/summary.json`：**脱敏摘要**（设备指纹哈希、模式、计数、包名；不含序列号、账户、IMEI）。

## 摘要上报（单一开关，默认本地）

只保留一个 `sync_mode`，UI 里是三个互斥选项：

| 值 | 行为 | 需要 GitHub 账号 |
|---|---|---|
| `local`（默认） | 摘要只写 `/data/adb/stubguard/summary.json`，不外发 | 否 |
| `export` | 生成本地上报包 `/data/adb/stubguard/export/*.json`，同时复制一份到 `/sdcard/Download`，由用户自己分享 | 否 |
| `push` | 每天最多自动推送一条到维护者仓库 `summaries/<device_fp>/<date>.json` | 需要 |

`push` 需要把个人访问令牌放在 `/data/adb/stubguard/token`（`600` 权限）。**没有令牌时不会静默失败**：`push` 会明确提示并降级为生成本地上报包，UI 的“上报令牌”一栏也会显示“未配置”。

维护者/作者设备（`rules/maintainers.txt` 指纹命中）在**已有令牌**时自动置为 `push`；没有令牌时不会替你改选项，避免出现“选了直推却推不出去”的假状态。

## 命令

```sh
sh /data/adb/modules/stubguard/scripts/guard.sh --once        # 跑一轮
sh /data/adb/modules/stubguard/scripts/guard.sh --status      # 状态
sh /data/adb/modules/stubguard/scripts/guard.sh --clean-now   # 手动清理
sh /data/adb/modules/stubguard/scripts/guard.sh --set-mode observe|manual|armed|off
sh /data/adb/modules/stubguard/scripts/guard.sh --set auto_after_min 30
sh /data/adb/modules/stubguard/scripts/guard.sh --set sync_mode local|export|push
sh /data/adb/modules/stubguard/scripts/sync.sh                # 按当前上报方式执行一次
```

## 目录

```
module.prop  service.sh  action.sh  uninstall.sh
scripts/guard.sh  scripts/sync.sh
rules/{extra,exclude,maintainers}.txt  rules/rules.json
webroot/index.html
```
