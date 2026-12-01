-- 0001 基线：自 db_ddl.rs 收敛式常量数组一次性平移（2026-12-01）。
-- 生成方式：按 DDL_STATEMENTS + COMMENT_STATEMENTS 的原执行顺序逐条展开，
-- 语义与旧「首连全量重放」完全一致（全部语句幂等：IF NOT EXISTS / OR REPLACE /
-- DROP IF EXISTS / COMMENT ON），已部署旧库首次 run() 时安全收敛并落版本记录。
-- 此后本文件不可再修改（sqlx 以 checksum 校验已应用迁移），演进一律新增 0002+ 文件。
-- 历史演化脉络见 git 历史（原 db_ddl.rs 头注）与 plan/ 决策记录。

-- 1. 主表 + 索引
-- [1]
CREATE TABLE IF NOT EXISTS plans (
            id         UUID PRIMARY KEY,
            title      TEXT NOT NULL,
            goal       TEXT NOT NULL,
            overview   TEXT NOT NULL DEFAULT '',
            level      TEXT NOT NULL DEFAULT '',
            weeks      INT  NOT NULL DEFAULT 0,
            plan_json  JSONB NOT NULL,
            favorite   BOOLEAN NOT NULL DEFAULT FALSE,
            created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
            updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
        );

-- [2]
CREATE INDEX IF NOT EXISTS idx_plans_created_at ON plans (created_at DESC);

-- 2. 章节化演化（任务 9）
-- [3]
ALTER TABLE plans ALTER COLUMN plan_json DROP NOT NULL;

-- [4]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'complete';

-- [5]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS estimated_total_hours INT NOT NULL DEFAULT 0;

-- 3. 五张子表（phases/chapters 建表先于 status/content_md 演进列）
-- [6]
CREATE TABLE IF NOT EXISTS phases (
          id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          idx INT NOT NULL, name TEXT NOT NULL, week_range TEXT NOT NULL DEFAULT '',
          objectives JSONB NOT NULL DEFAULT '[]', practice JSONB NOT NULL DEFAULT '[]',
          assignments JSONB NOT NULL DEFAULT '[]',
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE (plan_id, idx)
        );

-- [7]
CREATE TABLE IF NOT EXISTS projects (
          id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
          phase_id UUID NOT NULL UNIQUE REFERENCES phases(id) ON DELETE CASCADE,
          name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', background TEXT NOT NULL DEFAULT '',
          steps JSONB NOT NULL DEFAULT '[]', acceptance_criteria JSONB NOT NULL DEFAULT '[]',
          estimated_hours INT NOT NULL DEFAULT 0,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
        );

-- [8]
CREATE TABLE IF NOT EXISTS chapters (
          id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
          phase_id UUID NOT NULL REFERENCES phases(id) ON DELETE CASCADE,
          idx INT NOT NULL, title TEXT NOT NULL, summary TEXT NOT NULL DEFAULT '',
          kind TEXT NOT NULL DEFAULT 'concept',
          key_terms JSONB NOT NULL DEFAULT '[]'::jsonb,
          visualizations JSONB NOT NULL DEFAULT '[]'::jsonb,
          exercises JSONB NOT NULL DEFAULT '[]'::jsonb,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE (phase_id, idx)
        );

-- [9]
CREATE TABLE IF NOT EXISTS resources (
          id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          idx INT NOT NULL, title TEXT NOT NULL, type TEXT NOT NULL DEFAULT 'docs', note TEXT NOT NULL DEFAULT '',
          url TEXT NOT NULL DEFAULT '', verification TEXT NOT NULL DEFAULT 'unverified',
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
        );

-- 4. 任务 13 演进：两级状态机 + 生成上下文列
-- [10]
ALTER TABLE phases ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'pending';

-- [11]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'pending';

-- [12]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS weekly_hours INT NOT NULL DEFAULT 0;

-- [13]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS interests JSONB NOT NULL DEFAULT '[]';

-- [14]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS background TEXT NOT NULL DEFAULT '';

-- 4.4 重生成上下文：完整大纲列（只依赖 plans 表）
-- [15]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS outline_json JSONB;

