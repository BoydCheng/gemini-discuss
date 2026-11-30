# Gemini 网页端 UI 事实笔记（维护用）

> 用途：`gemini-discuss` skill 的界面依据。**2026-11-29 复测**（Edge + Kimi WebBridge v2.0.39，Gemini Web 2026-11 版 UI，简体中文界面）。
> 旧版（2026-10-15）的模型/思考档标签已变化，见文末「历史差异」。**改版时以本机实测更新本文件与脚本。**

## 1. 账号与 URL 结构

| 项 | 实测结果 |
|---|---|
| 多账号 | 浏览器登录多个 Google 账号；Gemini 用 `/u/<N>/` 路径区分 |
| 新对话页 | `https://gemini.google.com/u/<N>/app` |
| 会话页 | `https://gemini.google.com/u/<N>/app/<convId>`，convId = 16 位 hex |
| 默认账号页 | `https://gemini.google.com/app`（不带 /u/N，使用浏览器默认账号；**不一定会重定向**到 /u/N） |
| 账号识别 | `[aria-label*="Google 账号"]` 的文案含邮箱；侧栏底部 `sidenav-mavatar-footer` 显示昵称+订阅档 |
| 索引未知 | 从默认页进入时可能一直是 `/app`，脚本记录 `accountIndex = -1`；续聊时从会话 URL 的 `/u/N/` 补全 |

## 2. 模型 / 思考等级（2026-11 版）

- 选择器按钮：`button.input-area-switch`
  - 按钮文本（去空格）：`Neon高`（高）、`Neon`（低/未标注档）
  - aria：`打开模式选择器，当前模式为“Neon 高”`
- **菜单结构（关键变化）**：主标签是“用途”，副标签才是模型名
  - 模型项（`gem-menu-item` 的 `.label` / `.sublabel`）：
    - `自动` / 根据需求调整回答
    - `日常帮助` / `4 Hydrogen`
    - `更深入的分析` / `4 Neon`
  - 分隔线 + `思考等级`（子菜单，中文标签）
    - `低` / 快速、高效
    - `中` / 深度适中
    - `高` / 超级详尽
  - Ultra 账号可能出现 `Deep Think`；非 Ultra 最深 = `4 Neon + 高`
- **新对话页默认档位常常是 `低`**（picker 显示 `Neon`），所以每轮都要确认；不能假设新对话继承上次的 `高`。
- **DOM 事实**：
  - 菜单项 = `gem-menu-item`；`.label`、`.sublabel`、`.selected`、`tabindex`、`class=active`
  - roving tabindex：打开时第一项 `自动` 是 `tabindex=0`/`active`，其余 `-1`
  - **鼠标点击菜单项无效**（trusted 事件序列也不生效）；选择必须键盘导航：`ArrowDown/Up`，`ArrowRight` 进子菜单，`Enter` 提交
  - **hover `思考等级` 可以展开子菜单**（JS `mouseenter`/`mouseover` 即可），用于只读枚举；但**不要用 hover/点击来提交选择**
  - 键盘前提：浏览器窗口必须前台（否则 CDP 按键不投递，无报错）
- 只读枚举（`-ListModels`）：JS `picker.click()` 打开 → 对 `思考等级` 发 `mouseenter`/`mouseover` → 读所有 `gem-menu-item` 的 `label/sublabel/selected/vis` → 关闭（Esc/backdrop）。不改任何选择。
- 选择模型：打开菜单 → 键盘导航到目标主标签（如 `更深入的分析`）→ Enter。
- 选择思考档：打开菜单 → 导航到 `思考等级` → ArrowRight → 下移到 `高` → Enter。

### 2.1 英文界面（同一套 DOM，2026-11 实测）

| 项 | 英文标签 |
|---|---|
| picker | `Neon` / `Neon High`；aria `Open mode picker, currently Neon High` |
| 模型项 | `Auto` / `Everyday help`(4 Hydrogen) / `Deeper analysis`(4 Neon) / `Code & complex work`(4 Carbon) |
| 思考父项 | `Thinking level`（对应中文「思考等级」） |
| 思考档 | `Low` / `Medium` / `High`（对应 低/中/高） |
| 发送 / 停止 / 复制 | `Send` / `Stop response` / `Copy` |

