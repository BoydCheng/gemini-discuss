---
name: gemini-discuss
description: |
  通过真实浏览器（Edge + Kimi WebBridge daemon）用你的 Gemini 登录态与网页版 Gemini（默认 4 Neon + 高，Pro 账号当前最高档）进行**多轮讨论**，每轮 Q&A 自动追加到同一个 Markdown 文档并带回对话。支持可用模型检查、结构化提问、后台等待与进度查看。触发词：用Gemini讨论、问一下Gemini、和Gemini聊聊、帮我问Gemini、问问Gemini的意见、和网页版Gemini交互、继续问Gemini、追问Gemini、用Gemini深度思考、检查Gemini模型。
metadata:
  version: "2.0.0"
---

# Gemini 讨论（gemini-discuss）

## 用途

在真实浏览器（Edge，你本人的 Gemini 登录态）里向网页版 Gemini 提问、读取完整回答（DOM→Markdown 重建，表格/代码/列表保真），并把每轮 Q&A 追加到同一个 Markdown 文档存档。相当于把网页版 Gemini 当作一个**外部架构/知识顾问**。

- **默认模式**：`4 Neon` + `高`（Pro 账号当前可用的最高思考档）。每轮发问前脚本自动确认；已经是目标模式时**跳过菜单**（速度优化）。
- **可用模型检查**：`-ListModels` 只读枚举当前账号的模型/思考档（不提问、不改设置）。
- **结构化提问**：背景 / 相关资料（完整片段） / 问题 / 期望的回答，四段模板；`-DryRun` 可先预览。
- **后台等待**：单轮可能跑 3–10 分钟；每轮都应放后台（见下一节），用 `-Progress` / `-Status` 看进度。

---

## 调用方式：每轮都放后台（像外部 subagent）

**不要把长问题在前台直呼。** 最高思考档的架构问题实测 1–10 分钟；前台会被长时间占住，用户看不到进展。

在支持后台执行的 harness 里（ZCode 的 `run_in_background`、openCode 的后台 bash 等）：

1. **后台启动** `ask-gemini.ps1`（带 `-Progress`），立即告诉用户：“已发出，后台等待（最高思考档通常 1–8 分钟）”。
2. **轮询**：用 `ask-gemini.ps1 -Status` 看 `LIVE ...` 行，或读后台日志；**不要每 5 秒刷一次**，30–60 秒一次即可。
3. **完成后再读** stdout（只有回答全文）与文档；把回答带回对话。
4. **失败按退出码表处理**；不要在“看起来失败”时重发。

```powershell
# 后台执行（harness 的 run_in_background；不要前台直呼）
pwsh -File <skill>\scripts\ask-gemini.ps1 -Question "..." -Session my-topic -Progress

# 轮询（30-60 秒一次即可）
pwsh -File <skill>\scripts\ask-gemini.ps1 -Status
```

**它像一个不能读本地文件的 subagent**：

- Gemini 只能看到 prompt 里的内容，**不能读你的仓库/文件/日志**。
- 所以结构化提问里的“相关资料”必须**自包含且完整**：给完整函数/接口/配置片段，不要只给半截 + “详见文件 X”。
- 反过来，**不要把本地绝对路径、密钥、内网地址**当成上下文发出去；发出去的文本会进入 Google 网页端。

**串行**：同一 `-Session` 有锁（`exit 12`），不要并发，也不要换 session 名绕开。

> 如果 harness 有 subagent：也可以把“整轮调用”交给一个只负责转发的 subagent（原样转发脚本/参数/Session/DocPath，串行，回报回答全文 + 退出码）。注意：**能读本地文件的是 subagent，不是 Gemini**；Gemini 仍然只看到 prompt。

---

## 首轮讨论契约：只和用户确认一次

**新讨论的第一轮，先对齐再发问。** 这是为了在起点拦住“背景/目标/约束理解错了，后面越聊越歪”。

1. **本地核对**：读相关文件/接口/版本/配置，确认事实（不要凭记忆）。
2. **向用户确认一次**，用紧凑清单：
   - 背景：系统/项目是什么、当前状态、硬约束（平台/版本/延迟/成本/合规）
   - 目标：这次要做的**决策**或**产出**（不是“聊聊”）
   - 资料与代码清单：哪些文件/模块/函数要带；Verilog 要列模块层次、端口、时钟/复位、连线关系
   - 期望输出：方案/对比/代码骨架/评审；明确“不做什么”
3. 用户确认后，首轮加 **`-ScopeConfirmed`**：
   ```powershell
   pwsh -File ...ask-gemini.ps1 -New -ScopeConfirmed -Session arch -Question ...
   ```
   没有 `-ScopeConfirmed` 且是新讨论 → 脚本直接 **exit 15**，不会打开浏览器。
4. **确认之后，后续轮次不要再问同一套背景/目标**；直接追问。只有用户明确提出“范围变了/目标变了”时，才重新确认一次（并建议 `-ForceNew -ScopeConfirmed` 开新线程，避免旧上下文污染）。
5. 一句话事实问答（不需要架构决策）可以加 `-SkipScopeConfirm`；不要拿它绕过长问题的契约确认。

> `-Status` 的 `scope=ok` 表示该讨论已经确认过契约；`scope=-` 表示还没有。

---

## 身份模型（先读懂这段，否则一定会开出一堆重复对话）

> **一个讨论 = 一条 Gemini 会话 URL（`https://gemini.google.com/u/<N>/app/<id>`）。**
> webbridge 的 `session` 名和浏览器标签组**只是执行通道**，标签丢了、浏览器重启了都不影响“同一个讨论”。

- 会话 URL 由脚本自动捕获并持久化在两处：
  - `%LOCALAPPDATA%\gemini-discuss\state\<session>.json`（运行状态，SSOT；含账号索引、模式、轮数）
  - 文档头的 `<!-- gemini-discuss: session=... conv=... -->` 注释（可移植备份）