-- 4.6 生成过程输入留档表（外键依赖 plans，故排在 plans 建表之后）
-- [16]
CREATE TABLE IF NOT EXISTS generation_artifacts (
            plan_id     UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
            phase_idx   INT  NOT NULL,
            chapter_idx INT  NOT NULL DEFAULT -1,
            kind        TEXT NOT NULL,
            payload     JSONB NOT NULL DEFAULT '{}'::jsonb,
            created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
            PRIMARY KEY (plan_id, phase_idx, chapter_idx, kind)
        );

-- 4.5 学习日程演进：每周学习日列 + 学习状态/开始日期列 + 学习日程表
--    （均只依赖 plans 表；旧打卡表 study_day_marks 在第 5 段退役）
-- [17]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS study_days JSONB NOT NULL DEFAULT '[1,2,3,4,5,6,7]';

-- [18]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS learning_started_at DATE;

-- [19]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS learning_status TEXT NOT NULL DEFAULT 'not_started';

-- [20]
CREATE TABLE IF NOT EXISTS study_schedule (
          id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          date DATE NOT NULL,
          phase_idx INT NOT NULL,
          chapter_idx INT NOT NULL,
          chapter_title TEXT NOT NULL DEFAULT '',
          phase_name TEXT NOT NULL DEFAULT '',
          done BOOLEAN NOT NULL DEFAULT FALSE,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          UNIQUE (plan_id, date, phase_idx, chapter_idx)
        );

-- [21]
CREATE INDEX IF NOT EXISTS idx_study_schedule_date ON study_schedule (date);

-- 4.7 计划分组：表要早于 plans.group_id 外键列
-- [22]
CREATE TABLE IF NOT EXISTS plan_groups (
            id         UUID PRIMARY KEY,
            name       TEXT NOT NULL,
            sort_order INT  NOT NULL DEFAULT 0,
            created_at TIMESTAMPTZ NOT NULL DEFAULT now()
        );

-- [23]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS group_id UUID REFERENCES plan_groups(id) ON DELETE SET NULL;

-- [24]
CREATE INDEX IF NOT EXISTS idx_plan_groups_sort ON plan_groups (sort_order, created_at);

-- [25]
CREATE INDEX IF NOT EXISTS idx_generation_artifacts_created ON generation_artifacts (created_at);

-- 4.8 研读页数据三表（2026-11）：聊天 / 标注 / 笔记，均只依赖 plans 表
-- [26]
CREATE TABLE IF NOT EXISTS chapter_chats (
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          phase_idx INT NOT NULL,
          chapter_idx INT NOT NULL,
          seq INT NOT NULL,
          role TEXT NOT NULL,
          content TEXT NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          PRIMARY KEY (plan_id, phase_idx, chapter_idx, seq)
        );

-- [27]
CREATE TABLE IF NOT EXISTS chapter_annotations (
          id TEXT NOT NULL,
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          phase_idx INT NOT NULL,
          chapter_idx INT NOT NULL,
          quote TEXT NOT NULL,
          comment TEXT NOT NULL DEFAULT '',
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          PRIMARY KEY (plan_id, phase_idx, chapter_idx, id)
        );

-- 标注位置锚点三列：依赖 chapter_annotations 表先行建表
-- [28]
ALTER TABLE chapter_annotations
          ADD COLUMN IF NOT EXISTS anchor_block INT,
          ADD COLUMN IF NOT EXISTS anchor_start INT,
          ADD COLUMN IF NOT EXISTS anchor_length INT;

-- [29]
CREATE TABLE IF NOT EXISTS chapter_notes (
          plan_id UUID NOT NULL REFERENCES plans(id) ON DELETE CASCADE,
          phase_idx INT NOT NULL,
          chapter_idx INT NOT NULL,
          content_md TEXT NOT NULL DEFAULT '',
          created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
          PRIMARY KEY (plan_id, phase_idx, chapter_idx)
        );

-- 5. 任务 18 演进：chapters 正文列 + 退役子表 DROP（统一收尾，
--    历史 DB 与全新 DB 都收敛到同一终态）
-- [30]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS content_md TEXT NOT NULL DEFAULT '';

