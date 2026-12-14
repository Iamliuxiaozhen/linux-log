# linux-log

自动化采集并统计 Linux 内核（`torvalds/linux`）每日 `git log` 提交记录的仓库。

## 功能特性

- **每日增量采集**：通过 GitHub Actions（`.github/workflows/daily-linux-log.yml`）每天定时（UTC `00:00`）签出 Linux 内核仓库（`--bare --filter=blob:none --single-branch --no-tags`）。首次运行导出全量基线至 `log/base/` 并记录 `log/.last_commit`，后续每日仅增量导出新提交。
- **自动切片归档**：使用 `split -C 100MB` 按行边界将日志切分为不超过 `100MB` 的分片文件，提交至 `log/YYYY-MM-DD/log.part.*`（避免每天重复提交 1.2 GB 全量日志导致仓库膨胀）。
- **`grep` 自动统计**：基于 `grep` + `gawk` 汇总扫描 `log/base/` 与所有 `log/YYYY-MM-DD/` 分片，自动统计以下三个时间窗口的数据并生成 `stats/YYYY-MM-DD.md`：
  - 当天（24 小时内）
  - 近一月（30 天内）
  - 近一年（365 天内）
  每个窗口均包含：
  1. 提交最多的开发者（Top 10）
  2. 提交最多的公司/域名（按邮箱域名划分，Top 10）
  3. 使用人数最多的邮箱域名（按独立邮箱数统计，Top 10）

## 目录结构

```text
.
├── .github/workflows/daily-linux-log.yml  # 每日定时采集与统计工作流
├── scripts/
│   ├── collect_log.sh                     # 拉取 Linux 内核日志并切片
│   └── analyze_log.sh                     # 基于 grep 的提交统计脚本
├── tests/
│   └── test_scripts.sh                    # 本地冒烟测试
├── log/
│   ├── .last_commit                       # 记录上次采集的最新 commit SHA
│   ├── base/                              # 历史全量基线切片（<=100MB/片）
│   └── YYYY-MM-DD/                        # 每日增量日志切片（<=100MB/片）
└── stats/YYYY-MM-DD.md                    # 按日期归档的统计报告
```

## 本地使用

```bash
# 1. 采集并切片（可传入本地已有的 linux 仓库路径作为第二个参数）
./scripts/collect_log.sh 2026-12-14 /path/to/linux.git

# 2. 基于 grep 生成统计报告
./scripts/analyze_log.sh 2026-12-14

# 3. 运行冒烟测试
./tests/test_scripts.sh
```