- **续聊时脚本会先读这两个锚点，再按 URL 把标签找回来或重开**。所以**永远不需要**为了“回到原对话”而做任何特殊操作。
- 每轮还会写 `<session>.progress.json`（心跳，供 `-Status` 看），它不是讨论状态，`-Status` 会自动排除。
- 脚本会自动写文档头（含链接/账号/模式）。**不要手写文档头、不要手改 session 名、不要改文档文件名。**

---

## 决策流程（每次调用前照做）

```
① 先查现状：      pwsh -File <skill>\scripts\ask-gemini.ps1 -Status
② 新账号 / 怀疑改版 / 想知道还能选什么：
                  pwsh -File <skill>\scripts\ask-gemini.ps1 -ListModels
③ 已有该话题 →    续聊：不带 -New，带上原 -Session 与 -DocPath
④ 确实是新话题 →  先本地核对 + 与用户确认一次“讨论契约” → 新建：-New -ScopeConfirmed
⑤ 要接管“已存在的某条对话” → -ListChats 找 → -BindChat 挂回来
```

**判断“是不是新话题”的标准**：同一个讨论线（同一份文档、同一批上下文）→ 同一个话题。只是“换个问法/再深入一点”→ 仍然是同一个话题 → **继续追问，不要 -New**。

---

## 提问规范（结构化，发挥额度）

网页版 Gemini 不读本地文件；把问题写成自包含的四段，回答质量和一次到位率会明显高于“一句话提问”。

### 四段模板

```markdown
## 背景
系统/项目是什么；目标；硬约束（延迟、成本、平台、版本）；已经试过什么；这次要做的决策。

## 相关资料 / 代码
与问题直接相关的完整片段：接口定义、数据结构、关键函数、配置、错误日志。
代码用围栏；标明文件路径/版本；不要贴无关的大段代码。
资料要“尽可能相关，同时保持完整”——半截片段会让回答跑偏。

## 问题
一句话说清要回答什么；有多个子问题时编号；说明需要“方案/对比/风险/步骤”中的哪一种。

## 期望的回答
格式（结论先行/表格/分步）、深度、必须覆盖的点、明确不要什么（例如“不要展开 PowerShell 实现细节”）。
```

### 对应参数
| 模板段 | 参数 |
|---|---|
| 背景 | `-Background "..."` |
| 相关资料 / 代码 | `-Context "短片段"`，或 `-ContextFile "a.cs","b.md"`（完整读入，自动加围栏） |
| 问题 | `-Question "..."`（必填） |
| 期望的回答 | `-Expect "..."`（留空则使用“结论→理由→取舍风险→落地步骤”的默认要求） |

- `-ContextFile` 支持多个文件；总长度上限 `-MaxContextChars`（默认 120000 字符）。
- 只要给了任意结构化参数，脚本就把四段拼成最终 prompt；文档里的 `**Q:**` 记录的是**拼好的全文**，便于回溯。
- **先预览再发**：加 `-DryRun` 只打印最终 prompt，不碰浏览器、不写文档、不耗额度。
- **省额度**：一轮只问一个核心决策；强相关的 3–5 个子问题可以编号打包进同一轮（最高思考档的固定开销高，减少轮次最划算）。
- **追问**只给新增约束/资料，不重复已经说过的背景（同一会话有记忆）；换话题才重开新讨论。

```powershell
$skill = "$env:USERPROFILE\.agents\skills\gemini-discuss\scripts\ask-gemini.ps1"

# ① 预览（不耗额度）
pwsh -File $skill -Session arch-review `
  -Background "边缘采集节点，8 通道，100ms 内完成一轮；现有方案是中断采样。" `
  -ContextFile ".\docs\sampling.md",".\src\adc.c" `
  -Question "DMA 双缓冲与中断采样如何取舍？给出优先级排序。" `
  -Expect "结论先行；表格对比；最后给落地步骤；不要展开寄存器级代码。" `
  -DryRun

# ② 确认无误后去掉 -DryRun，在后台执行（加 -Progress）
```

### 代码类问题：把“设计契约”一起带进去

代码类问题不能只给“背景 + 问题”，还要给**要动的代码结构**。在四段模板里再加三块：

- **现有代码 / 模块**：文件路径、模块职责、接口/端口、关键函数、语言/框架/工具链版本。完整的相关文件用 `-ContextFile`。
- **按粒度给代码**：
  - **单个功能设计**：给**一个完整函数或几个完整函数** + 必要的代码架构说明（调用关系、数据结构、约束）；
    只放与该功能相关的代码，不需要把无关的解耦模块也塞进去。
  - **系统设计 / 关键问题不确定**：先梳理模块、接口、端口、连线，再用 `-ContextFile`（完整文件）或 UI 上传相关文件，
    让 Gemini 看到足够上下文；不要只给一个脱离上下文的片段就让它猜整体架构。
  - **判断标准**：这段代码离开上下文还能不能独立理解 —— 能，就给完整函数；不能，就给完整文件/模块。
- **要设计的部分**：函数签名、输入/输出、数据结构、状态机、错误处理；性能/资源/时序约束。
- **设计结构与连线（Verilog 必填）**：
  - 模块层次：谁实例化谁（top → submodule）
  - 端口：方向/位宽/时钟域/复位
  - 连线：顶层到子模块的信号连接、握手（valid/ready）、跨时钟域
  - 时序：延迟/吞吐/流水级数；组合逻辑 vs 时序逻辑
  - 资源约束：LUT/BRAM/DSP、目标频率、复位策略
- **期望输出**：RTL 骨架 / 模块划分 / 接口定义 / 评审意见；明确“不要写什么”（例如“不要写 testbench”）。

Verilog 提问的最小结构示例：

```markdown
## 现有代码 / 模块
- `top.v`：顶层，实例化 `adc_if` / `fifo` / `packer`
- `adc_if.v`：ADC 接口，输出 `valid/data`，时钟 `adc_clk`（完整文件见附件）
- `fifo.v`：同步 FIFO，位宽 16，深度 512

