# StubGuard

KernelSU 模块：清理**被隐藏应用**在 `Android/data`、`Android/media`、`Android/obb` 下遗留的空 stub 目录。

解决的问题：隐藏类工具把包从 PackageManager 藏掉，但系统（MediaProvider / vold）仍会给这些已安装的包生成空目录；检测类 App（如 Duck Detector）把「目录存在 + PM 里查不到」判定为 HMA-style concealment。本模块只让这些空目录不长期留存——**不隐藏、不伪装、不碰 keybox、不改 mount/SELinux**。

## 安全边界（默认保守）

- 出厂 `mode=observe`：只记录、只计时，不删除。
- 默认 `auto_after_min=1440`：候选集合稳定满 24 小时才自动升 `armed`。
- 可改：30 / 60 / 720 / 1440 分钟；也可 `mode=manual` 只监测、只允许手动清理；`mode=off` 停用。
- 删除需同时满足：路径在三容器内 / 包命中隐藏清单 / 不在 `exclude.txt` / 目录 `ls -A` 为 0 / 删除前二次确认为空。
- **绝不删除有内容的目录**；有内容一律跳过。

## 规则来源

- `rules/extra.txt`：额外纳入守护的包（月虹清单之外）。
- `rules/exclude.txt`：永不清理的包。
- `rules/maintainers.txt`：维护者设备指纹，命中即自动开启脱敏摘要与上传开关。
- 运行时只读合并：HMA-OSS `config.json` 包名（`use_hma=1`，默认），月虹 `QT_packages.txt`（`use_yh=0`，默认关，因为它包含大量正常可见应用）。

## 日志（全本地，JSONL）

- `log/<YYYY-MM-DD>.jsonl`：每轮 `ts / mode / cand / del / hash / stable_s`。
- `log/cand-last.txt`：最近一轮候选；`log/deleted-<YYYYMMDD>.log`：实际删除记录。
- `summary.json`：脱敏摘要（设备指纹哈希、模式、计数、包名；不含序列号、账户、IMEI）。

## 摘要同步（默认关闭）

三层开关全开才推送：`upload_consent=1` + `sync_enabled=1` + `/data/adb/stubguard/token`（GitHub token，`600` 权限）。
维护者设备由 `rules/maintainers.txt` 指纹自动置 1、2；token 仍需手动放置，避免凭据随模块分发。

## 命令

```sh
sh /data/adb/modules/stubguard/scripts/guard.sh --once
sh /data/adb/modules/stubguard/scripts/guard.sh --status
sh /data/adb/modules/stubguard/scripts/guard.sh --clean-now
sh /data/adb/modules/stubguard/scripts/guard.sh --set-mode observe|manual|armed|off
sh /data/adb/modules/stubguard/scripts/guard.sh --set auto_after_min 30
```

## 目录

```
module.prop  service.sh  action.sh  uninstall.sh
scripts/guard.sh  scripts/sync.sh
rules/{extra,exclude,maintainers}.txt  rules/rules.json
webroot/index.html
```