- 脚本已加中英双语 fallback：模型按 sublabel 模型名匹配；思考档 `高↔High`、`中↔Medium`、`低↔Low`；父项自动识别 `思考等级`/`Thinking level`。
- `4 Carbon` 在英文账号可见；实测某账号选择后 picker 仍是 `NeonHigh`（可见但未真正切换，疑似 tier/rollout）。默认仍是 `4 Neon`；`-Model "4 Carbon"` 失败会 exit 17 并保留当前 picker。
- `-SetMode` 不带 `-Session`/`-ConvUrl` 时复用 `gem-browse` 公共标签；带 `-Session` 复用讨论标签。

## 3. 输入与发送

| 项 | 结论 |
|---|---|
| 编辑器 | `div.ql-editor[contenteditable]`（Quill 系），可中文填充 |
| 发送键 | `button[aria-label="发送"]`（在 `.send-button-container` 内，**有输入才渲染**，动画延迟 ~0.5-1.5s） |
| Enter 发送 | 编辑器聚焦时 CDP 真实 Enter 键（keyDown 带 `text:"\r"`）+ keyUp → 立即发送 |
| 发送前闸门 | **必须等发送键出现**（出现 = 应用已登记输入；不出现 = 页面处于降级态） |
| 降级态 | 页面在“隐藏/后台”时加载会导致：输入区不注册输入、会话内容不渲染、发送键永不出现、模式选择器不渲染 → 必须**可见重载** |
| 页面就绪信号 | `input-area` 含 `children-ready`；已有会话 `user-query` 数量>0；模式选择器在场 |
| 发送确认 | `user-query` 数量 +1（DOM）；**绝不能盲重试**（实测盲重试导致同一问题发出 3 次） |
| 降级恢复 | 强制激活（AttachThreadInput 组合拳）+ 重载会话 URL（保持可见），再重试 |
| 窗口激活 | 先 `Page.bringToFront`（标签成为窗口活动标签 → 标题含 `Gemini`）→ 按标题找窗口 → `AttachThreadInput + BringWindowToTop + SetForegroundWindow`（可绕过 Windows 前台锁）；仍失败才用最小化+还原 |
| 可见性观察 | `document.visibilityState` / `document.hasFocus()`；窗口被抢焦点后 vis 变 hidden；加载/发送关键期需反复激活 |

## 4. 生成完成与答案读取（2026-11 版）