## 要设计的部分
- 新增 `axis_packer.v`：把 16bit 采样打包成 32bit AXIS，支持 `tlast`
- 目标频率 150MHz；2 级流水；复位低有效

## 设计结构与连线
- `top` 实例化 `axis_packer`；`adc_if.data[15:0]` → `packer.s_axis_tdata`
- `packer.m_axis_*` → `fifo.din`；`adc_clk` 与 `axis_clk` 同域
- 握手：`s_axis_tvalid/tready`，`m_axis_tvalid/tready`

## 问题
请给出 `axis_packer` 的模块划分、端口定义和 2 级流水实现思路；指出 CDC/复位风险。

## 期望的回答
先给端口表，再给流水时序图/文字，最后给 RTL 骨架；不要写 testbench。
```

> 代码很长时不要硬塞进 `-Question`：单功能给完整函数 + 架构说明；系统设计给相关完整文件（`-ContextFile`）或走上传流程。

**代码类自检**：

- [ ] 现有代码的粒度是否合适（单功能：完整函数 + 架构说明；系统：相关完整文件/模块，不是脱离上下文的片段）？
- [ ] 只带了与本次问题相关的代码，没有把无关的解耦模块也塞进去吗？
- [ ] 要新增/修改的函数签名、输入输出、错误处理写清了吗？
- [ ] 接口/端口/位宽/时钟域/复位写清了吗？
- [ ] Verilog 的模块层次、实例化关系、握手/连线、CDC 写清了吗？
- [ ] 时序/吞吐/资源（LUT/BRAM/DSP/频率）约束写清了吗？
- [ ] 期望输出是“RTL 骨架/模块划分/评审意见”中的哪一种？明确不要写什么了吗？

### 问题自检清单

- [ ] 不看本地文件也能读懂这段背景吗？
- [ ] 资料片段能独立编译/理解吗（接口、类型、单位、版本都在）？
- [ ] 问题只有一个核心决策吗？子问题编号了吗？
- [ ] 期望的回答格式写清楚了吗（表格/步骤/字数/不要什么）？
- [ ] 有没有把密钥、内网地址、个人隐私贴进去？

> 这个 skill 主要面向**架构与知识方案**。如果确实要 Gemini 审代码，请贴**完整可读的相关文件/函数**，并说明语言、框架、版本与运行环境。

---

## 资源准备：长代码、多文件、Deep Research

### 本地文件

| 规模 | 推荐方式 |
|---|---|
| 短片段（< ~200 行） | 直接 `-Context "..."`，或贴进 `-Question` |
| 多个完整相关文件 | `-ContextFile "a.v","b.v","if.md"`；脚本完整读入、按扩展名加围栏，总长 ≤ `-MaxContextChars` |
| 超长文件 / 整个文件夹 / 多资源 | 用 Gemini UI 的「上传和工具 → 上传文件 / 上传文件夹」；或用 computer use 操作原生文件对话框。上传完成后再 `-BindChat <convUrl>` 对该会话发问 |
| GitHub 仓库 | **暂不做**（授权/导入流程未验证；先用 `-ContextFile` 或上传文件替代） |

> **脚本不能自动点文件对话框**：webbridge 的 `DOM.setFileInputFiles` 被扩展拒绝（`Not allowed`），合成 drop 也不被 Gemini 接收。不要在这上面绕；用 UI/computer use 上传，脚本负责发问与落档。
>
> **Verilog `.v/.sv` 不在上传 accept 列表**：改名为 `.txt`/`.md` 再上传，或直接用 `-ContextFile`。内容才是关键。

**上传后发问的最小流程（agent 用 computer use）**：

1. 先用 `-DryRun` 核对最终 prompt（可选，不耗额度）。
2. 用 computer use 操作浏览器：`上传和工具 → 上传文件`；在 Windows 文件对话框里输入完整路径（多个文件用引号分隔，如 `"a.v" "b.v"`）→ Enter。
3. 等附件 chip 出现（文件名），确认上传完成。
4. 取当前会话 URL（webbridge `evaluate location.href`），或 `-ListChats` 找标题。
5. `ask-gemini.ps1 -BindChat <convUrl> -Question "..." -ScopeConfirmed` —— 脚本会在该会话里发问，附件保留。

### 图片 / 截图（手动粘贴）

脚本不自动上传图片（`DOM.setFileInputFiles` 被扩展拒绝）。带图提问用：

```powershell
pwsh -File ...ask-gemini.ps1 -Session img-review -Question "请看这张波形，指出异常" -PauseBeforeSend 60 -Progress
```

- 脚本先把文字填进输入框，然后留 60 秒；你在这段时间里到浏览器输入框 **Ctrl+V 粘贴截图/图片**，到时脚本自动发送。
- 推荐用 `-PauseBeforeSend`：先填文字、再粘贴，避免 `fill` 选中全文时影响已有附件。
- 图片上传完成前发送键可能不出现；脚本的发送键闸门会等（最多 25s）。
- 脚本不会识别图片内容，也不会检查粘贴是否成功；发送后由 agent 检查会话记录/回答。

### Deep Research

- **用途**：项目启动的资料收集、标准/竞品/文献综述、研究型项目；不适合“今天就要拍板”的快速架构决策。
- **不需要上传文件**：在底部「来源」里勾选 **Google 搜索**（默认已勾选；按钮 aria 会显示“来源，已选择 Google 搜索”），让 Deep Research 用网页搜索收集资料。
- **流程（实测）**：
  1. 「上传和工具 → Deep Research」勾选（`aria-description="获取详细报告"`），确认来源是 Google 搜索。
  2. 输入 research brief 并发送。
  3. 等它生成**研究方案**（含「研究网站 / 分析结果 / 生成报告」，可能 1–3 分钟）。
  4. 点方案里的 **「开始研究」**（会发送一条“开始研究”消息，模型回“很好。”后开始）；页面显示“正在研究 N 个网站…”。
  5. 等报告：进度会从“正在研究 N 个网站…”转为“正在撰写您的报告…”，分钟级后侧栏标题变成“<主题>调研报告”，报告在同一会话里。
- **脚本边界**：普通 `ask-gemini.ps1` **不会**自动点「开始研究」，也不保证能等到/提取报告；报告完成后在 `deep-research-immersive-panel`（不在 `model-response .markdown` 里），优先用网页端「分享和导出」或从该面板读取。Deep Research 目前按“UI/computer use 辅助 + 网页端读报告”使用；后续追问用 `-BindChat` 挂回该会话。
- **Research brief 模板**：
  ```markdown
  ## 研究问题
  ## 范围与时间（地域/行业/起止年份）
  ## 来源要求（标准/论文/厂商文档/价格；是否允许二手来源）
  ## 输出格式（分节报告/对比表/引用列表/结论与不确定性）
  ## 排除项（不研究的子问题）
  ```
- 普通 `ask-gemini.ps1` 的完成判定/复制提取是为对话回答设计的；Deep Research 的报告提取属于“尽力而为”，以网页端报告为准。

### 多资源 / 多参考代码的技能设计

设计一个包含多份资料、多个参考实现的 skill 时，可以把这个 skill 当“外部审阅者”：

1. 把技能说明、参考代码清单、接口定义、术语表批量 `-ContextFile` 给 Gemini。
2. 问它：**覆盖矩阵**（主题 × 资料）、**缺口**、**冲突/过时信息**、**建议的目录与阅读顺序**。
3. 让它输出“还缺哪些资料/哪些结论没有来源”，你再本地核实、补文件。
4. 最终以本地文件、实际测试和项目规范为准；Gemini 只提供外部视角。

> 可以让 subagent 先在本地做“资料清单 / 代码结构摘要 / 缺口候选”，再把完整文件与清单交给 Gemini 做外部审阅；**能读本地文件的是 subagent，不是 Gemini**。

```powershell
$files = @(".\SKILL.md") + (Get-ChildItem .\references -File -Recurse | Select-Object -ExpandProperty FullName)
pwsh -File $skill -Session skill-review -New -ScopeConfirmed `
  -ContextFile $files `
  -Question "请列出主题 × 资料的覆盖矩阵、缺口、冲突/过时信息，并给出建议的目录与阅读顺序。" `
  -Expect "表格 + 缺口清单 + 建议补充的资料；不要复述原文。"
```