-- [31]
ALTER TABLE resources ADD COLUMN IF NOT EXISTS url TEXT NOT NULL DEFAULT '';

-- [32]
ALTER TABLE resources ADD COLUMN IF NOT EXISTS verification TEXT NOT NULL DEFAULT 'unverified';

-- [33]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'concept';

-- [34]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS key_terms JSONB NOT NULL DEFAULT '[]'::jsonb;

-- [35]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS visualizations JSONB NOT NULL DEFAULT '[]'::jsonb;

-- [36]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS exercises JSONB NOT NULL DEFAULT '[]'::jsonb;

-- 5.1 研读改版演进列（2026-11）：chapters 周与学时（可空，旧行保持 NULL）
-- [37]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS week INT;

-- [38]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS estimated_hours INT;

-- [39]
DROP TABLE IF EXISTS concepts;

-- [40]
DROP TABLE IF EXISTS knowledge_points;

-- [41]
DROP TABLE IF EXISTS diagrams;

-- [42]
DROP TABLE IF EXISTS deep_dives;

-- [43]
DROP TABLE IF EXISTS study_day_marks;

-- 6. 时间戳规范补列（子表 CREATE 已含列，此处为已部署旧库幂等补齐；
--    必须在对应建表之后；旧行取迁移时刻兑底，此后由触发器接管）
-- [44]
ALTER TABLE phases ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [45]
ALTER TABLE phases ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [46]
ALTER TABLE projects ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [47]
ALTER TABLE projects ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [48]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [49]
ALTER TABLE chapters ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [50]
ALTER TABLE resources ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [51]
ALTER TABLE resources ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [52]
ALTER TABLE study_schedule ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- [53]
ALTER TABLE study_schedule ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- 6.5 学习打卡计数冗余列（打卡页列表直读，免 COUNT 子查询；应用层在
--     开始学习/重排/打卡事务内增量维护；存量数据不回填，保持 0）
-- [54]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS study_total INT NOT NULL DEFAULT 0;

-- [55]
ALTER TABLE plans ADD COLUMN IF NOT EXISTS study_done INT NOT NULL DEFAULT 0;

-- 7. updated_at 自动维护触发器（必须在补列之后：updated_at 列得先存在；
--    CREATE OR REPLACE 重放/并发安全（PG14+），显式 SET updated_at 与触发器同值共存无害）
-- [56]
CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
         BEGIN
           NEW.updated_at := now();
           RETURN NEW;
         END;
         $$ LANGUAGE plpgsql;

-- [57]
CREATE OR REPLACE TRIGGER trg_plans_set_updated_at BEFORE UPDATE ON plans FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [58]
CREATE OR REPLACE TRIGGER trg_phases_set_updated_at BEFORE UPDATE ON phases FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [59]
CREATE OR REPLACE TRIGGER trg_projects_set_updated_at BEFORE UPDATE ON projects FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [60]
CREATE OR REPLACE TRIGGER trg_chapters_set_updated_at BEFORE UPDATE ON chapters FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [61]
CREATE OR REPLACE TRIGGER trg_resources_set_updated_at BEFORE UPDATE ON resources FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [62]
CREATE OR REPLACE TRIGGER trg_study_schedule_set_updated_at BEFORE UPDATE ON study_schedule FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- 7.1 研读页三表触发器（2026-11）：表在第 4.8 段创建，列随建表自带
-- [63]
CREATE OR REPLACE TRIGGER trg_chapter_chats_set_updated_at BEFORE UPDATE ON chapter_chats FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [64]
CREATE OR REPLACE TRIGGER trg_chapter_annotations_set_updated_at BEFORE UPDATE ON chapter_annotations FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [65]
CREATE OR REPLACE TRIGGER trg_chapter_notes_set_updated_at BEFORE UPDATE ON chapter_notes FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ---- plans ----
-- [66]
COMMENT ON TABLE plans IS '学习计划主表：学习路线规划的云端唯一真源';

