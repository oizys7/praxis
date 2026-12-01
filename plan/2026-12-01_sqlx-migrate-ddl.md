# 数据库 DDL 迁移化：收敛式常量数组 → sqlx migrate

> 2026-12-01；用户发起（"db_ddl.rs 管理 SQL 结构的形式是不是不太好？"）并批准「迁移 sqlx migrate」方案。

## 背景

原 `src-tauri/src/db_ddl.rs`（750 行，44 个语句常量 + 两个有序数组，约 173 条）以
**收敛式幂等重放**管理 schema：每次首连全量重放 `IF NOT EXISTS / CREATE OR REPLACE /
DROP IF EXISTS`，无版本记录。两个结构性弱点：

1. **只能表达加法**：无法做改列类型、重命名/拆合列、数据回填等不可幂等变更；
   任务 18 退役四张内容子表是靠「用户裁定放弃旧数据兼容」才用 DROP 收场的。
2. **工程体验**：SQL 藏在 Rust 字符串里无高亮/无法 review；执行顺序靠人肉编号
   注释维护；首连延迟随语句数线性增长。

## 决策

采用 **sqlx migrate**（`sqlx::migrate!()`，sqlx 0.8 已有 `migrate` feature，零新依赖）：

- `src-tauri/migrations/0001_baseline.sql`：由原 `DDL_STATEMENTS + COMMENT_STATEMENTS`
  按原执行序逐条展开平移（脚本辅助 + 逐条语义断言），**全部语句保持幂等**，
  已部署旧库首跑安全收敛并落 `_sqlx_migrations` 版本记录——不需要手写基线打标逻辑。
- 此后演进一律新增 `0002+` 文件：只跑增量、断点续跑、可写不可幂等变更；
  已应用文件受 checksum 校验不可再改。
- `db::ensure_schema` 改为 `MIGRATOR.run(pool)`（保留函数签名与 POOL 锁串行化；
  Migrator 自带 advisory lock 双保险）；`db_ddl.rs` 整体退役（含其顺序测试——
  顺序正确性改由「迁移文件即执行序」承载）。

## 语义变化与测试适配

「重放收敛」不再存在：迁移只跑一次。`test_ensure_schema_converges_child_tables_dropped`
改为清空 `_sqlx_migrations` 模拟旧库（有旧表、无版本记录）后重跑迁移，
精确对应真实旧库升级路径。

## 验证

- `cargo check / clippy / test`：98/98（原 101 − db_ddl 顺序测试 3）。
- `cargo test -- --ignored`（真库）：34 通过；3 个失败均为基线既有红
  （`manual_seal_password` 缺 config 密码、`test_plan_outline_roundtrip` 的
  research_snippets 往返语义、`test_sweep_stale_generating_only_touches_generating`），
  与本次改造无关（stash 后在基线 HEAD 复跑确认同样失败，留待后续单独处理）。
- `npm run check` 三端全绿。

## 遗留

- 基线 3 个既有红测试待另开任务修复。
- 首连 DDL 日志从「逐条执行」变为迁移粒度（MigrateError 归一 Db 错误）。
