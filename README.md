# gemini-discuss —— 用本地 Agent 跟网页版 Gemini 多轮讨论

把网页版 **Gemini（默认 `4 Neon` + `高` 思考档）** 当作一个外部架构/知识顾问：提问 → 自动抓取完整回答（表格/代码块保真）→ 追加到同一份 Markdown 文档；同一话题可无限续聊。

> 版本：v2.0.0（2026-11-29）｜适用：Windows + PowerShell 7 + Edge + Kimi WebBridge

---

## 这版新增

- **首轮契约**：新讨论先确认背景/目标/约束/资料清单，`-ScopeConfirmed` 放行；后续不再重复确认。
- **代码/研究场景**：Verilog 模块层次/端口/连线模板；长代码上传、Deep Research（Google 搜索来源）的实操流程。
- **默认最高档**：`4 Neon + 高`；每轮发问前自动确认，已是目标模式则跳过菜单。
- **`-ListModels`**：只读枚举当前账号可用的模型/思考档与当前选择（加 `-Json` 机器可读）。
- **结构化提问**：`-Background` / `-Context` / `-ContextFile` / `-Expect` 四段模板；`-DryRun` 可先预览，不耗额度。
- **后台等待**：配合 `-Progress` 与 `-Status` 的 `LIVE` 行，单轮 3–10 分钟也不占前台。
- **更可靠的完成判定**：等 `response-footer.complete`，不再把“思考停顿”误判为完成。
- **更保真的回答提取**：优先用 Gemini「复制」按钮的 `text/plain` payload（本身就是 Markdown，表格/代码围栏/公式都保真），DOM 重建作兜底；不写系统剪贴板。
- **Canvas 防护**：默认在问题末尾要求“直接正文回答，不要创建 Canvas / 独立文档”（`-NoCanvasGuard` 可关）；若仍生成 Canvas 卡片，会告警并在文档里加注。
- **速度优化**：模式/账号快速路径、自适应轮询、等待期不抢焦点。

## 依赖

| 依赖 | 说明 |
|---|---|
| Windows + **PowerShell 7** | `pwsh` 必须在 PATH（Windows 自带的是 5.1，脚本需要 7） |
| **Edge / Edge Beta**（或 Chrome/Brave/Vivaldi） | 其中一个浏览器登录 Gemini；Edge Beta 进程名同样是 `msedge`，脚本按前台 PID + Gemini 窗口标题选窗口，不会误激活 stable |
| **Kimi WebBridge 扩展 + daemon** | 官方页面：<https://www.kimi.com/products/kimi-webbridge>（中文）。安装扩展后启动 daemon：`"%USERPROFILE%\.kimi-webbridge\bin\kimi-webbridge.exe" start` |
| **Clash Party / mihomo（TUN 模式）** | 脚本每轮自动预检：进程在跑、TUN 网卡 Up、直连 Gemini 不提示地区不支持。代理没开会 `exit 16` |
| Gemini 界面语言 | **简体中文或英文**（核心问答/模式双语；侧栏/上传/Deep Research 中文优先） |

> 脚本只通过本机 daemon 驱动你自己的浏览器，不发送任何数据到第三方服务。

## 安装

把 `gemini-discuss` 整个文件夹放到以下**任一**位置：

```
~/.config/opencode/skills/gemini-discuss/     ← OpenCode 官方全局位置（推荐）
~/.agents/skills/gemini-discuss/              ← 兼容位置（也会被加载）
```

放好后新开一个 OpenCode/OpenChamber/ZCode 会话，技能列表中应出现 `gemini-discuss`。也可以不装技能、直接命令行调用脚本（见下）。

## 快速开始

```powershell
$skill = "$env:USERPROFILE\.agents\skills\gemini-discuss\scripts\ask-gemini.ps1"

# 先确认环境（不碰浏览器）
pwsh -File $skill -Status

# 代理/TUN/直连 Gemini 预检（每轮也会自动跑；失败 exit 16）
pwsh -File $skill -CheckNet

# 看当前账号能选哪些模型/思考档（只读，会短暂激活浏览器）
pwsh -File $skill -ListModels

# 首轮（新话题）：先和用户确认一次背景/目标/约束/资料清单，然后加 -ScopeConfirmed
$q = "用表格对比 RS-232 / RS-485 / TTL 串口，并给一句话总结。"
pwsh -File $skill -Question $q -Session uart-basics -New -Title "串口对比" -ScopeConfirmed -Progress

# 追问（同一话题）：去掉 -New，其余不变
$q2 = "再补一句：RS-485 半双工收发切换要注意什么？"
pwsh -File $skill -Question $q2 -Session uart-basics -Progress

# 查看已有讨论 / 后台进度 / 列出账号里的会话 / 接管某条已有会话
pwsh -File $skill -Status
pwsh -File $skill -ListChats
pwsh -File $skill -BindChat "会话标题关键字" -Session uart-basics
```