## 首轮（新话题）

```powershell
pwsh -File "$env:USERPROFILE\.agents\skills\gemini-discuss\scripts\ask-gemini.ps1" `
  -Question "你的问题（支持中文）" `
  -Session "任务slug" `
  -Title "讨论标题" `
  -New `
  -ScopeConfirmed `
  -DocPath "D:\MyProjects\...\docs\gemini_qa\<slug>.md" `
  -Progress
```

## 后续轮次（同一话题，**这是最常用的形态**）

**和首轮完全一样，只去掉 `-New`**：

```powershell
pwsh -File "$env:USERPROFILE\.agents\skills\gemini-discuss\scripts\ask-gemini.ps1" `
  -Question "追问的内容" `
  -Session "任务slug" `
  -DocPath "D:\MyProjects\...\docs\gemini_qa\<slug>.md" `
  -Progress
```

脚本会：读锚点 → 在**原会话**里追问 → 追加 `## Q<n>` 到**同一份文档** → stdout 只输出回答全文。
`-DocPath` 不传也行（会复用 state 里记录的文档），但**显式传更稳**。

> ⚠️ **中文问题请通过变量或文件传递**（避免多层命令行转义）：
> ```powershell
> $q = [IO.File]::ReadAllText('q.txt', [Text.Encoding]::UTF8).Trim()
> pwsh -File ...ask-gemini.ps1 -Question $q -Session ...
> ```

## 接管“已存在的对话”（-ListChats / -BindChat）

```powershell
# ① 列出账号里的会话（只读，不提问、不改文档）
pwsh -File ...\ask-gemini.ps1 -ListChats -Limit 30
#    输出：标题 / 会话 id /（若已锚定）← 已锚定: <session>

# ② 挂到某个讨论（标题关键字 / 完整链接 / 裸 id 都行）
pwsh -File ...\ask-gemini.ps1 -BindChat "RK3399读取优化建议" -Session rigol-perf
pwsh -File ...\ask-gemini.ps1 -BindChat <conversationId> -Session rigol-perf
```

- **不带 `-Question` = 只绑定**：写好 state 与文档标记后退出（stdout 输出该会话链接）
- **带 `-Question` = 绑定 + 立刻追问**，直接落在那条原对话里（**带完整历史上下文**）
- 标题匹配到多条时**会拒绝**并列候选让你选（不会瞎猜）

---

## 模型与思考档（2026-11 UI）

当前 Gemini 网页的模型菜单把“用途”放在主标签、**模型名放在副标签**：

| 主标签（用途） | 副标签（模型） |
|---|---|
| 自动 | 根据需求调整回答 |
| 日常帮助 | 4 Hydrogen |
| 更深入的分析 | 4 Neon |

思考等级子菜单：`低`（快速、高效）/ `中`（深度适中）/ `高`（超级详尽）。Ultra 账号可能多出 `Deep Think`。

- **默认**：`4 Neon` + `高`。新对话页的默认思考档常是 `低`，所以脚本**每一轮**都会确认；不是目标才改。
- **已是目标模式**：picker 显示 `Neon高` → 跳过菜单，零键盘操作（这是最有效的速度优化）。
- **改模型/档位**：`-Model "4 Hydrogen"` 或 `-Model "日常帮助"`；`-Thinking "中"`；Ultra 用 `-Thinking "Deep Think"`。
- **查可用项**：`-ListModels`（只读；加 `-Json` 机器可读）。如果该讨论的会话标签当前就在，会在它上面枚举（能看到讨论的真实当前模式）；否则用独立的浏览标签。它不改选择、不写文档。