| 项 | 结论 |
|---|---|
| 生成中按钮 | `button[aria-label="停止回答"]`（旧 `.stop-button` **已不存在**；不要再依赖它） |
| 完成信号 | 最后一条 `model-response` 的 `.response-footer` 带 `complete`（如 `response-footer gap has-thoughts complete`） |
| 生成中 footer | `response-footer animated gap has-thoughts`（无 `complete`） |
| 易误判信号 | `structured-content-container` 的 `processing-state-visible` **完成后仍然存在**，不能当“生成中”；`loading-content-spinner-container` 也常驻 DOM |
| 思考中 DOM | `thinking-dots-animation`、`thinking-container`、`animated-thinking-content`；正文可能长时间为 0 字符 |
| 回答节点 | `model-response`（当前轮 = 最后一个）；正文在 `.markdown` 内 |
| 读取方式 | **DOM→Markdown 重建**：表格→`\| … \|`、代码块→围栏、列表、加粗、链接 |
| 代码语言 | 代码块头部 `div.code-block-decoration span`；正文 `pre > code[data-test-id=code-content]` |
| 复制按钮 | 每条 `model-response` 的操作行里有 `button[aria-label="复制"]`（tooltip 文案「复制回答」） |
| 复制 payload | `navigator.clipboard.write` 写入 `ClipboardItem`，类型 `text/html` + `text/plain`；**`text/plain` 本身就是 Markdown**（标题、表格、`\`\`\`` 代码围栏、公式 `$O(n^2)$` 都保真） |
| 复制抓取方式 | 临时接管 `navigator.clipboard.write/writeText` → `btn.click()` → 读 payload → 恢复原函数。实测 `btn.click()` 即可触发，无需 trusted 事件；**不碰系统剪贴板**。安全闸：若无法接管 `write` 就不点击，直接回退 DOM |
| 复制 vs DOM | 实测 Q1 表格：复制 plain 3860 字符 ≈ DOM 版 3849；Q4 Python 代码：复制为 `\`\`\`python` + `$O(n^2)$`，DOM 版语言是 `Python` 且公式重复成 `O(n2)O(n^2)O(n2)`。**优先用复制 payload，DOM 作兜底** |
| Canvas / 独立文档 | 回答可能生成 Canvas 卡片：`model-response .rrc-header .rrc-title`（标题）。**卡片正文不在 `.markdown` 里**，脚本只能读到正文摘要；默认 `-Expect` 已要求“直接回答，不要创建 Canvas” |
| 实测耗时 | 4 Neon 高 + 结构化架构问题（含 1 个 md 资料文件）：正文 ~3.8k 字符，**约 76 秒**；6 条清单追问：~1k 字符，**约 30 秒**；3 条要点：339 字符，**约 21 秒**。方差大，按 1–10 分钟规划 |
| 空窗期 | 生成前可能出现“停止按钮已消失、正文仍为 0、footer 未 complete”的空窗（实测 17s）；脚本不会接受空回答，会继续等到 `complete` |
| 后台等待 | 发送成功后最小化窗口：回答仍会写入 DOM 并完成（2026-10-19 / 2026-11-29 实测）→ 等待期无需前台、无需激活 |

## 5. 侧栏与会话列表（-ListChats / -BindChat 依据）

- 会话项 = `a[href="/u/<N>/app/<id>"]`（可见时）；标题取 `innerText`
- **列表是“展开时懒创建”的**：侧栏折叠时 DOM 里没有链接
- 展开动作：点击 `button[aria-label="主菜单"]`（**副作用在隐藏态也有效**；展开后列表立即出现）
- 展开态标记：存在 `button[aria-label="关闭边栏"]`；折叠态可能同时存在多个侧栏组件（`打开边栏`/`关闭边栏` 并存），不要只靠按钮判断展开
- 列表内容是异步水合的：展开后仍需轮询等待链接出现（可见时更快）

## 6. 其他事实