-- [67]
COMMENT ON COLUMN plans.id IS '计划主键（UUID）';

-- [68]
COMMENT ON COLUMN plans.title IS '计划标题';

-- [69]
COMMENT ON COLUMN plans.goal IS '学习目标';

-- [70]
COMMENT ON COLUMN plans.overview IS '计划概述';

-- [71]
COMMENT ON COLUMN plans.level IS '当前水平';

-- [72]
COMMENT ON COLUMN plans.weeks IS '计划周数';

-- [73]
COMMENT ON COLUMN plans.plan_json IS '旧版整计划 JSON（只读兼容；规范化后新行不再写入）';

-- [74]
COMMENT ON COLUMN plans.favorite IS '收藏标记';

-- [75]
COMMENT ON COLUMN plans.created_at IS '创建时间';

-- [76]
COMMENT ON COLUMN plans.updated_at IS '修改时间（触发器自动维护）';

-- [77]
COMMENT ON COLUMN plans.status IS '行级生成状态：generating | complete | failed';

-- [78]
COMMENT ON COLUMN plans.estimated_total_hours IS '预计总学时（小时）';

-- [79]
COMMENT ON COLUMN plans.weekly_hours IS '每周可用学习小时（重生成时重建请求上下文用）';

-- [80]
COMMENT ON COLUMN plans.interests IS '偏好方向（JSONB 字符串数组）';

-- [81]
COMMENT ON COLUMN plans.background IS '已有基础描述';

-- [82]
COMMENT ON COLUMN plans.study_days IS '每周学习日（JSONB 数字数组，1=周一..7=周日）';

-- [83]
COMMENT ON COLUMN plans.learning_started_at IS '开始学习日期（null = 未开始；开始学习接口写入）';

-- [84]
COMMENT ON COLUMN plans.learning_status IS '学习状态三分类：not_started | active | completed（学习中全章生成完成自动流转）';

-- [85]
COMMENT ON COLUMN plans.study_total IS '学习打卡日程总数（冗余计数：应用层在开始学习/重排事务内增量维护，列表直读免统计；存量数据不回填）';

-- [86]
COMMENT ON COLUMN plans.study_done IS '已打卡章数（冗余计数：应用层在打卡/取消打卡事务内增量维护）';

-- ---- phases ----
-- [87]
COMMENT ON TABLE phases IS '学习阶段表：计划的分阶段骨架，随所属计划级联删除';

-- [88]
COMMENT ON COLUMN phases.id IS '阶段主键（UUID）';

-- [89]
COMMENT ON COLUMN phases.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [90]
COMMENT ON COLUMN phases.idx IS '阶段序号（计划内唯一）';

-- [91]
COMMENT ON COLUMN phases.name IS '阶段名称';

-- [92]
COMMENT ON COLUMN phases.week_range IS '周范围展示文本';

-- [93]
COMMENT ON COLUMN phases.objectives IS '阶段目标（JSONB 字符串数组）';

-- [94]
COMMENT ON COLUMN phases.practice IS '实操要点（JSONB 字符串数组）';

-- [95]
COMMENT ON COLUMN phases.assignments IS '作业清单（JSONB 字符串数组）';

-- [96]
COMMENT ON COLUMN phases.status IS '阶段状态：pending（骨架已入库）| complete | failed';

-- [97]
COMMENT ON COLUMN phases.created_at IS '创建时间';

-- [98]
COMMENT ON COLUMN phases.updated_at IS '修改时间（触发器自动维护）';

-- ---- projects ----
-- [99]
COMMENT ON TABLE projects IS '阶段收尾项目表：每阶段至多一行，随所属阶段级联删除';

-- [100]
COMMENT ON COLUMN projects.id IS '项目主键（UUID）';

-- [101]
COMMENT ON COLUMN projects.phase_id IS '所属阶段 id（唯一，ON DELETE CASCADE）';

-- [102]
COMMENT ON COLUMN projects.name IS '项目名称';

-- [103]
COMMENT ON COLUMN projects.description IS '项目描述';

-- [104]
COMMENT ON COLUMN projects.background IS '项目背景与动机';