```text
Gemini 账号 x@y（u/0）| 当前模式: Neon高
模型:
  [ ] 自动                 根据需求调整回答
  [ ] 日常帮助             4 Hydrogen
  [x] 更深入的分析         4 Neon
思考等级:
  [ ] 低                   快速、高效
  [ ] 中                   深度适中
  [x] 高                   超级详尽
推荐: 4 Neon + 高（已生效）
```

---

## 现成可复用脚本：只查/设模型与思考档

`tools\gemini-mode.ps1` 是薄封装：**不提问、不写文档、不创建新讨论**。别的 agent 不要手工点菜单。

```powershell
# 只读：当前账号可用模型/思考档 + 当前选择
pwsh -File tools\gemini-mode.ps1 -List
pwsh -File tools\gemini-mode.ps1 -List -Account someone@gmail.com -Json

# 设置：复用讨论标签（推荐，避免另开页面）
pwsh -File tools\gemini-mode.ps1 -Session bridge-arch -Model "4 Neon" -Thinking "高"

# 设置：指定会话 URL（没有本地 state 时用）
pwsh -File tools\gemini-mode.ps1 -ConvUrl https://gemini.google.com/u/0/app/<id> -Model "4 Neon" -Thinking "高"

# 设置：不带 -Session/-ConvUrl 时复用 gem-browse 公共标签（不反复开页面）
pwsh -File tools\gemini-mode.ps1 -Account someone@gmail.com -Model "4 Neon" -Thinking "高"
```

- 成功输出 `OK: model=4 Neon thinking=高 picker=NeonHigh`；英文界面会输出 `thinking=High`。
- `-List` 只读、不耗额度；`-SetMode` 不发送问题、不写文档、不创建新讨论。
- 退出码：讨论正在跑 `12`；账号找不到 `14`；网络预检失败 `16`；模式未确认 `17`。
- 多账号：`-Account` 显式指定；`-Session` 用 state 里的账号，账号切换后请用 `-Account`/`-ConvUrl`。
- 英文界面：模型按模型名（4 Neon/4 Hydrogen/4 Carbon）匹配，思考档自动映射 `High/Medium/Low`。

## Gemini 网页端的操作现实（必读——这些不是脚本能绕过的）

实测（Edge + Gemini Web 2026-11 版 UI）：

| 现实 | 对使用的影响 |
|---|---|
| **页面必须在“可见”状态下加载/交互**：窗口被遮挡/最小化时加载的页面会进入降级态（会话内容不渲染、输入不注册、发送键不出现、模式选择器不渲染） | 脚本会在关键节点自动激活浏览器窗口（`AttachThreadInput` 组合拳）。运行期间**浏览器会短暂弹到前台**，这是 Gemini 网页的硬要求，不是脚本选择 |
| **CDP 键盘/鼠标事件在页面不可见时被静默丢弃** | 脚本等待“可见+就绪”后才输入；你不需要手动准备什么 |
| **模型/思考档菜单只认真实键盘**（roving tabindex；合成点击无效） | 脚本用键盘导航（方向键+Enter）设置模式；仅在模式需要变更时执行。**hover 只用于枚举菜单，不用于选择** |
| **「发送」靠 CDP Enter（真实按键）**；发送结果用会话记录（user-query 计数）核实 | **绝不盲重试**——脚本不做自动重发/自动重开。失败只返回退出码，由 agent 检查会话记录后决定下一步 |
| **生成中按钮是 `button[aria-label="停止回答"]`**（旧 `.stop-button` 已不存在） | 脚本用它判断“仍在生成”，避免把思考停顿当成完成 |
| **完成信号是最后一条 `model-response` 的 `.response-footer.complete`** | 脚本优先等 `complete`；只有“确实看到停止按钮并消失”或旧 UI 无 footer 时才按文本稳定兜底 |
| **可能生成 Canvas / 独立文档卡片**（`model-response .rrc-title`） | 脚本只读得到对话正文摘要；脚本默认在问题末尾附加“直接正文回答，不要创建 Canvas”指令（`-NoCanvasGuard` 可关）。若仍出现，脚本会告警并在文档里加注 |
| **每条回答有「复制」按钮**（`button[aria-label="复制"]`） | 它的 clipboard payload 同时含 `text/html` 与 `text/plain`，**plain 部分就是 Markdown**（表格/代码围栏/公式保真）。脚本接管 `navigator.clipboard.write` 截取，不写系统剪贴板 |
| 侧栏会话列表折叠时不渲染；展开动作（点「主菜单」）在隐藏态也有效 | `-ListChats` / `-BindChat` 先自动展开侧栏 |
| 后台运行 vs 前台 | **等待生成可以完全后台**（实测：发送成功后最小化窗口，回答照常写入 DOM 并完成）；只有**打开页面 / 设置模式 / 按下发送**三个短时刻需要前台 |

**界面语言：核心问答与模型/思考档支持简体中文和英文。** 发送键、停止按钮、复制按钮、模式菜单都有中英双语 fallback；侧栏 `-ListChats`/`-BindChat`、上传、Deep Research 仍按中文标签，英文界面未完全适配。

---

## 速度优化（脚本已内置）

1. **模式快速路径**：picker 已包含目标模型 token 且思考档已是 `高` → 不打开菜单。
2. **账号快速路径**：当前标签已是可用 Gemini 页面且账号匹配 → 不做“先回首页确认、再重开会话”的两次导航（每轮省 10–20 秒）。
3. **自适应轮询**：前 30 秒 1.2 秒/次，30–120 秒 2 秒/次，之后 3 秒/次；不做固定高频刷新。
4. **只在需要时重载**：页面已就绪且锚点正确时不重载。
5. **等待期不抢焦点**：发送成功后默认不激活窗口；只有 120 秒完全无进展才轻激活一次（最多 2 次）。
6. **后台执行**：等待不占前台；用户和 agent 都能继续做别的事。

