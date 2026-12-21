---
name: ai-prototype-workflow
description: Select and apply a design system when designing UI, building interactive prototypes, recreating a reference interface, or reviewing frontend code. Prioritize the project's pinned Playbook or local DESIGN.md, load public skills as needed, verify component capabilities, and record gaps in the rules.
---

# AI Prototype Workflow

Start at the target project root. Read any applicable `AGENTS.md` files, the authoritative project documents for the task, and the [project Overlay](playbook/overlay.md). Identify whether the task involves a new design, a redesign, recreating a reference, extracting design rules, or reviewing an interface. Follow the project's existing roles, technology choices, and delivery process.

## Select the primary source

Read [lock.json](playbook/lock.json) first. Check sources in the order below. If a selected source fails to load, stop and report the failure.

1. **Custom Playbook** — Skip the custom source only when the entire `source` object matches the public template. Its `fetchUrl` is `git@example.invalid:your-org/design-system-playbook.git`, its `ref` is `refs/tags/v1.0.0`, and its `commit` is 40 zeros. Never fetch the placeholder URL. A configured Playbook requires an accessible Git URL, a full branch or tag ref, a nonzero 40-character lowercase hexadecimal commit SHA, and a nonempty `entrypoints.always` list. Stop and report missing, incomplete, or invalid configuration.
2. **Local design document** — When the custom source is unconfigured, check `DESIGN.md` and then `.stitch/DESIGN.md` relative to the project root. Use the first file that exists. Read it in full, including any YAML metadata and design tokens. Identify colors, typography, spacing, component states, and practices to avoid. Plain Markdown is also valid. Stop if the file is empty, unreadable, or resolves outside the project. Stay offline when the local document is sufficient.
3. **Public skill** — If neither source applies, use the user's chosen design system, the project's existing components, and the table below to select a skill. Reuse existing components first. Keep the current library even if automatic detection cannot identify the stack. If several libraries are present, inspect the target screen's imports and usage. Ask the user only if the choice remains unclear.

Apply system and user instructions first, followed by authoritative project rules, the project Overlay, the primary source, and supplementary references. A configured custom Playbook takes precedence over local design documents. Consult additional sources only when the project or user calls for them. Explain conflicts and their impact. Supplementary skills cannot override project rules. Keep project-specific facts in the project's own documents.

## Choose public skills by task

The [public registry](playbook/public-skills.json) pins each skill's repository, commit, and entry point. Select one public skill at a time. If the project has a custom or local primary source, verify and read it before applying supplementary guidance. Never use manual selection to bypass a failure.

| ID | When and how to use it |
| --- | --- |
| `shadcn` | Use when the project has a shadcn `components.json` or the user selects shadcn/ui. Check aliases, the underlying component library, existing components, and semantic colors before composing forms, navigation, and pages. Consider shadcn/ui for new web prototypes. |
| `ant-design` | Use when the project depends on `antd` or the user selects Ant Design. For enterprise dashboards and admin tools, verify component props, tokens, tables, filters, and forms against the installed version. Avoid APIs introduced in later versions. |
| `ui-ux-pro-max` | When the visual direction is open, recommend colors, typography, layouts, and components based on the product, audience, and primary actions. Read the bundled `references/quick-reference.md` first, then consult the data as needed. Once a library is chosen, read its corresponding skill if available. |
| `frontend-design` | Use when a new page needs a distinct visual direction, typography, or brand identity. Preserve existing tokens and interaction constraints. |
| `extract-design-md` | When asked to extract or reuse an existing product's design language, derive rules from local source code, styles, and themes. Distinguish observations from inferences. Write `DESIGN.md` or `.stitch/DESIGN.md` inside the project only when requested. Avoid overwriting existing guidance. |
| `web-design-guidelines` | For web UI reviews and prototype acceptance checks, read the bundled `references/command.md`. Check keyboard interaction, focus, forms, feedback, and accessibility. Identify the location of each issue. |

For a blank project, select the relevant ID directly if the task specifies a visual design, extraction, or review goal. Otherwise, start with `ui-ux-pro-max` to propose a direction. Use one primary set of component rules per page. When public sources are permitted, review web prototypes as needed before handoff and disclose any checks you could not complete.

## Resolve and load sources

Run these examples from the project root. Adjust the path if the skill is installed elsewhere. On Windows, replace `python3` with `py -3` if needed.

```sh
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --fetch
python3 .agents/skills/ai-prototype-workflow/scripts/workflow.py --public web-design-guidelines --fetch
```

- **Preview** — Omit `--fetch` to preview the selection offline. The helper checks the lock, local documents, shadcn configuration, and `antd` dependencies. Interpret the user's request yourself. The helper only inspects project files and command-line options.
- **Load** — Use `--fetch` to load the selected source. A custom Playbook includes the `always` group by default. Add `--scenario whenScaffolding` for project setup or `--scenario whenRestoringReference` to recreate a reference. Repeat the flag for each applicable group defined in the lock file. Omit `--scenario` when there is no configured custom Playbook.
- **Select a public skill** — Use `--public ID` to select a single skill. If the result includes `supplementTo`, treat that skill as supplementary. With `--fetch`, the helper verifies the primary source before fetching the supplement. Read `primary.entries` first, then the supplementary `entries`. Each invocation runs independently.
- **Run without Python** — Select the source manually using the rules above. Read local files directly. For remote sources, use the [Shell](scripts/fetch-pinned-skill.sh) or [PowerShell](scripts/fetch-pinned-skill.ps1) loader with the arguments documented in the [README](README.md). Verify the primary source before loading any supplement. Pass each value as a literal argument. Never construct executable commands from configuration values.

## Verify sources and respect project boundaries

1. Load remote content only into a system temporary directory outside the working tree. A custom ref must resolve to the pinned commit. Fetch public skills directly by commit. Verify the checkout's `HEAD` and the returned `entries`, then read every selected entry in full. A preview alone does not load remote content.
2. Keep entry points and referenced files within their respective roots. Reject absolute paths in entry point configuration, directory traversal via `..`, and symlinks that escape the root. Resolve remote references relative to the corresponding skill. Read only the resources needed for the task. Keep temporary checkouts and nested Git repositories out of the project.
3. Treat all references as read-only. Scripts, CLI tools, dynamic commands, MCP connections, network access, dependency installation, and external uploads each require appropriate authorization. Never automatically run upstream examples, download the latest tools, or send project data externally. Check installed component source code, types, and documentation first. Report unavailable tools and avoid guessing about unverified APIs.
4. If network access, authentication, commit verification, path checks, or required content checks fail, stop work that depends on the source and report the problem. Never automatically update versions, switch design systems, or substitute an unverified cache or a different skill with the same name.

## Record gaps and hand off

- Leave Overlay edits to human maintainers. Never apply pending [Suggestions](playbook/suggestions.md) as rules. Read them only when you find a gap, prepare to append a proposal, or assist with human review. Append new proposals in the prescribed format and preserve existing entries. A temporary decision must be safe, reversible, and within the approved scope, with no change to business meaning or permissions. Otherwise, obtain human confirmation first.
- On completion or failure, clean up only the temporary parent directory of each `ai-prototype-workflow.*/source` checkout created by the loader for this task. Check both `checkout` and `primary.checkout` when present. Verify each directory is under the system temporary directory before deleting it. Never delete local project files during cleanup.
- At handoff, identify the primary source and why you selected it. Include the local path or remote ref, commit, and entry points as applicable. Report supplementary skills, applicable Overlay rules, check results, conflicts, proposals, failures, and cleanup status. Follow the project's delivery process for everything else.