回答会直接打印到 stdout，同时追加到 `<当前目录>\docs\gemini_qa\<日期>-<session>.md`（可用 `-DocPath` 指定）。

## 只查/设模型与思考档（不提问）

别手工点菜单、反复开页面；用现成脚本：

```powershell
$mode = "$env:USERPROFILE\.agents\skills\gemini-discuss\tools\gemini-mode.ps1"

pwsh -File $mode -List
pwsh -File $mode -List -Account someone@gmail.com -Json
pwsh -File $mode -Session bridge-arch -Model "4 Neon" -Thinking "高"
pwsh -File $mode -ConvUrl https://gemini.google.com/u/0/app/<id> -Model "4 Neon" -Thinking "高"
```

- `-List` 只读；`-SetMode` 不发送问题、不写文档、不创建新讨论。
- `-Session` 复用讨论标签；不带 `-Session`/`-ConvUrl` 时复用 `gem-browse` 公共标签，不会反复开页面。
- 成功输出 `OK: model=... thinking=... picker=...`。讨论在跑 `exit 12`；账号找不到 `14`；网络预检失败 `16`；模式未确认 `17`。
- 英文界面自动映射 `High/Medium/Low`；`4 Carbon` 可能可见但不可选（tier/rollout），失败时保留当前 picker。

## 图片 / 截图问答（手动粘贴）

脚本不自动上传图片（CDP 文件选择被扩展拒绝），但可以给你留粘贴窗口：

```powershell
pwsh -File $skill -Session img-review -Question "请看这张波形，指出异常" -PauseBeforeSend 60 -Progress
```

脚本先填文字，留 60 秒；你到浏览器输入框 **Ctrl+V 粘贴截图/图片**，到时自动发送。推荐“先填文字、再粘贴”，避免 `fill` 选中全文时影响已有附件。

## 结构化提问（推荐）

网页版 Gemini 读不到本地文件；把问题写成自包含的四段，回答质量会明显更高：

```powershell
$skill = "$env:USERPROFILE\.agents\skills\gemini-discuss\scripts\ask-gemini.ps1"

pwsh -File $skill -Session arch-review `
  -Background "边缘采集节点，8 通道，100ms 内完成一轮；现有方案是中断采样。" `
  -ContextFile ".\docs\sampling.md",".\src\adc.c" `
  -Question "DMA 双缓冲与中断采样如何取舍？给出优先级排序。" `
  -Expect "结论先行；表格对比；最后给落地步骤；不要展开寄存器级代码。" `
  -DryRun      # 先预览最终 prompt；确认后去掉 -DryRun 正式发