> 最高思考档本身就会慢。**不要用降低思考档来“提速”**；要快就减少轮次、一次把背景/资料/期望写全。

---

## 硬约束（违反 = 制造重复对话，历史上就是这么坏的）

| 禁止 | 原因 / 正确做法 |
|---|---|
| **发送“看起来失败”时自动重跑同一条命令** | 会重复提问，并可能触发 Gemini 限流。脚本只返回错误；先 `-Status`/浏览器核对，由 agent 决定是否下一轮 |
| **每轮改 session 名**（`xaxis` → `xaxis2`） | 会开出多条重复对话。同一个话题永远用同一个 `-Session` |
| **每轮改 `-Title` / `-GroupTitle`** | 会在浏览器里多长出一个标签分组。分组名和标题一旦建立就粘在 state 里，别动 |
| **同一个话题换文档**（`wedge.md` → `wedge2.md`） | 档案被撕碎。续聊必须复用同一份文档 |
| **并发调用 / 超时后立即重发** | 会双开并互相写坏同一对话。脚本有锁（`exit 12`），别绕 |
| **手写文档头 / 手改文档里的 `conv=` 标记** | 会破坏锚点，导致下一轮认不出原对话 |
| **换账号话题混用** | 会话绑定在具体 Google 账号上（URL 带 `/u/<N>/`）。不要中途改账号续聊同一话题 |
| **把“详见本地文件 X”当上下文** | Gemini 读不到本地文件；必须把完整片段贴进 `-ContextFile` |
| **绕过脚本手工 curl webbridge 做多轮** | 手工路径**没有状态**，必然开新对话。脚本坏了就报错，不要自己发明流程 |

---

## 常用参数

| 参数 | 说明 |
|---|---|
| `-Question` | 问题正文（必填，除非 `-Status`/`-ListModels`/`-ListChats`/`-BindChat`） |
| `-Session` | 讨论 slug。不传时：有 `-DocPath` 就从文档名推导；否则复用当前工作区**最近用过**的讨论 |
| `-DocPath` | Q&A 文档。不传时优先复用 state 里记录的（跨天不拆文件） |
| `-Title` | 文档标题（仅首轮写入；之后从 state 粘住，别改） |
| `-New` | 声明“新讨论”。已有锚点时会被拒绝（`exit 10`） |
| `-ForceNew` | 确认放弃原线程、开新的（旧链接归档进 `convHistory`） |
| `-Status` | 只读列出所有讨论与 LIVE 进度（session / 轮数 / 会话链接 / 账号 / 模式），不碰浏览器 |
| `-CheckNet` | 只做代理/TUN/直连 Gemini 预检；OK → 0，失败 → 16 |
| `-SkipNetworkCheck` | 跳过每轮代理/TUN 预检（已知网络正常时用） |
| `-ListModels` | **只读**枚举当前账号可用的模型/思考档与当前选择；不提问、不改设置 |
| `-SetMode` | 只设置/确认模型与思考档；不提问、不写文档。配合 `-Session`/`-ConvUrl` 复用会话标签 |
| `-ClearPending` | 清理“上次新建未确认”的 pending 标记（配合 `-Session`；可单独使用） |
| `-Json` | 配合 `-ListModels` 输出 JSON |
| `-DryRun` | 只组装并打印最终 prompt，不碰浏览器、不写文档 |
| `-ScopeConfirmed` | 新讨论首轮使用：已和用户确认过背景/目标/约束/资料清单 |
| `-SkipScopeConfirm` | 跳过首轮契约确认（仅限一句话事实问答） |
| `-Background` | 结构化提问的“背景”段 |
| `-Context` | 结构化提问的“资料/代码”正文（短片段） |
| `-ContextFile` | 结构化提问的资料文件（可多个）；完整读入并自动加围栏 |
| `-Expect` | 结构化提问的“期望的回答”段；留空用默认架构/知识要求 |
| `-MaxContextChars` | 结构化提问总长度上限，默认 120000 |
| `-NoCanvasGuard` | 关闭默认附加的“直接正文回答，不要创建 Canvas”指令（一般不需要） |
| `-Progress` | 后台运行时向 stderr 输出心跳；stdout 仍只有回答全文 |
| `-PauseBeforeSend` | 填入问题后等待 N 秒再发送；用于手动 Ctrl+V 粘贴图片/附件（默认 0） |
| `-ProgressSec` | 心跳间隔秒数，默认 20 |
| `-ListChats` | **只读**列出账号侧栏会话（标题 / id / 本地锚定情况） |
| `-BindChat` | 把**已存在的会话**挂到当前讨论：标题关键字、完整链接或裸 id。不带 `-Question` 时只绑定 |
| `-Limit` | `-ListChats` 显示条数，默认 30 |
| `-Account` | 目标 Google 账号 email。**留空 = 自动检测当前登录账号**（默认）；多账号时指定 |
| `-Model` | 首选模型，默认 `4 Neon`；可写模型名或菜单标签 |
| `-Thinking` | 首选思考档，默认 `高`；Ultra 可用 `Deep Think` |
| `-TimeoutSec` | 单轮生成超时，默认 900（最高思考档可能跑数分钟） |
| `-MaxRecover` | 单轮内用会话 URL 重开标签的最大次数，默认 2 |
| `-CloseExtras` | 清理该 session 内不属于本讨论的 gemini 标签 |
| `-ConvUrl` | 显式指定要锚定的已有会话（接管/恢复用） |
| `-GroupTitle` | 浏览器标签组显示名（仅建组时生效） |
| `-NoDedupe` | 保留参数（当前仅影响提示行为），一般不需要 |
| `-Daemon` | daemon 地址。**留空即自动探测**（读 `~/.kimi-webbridge/daemon.addr` → 退回 10086） |

---

## 失败处理：脚本不自动重试（重要）

