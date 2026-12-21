# AI Prototype Workflow

[English](#english) · [简体中文](#简体中文)

## English

Use this Agent Skill to design, restore, and review UI prototypes with a consistent set of rules. You can start with an existing project, a local design document, or a blank directory. No private Playbook is required.

### Quick start

Copy [SKILL.md](SKILL.md), `playbook/`, and `scripts/` into `.agents/skills/ai-prototype-workflow/` in your project. Preserve the directory structure and leave out Git metadata. If your project has an `AGENTS.md`, reference the Skill there. For example, ask your agent to “Use ai-prototype-workflow to prototype an order list with filters and keyboard navigation.”

Run these commands from the target project root. The first previews the selection offline. The second loads the selected source. The third requests a UI review reference. Each command runs independently.

```sh
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --fetch
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --public web-design-guidelines --fetch
```

The helper uses Python 3.9+ and the standard library. On Windows, use `py -3` in place of `python3`. Pass `--project <directory>` to target another project or a package in a monorepo. Remote loading requires Git with SHA-1 repository and partial clone support, access to the chosen repository, and a POSIX shell or Windows PowerShell 5.1+. Only private sources require private access.

### How selection works

| Priority | Source | Selection |
| --- | --- | --- |
| 1 | Custom Playbook | A configured [lock.json](playbook/lock.json) takes precedence. Verify the branch or tag against its pinned commit. |
| 2 | Local DESIGN.md | Look for `DESIGN.md` at the project root, then `.stitch/DESIGN.md`. Read the first file found without contacting a remote. |
| 3 | Public Skill | Detect shadcn/ui from `components.json` or Ant Design from an `antd` dependency in `package.json`. If neither matches, start with UI UX Pro Max for recommendations. |

Only the unchanged template `source` (example address, example ref and 40 zeros) disables the custom source. Missing or invalid configuration, a broken local document, or a failed fetch stops dependent work. A failure never selects another source. When both component libraries are detected, select the one used by the target screen with `--public ID`.

For an offline start, leave the template untouched and create a project-root `DESIGN.md`. Plain Markdown and Markdown with YAML tokens are both supported. For example, “Use an 8 px spacing scale. Keep labels visible above inputs. Show errors next to the affected field.” The helper verifies the file location and readability. The agent interprets its content.

### Six public Skills

The [public registry](playbook/public-skills.json) contains the exact commits and entry points. Use one ID at a time. When a custom Playbook or local document applies, `--public ID --fetch` verifies that primary source first, then loads the public reference. Read `primary.entries` before the supplementary `entries`. The `supplementTo` field identifies the primary mode. If either step fails, the helper cleans up the temporary checkouts from this invocation. With no custom or local source, the selected public skill is the primary source.

| ID and upstream | When to use it | What to check |
| --- | --- | --- |
| [shadcn](https://github.com/shadcn-ui/ui/tree/main/skills/shadcn) | Compose modern Web and SaaS interfaces | Existing components, aliases, primitives, variants and semantic colors |
| [ant-design](https://github.com/ant-design/antd-skill/tree/main/skills/ant-design) | Build enterprise tables, filters and forms | Installed antd version, component API and tokens |
| [ui-ux-pro-max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill/tree/main/.claude/skills/ui-ux-pro-max) | Explore an unfamiliar product or start from scratch | Match typography, color and layout to the audience and task |
| [frontend-design](https://github.com/anthropics/skills/tree/main/skills/frontend-design) | Develop a distinct visual identity | Keep approved project tokens and interaction patterns |
| [extract-design-md](https://github.com/google-labs-code/stitch-skills/tree/main/plugins/stitch-design/skills/extract-design-md) | Derive a design document from existing code | Separate observed patterns from proposals. Write only when requested |
| [web-design-guidelines](https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines) | Review a Web prototype | Use the bundled checklist for focus, keyboard, forms and accessibility |

The agent chooses creative, extraction and review stages from the task. The helper only detects project files and resolves explicit IDs. No command installs a component library. For example, use `--public extract-design-md --fetch` to read the extraction instructions, then ask the agent to produce a local document. Review it before treating it as project guidance.

### Custom Playbook and native loaders

In your project copy of [lock.json](playbook/lock.json), set `source.fetchUrl` to your Git URL, `source.ref` to a full ref such as `refs/tags/v1.0.0`, and `source.commit` to its full lowercase 40-character commit SHA. Replace the example entry points with repository-relative paths to your own `SKILL.md` files. Use a credential helper or SSH agent. Keep credentials, query strings and fragments out of the URL. Load `always` on each run. Add `--scenario whenScaffolding` for setup or `--scenario whenRestoringReference` for restoration. Repeat the flag for multiple groups. Use `--scenario` only with a configured Playbook, including when requesting a supplement.

Without Python, follow [SKILL.md](SKILL.md) to select a source. Read local files directly. For remote sources, replace the placeholders below with literal values from the selected configuration. Use the first command on each platform for custom sources and the second for public ones. The directory is the parent of the registry entry point, such as `skills/shadcn`.

```sh
loader=.agents/skills/ai-prototype-workflow/scripts/fetch-pinned-skill.sh
sh "$loader" '<fetchUrl>' '<ref>' '<commit>'
sh "$loader" '<fetchUrl>' '@public' '<commit>' '<directory>'
```

```powershell
$loader = '.\.agents\skills\ai-prototype-workflow\scripts\fetch-pinned-skill.ps1'
& $loader -FetchUrl '<fetchUrl>' -Ref '<ref>' -Commit '<commit>'
& $loader -FetchUrl '<fetchUrl>' -Ref '@public' -Commit '<commit>' -PublicDirectory '<directory>'
```

Each native loader handles one repository. When using a supplement, verify the primary source first. The native loaders print a temporary checkout path. Confirm the detached HEAD and each entry path before reading. The Python helper checks these and returns absolute `entries` after loading. A preview alone does not fetch remote content.

### Review and handoff

- Follow system and user instructions, project rules, the human-maintained [Overlay](playbook/overlay.md), the primary source, then supporting references. Append unresolved gaps to [Suggestions](playbook/suggestions.md) for review. Proposals have no authority.
- Treat fetched content as read-only. Check references stay within the selected root. Remote scripts, CLI tools, MCP connections, installations and uploads require separate authorization. Check APIs against project dependencies. Report missing evidence.
- On failure, check access, the expected commit and the relative paths. Never switch to a moving branch or unverified cache. Record the chosen sources, versions, checks, gaps and failures. Keep the temporary directory outside the project. After use, check both `checkout` and `primary.checkout` when present. Remove only their loader-created parent directories after verifying they are under the system temporary directory. Never remove a local design document.
- For upgrades, review the upstream change, update the relevant pin and paths, then test a real load. Run `python3 -B -m unittest discover -s tests`, `sh -n scripts/fetch-pinned-skill.sh` and `git diff --check` from this repository. The tests use temporary local Git fixtures. Before distributing a public copy, verify that the lock still uses the example source, remove private project rules and suggestions, and exclude Git metadata and local caches.

---

## 简体中文

AI Prototype Workflow 用于设计、还原和评审 UI 原型。已有产品可以沿用项目规范，空白项目可以从公共 Skill 获得设计建议。使用者无需先建立私有 Playbook。

### 快速开始

将 [SKILL.md](SKILL.md)、`playbook/` 和 `scripts/` 复制到目标项目的 `.agents/skills/ai-prototype-workflow/`，保持相对路径，排除 Git 元数据。项目已有 `AGENTS.md` 时，可在其中引用本 Skill。例如，向 Agent 提出“使用 ai-prototype-workflow 设计一个支持筛选和键盘操作的订单列表原型”。

在目标项目根目录运行以下命令。第一条离线预览来源，第二条加载选中的来源，第三条请求界面评审参考。每条命令独立运行。

```sh
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --fetch
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --public web-design-guidelines --fetch
```

辅助命令使用 Python 3.9+ 标准库。Windows 可将 `python3` 换成 `py -3`。使用 `--project <目录>` 可指定其他项目或多包仓库中的子项目。远端加载需要支持 SHA-1 仓库和部分克隆的 Git、相应仓库的访问权限，以及 POSIX Shell 或 Windows PowerShell 5.1+。公共来源无需私有仓库身份。

### 来源选择

| 优先级 | 来源 | 选择方式 |
| --- | --- | --- |
| 1 | 自定义 Playbook | 已配置的 [lock.json](playbook/lock.json) 优先。校验分支或标签实际指向的提交是否匹配锁定值。 |
| 2 | 本地 DESIGN.md | 依次查找项目根目录的 `DESIGN.md` 和 `.stitch/DESIGN.md`，离线读取首个存在的文件。 |
| 3 | 公共 Skill | 通过 `components.json` 识别 shadcn/ui，通过 `package.json` 中的 `antd` 依赖识别 Ant Design。两者都未识别时先用 UI UX Pro Max 获取建议。 |

仅当 `source` 保持完整模板值（示例地址、示例 ref 和 40 个零）时跳过自定义来源。配置文件缺失、部分填写、本地文件损坏或远端加载失败时，停止依赖该来源的操作。不会自动改用其他来源。若两套组件库同时存在，按目标页面的实际用法用 `--public ID` 选择。

离线使用时，保留模板配置并在项目根目录创建 `DESIGN.md`。可使用普通 Markdown 或带 YAML Token 的 Markdown。例如，“间距采用 8 px 的倍数。输入框上方保留可见标签。错误信息紧邻对应字段。”辅助命令检查路径与可读性，Agent 负责理解设计规范。

### 六个公共 Skill

[公共清单](playbook/public-skills.json) 记录固定提交和入口。每次选择一个 ID。已有自定义或本地规范时，`--public ID --fetch` 先校验主来源，再加载公共参考。请先读 `primary.entries`，再读补充参考的 `entries`。`supplementTo` 标明主来源类型。任一步失败时，辅助命令都会清理本次创建的临时 checkout。没有自定义或本地规范时，所选公共 Skill 即为主来源。

| ID 与上游 | 适用场景 | 使用重点 |
| --- | --- | --- |
| [shadcn](https://github.com/shadcn-ui/ui/tree/main/skills/shadcn) | 现代 Web、SaaS 界面 | 复用现有组件，核对别名、基础库、变体和语义颜色 |
| [ant-design](https://github.com/ant-design/antd-skill/tree/main/skills/ant-design) | 企业后台、复杂表格、筛选和表单 | 核对已安装的 antd 版本、组件 API 和 Token |
| [ui-ux-pro-max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill/tree/main/.claude/skills/ui-ux-pro-max) | 空白项目或设计方向待定 | 根据受众和任务推荐字体、配色与布局 |
| [frontend-design](https://github.com/anthropics/skills/tree/main/skills/frontend-design) | 品牌表达和视觉创意 | 保留项目已批准的 Token 和交互方式 |
| [extract-design-md](https://github.com/google-labs-code/stitch-skills/tree/main/plugins/stitch-design/skills/extract-design-md) | 从现有代码提取规范 | 区分已有做法和推断，仅按请求写入文档 |
| [web-design-guidelines](https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines) | Web 原型验收 | 按随附清单检查焦点、键盘、表单与可访问性 |

Agent 根据用户任务选择创意、规范提取和评审阶段。辅助命令负责识别项目文件和解析指定的 ID，不会自动安装组件库。例如，用 `--public extract-design-md --fetch` 加载提取指南，再让 Agent 生成本地文档。采用前应先审阅生成的规则。

### 自定义 Playbook 与原生加载器

在项目自己的 [lock.json](playbook/lock.json) 中填写 Git 地址 `source.fetchUrl`、完整引用 `source.ref`（如 `refs/tags/v1.0.0`）及对应的 40 位小写提交号 `source.commit`。将示例入口改为相对于 Playbook 仓库根目录的实际 `SKILL.md` 路径。使用凭据管理器或 SSH Agent，地址中不得包含凭据、查询参数或片段。每次读取 `always`，新建项目时加 `--scenario whenScaffolding`，还原界面时加 `--scenario whenRestoringReference`，多个场景可重复指定。`--scenario` 仅适用于已配置的自定义 Playbook，加载补充参考时也可指定。

没有 Python 时，可依照 [SKILL.md](SKILL.md) 手动选择来源。本地文件直接读取。远端使用以下原生命令，将占位符换成所选配置中的实际值。每个平台的第一条加载命令用于自定义来源，第二条用于公共来源。`<directory>` 是公共入口的父目录，例如 `skills/shadcn`。

```sh
loader=.agents/skills/ai-prototype-workflow/scripts/fetch-pinned-skill.sh
sh "$loader" '<fetchUrl>' '<ref>' '<commit>'
sh "$loader" '<fetchUrl>' '@public' '<commit>' '<directory>'
```

```powershell
$loader = '.\.agents\skills\ai-prototype-workflow\scripts\fetch-pinned-skill.ps1'
& $loader -FetchUrl '<fetchUrl>' -Ref '<ref>' -Commit '<commit>'
& $loader -FetchUrl '<fetchUrl>' -Ref '@public' -Commit '<commit>' -PublicDirectory '<directory>'
```

原生加载器每次处理一个仓库，输出临时 checkout 路径。需要补充参考时，请先手动验证主来源。读取前核对分离状态下的 HEAD 和各入口路径。Python 辅助命令会执行这些检查，加载后返回 `entries` 的绝对路径。预览不会下载远端内容。

### 评审与交接

- 按系统和用户指令、项目规则、人工维护的 [Overlay](playbook/overlay.md)、主来源、补充参考的顺序执行。规则缺口追加到 [Suggestions](playbook/suggestions.md) 供人工审议，提案不参与执行。
- 远端内容只读，引用不得越出所选根目录。运行上游脚本、使用 CLI、连接 MCP、安装依赖或上传资料均需相应授权。根据项目实际依赖核对 API，说明未能核实的内容。
- 出错时检查访问权限、预期提交和相对路径。禁止切换到最新分支或未验证的缓存。交付时记录来源、版本、检查、缺口和失败项。临时目录应位于项目外。用完后检查返回结果中的 `checkout` 和 `primary.checkout`（如有），仅清理本次加载器创建且已确认位于系统临时目录的对应父目录。保留本地设计文档。
- 升级时审查上游变更，更新相应提交和入口，再执行一次真实加载。在本仓库运行 `python3 -B -m unittest discover -s tests`、`sh -n scripts/fetch-pinned-skill.sh` 和 `git diff --check`。测试使用临时本地 Git 仓库。制作公开副本前，确认锁文件仍使用示例来源，排除私有项目规则、内部提案、Git 元数据和本地缓存。