-- [105]
COMMENT ON COLUMN projects.steps IS '建议实施步骤（JSONB 字符串数组）';

-- [106]
COMMENT ON COLUMN projects.acceptance_criteria IS '验收标准（JSONB 字符串数组）';

-- [107]
COMMENT ON COLUMN projects.estimated_hours IS '预计投入学时（小时）';

-- [108]
COMMENT ON COLUMN projects.created_at IS '创建时间';

-- [109]
COMMENT ON COLUMN projects.updated_at IS '修改时间（触发器自动维护）';

-- ---- chapters ----
-- [110]
COMMENT ON TABLE chapters IS '学习章节表：阶段下的章节化内容，随所属阶段级联删除';

-- [111]
COMMENT ON COLUMN chapters.id IS '章节主键（UUID）';

-- [112]
COMMENT ON COLUMN chapters.phase_id IS '所属阶段 id（ON DELETE CASCADE）';

-- [113]
COMMENT ON COLUMN chapters.idx IS '章节序号（阶段内唯一）';

-- [114]
COMMENT ON COLUMN chapters.title IS '章节标题';

-- [115]
COMMENT ON COLUMN chapters.summary IS '章节摘要';

-- [116]
COMMENT ON COLUMN chapters.status IS '章节状态：pending | complete | failed';

-- [117]
COMMENT ON COLUMN chapters.content_md IS '章节正文 markdown 全文（空串 = 正文尚未生成）';

-- [118]
COMMENT ON COLUMN chapters.kind IS '章型：concept | practice | project | review';

-- [119]
COMMENT ON COLUMN chapters.key_terms IS '本章核心术语数组（JSONB），用于汇总全计划术语表';

-- [120]
COMMENT ON COLUMN chapters.created_at IS '创建时间';

-- [121]
COMMENT ON COLUMN chapters.updated_at IS '修改时间（触发器自动维护）';

-- [122]
COMMENT ON COLUMN chapters.week IS '本章所在周（1..weeks，大纲分配；null = 旧数据/未分配）';

-- [123]
COMMENT ON COLUMN chapters.estimated_hours IS '本章预计投入学时（大纲分配；null = 旧数据/未分配）';

-- ---- resources ----
-- [124]
COMMENT ON TABLE resources IS '推荐学习资源表：计划级资源清单，随所属计划级联删除';

-- [125]
COMMENT ON COLUMN resources.id IS '资源主键（UUID）';

-- [126]
COMMENT ON COLUMN resources.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [127]
COMMENT ON COLUMN resources.idx IS '资源序号';

-- [128]
COMMENT ON COLUMN resources.title IS '资源名称';

-- [129]
COMMENT ON COLUMN resources.type IS '资源类型（如 docs | video | book | interactive）';

-- [130]
COMMENT ON COLUMN resources.note IS '备注说明';

-- [131]
COMMENT ON COLUMN resources.url IS '资源真实地址（空串 = 模型未给出）';

-- [132]
COMMENT ON COLUMN resources.verification IS '可达性：reachable | unverified';

-- [133]
COMMENT ON COLUMN resources.created_at IS '创建时间';

-- [134]
COMMENT ON COLUMN resources.updated_at IS '修改时间（触发器自动维护）';

-- ---- study_schedule ----
-- [135]
COMMENT ON TABLE study_schedule IS '学习日程表：开始学习后按每周学习日落定的逐章安排（date=哪天学，done=该行是否打卡），随所属计划级联删除';

-- [136]
COMMENT ON COLUMN study_schedule.id IS '日程行主键（UUID）';

-- [137]
COMMENT ON COLUMN study_schedule.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [138]
COMMENT ON COLUMN study_schedule.date IS '学习日期（哪天学）';

-- [139]
COMMENT ON COLUMN study_schedule.phase_idx IS '阶段序号（plans 内定位阶段）';

-- [140]
COMMENT ON COLUMN study_schedule.chapter_idx IS '章节序号（阶段内定位章节）';

-- [141]
COMMENT ON COLUMN study_schedule.chapter_title IS '章节标题（冗余展示名，重排时刷新）';