- Kimi WebBridge 扩展装在 **Edge**（`%LOCALAPPDATA%\Microsoft\Edge\User Data\Default\Extensions\` 下）
- **Edge Beta 也支持**：进程名同样是 `msedge.exe`，路径在 `...\Edge Beta\Application\msedge.exe`；扩展目录在 `%LOCALAPPDATA%\Microsoft\Edge Beta\User Data\Default\Extensions\`。窗口选择必须按 **前台 PID + 标题含 Gemini**，不能只按进程名，否则 Edge stable/Beta 并存时会激活错窗口
- webbridge `fill` 的 contenteditable 实现 = focus + 全选 + `execCommand('insertText')`（回退 textContent+input 事件）
- 通过 webbridge `cdp` 可用：`Runtime.evaluate`、`Page.bringToFront`、`Input.dispatchKeyEvent`、`Input.dispatchMouseEvent`、`Input.insertText`
- `Browser.getWindowForTarget` 不可用（扩展侧不支持浏览器级方法）
- 页面加载时若标签在后台：内容/输入区初始化不完整（多次复现）——"保持可见"是操作前提
- **原生 curl 输出要按 UTF-8 解码**：中文 Windows + PowerShell 7 若 `[Console]::OutputEncoding` 不是 UTF-8，页面中文会变乱码并可能破坏 JSON 解析。脚本已在启动时固定 UTF-8；selftest 父进程也需同样设置。

## 7. 上传 / 导入 / Deep Research（2026-11）

| 项 | 实测 |
|---|---|
| 工具按钮 | `button[aria-label="上传和工具"]`（composer 左侧的 `+`/工具图标） |
| 上传文件 | 菜单项 `gem-menu-item`，aria `上传文件. 文档、数据、代码文件`；打开菜单后 DOM 出现 3 个 `input[type=file].hidden-file-input`（`multiple`，accept 覆盖文本/代码/文档/表格/zip，**不含 `.v`/`.sv`**） |
| 从云端硬盘添加 | `gem-menu-item`，aria `从云端硬盘添加. 表格、文档、幻灯片` |
| 更多上传选项 | `gem-menu-item`，`aria-haspopup="menu"`；hover 展开子菜单（Google 相册 / 笔记本 / 导入代码） |
| 导入代码 | 子菜单项；点击后打开 `cdk-overlay-pane.mat-mdc-dialog-panel`，标题「导入代码」，输入框 aria `GitHub 代码库或分支网址`，按钮：`取消代码导入` / `导入` / `上传文件夹`。填 GitHub URL 后会显示「代码库: owner/repo / 分支: （默认）」；随后弹出「关联 GitHub？」授权对话框（不用了 / 关联）。**GitHub 导入暂不纳入主流程** |
| 上传的脚本限制 | `DOM.setFileInputFiles`（CDP）被扩展拒绝：`Not allowed`；合成 `DragEvent` + `DataTransfer` 也不被 Gemini 接收。**不要尝试绕过，改用 UI/computer use** |
| Deep Research | `gem-menu-item`，`role="menuitemcheckbox"`，`aria-description="获取详细报告"`；点击后 composer 出现「Deep Research」chip 和底部「来源 / 文件」按钮。菜单项 `aria-checked` 可能因重渲染读回 false，以 body 文本/chip 为准 |
| Deep Research 来源 | 底部「来源」按钮 aria 为 `来源，已选择 Google 搜索`；点开弹窗「选择一个或多个来源」：搜索（默认勾选）/ Gmail / 云端硬盘 / 对话 / 启用关联的应用。**用搜索即可，不必上传文件** |
| Deep Research 发送后 | 先出**研究方案**（研究网站 / 分析结果 / 生成报告 + 「修改方案」「开始研究」，可能 1–3 分钟）；点「开始研究」会发送一条 user 消息“开始研究”，模型回“很好。”后页面显示“正在研究 N 个网站…” → “正在撰写您的报告…” → 报告。研究期间 `stop=true`，`response-footer` 可能已带 `complete`（实测 doneFooter=true 且 stop=true）——不能只看 footer，必须等停止按钮消失 |
| Deep Research 报告 | 完成后进入 `deep-research-immersive-panel`（在 `immersive-panel` / `chat-window.lm-canvas-styling` 内），工具栏有 `目录菜单` / `分享和导出` / `创建`；正文带 `报告中使用的来源` / `已浏览但未使用的来源`。**报告不在普通 `model-response .markdown` 里**，普通 `Get-AnswerText` 提取不到；可从面板 `innerText` 读，或在 UI 里「分享和导出」 |
| Canvas | `gem-menu-item`，`role="menuitemcheckbox"`，`aria-description="编写代码、撰写内容或制作幻灯片"`；本 skill 默认不启用，并要求模型不要创建 Canvas |
| 在 Google 上搜索 | `gem-menu-item`，`role="menuitemcheckbox"`，`aria-checked` 表示开关 |

## 8. 历史差异（2026-10-15 版，仅供回滚对照）

| 项 | 2026-10 | 2026-11 |
|---|---|---|
| 模型项 | `3.5 Flash-Lite` / `3.8 Flash` / `3.1 Pro` / `4 Argon` | `自动` / `日常帮助`(4 Hydrogen) / `更深入的分析`(4 Neon) |
| 思考档 | `低点` / `中等` / `高点` | `低` / `中` / `高` |
| 生成中 | `.stop-button` | `button[aria-label="停止回答"]` |
| 完成 | 文本稳定 + stop 消失 | `response-footer.complete`（主）+ stop 消失（辅） |
| 默认档 | 可能是 `Gemini自动` | 新对话常见 `4 Neon + 低`，需脚本确保 `高` |