```

- `-Context` 传短片段；`-ContextFile` 完整读入文件（可多个），自动加围栏。
- 总长度上限 `-MaxContextChars`，默认 120000 字符。
- 文档里的 `**Q:**` 记录拼好的全文，便于回溯。

## 代码类问题 / Verilog

代码问题除了“背景 + 问题”，还要给**要动的代码结构**：

- 现有代码/模块：文件、职责、接口/端口、关键函数、工具链版本
- 要设计的部分：函数签名、输入输出、状态机、性能/资源/时序约束
- **Verilog 必填**：模块层次（谁实例化谁）、端口方向/位宽/时钟域/复位、连线与握手（valid/ready）、时序/流水、资源约束
- 期望输出：RTL 骨架/模块划分/接口定义/评审；明确不要写什么

**按粒度给代码**：单个功能设计 → 一个/几个完整函数 + 架构说明，只带相关代码，不塞无关的解耦模块；系统设计或关键问题不确定 → 先梳理模块/接口/端口/连线，再上传相关完整文件。判断标准：这段代码离开上下文能否独立理解。

完整相关文件用 `-ContextFile`（可多个，完整读入）。超长文件/文件夹用 Gemini 的「上传和工具 → 上传文件 / 上传文件夹」，上传后再 `-BindChat` 到该会话发问。Verilog `.v/.sv` 不在上传 accept 列表里，改名为 `.txt`/`.md` 或走 `-ContextFile`。

## Deep Research

项目启动的资料收集、标准/竞品/文献综述、研究型项目：用「上传和工具 → Deep Research」勾选，确认底部「来源」选择 **Google 搜索**（默认已勾选，不需要上传文件），然后发研究 brief（研究问题 / 范围与时间 / 来源要求 / 输出格式 / 排除项）。它会先生成研究方案，点方案里的「开始研究」后开始检索（页面显示“正在研究 N 个网站…”），分钟级后产出报告；侧栏标题会变成“<主题>调研报告”。脚本不会自动点「开始研究」，建议独立会话，完成后在网页端读/导出；后续追问用 `-BindChat` 挂回。

## 首轮契约（只确认一次）

新讨论第一轮，先本地核对背景/目标/硬约束/资料与代码清单，再和用户确认一次；确认后加 `-ScopeConfirmed`。没有它脚本会 `exit 15`。后续轮次不再重复确认，除非用户明确变更范围。一句话事实问答可用 `-SkipScopeConfirm`。

## 后台等待（重要）

单轮最高思考档实测 1–10 分钟。**每轮都应放后台**：

- 在支持后台执行的 harness 里（ZCode `run_in_background`、openCode 后台 bash 等）启动脚本，加 `-Progress`。
- 立即告诉用户“已发出，后台等待”；用 `-Status` 的 `LIVE phase ... 已等 ... 回答 ... 字符` 或后台日志轮询。
- 完成后读 stdout 的回答全文；失败按退出码表处理，**不要重发**。

它像一个**不能读本地文件的 subagent**：Gemini 只看到 prompt 里的内容。资料要“尽可能相关，同时保持完整”。

## 使用须知（重要）

1. **运行时会短暂激活浏览器窗口**——这是 Gemini 网页的硬要求：页面在后台加载会进入降级态（内容不渲染、输入不生效），脚本必须让标签可见才能工作。**发送成功后等待生成时完全不需要前台**，脚本不会再抢焦点。
2. **发送“看起来失败”时不要自动重跑**：脚本不会自动重载/重发/重开新会话；先 `-Status` 或浏览器核对，由 agent 决定下一轮。新建失败会留下 pending，下一次新建会 `exit 18`，检查后 `-ClearPending` 或 `-ForceNew`。
3. 同一话题**始终用同一个 `-Session`**，不要每轮改名字/标题/文档，否则会开出重复对话。
4. 扩展槽位只能被一个浏览器实例占用；若日志出现 `slot held by`，关掉多余的浏览器实例。
5. 如果 Gemini 生成了 **Canvas / 独立文档卡片**，脚本只能读到正文摘要；默认会在问题末尾要求“直接正文回答，不要创建 Canvas”（`-NoCanvasGuard` 可关）。

## 自检（改脚本后必跑）

```powershell
pwsh -File "$skill\..\tools\selftest.ps1"        # lint + 检查器自证 + T1-T14 离线用例（不碰浏览器）
pwsh -File "$skill\..\tools\verify-docs.ps1" -Roots <项目根>   # 文档体检（离线）
```

## 目录结构

```
gemini-discuss/
├─ SKILL.md                 # 技能说明（AI 读取；含全部参数/退出码/约束）
├─ scripts/ask-gemini.ps1   # 主脚本
├─ tools/                   # selftest / lint / verify-docs / gemini-mode
└─ notes/ui-facts.md        # 网页 UI 事实（改版维护用）
```

## 常见问题

| 现象 | 处理 |
|---|---|
| `exit 3` | daemon 没起：`kimi-webbridge start` |
| `exit 14` | 浏览器没登录 Gemini，或 `-Account` 指定的账号不在该浏览器 |
| `exit 15` | 新讨论未确认契约：先和用户确认背景/目标/约束/资料清单，再加 `-ScopeConfirmed` 重跑 |
| `exit 16` | 代理/TUN 预检失败：打开 Clash Party、启用 TUN，确认能直连 https://gemini.google.com/；用 `-CheckNet` 诊断 |
| `exit 17` | `-SetMode` 后模式未确认：看 stderr 的 picker；模型可能不可用，换回 `4 Neon` 或先 `-List` |
| `exit 18` | 上次新建会话未确认（pending）：**不要自动再建**；检查浏览器后 `-ClearPending` 或 `-ForceNew` |
| `exit 7` / `exit 8` | 页面降级/发送未核实：脚本不会自动重发；先检查浏览器/会话记录，必要时 `-BindChat`，由 agent 决定 |
| 回答只拿到摘要 | 可能生成了 Canvas 卡片。看 stderr 的告警；下一轮在 `-Expect` 里明确“直接正文回答，不要创建 Canvas” |
| 公式重复/代码语言是大写 | 说明本轮走了 DOM 兜底（复制按钮不可用）；优先检查「复制」按钮是否还在 |
| 技能列表里没有 | 确认文件夹层级是 `.../skills/gemini-discuss/SKILL.md`，然后重启会话 |
