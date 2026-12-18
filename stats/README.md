# StubGuard 公开统计

本目录只放服务端聚合后的脱敏数据，不含原始记录、设备 ID、包名或路径。

- stats/overview.json：总体概览（设备数、记录数、最近上报时间、最小样本门槛）
- stats/models/<机型>/<YYYY-MM>.json：按机型 + 月份的聚合（设备数、记录数、Android 版本分布、平均候选目录数）

低于 PUBLISH_MIN_DEVICES（默认 10 台）的桶不会生成文件。原始数据在私有仓 stubguard-private。