- **脚本只是工具**：发送/页面失败时，它只返回退出码和 stderr 证据，**不自动重载、不重发、不重开新会话**。下一步由 agent 检查浏览器/会话记录后决定。
- **新建会话 pending**：新建失败会留下 `state\<session>.pending.json`；再次新建会 `exit 18`，不会又开一条。检查后由 agent 决定：
  - 已发出/已回答 → 收结果（`-BindChat`/`-ConvUrl` 或手工整理），再清理；
  - 未发出 → 由 agent 决定 `-ClearPending` 后是否再跑一轮；
  - 放弃旧线程 → `-ForceNew`。
- **发送失败 7/8/9**：先 `-Status` / `-ListChats` / 浏览器核对；必要时 `-BindChat` 接管原会话，不要自动重跑。
- `-MaxRecover` 只用于“标签丢了，按 convUrl 重开标签”，**不是发送重试**。

## 退出码表（脚本真实会返回的；**按表行动，不要自己猜**）

| 码 | 含义 | 你该做什么 |
|---|---|---|
| 0 | 成功 | — |
| 3 | webbridge daemon 不可用 | 跑 `"%USERPROFILE%\.kimi-webbridge\bin\kimi-webbridge.exe" start`；由 agent 确认后再决定是否重跑 |
| 5 | 页面未就绪（登录墙/加载失败/改版） | 检查浏览器；脚本不自动重试，由 agent 决定是否下一轮 |
| 6 | 有锚点但打不开会话页 / 会话为空 | **不要 `-New`**。先 `-Status` 看链接；确认浏览器能打开该链接 |
| 7 | 填入问题失败（发送键闸门超时） | 页面降级/发送键未出现。**脚本不重发**；检查后由 agent 决定 |
| 8 | 发送未核实（12s 内没看到新 user-query） | 先检查浏览器/会话记录（必要时 `-BindChat` 接管）；**不要自动重发** |
| 9 | 生成超时且无回答 | 会话链接已记录；**不要自动重发**；检查会话后由 agent 决定 |
| 10 | 已有讨论线程，拒绝新建 | 去掉 `-New` 重跑；确实要新线程才加 `-ForceNew` |
| 11 | 发送前校验：页面不是锚定会话 | 标签被手动导航走了。不要 `-New`，用 `-ConvUrl` 指回原链接 |
| 12 | 同一 session 已有进程在跑 | 等它跑完，**不要**并发/不要换 session 名绕开 |
| 13 | 参数/文档冲突（含 Attach 匹配不唯一/找不到、ContextFile 不存在、超长） | 按报错信息修正参数 |
| 14 | 未找到/未登录目标账号 | 先在浏览器登录 Google 账号；多账号时用 `-Account` 指定 |
| 15 | 新建讨论未确认首轮契约 | 先与用户核对背景/目标/约束/资料清单，再加 `-ScopeConfirmed` 重跑；一句话事实问答可加 `-SkipScopeConfirm` |
| 16 | 网络/代理预检失败 | 打开 Clash Party、启用 TUN 模式，确认能直连 https://gemini.google.com/；可用 `-CheckNet` 单独诊断，临时跳过用 `-SkipNetworkCheck` |
| 17 | `-SetMode` 后模式未确认 | 看 stderr 的 `picker=`；模型可能不可用/未 rollout，换回 `4 Neon` 或 `-ListModels` 查看可用项 |
| 18 | 上次新建会话未确认（pending 标记） | **不要自动再建**。先检查浏览器里是否已发出/已回答；确认后 `-ClearPending` 或 `-ForceNew` |

---

## 代理 / TUN 预检（每轮自动）

Gemini 网页必须先有可用代理。**每轮发问前脚本自动检查**，失败直接 `exit 16`，不会打开浏览器：

1. `mihomo` / Clash Party 进程在运行；
2. **TUN 网卡 Up**（Clash Party 的 `Mihomo` / `Meta Tunnel`；Tailscale 的 Tunnel 不算）；
3. `curl --noproxy "*" https://gemini.google.com/` 返回 2xx，且页面不含“地区不支持 / not available in your country”。

```powershell
pwsh -File ...ask-gemini.ps1 -CheckNet     # 单独预检：OK → 0；失败 → 16
```

- 代理没开 / TUN 没开 / 节点地区不对 / 节点挂了，都会在预检阶段失败。
- 已知网络正常时可加 `-SkipNetworkCheck` 跳过（不建议默认）。
- 预检只做直连 GET，不读取你的浏览内容。

## 前置条件

- Windows + PowerShell 7
- Clash Party / mihomo 运行中，且开启 **TUN 模式**（脚本每轮自动预检，可用 `-CheckNet` 单独检查）
- Kimi WebBridge daemon 运行中（`kimi-webbridge start`）。地址**自动探测**
- 已在 **Edge / Edge Beta**（或 Chrome/Brave/Vivaldi）登录 Gemini；**界面语言为简体中文或英文**（核心问答/模式双语；侧栏/上传/Deep Research 中文优先）。Edge Beta 的进程名同样是 `msedge`，脚本按前台 PID + Gemini 窗口标题选窗口，不会误激活 stable
- **运行期间浏览器窗口会被脚本短暂激活**（Gemini 网页硬要求，见上文“操作现实”）
- 支持后台执行的 harness（ZCode / openCode 等）；没有后台能力时，长问题请先提醒用户会占前台
- ⚠️ daemon 扩展槽位只能被一个浏览器实例占用；出现 `slot held by` 日志时关掉多余实例

## 文档存放规则

- **默认位置**：当前工作区 `docs/gemini_qa/<日期>-<session>.md`（自动创建目录）
- **项目规则优先**：若工作区 AGENTS.md 规定了文档目录，用 `-DocPath` 显式指定
- 同一话题所有轮次自动追加到同一份文档（`## Q<n>` 递增）
- 文档头由脚本写（标题 + `gemini-discuss` 注释 + 账号/模式/链接行），**AI 不要手写**
- 用户明确要求关闭标签组时调用 webbridge `close_session`；**不主动关闭**

## 文档格式（脚本自动生成）

