---
name: github-first
description: >
  GitHub-First 复用引擎。任何需要新能力、新工具、写代码、装软件、改配置、选型的任务，
  先搜 GitHub 再决定复用/改造/自研。给出可核实候选（star/license/最后推送/是否归档）。
triggers:
  - GitHub
  - 找库
  - 开源方案
  - 复用
  - 选型
  - 有没有现成的
  - 借鉴
  - 抄一个
---

# GitHub-First 复用引擎

目标：能用现成的绝不重造；省钱、省时、少踩坑。

## 1. 开工先搜（不可跳过）

```powershell
ghs "<关键词> in:name,description" -Limit 6   # 搜仓库
ghs "<关键词>" -Code                          # 搜代码
ghs "<关键词>" -Npm                           # 搜 npm
```

- 先跑 2–4 个同义关键词（中英文各一），别只搜一次就下结论。
- 结果里的 star / license / 最后推送 / ARCHIVED 标记直接用；**禁止编造** star、URL、更新时间，核实不了就写「需核实」。
- 已归档（ARCHIVED）仓库**不得作为依赖**，必须点名警示。

## 2. 三选一判定（必须落到一条）

1. **有现成** → 直接复用：写清 repo、star、license、最后推送时间。
2. **有接近的** → 改造：说明改哪几处、为什么不直接用。
3. **搜不到** → 才自研：写明「已搜 N 个关键词，无匹配」并列出搜过的词。

输出至少 1 个候选，或明确「0 个匹配」；并写「为什么不用另一个候选」。

## 3. 拿下来试（便宜优先）

```powershell
gh repo clone OWNER/REPO D:\Codex\tmp\REPO -- --depth 1
```

- 一律 clone 到 `D:\Codex\` 下，禁止落 C 盘。
- 先读 README / package.json / pyproject.toml / 入口文件，再决定是否 `pip install -e`、`npm i` 或直接拷代码。
- 许可不明或 GPL/AGPL 且要进闭源交付时，先标注风险再动手。
- 试完不用的临时 clone 留在 `D:\Codex\tmp\`，不要塞进系统目录。

## 4. 省钱口径

- 搜索只跑必要的 2–4 个查询，不重复搜；能看结构化输出就不抓整页 HTML。
- 能不能「先用仓库里现成的 Releases/二进制」就不自己编译。
- 记住：搜到 ≠ 能用，必须给出验证结果（能跑 / 缺什么 / 为什么不选）。

## 5. 与 DeepJIT 的关系

- DeepJIT 负责把本地反复出现的流程编译成 skill/flow，并由 `DeepJIT-Sync-Watch` 自动推送到 GitHub（`Lizhi-De/dsh-deepjit-skills`）。
- 本 skill 负责**反向**：需要能力时先去 GitHub 找别人的库和方案，再决定是否自研；自研成熟后可回流成 skill 进仓库。
- `gh` 已登录 `Lizhi-De`；`ghs` 在 `D:\Codex\scripts\ghs.ps1`，已加入 PATH。