-- [142]
COMMENT ON COLUMN study_schedule.phase_name IS '阶段名称（冗余展示名，重排时刷新）';

-- [143]
COMMENT ON COLUMN study_schedule.done IS '该行是否打卡（每章独立勾选；仅允许 date≤今天）';

-- [144]
COMMENT ON COLUMN study_schedule.created_at IS '创建时间';

-- [145]
COMMENT ON COLUMN study_schedule.updated_at IS '修改时间（触发器自动维护）';

-- ---- chapter_chats / chapter_annotations / chapter_notes（研读页，随计划级联删除）----
-- [146]
COMMENT ON TABLE chapter_chats IS '章节聊天记录表：研读页按章对话的有序消息（seq 为章内序号），随所属计划级联删除';

-- [147]
COMMENT ON COLUMN chapter_chats.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [148]
COMMENT ON COLUMN chapter_chats.phase_idx IS '阶段序号（plans 内定位阶段）';

-- [149]
COMMENT ON COLUMN chapter_chats.chapter_idx IS '章节序号（阶段内定位章节）';

-- [150]
COMMENT ON COLUMN chapter_chats.seq IS '章内消息序号（追加写入，读回按升序还原对话）';

-- [151]
COMMENT ON COLUMN chapter_chats.role IS '发言方：user | assistant';

-- [152]
COMMENT ON COLUMN chapter_chats.content IS '消息文本';

-- [153]
COMMENT ON COLUMN chapter_chats.created_at IS '创建时间';

-- [154]
COMMENT ON COLUMN chapter_chats.updated_at IS '修改时间（触发器自动维护）';

-- [155]
COMMENT ON TABLE chapter_annotations IS '章节选区标注表：研读页的划线与批注（一章多条，id 由前端生成），随所属计划级联删除';

-- [156]
COMMENT ON COLUMN chapter_annotations.id IS '标注 id（前端生成的 uuid 文本；保存即 upsert）';

-- [157]
COMMENT ON COLUMN chapter_annotations.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [158]
COMMENT ON COLUMN chapter_annotations.phase_idx IS '阶段序号（plans 内定位阶段）';

-- [159]
COMMENT ON COLUMN chapter_annotations.chapter_idx IS '章节序号（阶段内定位章节）';

-- [160]
COMMENT ON COLUMN chapter_annotations.quote IS '选中的原文片段（展示用，固定长度截取）';

-- [161]
COMMENT ON COLUMN chapter_annotations.comment IS '标注批注（空串 = 纯划线标注）';

-- [162]
COMMENT ON COLUMN chapter_annotations.created_at IS '创建时间';

-- [163]
COMMENT ON COLUMN chapter_annotations.updated_at IS '修改时间（触发器自动维护）';

-- [164]
COMMENT ON COLUMN chapter_annotations.anchor_block IS '位置锚点：正文块索引（渲染后块元素文档序，可空）';

-- [165]
COMMENT ON COLUMN chapter_annotations.anchor_start IS '位置锚点：块内去空白字符起点偏移（可空）';

-- [166]
COMMENT ON COLUMN chapter_annotations.anchor_length IS '位置锚点：去空白字符长度（可空）';

-- [167]
COMMENT ON TABLE chapter_notes IS '章节笔记表：研读页的章节级 markdown 笔记（一章至多一行，保存即 upsert），随所属计划级联删除';

-- [168]
COMMENT ON COLUMN chapter_notes.plan_id IS '所属计划 id（ON DELETE CASCADE）';

-- [169]
COMMENT ON COLUMN chapter_notes.phase_idx IS '阶段序号（plans 内定位阶段）';

-- [170]
COMMENT ON COLUMN chapter_notes.chapter_idx IS '章节序号（阶段内定位章节）';

-- [171]
COMMENT ON COLUMN chapter_notes.content_md IS '笔记 markdown 内容（空串 = 清空笔记）';

-- [172]
COMMENT ON COLUMN chapter_notes.created_at IS '创建时间';

-- [173]
COMMENT ON COLUMN chapter_notes.updated_at IS '修改时间（触发器自动维护）';