```markdown
# Gemini 讨论：<标题>（<日期>）

<!-- gemini-discuss: session=<s> conv=https://gemini.google.com/u/<N>/app/<id> account=<email> mode=4 Neon 高 updated=<ts> rounds=<n> -->
- 会话: <s> | 账号: <email> | 模式: 4 Neon 高 | 链接: https://gemini.google.com/u/<N>/app/<id>

## Q1 <时间戳>
**Q:** <结构化提问全文：背景 / 相关资料 / 问题 / 期望的回答>

**A:**
<Gemini 回答全文（Markdown 重建：表格/代码块/列表保真）>
```

## 答案读取与完成判定（机制说明）

- **回答正文（首选）**：Gemini 最后一条回答的「复制」按钮（`button[aria-label="复制"]`）会把回答以 `text/plain` 写进剪贴板，而这个 payload **本身就是 Markdown**（标题、表格、代码围栏、公式 `$O(n^2)$` 都保真）。脚本不碰系统剪贴板：临时接管 `navigator.clipboard.write/writeText`，点击该按钮截取 payload，再恢复原函数；**如果无法接管 write 就不点击**，直接回退 DOM，避免覆盖用户的系统剪贴板。
- **DOM 回退**：如果复制按钮不存在 / payload 为空，则读最后一个 `model-response` 的 `.markdown` 子树 → **DOM→Markdown 重建**（表格、代码围栏、列表、加粗；代码块语言取自 `code-block-decoration`）。DOM 路径对公式可能重复（如 `O(n2)O(n^2)O(n2)`），所以只作兜底。
- **完成判定（2026-11 UI）**：
  1. 最后一条 `model-response` 的 `.response-footer` 带 `complete`（且 `model-response` 数 ≥ `user-query` 数，**且停止按钮不存在**）→ 完成；Deep Research 研究期间 footer 可能提前带 `complete`，必须等「停止回答」消失；
  2. 生成中 = `button[aria-label="停止回答"]` 存在（旧 `.stop-button` 已不存在）；
  3. 只有“确实看到停止按钮、且它已消失”或“旧 UI 没有 response-footer”时，才允许按文本稳定兜底；
  4. **绝不**只凭“文本稳定”收口——最高思考档会在正文中途停顿，实测会提前截断。
  5. 生成前可能出现“停止按钮已消失、正文仍为 0、footer 未 complete”的空窗（实测 17s）；空回答不算完成，脚本继续等到 `complete`。
- 超时兜底只在“本轮确有回答”时才读取（防止把上一轮答案误当本轮）
- Canvas/独立文档卡片：脚本检测最后一条回答的 `.rrc-title`；若出现，会在 stderr 告警并在文档里加注“以上仅为正文摘要”。脚本默认在问题末尾附加“直接正文回答，不要创建 Canvas”（`-NoCanvasGuard` 可关）。

## 维护：改脚本后**必须**跑自检

```powershell
# 一条命令跑完：静态检查 + 检查器自证 + 离线行为回归（不碰浏览器）
pwsh -File "<skill>\tools\selftest.ps1"
# 文档体检（离线）：标记/段落/重复提问检测
pwsh -File "<skill>\tools\verify-docs.ps1" -Roots <项目根>
```

**AI 不要“顺手改脚本”**：优先用现有参数（`-Status` / `-ListModels` / `-ListChats` / `-BindChat` / `-ConvUrl` / `-ForceNew` / `-CloseExtras` / `-DryRun`）解决问题。
确需改代码时，改完**必须**跑 `selftest.ps1` 且全部 PASS 才算完成。

**验证纪律**：不要拿“它记不记得上文”当证据（网页端有对话记忆）；这一轮是否落进目标会话，以 URL 锚点 + 会话记录（user-query 计数）为准。

## 限制

- 依赖 Gemini 网页 DOM：`.ql-editor`（输入）、`button[aria-label="发送"]`、`button[aria-label="停止回答"]`、`model-response`、`.response-footer.complete`、`button.input-area-switch`（模式）。UI 改版时需同步更新脚本与 UI 事实笔记（`notes\ui-facts.md`）
- 脚本本身**不做文件上传**：webbridge 的 `DOM.setFileInputFiles` 被扩展拒绝（`Not allowed`），合成 drop 也不被接收。长代码/多文件用「上传文件/上传文件夹」UI（可配合 computer use）上传后再 `-BindChat`，或用 `-ContextFile`
- 图像/视频上传不在本 skill 的自动化范围；Verilog `.v/.sv` 不在上传 accept 列表，建议改名为 `.txt`/`.md` 或走 `-ContextFile`
- GitHub 仓库导入暂不做（授权/导入流程未验证）；先用 `-ContextFile` 或上传文件替代
- Deep Research 是 UI 勾选模式，报告提取属于尽力而为；以网页端报告为准
- **核心问答/模式支持简体中文和英文**；侧栏 `-ListChats`/`-BindChat`、上传、Deep Research 的英文界面尚未完全适配
- `4 Carbon`（英文 `Code & complex work`）在部分账号可见但可能无法真正选中（tier/rollout）；脚本会 exit 17 并保留当前 picker，默认仍用 `4 Neon`
- **后台运行限制**：页面加载与交互需要“可见”；发送后的等待阶段可以后台
- 模式复核是尽力而为：会话页在隐藏态加载时选择器可能不渲染 → 脚本沿用记录值并告警（会话创建时已确保过模式，且 Gemini 会话保持其自身模式）
- Canvas/独立文档卡片只能读到正文摘要；脚本默认附加“直接正文回答，不要创建 Canvas”指令（`-NoCanvasGuard` 可关），但不能 100% 阻止
- 回答提取优先依赖「复制」按钮的 `text/plain` payload；按钮缺失/改版时回退 DOM→Markdown，DOM 路径对公式可能重复渲染
- Deep Think 为 Ultra 专属；非 Ultra 账号最深 = `4 Neon + 高`
