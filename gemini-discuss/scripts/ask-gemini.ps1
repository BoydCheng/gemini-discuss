#!/usr/bin/env pwsh
<#
.SYNOPSIS
  与网页版 Gemini 完成一轮问答（真实浏览器 via Kimi WebBridge）。v2（2026-11-29：4 Neon + 高、结构化提问、后台进度）
.DESCRIPTION
  连续性设计（与 chatgpt-discuss 相同的身份模型）:
    * 一个讨论的唯一身份 = Gemini 会话 URL https://gemini.google.com/u/<N>/app/<id>
      —— 持久化在 state\<session>.json，并回写进文档头的 gemini-discuss 注释。
    * 浏览器标签组（webbridge session）只是执行通道：标签丢了拿 convUrl 重开即可。
    * -New 幂等：锚点已存在时拒绝新建（exit 10），确认要开新线程必须显式 -ForceNew。
    * 发送前硬校验 location.href 必须属于锚定会话（exit 11）。
    * 文档头由本脚本写（含链接/账号/模式），不需要也不允许 AI 手写。

  Gemini 特有交互层（本机实测结论，详见 notes\2026-10-15-recon.md）:
    * 多账号：用 /u/<N>/ 路径区分。-Account 留空时自动检测浏览器当前登录账号；
   指定邮箱时首次自动扫描索引（并兜底默认账号页）。
    * 页面必须在“可见”状态下加载/交互：窗口被后台化时输入区不注册输入、会话不渲染。
      → 强制激活（minimize+restore+SetForegroundWindow + CDP Page.bringToFront）
    * 发送闸门：fill 后必须等 button[aria-label="发送"] 出现才按 Enter；
      发送结果用 user-query 数量核实，绝不盲重试（避免重复提问）。
    * 模式选择器（模型/思考等级）只认键盘导航（roving tabindex：
      ArrowDown/Up + ArrowRight 进子菜单 + Enter 提交）；鼠标点击菜单项无效。
    * 答案读取 = DOM→Markdown 重建（表格/代码块/列表/加粗保真），完成判定 =
      新 model-response + 文本长度稳定 + stop 按钮消失。
.PARAMETER Question
  要问的问题（支持中文）。
.PARAMETER Session
  讨论标识（slug）。不传时: 有 -DocPath 就从文档名推导；否则复用当前工作区最近用过的讨论。
.PARAMETER DocPath
  Q&A 追加写入的 Markdown 文档。不传时: 优先复用该 session 已记录的文档（跨天不拆文件）。
.PARAMETER Title
  文档标题（仅首轮写入）。
.PARAMETER GroupTitle
  浏览器标签组显示名（仅建组时生效）。
.PARAMETER ConvUrl
  显式指定要锚定的已有会话（https://gemini.google.com/u/<N>/app/<id>）。恢复/接管时用。
.PARAMETER New
  声明“这是一个新讨论线程”。若该 session 已有锚点 → 拒绝（exit 10）。不加也能正常跑。
.PARAMETER ForceNew
  确认要放弃原线程、开一个新的（旧链接进 history 归档）。
.PARAMETER Status
  只读列出所有已记录的讨论（不碰浏览器、不加锁）后退出。
.PARAMETER CloseExtras
  关闭该 session 内所有“不属于本讨论”的 gemini.google.com 标签。
.PARAMETER NoDedupe
  保留（当前仅影响提示行为）。
.PARAMETER TimeoutSec
  单轮生成超时（秒），默认 600。
.PARAMETER MaxRecover
  单轮内“标签丢失用 convUrl 重开”的最大次数，默认 2。
.PARAMETER Daemon
  webbridge daemon 地址。留空 = 自动探测（daemon.addr → 默认 http://127.0.0.1:10086）。
.PARAMETER ListChats
  只读：列出 Gemini 账号里的会话（标题 / 会话 id / 本地锚定情况）。不提问、不改文档。
.PARAMETER Attach
  把“已存在的会话”挂到当前讨论：给标题关键字（模糊匹配）或直接给 /app/<id>。
  配合 -Session/-DocPath 使用；不带 -Question 时只做绑定不发问。
.PARAMETER Limit
  -ListChats 显示多少条，默认 30。
.PARAMETER Account
  目标 Google 账号 email。留空 = 自动检测浏览器当前登录的 Gemini 账号。
.PARAMETER Model
  首选模型（可写模型名 "4 Neon" / "4 Hydrogen"，也可写菜单标签 "更深入的分析"）。
  默认 "4 Neon"；菜单缺失时按内置偏好列表自动降级。
.PARAMETER Thinking
  首选思考等级。默认 "高"（当前 Pro 账号的最高档）；Ultra 的 "Deep Think" 可用 -Thinking 显式指定。
  菜单缺失时自动降级。
.PARAMETER ListModels
  只读：打开模型/思考档菜单，列出当前账号可用的模型、思考档与当前选择后退出。不提问、不改文档。
  加 -Json 输出机器可读结果。
.PARAMETER Json
  配合 -ListModels，输出 JSON。
.PARAMETER DryRun
  只组装并打印最终提问全文（含结构化模板），不碰浏览器、不写文档。用于发问前核对上下文。
.PARAMETER ScopeConfirmed
  新建讨论时使用：确认已经和用户核对过“背景 / 目标 / 硬约束 / 资料与代码清单”。
  没有它（且没有 -SkipScopeConfirm）时拒绝新建（exit 15）。后续轮次不会再次要求。
.PARAMETER SkipScopeConfirm
  跳过首轮契约确认（仅限一句话事实问答；架构/代码/研究类问题不要用）。
.PARAMETER CheckNet
  只做网络/代理预检（mihomo 进程 + TUN 网卡 Up + 直连 Gemini 不提示地区不支持）。
  通过 exit 0，失败 exit 16。不碰浏览器。
.PARAMETER SetMode
  只设置/确认模型与思考档，不提问、不写文档。配合 -Session 复用该讨论标签，或 -ConvUrl 指定会话；
  都不给时用当前 Gemini 标签/首页。成功输出 OK model=... thinking=... picker=...；未确认 exit 17。
.PARAMETER ClearPending
  清除“上次新建会话未确认”的 pending 标记。配合 -Session 使用；不带 -Question 时只清理并退出。
  新建失败后不要盲目重跑；先检查浏览器里是否已发出/已回答，再决定 -ClearPending 或继续。
.PARAMETER SkipNetworkCheck
  跳过每轮的代理/TUN 预检（已知网络正常时用；不建议默认）。
.PARAMETER Background
  结构化提问的「背景」段：系统/目标/约束/已尝试方案/要做的决策。
.PARAMETER Context
  结构化提问的「相关资料 / 代码」段正文（小片段直接传；大段请用 -ContextFile）。
.PARAMETER ContextFile
  结构化提问的资料文件（可多个，逗号分隔）；脚本按文件类型加代码围栏，内容完整读入。
.PARAMETER Expect
  结构化提问的「期望的回答」段。留空时使用架构/知识方案的默认要求（结论→理由→取舍风险→落地步骤）。
.PARAMETER MaxContextChars
  结构化提问总长度上限，默认 120000 字符。超过则 exit 13（避免把超长文本灌进编辑器）。
.PARAMETER NoCanvasGuard
  关闭默认附加的“请直接在对话正文回答，不要创建 Canvas / 独立文档”指令。
  默认开启：Canvas 正文不在 .markdown 里，脚本只能读到摘要。
.PARAMETER Progress
  后台运行时向 stderr 输出心跳（stdout 仍只有回答全文）；同时写 state\<session>.progress.json 供 -Status 查看。
.PARAMETER ProgressSec
  心跳间隔秒数，默认 20。
.PARAMETER TimeoutSec
  单轮生成超时（秒），默认 900（最高思考档可能跑数分钟）。
.EXITCODES
   0  成功
   3  webbridge daemon 不可用
   5  Gemini 页面未就绪（登录墙/加载失败/改版）
   6  有锚点却既拿不到标签、也打不开会话页
   7  填入问题失败（fill 成功但发送键闸门超时）
   8  发送失败（已核实：会话里没有新提问）
   9  生成超时且无可用回答
  10  拒绝新建：该 session 已有讨论线程（要开新线程请加 -ForceNew）
  11  发送前校验失败：当前页面不是锚定会话
  12  同一 session 已有另一个 ask-gemini 进程在跑
  13  参数/文档冲突
  14  目标账号未就绪（浏览器里找不到 -Account 指定的 Google 账号）
  15  新建讨论未确认首轮契约（确认后加 -ScopeConfirmed，或一句话问答加 -SkipScopeConfirm）
  16  网络/代理预检失败（Clash Party 未运行 / TUN 未开 / 直连 Gemini 地区不支持）
  17  -SetMode 后模式未确认（模型/思考档没有同时设置成功）
  18  上次新建会话未确认（有 pending 标记）；先检查浏览器，再 -ClearPending 或 -ForceNew
  19  Gemini 限流/额度耗尽；脚本不会自动重试，等额度恢复或由 agent 决定
.EXAMPLE
  pwsh -File ask-gemini.ps1 -Question "请介绍Modbus" -Session modbus-101 -New -ScopeConfirmed -Title "Modbus 入门"
.EXAMPLE
  pwsh -File ask-gemini.ps1 -Question "那 CRC 呢？" -Session modbus-101
.EXAMPLE
  pwsh -File ask-gemini.ps1 -Question "1+1 等于几？" -Session quick-q -New -SkipScopeConfirm
.EXAMPLE
  pwsh -File ask-gemini.ps1 -ListModels
.EXAMPLE
  pwsh -File ask-gemini.ps1 -Session arch -Question "DMA 还是中断？" -Background "边缘采集节点" -ContextFile .\adc.c -Expect "结论先行，表格对比" -DryRun
.EXAMPLE
  pwsh -File ask-gemini.ps1 -Status
#>
param(
  [string]$Question = "",
  [string]$Session = "",
  [string]$DocPath = "",
  [string]$Title = "",
  [string]$GroupTitle = "",
  [string]$ConvUrl = "",
  [switch]$New,
  [switch]$ForceNew,
  [switch]$Status,
  [switch]$CheckNet,
  [switch]$SetMode,
  [switch]$SkipNetworkCheck,
  [switch]$ClearPending,
  [switch]$CloseExtras,
  [switch]$NoDedupe,
  [int]$TimeoutSec = 900,
  [int]$MaxRecover = 2,
  [string]$Daemon = "",
  [switch]$ListChats,
  [string]$Attach = "",
  [int]$Limit = 30,
  [string]$Account = "",
  [string]$Model = "4 Neon",
  [string]$Thinking = "高",
  [switch]$ListModels,
  [switch]$Json,
  [switch]$DryRun,
  [switch]$ScopeConfirmed,
  [switch]$SkipScopeConfirm,
  [string]$Background = "",
  [string]$Context = "",
  [string[]]$ContextFile = @(),
  [string]$Expect = "",
  [int]$MaxContextChars = 120000,
  [switch]$NoCanvasGuard,
  [switch]$Progress,
  [int]$ProgressSec = 20
)

$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $false
# 原生 curl 输出按 UTF-8 解码（否则中文 Windows 上页面文本会变乱码，甚至破坏 JSON）
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$GEMINI_HOST = "gemini.google.com"
$SKILL_DIR  = Split-Path $PSScriptRoot -Parent
$STATE_DIR  = if ($env:GEMINI_DISCUSS_STATE) { $env:GEMINI_DISCUSS_STATE } else { Join-Path $env:LOCALAPPDATA "gemini-discuss\state" }

# 偏好列表：第一项给 -Model/-Thinking 参数覆盖；其余为自动降级顺序（越靠前越“深”）
# 2026-11-29 UI：菜单 label 是用途（自动/日常帮助/更深入的分析），sublabel 才是模型名（4 Hydrogen/4 Neon）
# 偏好按“模型名”匹配，不依赖菜单文案，改版后仍然可读。
$MODEL_PREF    = @($Model, "4 Neon", "4 Carbon", "4 Argon", "3.1 Pro", "3.8 Flash", "3.5 Flash-Lite", "4 Hydrogen") | Where-Object { $_ } | Select-Object -Unique
$THINKING_PREF = @($Thinking, "Deep Think", "高", "高点", "High", "中", "中等", "Medium", "低", "低点", "Low") | Where-Object { $_ } | Select-Object -Unique

# ============================ 基础设施 ============================

function Ensure-Dir { param([string]$Path) if ($Path -and -not (Test-Path $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null } }
function Write-Utf8 { param([string]$Path, [string]$Text) Ensure-Dir (Split-Path $Path -Parent); [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false))) }
function Read-Text { param([string]$Path) if (Test-Path $Path) { return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) } return $null }

# ---------------------------- 网络 / 代理预检 ----------------------------
# 前提：Clash Party/mihomo 在跑 + TUN 网卡 Up + 直连 Gemini 不提示地区不支持。
# 直连用 curl --noproxy "*"：绕过系统 HTTP 代理，但仍然走 TUN 路由。
function Test-GeminiNetwork {
  $procs = @(Get-Process -Name mihomo, 'Clash Party', 'clash-meta', 'clash' -ErrorAction SilentlyContinue)
  if ($procs.Count -eq 0) {
    return @{ ok = $false; reason = 'mihomo / Clash Party 进程未运行' }
  }
  $tun = $null
  try {
    $tun = Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | Where-Object {
      $_.Status -eq 'Up' -and (
        $_.InterfaceDescription -match 'Meta Tunnel|Wintun|WinTun|\bTUN\b' -or
        $_.Name -match 'Mihomo|Clash'
      )
    } | Select-Object -First 1
  } catch {}
  if (-not $tun) {
    return @{ ok = $false; reason = '未检测到 Up 状态的 TUN 网卡（需要 Clash Party 的 TUN/Meta Tunnel）' }
  }

  $tmp = Join-Path $env:TEMP ("gem-net-" + [guid]::NewGuid().ToString("N") + ".html")
  try {
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36'
    $curlArgs = @('-s', '-L', '-m', '25', '--noproxy', '*', '-A', $ua, '-o', $tmp, '-w', '%{http_code}', 'https://gemini.google.com/')
    $code = & curl.exe @curlArgs 2>$null
    $curlExit = $LASTEXITCODE
    $body = if (Test-Path $tmp) { [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8) } else { '' }
    if ($curlExit -ne 0) {
      return @{ ok = $false; reason = "curl 直连 Gemini 失败（exit $curlExit）" }
    }
    if ($code -notmatch '^2\d\d$') {
      return @{ ok = $false; reason = "Gemini 返回 HTTP $code" }
    }
    if ($body -match 'not currently supported|not available in your country|unsupported region|地区不支持|当前地区不可用|在您所在的地区|Gemini 目前不支持') {
      return @{ ok = $false; reason = 'Gemini 提示当前地区不支持（代理节点/地区不对）' }
    }
    if ($body -notmatch 'Gemini') {
      return @{ ok = $false; reason = '返回页面不是 Gemini（可能被劫持、登录墙或网络异常）' }
    }
    return @{ ok = $true; reason = "HTTP $code | TUN=$($tun.Name) | 进程=$($procs[0].ProcessName)" }
  } finally {
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
  }
}
function Assert-GeminiNetwork {
  if ($SkipNetworkCheck) {
    Write-Warning "已跳过代理/TUN 预检（-SkipNetworkCheck）"
    return
  }
  $r = Test-GeminiNetwork
  if (-not $r.ok) {
    Fail 16 ("网络/代理预检失败: " + $r.reason +
      "。请打开 Clash Party、启用 TUN 模式，并确认能直接访问 https://gemini.google.com/；" +
      "临时跳过用 -SkipNetworkCheck。")
  }
  Write-Warning ("网络预检通过: " + $r.reason)
}

$script:LockSession = $null
$script:ProgressPath = $null
$script:ProgressSession = $null
$script:ProgressModel = ""
function Write-RoundProgress {
  # 轻量进度文件：供后台运行时的 -Status 查看；不参与身份锚点
  param(
    [string]$Phase,
    [int]$ElapsedSec = 0,
    [int]$AnswerChars = 0,
    [int]$Mr = 0,
    [int]$Uq = 0,
    [bool]$Stop = $false,
    [bool]$Done = $false,
    [string]$ErrorText = ""
  )
  if (-not $script:ProgressPath) { return }
  $obj = @{
    session    = $script:ProgressSession
    phase      = $Phase
    elapsedSec = $ElapsedSec
    answerChars = $AnswerChars
    model      = $script:ProgressModel
    mr         = $Mr
    uq         = $Uq
    stop       = $Stop
    done       = $Done
    pid        = $PID
    error      = $ErrorText
    updated    = (Get-Date).ToString("s")
  }
  try { Write-Utf8 $script:ProgressPath ($obj | ConvertTo-Json -Compress) } catch {}
}
function Release-Lock {
  if ($script:LockSession) {
    Remove-Item (Join-Path $STATE_DIR "$($script:LockSession).lock") -Force -ErrorAction SilentlyContinue
    $script:LockSession = $null
  }
}
function Fail {
  param([int]$Code, [string]$Message)
  try { Write-RoundProgress -Phase "error" -ErrorText $Message } catch {}
  [Console]::Error.WriteLine("ERROR[$Code] $Message")
  Release-Lock
  exit $Code
}

function Get-ConvId {
  param([string]$Url)
  if (-not $Url) { return $null }
  $m = [regex]::Match($Url, 'gemini\.google\.com/(?:u/\d+/)?app/([0-9a-f]{8,})')
  if ($m.Success) { return $m.Groups[1].Value }
  return $null
}
function Get-CanonicalConvUrl {
  param([string]$Url, [int]$AcctIndex = -1)
  $id = Get-ConvId $Url
  if (-not $id) { return $null }
  $n = $AcctIndex
  if ($n -lt 0) {
    $m = [regex]::Match($Url, 'gemini\.google\.com/u/(\d+)/app/')
    if ($m.Success) { $n = [int]$m.Groups[1].Value }
  }
  if ($n -lt 0) { return "https://$GEMINI_HOST/app/$id" }
  return "https://$GEMINI_HOST/u/$n/app/$id"
}
function Get-HomeUrl {
  param([int]$AcctIndex = -1)
  if ($AcctIndex -lt 0) { return "https://$GEMINI_HOST/app" }
  return "https://$GEMINI_HOST/u/$AcctIndex/app"
}

# ============================ 状态（SSOT） ============================

function Get-StatePath { param([string]$S) Join-Path $STATE_DIR "$S.json" }
function Read-DiscussState {
  param([string]$S)
  $raw = Read-Text (Get-StatePath $S)
  if (-not $raw) { return $null }
  try { return ($raw | ConvertFrom-Json) } catch { return $null }
}
function Write-DiscussState {
  param([string]$S, $Obj)
  Ensure-Dir $STATE_DIR
  Write-Utf8 (Get-StatePath $S) ($Obj | ConvertTo-Json -Depth 8)
}
function Get-AllStates {
  if (-not (Test-Path $STATE_DIR)) { return @() }
  $out = @()
  foreach ($f in (Get-ChildItem $STATE_DIR -Filter "*.json" -File -ErrorAction SilentlyContinue)) {
    if ($f.Name -like "*.progress.json" -or $f.Name -like "*.pending.json") { continue }   # 进度/待确认标记不是讨论状态
    $raw = Read-Text $f.FullName
    if (-not $raw) { continue }
    try { $out += ($raw | ConvertFrom-Json) } catch { Write-Warning "state 文件解析失败，已跳过: $($f.Name)" }
  }
  return $out
}
function Acquire-Lock {
  param([string]$S)
  Ensure-Dir $STATE_DIR
  $p = Join-Path $STATE_DIR "$S.lock"
  if (Test-Path $p) {
    $info = $null
    try { $info = (Read-Text $p) | ConvertFrom-Json } catch {}
    $stale = $true
    if ($info -and $info.pid) {
      $alive = $false
      try { $alive = [bool](Get-Process -Id ([int]$info.pid) -ErrorAction Stop) } catch { $alive = $false }
      $ageMin = 999
      try { $ageMin = ((Get-Date) - ([datetime]$info.time)).TotalMinutes } catch {}
      if ($alive -and $ageMin -lt 30) { $stale = $false }
    }
    if (-not $stale) { return $false }
    Write-Warning "发现陈旧锁文件（持有进程已退出），清理后继续"
    Remove-Item $p -Force -ErrorAction SilentlyContinue
  }
  Write-Utf8 $p (@{ pid = $PID; time = (Get-Date).ToString("o"); session = $S } | ConvertTo-Json -Compress)
  $script:LockSession = $S
  return $true
}

# ============================ 文档 ============================

$META_RE = '<!--\s*gemini-discuss:\s*([^>]*?)-->'
function Get-DocMarker {
  param([string]$Path)
  $txt = Read-Text $Path
  if (-not $txt) { return $null }
  $m = [regex]::Match($txt, $META_RE)
  if (-not $m.Success) { return $null }
  $out = @{}
  foreach ($kv in ($m.Groups[1].Value -split '\s+')) {
    if ($kv -match '^([^=]+)=(.*)$') { $out[$matches[1]] = $matches[2] }
  }
  return $out
}
function Get-DocRoundCount {
  param([string]$Path)
  if (-not (Test-Path $Path)) { return 0 }
  return (Select-String -Path $Path -Pattern '^## Q\d+' -ErrorAction SilentlyContinue | Measure-Object).Count
}
function Write-DocHeader {
  param([string]$Path, [string]$DocTitle, [string]$S, [string]$Curl, [string]$Acct, [string]$Mode)
  $now = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  $h = @()
  $h += "# Gemini 讨论：$DocTitle（$(Get-Date -Format yyyy-MM-dd)）"
  $h += ""
  $h += "<!-- gemini-discuss: session=$S conv=$Curl account=$Acct mode=$Mode created=$now updated=$now rounds=0 -->"
  $h += "- 会话: $S | 账号: $Acct | 模式: $Mode | 链接: $Curl"
  $h += ""
  Write-Utf8 $Path ($h -join "`r`n")
}
function Update-DocMarker {
  param([string]$Path, [string]$S, [string]$Curl, [string]$Acct, [string]$Mode, [int]$Rounds)
  $txt = Read-Text $Path
  if (-not $txt) { return }
  $now = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
  $newMarker = '<!-- gemini-discuss: session=' + $S + ' conv=' + $Curl + ' account=' + $Acct + ' mode=' + $Mode + ' updated=' + $now + ' rounds=' + $Rounds + ' -->'
  if ([regex]::IsMatch($txt, $META_RE)) {
    $txt = $txt -replace $META_RE, $newMarker
  } else {
    $lines = $txt -split "`r?`n"
    $head = @($lines[0], "", $newMarker)
    $txt = ($head + ($lines | Select-Object -Skip 1)) -join "`r`n"
  }
  $txt = [regex]::Replace($txt, '(?m)^- 会话: .*$', ("- 会话: $S | 账号: $Acct | 模式: $Mode | 链接: $Curl"))
  Write-Utf8 $Path $txt
}

# ============================ 结构化提问 ============================

function Build-QuestionText {
  # 结构化提问：背景 / 相关资料（完整片段） / 问题 / 期望的回答。
  # 目的：让网页端 Gemini 在不读本地文件的前提下拿到自包含上下文，减少来回追问。
  param(
    [string]$Q,
    [string]$Bg,
    [string]$Ctx,
    [string[]]$CtxFiles,
    [string]$ExpectText,
    [int]$MaxChars
  )
  $parts = New-Object System.Collections.Generic.List[string]
  if ($Bg) { $parts.Add("## 背景`r`n$Bg") }

  $blocks = New-Object System.Collections.Generic.List[string]
  if ($Ctx) { $blocks.Add("### 片段`r`n$Ctx") }
  $langMap = @{
    'ps1' = 'powershell'; 'psm1' = 'powershell'; 'cs' = 'csharp'; 'py' = 'python'
    'js' = 'javascript'; 'ts' = 'typescript'; 'c' = 'c'; 'h' = 'c'; 'cpp' = 'cpp'; 'hpp' = 'cpp'
    'json' = 'json'; 'xml' = 'xml'; 'yaml' = 'yaml'; 'yml' = 'yaml'; 'md' = 'markdown'
    'txt' = 'text'; 'sh' = 'bash'; 'bat' = 'batch'; 'cmd' = 'batch'; 'sql' = 'sql'
  }
  foreach ($f in @($CtxFiles)) {
    if (-not $f) { continue }
    $full = [IO.Path]::GetFullPath($f)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { Fail 13 "ContextFile 不存在: $f" }
    $content = [IO.File]::ReadAllText($full, [Text.Encoding]::UTF8)
    $ext = [IO.Path]::GetExtension($full).TrimStart('.').ToLower()
    $lang = if ($langMap.ContainsKey($ext)) { $langMap[$ext] } else { $ext }
    # 围栏长度必须大于内容里最长的反引号串（否则 .md 里的 ``` 会提前闭合外框）
    $maxTicks = 3
    foreach ($tm in [regex]::Matches($content, '`+')) { if ($tm.Length -ge $maxTicks) { $maxTicks = $tm.Length + 1 } }
    $fence = [string]::new([char]96, $maxTicks)
    $blocks.Add("### 文件: $full`r`n$($fence)$($lang)`r`n$content`r`n$($fence)")
  }
  if ($blocks.Count -gt 0) { $parts.Add("## 相关资料 / 代码`r`n" + ($blocks -join "`r`n`r`n")) }

  $parts.Add("## 问题`r`n$Q")
  if (-not $ExpectText) {
    $ExpectText = "请按架构与知识方案来回答：先给结论；再给关键理由、取舍与风险；最后给可落地步骤。需要比较时用表格。请直接在本轮对话正文中完整回答，不要创建 Canvas / 独立文档 / artifact。不要展开与本问题无关的实现细节。"
  }
  $parts.Add("## 期望的回答`r`n$ExpectText")

  $text = ($parts -join "`r`n`r`n")
  if ($MaxChars -gt 0 -and $text.Length -gt $MaxChars) {
    Fail 13 ("结构化提问总长度 {0} 超过 -MaxContextChars {1}。请精简资料或显式调大上限。" -f $text.Length, $MaxChars)
  }
  return $text
}

# ============================ webbridge ============================

function Resolve-DaemonAddr {
  $p = Join-Path $env:USERPROFILE ".kimi-webbridge\daemon.addr"
  $raw = Read-Text $p
  if ($raw) {
    $a = $raw.Trim()
    if ($a -match '^[A-Za-z0-9\.\-]+:\d+$') { return "http://$a" }
  }
  return "http://127.0.0.1:10086"
}
function Get-DaemonStatus {
  param([string]$Base, [int]$Attempts = 6)
  for ($i = 1; $i -le $Attempts; $i++) {
    $raw = $null
    try { $raw = (& curl.exe -s --noproxy "*" --max-time 6 "$Base/status" 2>$null) } catch {}
    if ($raw) { try { $o = $raw | ConvertFrom-Json; if ($o -and $o.running) { return $o } } catch {} }
    if ($i -lt $Attempts) { Start-Sleep -Milliseconds (300 * $i) }
  }
  return $null
}
function Get-DaemonDiag {
  param([string]$Base)
  $u = [Uri]$Base
  $tcp = "closed"
  try { $c = New-Object System.Net.Sockets.TcpClient; $c.Connect($u.Host, $u.Port); $tcp = "open"; $c.Close() } catch { $tcp = "closed" }
  $raw = ""
  try { $raw = ((& curl.exe -s -S --noproxy "*" --max-time 6 "$Base/status" 2>&1) | Select-Object -First 2) -join " | " } catch {}
  return ("webbridge daemon 不可用（$Base）。TCP $($u.Host):$($u.Port)=$tcp。curl 说: $raw  " +
          "先跑: `"$env:USERPROFILE\.kimi-webbridge\bin\kimi-webbridge.exe`" start")
}
function Connect-Daemon {
  if (-not $script:Daemon) {
    $script:Daemon = Resolve-DaemonAddr
    Write-Warning "未指定 -Daemon，自动探测到: $($script:Daemon)"
  }
  $ds = Get-DaemonStatus -Base $script:Daemon -Attempts 6
  if (-not $ds) {
    $bin = Join-Path $env:USERPROFILE ".kimi-webbridge\bin\kimi-webbridge.exe"
    if (Test-Path $bin) {
      Write-Warning "daemon 连续 6 次探测不通，尝试启动..."
      try { & $bin start 2>&1 | Out-Null } catch {}
      Start-Sleep -Seconds 4
      $ds = Get-DaemonStatus -Base $script:Daemon -Attempts 6
    }
    if (-not $ds) { Fail 3 (Get-DaemonDiag -Base $script:Daemon) }
  }
  if (-not $ds.extension_connected) { Write-Warning "扩展未连接，仍尝试执行" }
}

function Invoke-WB {
  param([string]$Action, [hashtable]$WBArgs, [string]$SessionName)
  $body = @{ action = $Action; args = $WBArgs; session = $SessionName } | ConvertTo-Json -Depth 12 -Compress
  $tmp = Join-Path $env:TEMP ("wb-req-" + [guid]::NewGuid().ToString("N") + ".json")
  [System.IO.File]::WriteAllText($tmp, $body, (New-Object System.Text.UTF8Encoding($false)))
  try {
    $raw = & curl.exe -s --noproxy "*" --max-time 180 -X POST "$Daemon/command" -H "Content-Type: application/json" --data-binary "@$tmp" 2>$null
    if ($LASTEXITCODE -ne 0) { throw "curl exit $LASTEXITCODE" }
    if (-not $raw) { throw "empty response for action $Action" }
    $resp = $raw | ConvertFrom-Json
    if (-not $resp.ok) { throw "webbridge error: $($resp.error.message)" }
    return $resp.data
  } finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
}
function Eval-JS {
  param([string]$Code, [string]$SessionName)
  $d = Invoke-WB "evaluate" @{ code = $Code } $SessionName
  return $d.value
}
function Send-Cdp {
  param([string]$Method, [hashtable]$Params, [string]$SessionName)
  return (Invoke-WB "cdp" @{ method = $Method; params = $Params } $SessionName)
}

# ---------- 浏览器窗口强制激活（Gemini 页面必须可见才能正确加载/交互） ----------

if (-not ("Win32GemAct" -as [type])) {
  Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32GemAct {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
}
"@
}
function Get-BrowserHwnd {
  # 0) 前台窗口优先：Page.bringToFront 后，webbridge 所在浏览器（Edge / Edge Beta）应在前台。
  #    Edge Beta 的进程名同样是 msedge，路径在 ...\Edge Beta\...，不能只按进程名判断。
  try {
    $fg = [Win32GemAct]::GetForegroundWindow()
    if ($fg -ne [IntPtr]::Zero) {
      $fgPid = 0
      [void][Win32GemAct]::GetWindowThreadProcessId($fg, [ref]$fgPid)
      if ($fgPid -ne 0) {
        $fp = Get-Process -Id $fgPid -ErrorAction SilentlyContinue
        if ($fp -and $fp.ProcessName -match 'msedge|chrome|brave|vivaldi' -and $fp.MainWindowTitle -like "*Gemini*") { return $fg }
      }
    }
  } catch {}
  # 1) 扫描所有 Chromium 窗口（msedge 同时覆盖 Edge 与 Edge Beta）
  foreach ($name in @('msedge', 'chrome', 'brave', 'vivaldi')) {
    $procs = Get-Process $name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle }
    foreach ($proc in $procs) { if ($proc.MainWindowTitle -like "*Gemini*") { return $proc.MainWindowHandle } }
  }
  # 2) 不再回退到“任意 Edge 窗口”：Edge 与 Edge Beta 并存时会激活错窗口
  return [IntPtr]::Zero
}
function Force-ActivateBrowser {
  # 激活策略（按序）：
  #   ① Page.bringToFront（让标签成为窗口活动标签 → 窗口标题含 "Gemini"，便于按标题找到正确窗口）
  #   ② AttachThreadInput 组合拳（绕过 Windows 前台锁——用户正在别的窗口打字时也能抢回前台）
  #   ③ -Nuke 且仍未成功时：最小化+还原 再试
  param([switch]$Nuke, [string]$WbSession = "")
  if (-not $WbSession) { $WbSession = $script:WbSession }
  if ($WbSession) { try { Invoke-WB "cdp" @{ method = "Page.bringToFront"; params = @{} } $WbSession | Out-Null } catch {} }
  Start-Sleep -Milliseconds 350
  $h = Get-BrowserHwnd
  if ($h -eq [IntPtr]::Zero) { return $false }
  if ([Win32GemAct]::IsIconic($h)) { [void][Win32GemAct]::ShowWindow($h, 9); Start-Sleep -Milliseconds 500 }
  $fg = Set-ForegroundViaAttach $h
  if ($Nuke -and -not $fg) {
    [void][Win32GemAct]::ShowWindow($h, 6)
    Start-Sleep -Milliseconds 450
    [void][Win32GemAct]::ShowWindow($h, 9)
    Start-Sleep -Milliseconds 750
    $fg = Set-ForegroundViaAttach $h
  }
  return $fg
}
function Set-ForegroundViaAttach {
  param([IntPtr]$Hwnd)
  try {
    $pid0 = 0
    $fgWnd = [Win32GemAct]::GetForegroundWindow()
    $fgTid = [Win32GemAct]::GetWindowThreadProcessId($fgWnd, [ref]$pid0)
    $curTid = [Win32GemAct]::GetCurrentThreadId()
    if ($fgTid -ne 0 -and $fgTid -ne $curTid) { [void][Win32GemAct]::AttachThreadInput($curTid, $fgTid, $true) }
    [void][Win32GemAct]::BringWindowToTop($Hwnd)
    [void][Win32GemAct]::SetForegroundWindow($Hwnd)
    if ($fgTid -ne 0 -and $fgTid -ne $curTid) { [void][Win32GemAct]::AttachThreadInput($curTid, $fgTid, $false) }
  } catch {}
  Start-Sleep -Milliseconds 350
  return ([Win32GemAct]::GetForegroundWindow() -eq $Hwnd)
}
function Ensure-Foreground {
  # 只在页面不可见/没有焦点时才抢前台（Gemini 的键盘交互硬要求）。
  # 已经可见且有焦点时直接返回，避免每轮无谓地把浏览器弹到最前（速度优化）。
  param([switch]$Force, [string]$WbSession = "")
  if (-not $WbSession) { $WbSession = $script:WbSession }
  if (-not $Force) {
    $st = Get-PageState $WbSession
    if ($st -and $st.vis -eq 'visible' -and $st.focus) { return $true }
  }
  return (Force-ActivateBrowser -Nuke -WbSession $WbSession)
}

# ---------- 页面状态 ----------

$JS_STATE = @'
(() => {
  const q = document.querySelector('.ql-editor');
  const ia = document.querySelector('input-area-v2 .input-area') || document.querySelector('.input-area');
  const pk = document.querySelector('button.input-area-switch');
  const mrs = [...document.querySelectorAll('model-response')];
  const uqCount = document.querySelectorAll('user-query').length;
  const lastMr = mrs.length ? mrs[mrs.length - 1] : null;
  const footer = lastMr ? lastMr.querySelector('.response-footer') : null;
  const footerCls = footer ? String(footer.className || '') : '';
  const rrc = lastMr ? lastMr.querySelector('.rrc-header .rrc-title') : null;
  const stopNow = !!(document.querySelector('.stop-button') ||
    document.querySelector('button[aria-label="停止回答"]') ||
    document.querySelector('button[aria-label="Stop response"]') ||
    document.querySelector('button[aria-label="Stop generating"]'));
  let email = null;
  for (const e of document.querySelectorAll('[aria-label*="Google"]')) {
    const al = e.getAttribute('aria-label') || '';
    const m = al.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/);
    if (m) { email = m[0]; break; }
  }
  return JSON.stringify({
    url: location.href,
    uq: uqCount,
    mr: mrs.length,
    ed: !!q,
    ready: !!(ia && ia.className.includes('children-ready')),
    send: !!(document.querySelector('button[aria-label="发送"]') || document.querySelector('button[aria-label="Send"]')),
    stop: stopNow,
    done: (mrs.length >= uqCount) && !stopNow && !!(footer && /(^|\s)complete(\s|$)/.test(footerCls)),
    hasFooter: !!footer,
    canvas: !!rrc,
    canvasTitle: rrc ? (rrc.textContent || '').trim().slice(0, 80) : null,
    picker: pk ? (pk.textContent || '').trim().slice(0, 40) : null,
    email: email,
    vis: document.visibilityState,
    focus: document.hasFocus()
  });
})()
'@

function Get-PageState {
  param([string]$SessionName)
  try {
    $v = Eval-JS $JS_STATE $SessionName
    if (-not $v) { return $null }
    return ($v | ConvertFrom-Json)
  } catch { return $null }
}
function Test-GeminiLimited {
  # 只做“是否已经限流/额度耗尽”的判断，不重试、不发问。
  param([string]$SessionName)
  try {
    $v = Eval-JS @'
(() => {
  const t = document.body.innerText || '';
  return /you.?ve reached (your )?(daily )?limit|rate limit|too many requests|quota exceeded|请求过多|达到上限|已达上限|限流|稍后再试|try again later/i.test(t);
})()
'@ $SessionName
    return ($v -eq $true)
  } catch { return $false }
}

# ---------- 会话标签管理 ----------

function Get-SessionGeminiTabs {
  param([string]$SessionName)
  try {
    $r = Invoke-WB "list_tabs" @{} $SessionName
    if ($r -and $r.tabs) { return @($r.tabs | Where-Object { $_.url -like "*gemini.google.com/*" }) }
  } catch {}
  return @()
}
function Resolve-ConvTab {
  param([string]$SessionName, [string]$ConvId, [int]$MaxRecover, [string]$Group)
  for ($round = 0; $round -le $MaxRecover; $round++) {
    foreach ($t in (Get-SessionGeminiTabs $SessionName)) {
      if ((Get-ConvId $t.url) -ne $ConvId) { continue }
      try { Invoke-WB "find_tab" @{ url = $t.url } $SessionName | Out-Null } catch { continue }
      try {
        $href = Eval-JS "location.href" $SessionName
        if ((Get-ConvId $href) -eq $ConvId) { return $t }
      } catch {}
    }
    if ($round -lt $MaxRecover) {
      Write-Warning "没有可用的锚定标签，用 convUrl 重开（$($round + 1)/$MaxRecover）"
      try { Invoke-WB "navigate" @{ url = $script:ConvUrl; group_title = $Group } $SessionName | Out-Null } catch {}
      $dl = (Get-Date).AddSeconds(30)
      while ((Get-Date) -lt $dl) {
        Start-Sleep -Milliseconds 1500
        try { $h = Eval-JS "location.href" $SessionName; if ((Get-ConvId $h) -eq $ConvId) { return @{ url = $script:ConvUrl; tabId = $null } } } catch {}
      }
    }
  }
  return $null
}
function Close-StrayTabs {
  param([string]$SessionName, [string]$KeepConvId, [int]$Max = 5)
  $n = 0
  foreach ($t in (Get-SessionGeminiTabs $SessionName)) {
    if ($n -ge $Max) { break }
    if ($KeepConvId -and (Get-ConvId $t.url) -eq $KeepConvId) { continue }
    try {
      Invoke-WB "find_tab" @{ url = $t.url } $SessionName | Out-Null
      Invoke-WB "close_tab" @{} $SessionName | Out-Null
      $n++
      Write-Warning ("  清理游离标签: " + $t.url)
    } catch {}
  }
  if ($n -gt 0) { Write-Warning "已清理 $n 个游离标签（本讨论组内非本会话的 gemini 标签）" }
  return $n
}

# ---------- 页面就绪 / 可见重载 ----------

function Wait-PageReady {
  param([string]$SessionName, [int]$Seconds = 30, [int]$ExpectConvId = 0, [int]$MinUq = -1)
  # MinUq >= 0 时要求 user-query 数量达到该值（用于确认会话内容已渲染）
  $deadline = (Get-Date).AddSeconds($Seconds)
  $lastAct = (Get-Date).AddMinutes(-10)
  while ((Get-Date) -lt $deadline) {
    $st = Get-PageState $SessionName
    if ($st) {
      # 就绪 = 编辑器存在 且（输入区 children-ready / 模式选择器在场 / 会话已有消息）
      $ok = $st.ed -and ($st.ready -or $st.picker -or [int]$st.uq -gt 0)
      if ($ok -and $MinUq -ge 0 -and [int]$st.uq -lt $MinUq) { $ok = $false }
      if ($ok) { return $st }
      if (((Get-Date) - $lastAct).TotalSeconds -gt 8 -and ($st.vis -ne 'visible' -or -not $st.focus)) {
        $lastAct = Get-Date
        [void](Force-ActivateBrowser -Nuke -WbSession $SessionName)
      }
    }
    Start-Sleep -Milliseconds 1500
  }
  return (Get-PageState $SessionName)
}

function Reload-Visible {
  # 强制激活 + 可见重载当前目标 URL（Gemini 在后台加载会进入降级态）
  param([string]$SessionName, [string]$Url, [string]$Group = "")
  [void](Force-ActivateBrowser -Nuke -WbSession $SessionName)
  $navArgs = @{ url = $Url }
  if ($Group) { $navArgs.group_title = $Group }
  try { Invoke-WB "navigate" $navArgs $SessionName | Out-Null } catch {}
  Start-Sleep -Milliseconds 800
  [void](Force-ActivateBrowser -WbSession $SessionName)
}

# ---------- 账号 ----------

function Ensure-Account {
  param([string]$SessionName, [int]$AcctIndex, [string]$ExpectEmail, [int]$MaxScan = 4, [string]$Group = "")
  # 返回 @{ index = N; email = ... } 或 $null
  # 快速路径：当前标签已经是可用的 Gemini 页面且账号信息匹配 → 不导航。
  # 续聊时省掉“先回首页确认账号、再重开会话”的两次导航（每轮 10-20s）。
  $stFast = Get-PageState $SessionName
  if ($stFast -and $stFast.ed -and [string]$stFast.url -like "*gemini.google.com*") {
    $idxFast = -1
    $mf = [regex]::Match([string]$stFast.url, 'gemini\.google\.com/u/(\d+)/app')
    if ($mf.Success) { $idxFast = [int]$mf.Groups[1].Value }
    $emailFast = [string]$stFast.email
    $idxOk = ($AcctIndex -lt 0 -or $idxFast -lt 0 -or $idxFast -eq $AcctIndex)
    $emailOk = (-not $ExpectEmail -or -not $emailFast -or $emailFast -eq $ExpectEmail)
    if ($idxOk -and $emailOk -and ($emailFast -or $idxFast -ge 0)) {
      $emailUse = if ($emailFast) { $emailFast } else { $ExpectEmail }
      $idxUse = if ($idxFast -ge 0) { $idxFast } else { $AcctIndex }
      return @{ index = $idxUse; email = $emailUse }
    }
  }
  # 自动检测模式：未指定邮箱 → 打开默认账号页，读取浏览器当前登录的 Gemini 账号
  if (-not $ExpectEmail) {
    Reload-Visible $SessionName (Get-HomeUrl -1) -Group $Group
    $stDef = Wait-PageReady $SessionName 35
    if ($stDef -and $stDef.email) {
      $idxDef = -1
      $md = [regex]::Match([string]$stDef.url, 'gemini\.google\.com/u/(\d+)/app')
      if ($md.Success) { $idxDef = [int]$md.Groups[1].Value }
      return @{ index = $idxDef; email = $stDef.email }
    }
    return $null
  }
  $tryIdx = @()
  if ($AcctIndex -ge 0) { $tryIdx += $AcctIndex }
  foreach ($n in 0..$MaxScan) { if ($tryIdx -notcontains $n) { $tryIdx += $n } }
  foreach ($n in $tryIdx) {
    $st = Get-PageState $SessionName
    if ($st -and $st.url -like "*gemini.google.com/u/$n/*" -and $st.email -eq $ExpectEmail) {
      return @{ index = $n; email = $st.email }
    }
    Reload-Visible $SessionName (Get-HomeUrl $n) -Group $Group
    $st = Wait-PageReady $SessionName 25
    if ($st -and $st.email -eq $ExpectEmail) { return @{ index = $n; email = $st.email } }
  }
  # 兜底：默认账号页（不带 /u/N 前缀，账号可能只在默认页可见）
  Reload-Visible $SessionName (Get-HomeUrl -1) -Group $Group
  $stFallback = Wait-PageReady $SessionName 30
  if ($stFallback -and $stFallback.email -eq $ExpectEmail) {
    $idxFb = -1
    $mf = [regex]::Match([string]$stFallback.url, 'gemini\.google\.com/u/(\d+)/app')
    if ($mf.Success) { $idxFb = [int]$mf.Groups[1].Value }
    return @{ index = $idxFb; email = $stFallback.email }
  }
  return $null
}

# ---------- 模式选择器（键盘导航） ----------

$JS_MENU = @'
(() => {
  const out = [];
  for (const e of document.querySelectorAll('gem-menu-item')) {
    const l = (e.querySelector('.label')?.textContent || '').trim();
    const s = (e.querySelector('.sublabel')?.textContent || '').trim();
    const r = e.getBoundingClientRect();
    out.push({
      l, s,
      sel: e.classList.contains('selected'),
      vis: r.width > 0 && r.height > 0,
      tab: e.getAttribute('tabindex'),
      act: e.classList.contains('active')
    });
  }
  return JSON.stringify(out);
})()
'@
$JS_OPEN_SUBMENU = @'
(() => {
  const t = [...document.querySelectorAll('gem-menu-item')].find(e => {
    const l = (e.querySelector('.label')?.textContent || '').trim();
    return l === '思考等级' || l === 'Thinking level';
  });
  if (!t) { return false; }
  t.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
  t.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
  return true;
})()
'@

$JS_ACTIVE_ITEM = @'
(() => {
  const ae = document.activeElement;
  return (ae && ae.tagName.toLowerCase() === 'gem-menu-item') ? ((ae.querySelector('.label') || {}).textContent || '').trim() : '';
})()
'@

function Get-MenuItems {
  param([string]$SessionName)
  try {
    $v = Eval-JS $JS_MENU $SessionName
    if (-not $v) { return @() }
    return @(($v | ConvertFrom-Json))
  } catch { return @() }
}
function Get-ActiveMenuItem {
  param([string]$SessionName)
  try { $v = Eval-JS $JS_ACTIVE_ITEM $SessionName; if ($v) { return "$v" } } catch {}
  return ""
}
function Get-ItemModelName {
  # 2026-11 UI：label=用途（更深入的分析），sublabel=模型名（4 Neon）；旧 UI 反过来。
  param($Item)
  $sub = [string]$Item.s
  $label = [string]$Item.l
  if ($sub -match '^\d+(\.\d+)?\s*\S+') { return $sub }
  if ($label -match '^\d+(\.\d+)?\s*\S+') { return $label }
  return $label
}
function Get-MainMenuItems {
  # 主菜单 = 「思考等级」之前的项（思考档子项在 DOM 里也一直存在，不能只靠 vis 过滤）
  param($Items)
  $out = @()
  foreach ($it in @($Items)) {
    if ([string]$it.l -in @('思考等级', 'Thinking level')) { break }
    $out += $it
  }
  return $out
}
function Find-MenuTarget {
  # 按“模型名/标签”在菜单项里找目标；先精确匹配 label/sublabel，再宽松匹配 token
  param($Items, [string[]]$Prefs)
  foreach ($p in $Prefs) {
    if (-not $p) { continue }
    $pn = ($p -replace '\s', '').ToLower()
    foreach ($it in @($Items)) {
      $l = ([string]$it.l -replace '\s', '').ToLower()
      $s = ([string]$it.s -replace '\s', '').ToLower()
      if ($l -eq $pn -or $s -eq $pn) { return $it }
    }
    $key = (($p -replace '^\d+(\.\d+)?\s*', '') -replace '\s', '').ToLower()
    if ($key) {
      foreach ($it in @($Items)) {
        $l = ([string]$it.l -replace '\s', '').ToLower()
        $s = ([string]$it.s -replace '\s', '').ToLower()
        if ($l.Contains($key) -or $s.Contains($key)) { return $it }
      }
    }
  }
  return $null
}
function Get-ModeSnapshot {
  # 打开选择器并读取「主菜单 + 思考档子菜单」（hover 展开子菜单，只读，不改选择）
  param([string]$SessionName)
  $st = Get-PageState $SessionName
  if (-not $st -or -not $st.picker) { return $null }
  if (-not (Open-ModePicker $SessionName)) { return $null }
  Start-Sleep -Milliseconds 600
  try { [void](Eval-JS $JS_OPEN_SUBMENU $SessionName) } catch {}
  Start-Sleep -Milliseconds 600
  $items = @(Get-MenuItems $SessionName)
  return @{ picker = [string]$st.picker; items = $items }
}
function Send-Key {
  param([string]$SessionName, [string]$Key, [int]$VK, [int]$AfterMs = 260)
  Send-Cdp "Input.dispatchKeyEvent" @{ type = "rawKeyDown"; key = $Key; code = $Key; windowsVirtualKeyCode = $VK; nativeVirtualKeyCode = $VK } $SessionName | Out-Null
  Start-Sleep -Milliseconds 50
  Send-Cdp "Input.dispatchKeyEvent" @{ type = "keyUp"; key = $Key; code = $Key; windowsVirtualKeyCode = $VK; nativeVirtualKeyCode = $VK } $SessionName | Out-Null
  Start-Sleep -Milliseconds $AfterMs
}
function Send-Enter {
  param([string]$SessionName)
  Send-Cdp "Input.dispatchKeyEvent" @{ type = "keyDown"; key = "Enter"; code = "Enter"; windowsVirtualKeyCode = 13; nativeVirtualKeyCode = 13; text = "`r"; unmodifiedText = "`r" } $SessionName | Out-Null
  Start-Sleep -Milliseconds 80
  Send-Cdp "Input.dispatchKeyEvent" @{ type = "keyUp"; key = "Enter"; code = "Enter"; windowsVirtualKeyCode = 13; nativeVirtualKeyCode = 13 } $SessionName | Out-Null
}
function Test-MenuOpen {
  param([string]$SessionName)
  try {
    $v = Eval-JS "!!([...document.querySelectorAll('.cdk-overlay-pane')].some(e=>e.getBoundingClientRect().width>0 && e.querySelector('gem-menu')))" $SessionName
    return ($v -eq $true)
  } catch { return $false }
}
function Open-ModePicker {
  param([string]$SessionName)
  for ($i = 0; $i -lt 3; $i++) {
    if (Test-MenuOpen $SessionName) { return $true }
    try { Invoke-WB "click" @{ selector = "button.input-area-switch" } $SessionName | Out-Null } catch {}
    Start-Sleep -Milliseconds 1300
    if (Test-MenuOpen $SessionName) { return $true }
    Start-Sleep -Milliseconds 600
  }
  return $false
}
function Close-ModePicker {
  param([string]$SessionName)
  # 键盘 Escape 只在页面有焦点时有效；再兜底点 overlay 背景（两者都不改选择）
  try { Send-Key $SessionName "Escape" 27 200 } catch {}
  try {
    [void](Eval-JS "(() => { const b = document.querySelector('.cdk-overlay-backdrop'); if (b) { b.click(); return true; } return false; })()" $SessionName)
  } catch {}
  Start-Sleep -Milliseconds 200
}
function Select-MenuItem {
  # 在已打开的菜单里键盘导航到目标（若在子菜单目标，需先 Hover-ToSubmenu 打开子菜单）
  param([string]$SessionName, [string]$Target, [int]$MaxSteps = 9)
  $a = Get-ActiveMenuItem $SessionName
  if ($a -eq $Target) { return $true }
  for ($i = 0; $i -lt $MaxSteps; $i++) {
    Send-Key $SessionName "ArrowDown" 40 300
    $a = Get-ActiveMenuItem $SessionName
    if ($a -eq $Target) { return $true }
  }
  return $false
}
function Wait-PickerContains {
  # 模型/思考档切换有时比 900ms 慢（尤其换模型家族）；轮询而不是只读一次
  param([string]$SessionName, [string]$Key, [int]$Seconds = 8)
  $needle = ($Key -replace '\s', '')
  $dl = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $dl) {
    $st = Get-PageState $SessionName
    if ($st -and $st.picker -and (($st.picker -replace '\s', '') -like "*$needle*")) { return $st }
    Start-Sleep -Milliseconds 500
  }
  return (Get-PageState $SessionName)
}
function Set-ModelPreference {
  # 选模型（主菜单项）。返回实际生效的模型名（如 "4 Neon"）或 $null。
  # 速度关键：picker 已包含目标模型 token 时直接返回，不打开菜单。
  param([string]$SessionName)
  $stPk = Get-PageState $SessionName
  if (-not $stPk -or -not $stPk.picker) { Write-Warning "拿不到模式选择器状态，跳过模型设置"; return $null }
  $curNorm = ($stPk.picker -replace '\s', '')
  $desired = $MODEL_PREF[0]
  $desiredKey = ($desired -replace '^\d+(\.\d+)?\s*', '')
  if ($curNorm -like "*$desiredKey*") { return $desired }
  if (-not (Open-ModePicker $SessionName)) { Write-Warning "模式选择器打不开，模型保持现状: $($stPk.picker)"; return $null }
  Start-Sleep -Milliseconds 600
  $models = @(Get-MainMenuItems (Get-MenuItems $SessionName))
  $target = Find-MenuTarget $models $MODEL_PREF
  if (-not $target) {
    # 未知新模型：菜单顺序越靠后越“深”，取最后一个非「自动」项作为兜底
    $cand = @($models | Where-Object { [string]$_.l -ne '自动' })
    if ($cand.Count -gt 0) { $target = $cand[$cand.Count - 1] }
  }
  if (-not $target) { Write-Warning "菜单中没有模型项，保持现状"; Close-ModePicker $SessionName; return $null }
  $targetLabel = [string]$target.l
  $targetName = Get-ItemModelName $target
  Write-Warning "设置模型: $targetLabel（$targetName）"
  [void](Ensure-Foreground -WbSession $SessionName)
  if (-not (Select-MenuItem $SessionName $targetLabel)) {
    Write-Warning "导航到 '$targetLabel' 失败（active=$(Get-ActiveMenuItem $SessionName)）"
    Close-ModePicker $SessionName
    return $null
  }
  Send-Enter $SessionName
  $verifyKey = ($targetName -replace '^\d+(\.\d+)?\s*', '')
  $st = Wait-PickerContains -SessionName $SessionName -Key $verifyKey -Seconds 8
  if ($st -and $st.picker -and (($st.picker -replace '\s', '') -like "*$verifyKey*")) { return $targetName }
  Write-Warning "模型设置后校验不通过（picker=$($st.picker)）"
  return $null
}
function Set-ThinkingPreference {
  # 选思考档。默认 "高"（当前 Pro 账号最高档）；picker 已含目标档时直接返回。
  param([string]$SessionName)
  $st0 = Get-PageState $SessionName
  $curNorm = if ($st0 -and $st0.picker) { ($st0.picker -replace '\s', '') } else { "" }
  $desired = $THINKING_PREF[0]
  $aliases = switch ($desired) {
    '高' { @('高', 'High') }
    '高点' { @('高点', 'High') }
    '中' { @('中', 'Medium') }
    '中等' { @('中等', 'Medium') }
    '低' { @('低', 'Low') }
    '低点' { @('低点', 'Low') }
    'High' { @('High', '高') }
    'Medium' { @('Medium', '中') }
    'Low' { @('Low', '低') }
    default { @($desired) }
  }
  foreach ($k in $aliases) {
    $kn = ($k -replace '\s', '')
    if ($kn -and $curNorm -like "*$kn*") { return $desired }
  }
  if (-not (Open-ModePicker $SessionName)) { Write-Warning "模式选择器打不开，思考档保持现状"; return $null }
  Start-Sleep -Milliseconds 500
  # 到「思考等级 / Thinking level」父项（键盘导航需要前台）
  [void](Ensure-Foreground -WbSession $SessionName)
  $menuAll = @(Get-MenuItems $SessionName)
  $parentLabel = $null
  foreach ($cand in @('思考等级', 'Thinking level')) {
    if ($menuAll | Where-Object { [string]$_.l -eq $cand }) { $parentLabel = $cand; break }
  }
  if (-not $parentLabel) {
    Write-Warning "找不到「思考等级 / Thinking level」项"
    Close-ModePicker $SessionName
    return $null
  }
  if (-not (Select-MenuItem $SessionName $parentLabel)) {
    Write-Warning "导航到 '$parentLabel' 失败"
    Close-ModePicker $SessionName
    return $null
  }
  Send-Key $SessionName "ArrowRight" 39 700
  $known = @('低', '中', '高', '低点', '中等', '高点', 'Low', 'Medium', 'High', 'Deep Think')
  $items = @(Get-MenuItems $SessionName | Where-Object { $_.vis -and ([string]$_.l -in $known) })
  if ($items.Count -eq 0) {
    # 键盘进入后子项仍不可见 → hover 兜底（只展开，不改选择）
    try { [void](Eval-JS $JS_OPEN_SUBMENU $SessionName) } catch {}
    Start-Sleep -Milliseconds 600
    $items = @(Get-MenuItems $SessionName | Where-Object { [string]$_.l -in $known })
  }
  $target = Find-MenuTarget $items $THINKING_PREF
  if (-not $target) { Write-Warning "子菜单中没有已知思考档，保持现状"; Close-ModePicker $SessionName; return $null }
  $targetLabel = [string]$target.l
  Write-Warning "设置思考档: $targetLabel"
  $a = Get-ActiveMenuItem $SessionName
  if ($a -eq $parentLabel -or -not ($a -in $known)) {
    Send-Key $SessionName "ArrowRight" 39 500
    $a = Get-ActiveMenuItem $SessionName
    if (-not ($a -in $known)) { Send-Key $SessionName "ArrowDown" 40 400 }
  }
  if (-not (Select-MenuItem $SessionName $targetLabel)) {
    Write-Warning "导航到思考档 '$targetLabel' 失败"
    Close-ModePicker $SessionName
    return $null
  }
  Send-Enter $SessionName
  $st = Wait-PickerContains -SessionName $SessionName -Key $targetLabel -Seconds 8
  if ($st -and $st.picker -and (($st.picker -replace '\s', '') -like "*$($targetLabel -replace '\s','')*")) { return $targetLabel }
  Write-Warning "思考档设置后校验不通过（picker=$($st.picker)）"
  return $null
}

# ---------- 输入 / 发送 ----------

function Fill-Question {
  param([string]$SessionName, [string]$TextValue)
  $r = $null
  try { $r = Invoke-WB "fill" @{ selector = ".ql-editor"; value = $TextValue } $SessionName } catch {}
  if (-not $r -or -not $r.success) {
    try { Invoke-WB "click" @{ selector = ".ql-editor" } $SessionName | Out-Null } catch {}
    Start-Sleep -Milliseconds 600
    try { $r = Invoke-WB "fill" @{ selector = ".ql-editor"; value = $TextValue } $SessionName } catch {}
  }
  return ($r -and $r.success)
}
function Wait-SendButton {
  param([string]$SessionName, [int]$Seconds = 25)
  $deadline = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $deadline) {
    $st = Get-PageState $SessionName
    if ($st -and $st.send) { return $true }
    Start-Sleep -Milliseconds 900
  }
  return $false
}

# ---------- 答案读取（DOM -> Markdown 重建） ----------

$JS_TO_MD = @'
(() => {
  const resp = [...document.querySelectorAll('model-response')].pop();
  if (!resp) return '';
  const root = resp.querySelector('.markdown') || resp;
  const inline = (el) => {
    let out = '';
    for (const n of el.childNodes) {
      if (n.nodeType === 3) { out += n.textContent; continue; }
      if (n.nodeType !== 1) continue;
      const t = n.tagName.toLowerCase();
      if (t === 'br') { out += '\n'; continue; }
      if (t === 'code') { out += '`' + n.textContent.replace(/`/g, '\\`') + '`'; continue; }
      if (t === 'strong' || t === 'b') { out += '**' + inline(n).trim() + '**'; continue; }
      if (t === 'em' || t === 'i') { out += '*' + inline(n).trim() + '*'; continue; }
      if (t === 'a') { const h = n.getAttribute('href') || ''; out += '[' + inline(n).trim() + '](' + h + ')'; continue; }
      out += inline(n);
    }
    return out;
  };
  const cell = (td) => inline(td).replace(/\|/g, '\\|').replace(/\n+/g, ' ').trim();
  let out = '';
  const walk = (el) => {
    for (const n of el.children) {
      const t = n.tagName.toLowerCase();
      if (/^(h[1-6])$/.test(t)) {
        out += '\n' + '#'.repeat(parseInt(t[1], 10)) + ' ' + inline(n).trim() + '\n\n';
      } else if (t === 'p') {
        const tx = inline(n).trim();
        if (tx) out += tx + '\n\n';
      } else if (t === 'pre') {
        const codeEl = n.querySelector('code') || n;
        let lang = '';
        const holder = n.closest('code-block') || n.parentElement;
        const deco = holder ? holder.querySelector('.code-block-decoration span') : null;
        if (deco && deco.textContent.trim().length <= 20) lang = deco.textContent.trim();
        else { const cm = (codeEl.className || '').match(/language-([\w+#-]+)/); if (cm) lang = cm[1]; }
        out += '```' + lang + '\n' + codeEl.textContent.replace(/\n$/, '') + '\n```\n\n';
      } else if (t === 'table') {
        const rows = [...n.querySelectorAll('tr')];
        rows.forEach((tr, ri) => {
          const cells = [...tr.querySelectorAll('th,td')].map(cell);
          out += '| ' + cells.join(' | ') + ' |\n';
          if (ri === 0) out += '|' + cells.map(() => '---').join('|') + '|\n';
        });
        out += '\n';
      } else if (t === 'ul' || t === 'ol') {
        [...n.children].forEach((li, i) => {
          const mark = t === 'ul' ? '- ' : (i + 1) + '. ';
          out += mark + inline(li).trim().replace(/\n/g, '\n  ') + '\n';
        });
        out += '\n';
      } else if (t === 'blockquote') {
        out += inline(n).trim().split('\n').map(l => '> ' + l).join('\n') + '\n\n';
      } else if (t === 'hr') {
        out += '---\n\n';
      } else {
        walk(n);
      }
    }
  };
  walk(root);
  return out.trim();
})()
'@

function Get-LastAnswerMarkdown {
  param([string]$SessionName)
  try {
    $v = Eval-JS $JS_TO_MD $SessionName
    if ($v) { return "$v" }
  } catch {}
  return ""
}

# 2026-11 新增：Gemini 的“复制”按钮会把回答以 text/plain（Markdown）写进剪贴板。
# 这里不碰系统剪贴板：临时接管 navigator.clipboard.write / writeText，点击最后一条回答的
# button[aria-label="复制"]，把 payload 截下来，再恢复原函数。
# 好处：表格、标题、代码围栏、公式（$O(n^2)$）都是 Gemini 自己的 Markdown 序列化，
# 比 DOM→Markdown 重建更保真；失败时回退到 DOM 路径。
$JS_COPY_MD = @'
(async () => {
  const sleep = (ms) => new Promise(r => setTimeout(r, ms));
  const mrs = [...document.querySelectorAll('model-response')];
  const last = mrs.length ? mrs[mrs.length - 1] : null;
  if (!last) return '';
  const btn = last.querySelector('button[aria-label="复制"], button[aria-label="Copy"], button[aria-label*="复制"], button[aria-label*="Copy"]');
  if (!btn) return '';

  const clip = (typeof navigator !== 'undefined') ? navigator.clipboard : null;
  const origWT = clip ? clip.writeText : null;
  const origW = clip ? clip.write : null;
  const origExec = document.execCommand;
  window.__gemCopyResult = null;

  const captureItems = async (items) => {
    for (const it of items) {
      const types = Array.from(it.types || []);
      for (const want of ['text/markdown', 'text/plain']) {
        if (!types.includes(want)) continue;
        try {
          const blob = await it.getType(want);
          const text = await blob.text();
          if (text) { window.__gemCopyResult = text; return; }
        } catch (e) {}
      }
    }
  };

  try {
    if (clip) {
      try { clip.writeText = async (t) => { window.__gemCopyResult = String(t); }; } catch (e) {}
      try { clip.write = async (items) => { await captureItems(items); }; } catch (e) {}
      // 安全闸：如果无法接管 write，就不要点复制，避免把内容写进用户的系统剪贴板
      if (clip.write === origW) return '';
    }
    document.execCommand = function (cmd, ...args) {
      if (cmd === 'copy') {
        const ae = document.activeElement;
        const v = (ae && 'value' in ae) ? String(ae.value) : '';
        const sel = window.getSelection() ? String(window.getSelection()) : '';
        window.__gemCopyResult = v || sel || null;
        return true;
      }
      return origExec.call(document, cmd, ...args);
    };
    btn.click();
    for (let i = 0; i < 40; i++) {
      if (window.__gemCopyResult) break;
      await sleep(100);
    }
    return window.__gemCopyResult || '';
  } finally {
    if (clip) {
      try { if (origWT) clip.writeText = origWT; } catch (e) {}
      try { if (origW) clip.write = origW; } catch (e) {}
    }
    document.execCommand = origExec;
  }
})()
'@

function Get-LastAnswerMarkdownViaCopy {
  param([string]$SessionName)
  try {
    $v = Eval-JS $JS_COPY_MD $SessionName
    if ($v) { return "$v" }
  } catch {}
  return ""
}
function Get-AnswerText {
  # 优先用 Gemini 的“复制”Markdown payload；失败回退 DOM→Markdown
  param([string]$SessionName)
  $md = Get-LastAnswerMarkdownViaCopy $SessionName
  if ($md) { return $md }
  return (Get-LastAnswerMarkdown $SessionName)
}

# ============================ -ListChats / -Attach ============================

function Get-SidebarChats {
  param([string]$SessionName, [int]$LimitN = 30)
  $js = @"
(() => {
  const out = [];
  for (const a of document.querySelectorAll('a')) {
    const href = a.getAttribute('href') || '';
    const m = href.match(/^\/(?:u\/\d+\/)?app\/([0-9a-f]{8,})$/);
    if (!m) continue;
    const r = a.getBoundingClientRect();
    if (r.width <= 0) continue;
    out.push({ id: m[1], title: (a.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 80) });
    if (out.length >= $LimitN) break;
  }
  return JSON.stringify(out);
})()
"@
  try {
    $v = Eval-JS $js $SessionName
    if (-not $v) { return @() }
    return @(($v | ConvertFrom-Json))
  } catch { return @() }
}
function Ensure-SidebarOpen {
  # 目标：让侧栏会话链接出现在 DOM。列表是「展开时懒创建」的；
  # 折叠态下与「主菜单」按钮都可能是懒渲染的 → 轮询 + 有限次重试点击。
  param([string]$SessionName, [int]$Seconds = 30)
  try {
    $linksJs = '(()=>[...document.querySelectorAll("a")].filter(a=>/^\/(?:u\/\d+\/)?app\/[0-9a-f]+$/.test(a.getAttribute("href")||"")).length)()'
    $dl = (Get-Date).AddSeconds($Seconds)
    $clicks = 0
    $lastClick = (Get-Date).AddMinutes(-10)
    while ((Get-Date) -lt $dl) {
      if ([int](Eval-JS $linksJs $SessionName) -gt 0) { return $true }
      if ($clicks -lt 3 -and ((Get-Date) - $lastClick).TotalSeconds -gt 5) {
        $hasMain = Eval-JS '!!document.querySelector("button[aria-label=\"主菜单\"]")' $SessionName
        if ($hasMain -eq $true) {
          $clicks++
          $lastClick = Get-Date
          Write-Warning "侧栏会话列表为空，点击「主菜单」展开侧栏（第 $clicks 次）"
          Invoke-WB "click" @{ selector = 'button[aria-label="主菜单"]' } $SessionName | Out-Null
        }
      }
      Start-Sleep -Milliseconds 1600
    }
    $n = [int](Eval-JS $linksJs $SessionName)
    Write-Warning "侧栏展开尝试结束（clicks=$clicks, links=$n）"
    return ($n -gt 0)
  } catch {
    Write-Warning "侧栏展开异常: $($_.Exception.Message)"
    return $false
  }
}
function Get-LocalAnchorMap {
  $map = @{}
  foreach ($st in (Get-AllStates)) {
    if ($st.convUrl -and $st.session) { $cid = Get-ConvId $st.convUrl; if ($cid) { $map[$cid] = $st.session } }
  }
  return $map
}
function Wait-SidebarChats {
  # 侧栏会话列表是异步水合的：轮询直到出现条目或超时。
  # 最小打扰：每 ~10s 才检查一次可见性，且只做软激活（不最小化/还原）。
  param([string]$SessionName, [int]$Seconds = 35, [int]$MinCount = 1)
  $dl = (Get-Date).AddSeconds($Seconds)
  $last = @()
  $loopN = 0
  while ((Get-Date) -lt $dl) {
    $last = Get-SidebarChats -SessionName $SessionName -LimitN 60
    if (@($last).Count -ge $MinCount) { return $last }
    Start-Sleep -Milliseconds 2000
    $loopN++
    if ($loopN % 5 -eq 0) {
      $st = Get-PageState $SessionName
      if ($st -and ($st.vis -ne 'visible' -or -not $st.focus)) { [void](Force-ActivateBrowser -WbSession $SessionName) }
    }
  }
  return $last
}
function Wait-PickerState {
  # 模式选择器可能晚于页面就绪渲染：轮询等待
  param([string]$SessionName, [int]$Seconds = 25)
  $dl = (Get-Date).AddSeconds($Seconds)
  while ((Get-Date) -lt $dl) {
    $st = Get-PageState $SessionName
    if ($st -and $st.picker) { return $st }
    Start-Sleep -Milliseconds 1500
  }
  return (Get-PageState $SessionName)
}

# ============================ 主流程 ============================

# ---- -Status（只读）----
if ($Status) {
  $all = @(Get-AllStates | Where-Object { $_ -and $_.session })
  Write-Output ("state 目录: " + $STATE_DIR)
  Write-Output ""
  if ($all.Count -eq 0) {
    Write-Output "（还没有已完成的讨论）"
  } else {
    Write-Output ("{0,-22} {1,6}  {2,-19}  {3}" -f "session", "rounds", "updatedAt", "conv / doc")
    foreach ($s in ($all | Sort-Object updatedAt -Descending)) {
      Write-Output ("{0,-22} {1,6}  {2,-19}  {3}" -f $s.session, $s.rounds, $s.updatedAt, $s.convUrl)
      if ($s.docPath) { Write-Output ("{0,-22} {1,6}  {2,-19}  {3}" -f "", "", "", $s.docPath) }
      Write-Output ("{0,-22} {1,6}  {2,-19}  账号={3} 模式={4} scope={5}" -f "", "", "", $s.account, $s.mode, $(if ($s.scopeConfirmedAt -eq 'skipped') { 'skip' } elseif ($s.scopeConfirmedAt) { 'ok' } else { '-' }))
      # 正在后台跑的一轮：显示进度（心跳文件由 -Progress / 正常流程写入）
      $pf = Join-Path $STATE_DIR "$($s.session).progress.json"
      if (Test-Path $pf) {
        $pr = $null
        try { $pr = (Read-Text $pf) | ConvertFrom-Json } catch {}
        if ($pr -and $pr.phase) {
          $ageMin = 999
          try { $ageMin = ((Get-Date) - [datetime]$pr.updated).TotalMinutes } catch {}
          if ($pr.phase -in @('opening', 'account', 'mode', 'sending', 'waiting') -and $ageMin -lt 30) {
            $el = if ($null -ne $pr.elapsedSec) { [int]$pr.elapsedSec } else { 0 }
            Write-Output ("{0,-22} {1,6}  {2,-19}  LIVE {3} 已等 {4:m\:ss} | 回答 {5} 字符 | mr={6} uq={7} done={8}" -f "", "", "", $pr.phase, [TimeSpan]::FromSeconds($el), $pr.answerChars, $pr.mr, $pr.uq, $pr.done)
          } elseif ($pr.phase -eq 'error' -and $ageMin -lt 10) {
            Write-Output ("{0,-22} {1,6}  {2,-19}  LAST ERROR: {3}" -f "", "", "", $pr.error)
          }
        }
      }
      # 上次“新建会话”未确认：提示 agent 先检查，不要自动重跑
      $pp = Join-Path $STATE_DIR "$($s.session).pending.json"
      if (Test-Path $pp) {
        $pd = $null
        try { $pd = (Read-Text $pp) | ConvertFrom-Json } catch {}
        $started = if ($pd -and $pd.startedAt) { [string]$pd.startedAt } else { '?' }
        Write-Output ("{0,-22} {1,6}  {2,-19}  PENDING 上次新建未确认 started={3}" -f "", "", "", $started)
      }
    }
  }
  # 新会话第一轮：state 还没写，但 progress 已经存在 → 也要能看到
  $knownSessions = @($all | ForEach-Object { [string]$_.session })
  foreach ($pf in (Get-ChildItem $STATE_DIR -Filter "*.progress.json" -File -ErrorAction SilentlyContinue)) {
    $pr = $null
    try { $pr = (Read-Text $pf.FullName) | ConvertFrom-Json } catch {}
    if (-not $pr -or -not $pr.session) { continue }
    if ($knownSessions -contains [string]$pr.session) { continue }
    $ageMin = 999
    try { $ageMin = ((Get-Date) - [datetime]$pr.updated).TotalMinutes } catch {}
    $el = if ($null -ne $pr.elapsedSec) { [int]$pr.elapsedSec } else { 0 }
    if ($pr.phase -in @('opening', 'account', 'mode', 'sending', 'waiting') -and $ageMin -lt 30) {
      Write-Output ("{0,-22} {1,6}  {2,-19}  LIVE {3} 已等 {4:m\:ss} | 回答 {5} 字符 | mr={6} uq={7} done={8}" -f $pr.session, 0, $pr.updated, $pr.phase, [TimeSpan]::FromSeconds($el), $pr.answerChars, $pr.mr, $pr.uq, $pr.done)
    } elseif ($pr.phase -eq 'error' -and $ageMin -lt 10) {
      Write-Output ("{0,-22} {1,6}  {2,-19}  LAST ERROR: {3}" -f $pr.session, 0, $pr.updated, $pr.error)
    }
  }
  # 新会话第一次尝试：state 还没有，但 pending 已存在
  foreach ($pf in (Get-ChildItem $STATE_DIR -Filter "*.pending.json" -File -ErrorAction SilentlyContinue)) {
    $pd = $null
    try { $pd = (Read-Text $pf.FullName) | ConvertFrom-Json } catch {}
    if (-not $pd -or -not $pd.session) { continue }
    if ($knownSessions -contains [string]$pd.session) { continue }
    $started = if ($pd.startedAt) { [string]$pd.startedAt } else { '?' }
    Write-Output ("{0,-22} {1,6}  {2,-19}  PENDING 上次新建未确认 started={3}" -f $pd.session, 0, "-", $started)
  }
  exit 0
}

# ---- -CheckNet（只读：代理/TUN/直连 Gemini） ----
if ($CheckNet) {
  $r = Test-GeminiNetwork
  if ($r.ok) {
    Write-Output ("OK: " + $r.reason)
    exit 0
  }
  Write-Output ("FAIL: " + $r.reason)
  Write-Output "请打开 Clash Party、启用 TUN 模式，并确认能直接访问 https://gemini.google.com/。"
  exit 16
}

# ---- -ClearPending（不带问题：只清理“上次新建未确认”标记） ----
if ($ClearPending -and -not $Question) {
  if (-not $Session) { Fail 13 "-ClearPending 需要 -Session（要清理哪个讨论的 pending）" }
  $pp = Join-Path $STATE_DIR "$Session.pending.json"
  if (Test-Path $pp) {
    Remove-Item $pp -Force -ErrorAction SilentlyContinue
    Write-Output ("cleared: " + $pp)
  } else {
    Write-Output ("no pending: " + $pp)
  }
  exit 0
}

# ---- -SetMode（只设置/确认模型与思考档；不提问、不写文档） ----
if ($SetMode) {
  # 如果指定了讨论 session，先确认它没有在跑（避免抢它的发送/键盘焦点）
  if ($Session) {
    $lp = Join-Path $STATE_DIR "$Session.lock"
    if (Test-Path $lp) {
      $li = $null
      try { $li = (Read-Text $lp) | ConvertFrom-Json } catch {}
      if ($li -and $li.pid) {
        $alive = $false
        try { $alive = [bool](Get-Process -Id ([int]$li.pid) -ErrorAction Stop) } catch {}
        if ($alive) { Fail 12 "讨论 '$Session' 正在跑（锁被 pid=$($li.pid) 持有）。等它跑完再设置模式。" }
      }
    }
  }
  if (-not (Acquire-Lock "mode")) { Fail 12 "另一个 -SetMode 进程正在运行，等它结束再试。" }

  $modeSession = if ($Session) { "gem-$Session" } else { "gem-browse" }
  $stateM = if ($Session) { Read-DiscussState $Session } else { $null }
  $acctIdxM = -1
  if ($stateM -and $null -ne $stateM.accountIndex) { $acctIdxM = [int]$stateM.accountIndex }
  $acctEmailM = $Account
  if (-not $acctEmailM -and $stateM -and $stateM.account) { $acctEmailM = [string]$stateM.account }
  if ($Account) { $acctEmailM = $Account; $acctIdxM = -1 }
  if ($Session -and -not $stateM -and -not $ConvUrl) {
    Fail 13 "session '$Session' 没有 state；请加 -ConvUrl 指定要设置模式的会话，或去掉 -Session 用当前标签。"
  }
  $targetM = $ConvUrl
  if (-not $targetM -and $stateM -and $stateM.convUrl) { $targetM = [string]$stateM.convUrl }
  $groupM = "Gemini讨论：模式设置"
  if ($stateM -and $stateM.groupTitle) { $groupM = [string]$stateM.groupTitle }

  Connect-Daemon
  Assert-GeminiNetwork
  [void](Force-ActivateBrowser -Nuke -WbSession $modeSession)
  $acctM = Ensure-Account -SessionName $modeSession -AcctIndex $acctIdxM -ExpectEmail $acctEmailM -Group $groupM
  if (-not $acctM) { Fail 14 "浏览器里找不到目标账号（已扫描 u/0..u/4 与默认账号页）。" }
  $script:WbSession = $modeSession
  $script:ConvUrl = $null

  if ($targetM) {
    $canonM = Get-CanonicalConvUrl $targetM ([int]$acctM.index)
    if (-not $canonM) { Fail 13 "-ConvUrl / state 里的会话链接不合法: $targetM" }
    $script:ConvUrl = $canonM
    $cidM = Get-ConvId $canonM
    $stNow = Get-PageState $modeSession
    $already = $stNow -and ((Get-ConvId ([string]$stNow.url)) -eq $cidM) -and $stNow.picker
    if (-not $already) { Reload-Visible $modeSession $canonM -Group $groupM }
    $stM = Wait-PageReady -SessionName $modeSession -Seconds 45
    if (-not $stM -or (Get-ConvId ([string]$stM.url)) -ne $cidM) {
      Fail 6 "会话 $canonM 打不开/地址不对（不要用 -New；检查浏览器是否能打开该链接）"
    }
  } else {
    $stNow = Get-PageState $modeSession
    if (-not $stNow -or -not $stNow.picker) {
      Reload-Visible $modeSession (Get-HomeUrl ([int]$acctM.index)) -Group $groupM
      [void](Wait-PageReady -SessionName $modeSession -Seconds 40)
    }
  }

  $stP = Wait-PickerState -SessionName $modeSession -Seconds 25
  if (-not $stP -or -not $stP.picker) { Fail 5 "模式选择器未渲染（页面可能在后台加载），请保持浏览器可见后重试。" }
  $modelSet = Set-ModelPreference $modeSession
  $thinkSet = Set-ThinkingPreference $modeSession
  $stF = Get-PageState $modeSession
  $pickerF = if ($stF) { [string]$stF.picker } else { "?" }
  if (-not $modelSet -or -not $thinkSet) {
    Write-Output ("FAIL: model={0} thinking={1} picker={2}" -f
      $(if ($modelSet) { $modelSet } else { '?' }),
      $(if ($thinkSet) { $thinkSet } else { '?' }), $pickerF)
    Release-Lock
    exit 17
  }
  Write-Output ("OK: model={0} thinking={1} picker={2}" -f $modelSet, $thinkSet, $pickerF)
  Release-Lock
  exit 0
}

# ---- 解析 session / 文档 / 锚点 ----

if (-not $Question -and -not $CloseExtras -and -not $Attach -and -not $ListChats -and -not $ListModels) {
  Fail 13 "-Question 必填（或改用 -Status / -ListModels / -ListChats / -Attach / -CloseExtras）"
}

function Get-SlugFromDoc {
  param([string]$P)
  $n = [IO.Path]::GetFileNameWithoutExtension($P)
  $n = $n -replace '^\d{4}-\d{2}-\d{2}[-_]', ''
  $n = $n.Trim('-', '_')
  if (-not $n) { $n = "gemini-discuss" }
  return $n
}
function New-SessionSlugFromCwd {
  $raw = Split-Path (Get-Location) -Leaf
  $slug = ($raw.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
  if (-not $slug) { $slug = "gemini-discuss" }
  return $slug
}

if (-not $Session) {
  if ($DocPath) { $Session = Get-SlugFromDoc $DocPath }
  else {
    $cwd = (Get-Location).Path
    $cands = @(Get-AllStates | Where-Object { $_.session -and $_.docPath -and $_.docPath.StartsWith($cwd, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object updatedAt -Descending)
    if ($cands.Count -gt 0 -and -not ($New -or $ForceNew)) {
      $Session = $cands[0].session
      Write-Warning "未指定 -Session，复用当前工作区最近使用的讨论 '$Session'"
    } else {
      $Session = New-SessionSlugFromCwd
      Write-Warning "未指定 -Session，按工作区新建讨论 '$Session'"
    }
  }
}
if ($Session -notmatch '^[A-Za-z0-9._-]+$') { Fail 13 "-Session 只允许字母/数字/._-（当前: $Session）" }
# webbridge 会话名与本地 slug 分开：避免与 chatgpt-discuss 的标签组混淆
$WB_SESSION = "gem-$Session"
$SCAN_SESSION = "gem-browse"

$state = Read-DiscussState $Session

# 已记录账号索引（-ForceNew 不改账号）
$acctIndex = -1
if ($state -and $null -ne $state.accountIndex) { $acctIndex = [int]$state.accountIndex }
$acctEmail = $Account
if (-not $acctEmail -and $state -and $state.account) { $acctEmail = [string]$state.account }

if (-not $DocPath) {
  if ($state -and $state.docPath) { $DocPath = $state.docPath }
  else {
    $qaDir = Join-Path (Get-Location) "docs/gemini_qa"
    if (Test-Path $qaDir) {
      $pat = "(^|[-_])" + [regex]::Escape($Session) + "$"
      $ex = Get-ChildItem $qaDir -Filter "*.md" -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -match $pat } | Select-Object -First 1
      if ($ex) { $DocPath = $ex.FullName }
    }
    if (-not $DocPath) { $DocPath = Join-Path (Get-Location) ("docs/gemini_qa/{0}-{1}.md" -f (Get-Date -Format "yyyy-MM-dd"), $Session) }
  }
}
$DocPath = [IO.Path]::GetFullPath($DocPath)

# ---- -ListModels（只读；打开菜单枚举，不改选择、不写文档） ----
if ($ListModels) {
  Connect-Daemon
  Assert-GeminiNetwork
  # 如果该讨论的会话标签当前就在，优先在它上面枚举（能看到讨论的真实当前模式）；
  # 否则用一个独立的浏览标签，避免把讨论标签导航走。
  $modelSession = $SCAN_SESSION
  $modelGroup = "Gemini讨论：模型检查"
  # 讨论正在跑（锁被活进程持有）时不要动它的标签，避免菜单/焦点干扰发送或等待
  $locked = $false
  $lp = Join-Path $STATE_DIR "$Session.lock"
  if (Test-Path $lp) {
    $li = $null
    try { $li = (Read-Text $lp) | ConvertFrom-Json } catch {}
    if ($li -and $li.pid) {
      try { $locked = [bool](Get-Process -Id ([int]$li.pid) -ErrorAction Stop) } catch { $locked = $false }
    }
  }
  if ($locked) { Write-Warning "讨论 '$Session' 正在跑（锁被 pid=$($li.pid) 持有）→ 模型检查改用独立浏览标签" }
  $sameAccount = (-not $Account) -or (-not $state.account) -or ([string]$Account -eq [string]$state.account)
  if (-not $locked -and $sameAccount -and $state -and $state.convUrl) {
    $mcid = Get-ConvId $state.convUrl
    $hasConvTab = @(Get-SessionGeminiTabs $WB_SESSION | Where-Object { (Get-ConvId $_.url) -eq $mcid }).Count -gt 0
    if ($hasConvTab) {
      $modelSession = $WB_SESSION
      if ($state.groupTitle) { $modelGroup = [string]$state.groupTitle }
    }
  }
  [void](Force-ActivateBrowser -Nuke -WbSession $modelSession)
  # 只读枚举：-Account 留空就自动检测当前标签账号（不要用讨论 state 的旧账号，避免账号切换后误判）
  $acctM = Ensure-Account -SessionName $modelSession -AcctIndex -1 -ExpectEmail $Account -Group $modelGroup
  if (-not $acctM) { Fail 14 "浏览器里找不到目标账号（已扫描 u/0..u/4 与默认账号页）。请先在浏览器登录 Google 账号。" }
  [void](Wait-PageReady -SessionName $modelSession -Seconds 30)
  $stM = Wait-PickerState -SessionName $modelSession -Seconds 25
  if (-not $stM -or -not $stM.picker) { Fail 5 "模式选择器未渲染（页面可能在后台加载）——请保持浏览器可见后重跑" }
  $snap = Get-ModeSnapshot -SessionName $modelSession
  if (-not $snap) { Fail 5 "模式菜单打不开（UI 可能改版）" }
  $items = @($snap.items)
  $models = @(Get-MainMenuItems $items)
  $thinkKnown = @('低', '中', '高', '低点', '中等', '高点', 'Low', 'Medium', 'High', 'Deep Think')
  $thinkItems = @($items | Where-Object { [string]$_.l -in $thinkKnown })
  $recModel = Find-MenuTarget $models $MODEL_PREF
  $recThink = Find-MenuTarget $thinkItems $THINKING_PREF
  $eff = [bool]($recModel -and $recModel.sel -and $recThink -and $recThink.sel)
  Close-ModePicker $modelSession

  if ($Json) {
    [pscustomobject]@{
      account      = [string]$acctM.email
      accountIndex = [int]$acctM.index
      picker       = [string]$snap.picker
      models       = @($models | ForEach-Object { [pscustomobject]@{ label = [string]$_.l; sub = [string]$_.s; name = (Get-ItemModelName $_); selected = [bool]$_.sel } })
      thinking     = @($thinkItems | ForEach-Object { [pscustomobject]@{ label = [string]$_.l; sub = [string]$_.s; selected = [bool]$_.sel } })
      recommended  = [pscustomobject]@{
        model      = $(if ($recModel) { Get-ItemModelName $recModel } else { $null })
        modelLabel = $(if ($recModel) { [string]$recModel.l } else { $null })
        thinking   = $(if ($recThink) { [string]$recThink.l } else { $null })
        effective  = $eff
      }
    } | ConvertTo-Json -Depth 6
  } else {
    Write-Output ("Gemini 账号 {0}（u/{1}）| 当前模式: {2}" -f $acctM.email, $acctM.index, $snap.picker)
    Write-Output ""
    Write-Output "模型:"
    foreach ($m in $models) {
      Write-Output ("  [{0}] {1,-20} {2}" -f $(if ($m.sel) { 'x' } else { ' ' }), [string]$m.l, [string]$m.s)
    }
    Write-Output "思考等级:"
    foreach ($t in $thinkItems) {
      Write-Output ("  [{0}] {1,-20} {2}" -f $(if ($t.sel) { 'x' } else { ' ' }), [string]$t.l, [string]$t.s)
    }
    Write-Output ""
    $recModelName = if ($recModel) { Get-ItemModelName $recModel } else { '?' }
    $recThinkLabel = if ($recThink) { [string]$recThink.l } else { '?' }
    Write-Output ("推荐: {0} + {1}（{2}）" -f $recModelName, $recThinkLabel, $(if ($eff) { '已生效' } else { '未生效，下一轮发问会自动设置' }))
  }
  exit 0
}

# ---- -ListChats（只读；不提问、不改文档、不加锁） ----
if ($ListChats) {
  Connect-Daemon
  Assert-GeminiNetwork
  [void](Force-ActivateBrowser -Nuke -WbSession $SCAN_SESSION)
  $acctL = Ensure-Account -SessionName $SCAN_SESSION -AcctIndex $acctIndex -ExpectEmail $Account -Group "Gemini讨论：会话浏览"
  if (-not $acctL) { Fail 14 "浏览器里找不到目标账号（已扫描 u/0..u/4 与默认账号页）。请先在浏览器登录 Google 账号。" }
  [void](Wait-PageReady -SessionName $SCAN_SESSION -Seconds 30)
  if (-not (Ensure-SidebarOpen -SessionName $SCAN_SESSION)) { Write-Warning "侧栏未确认打开，仍尝试读取…" }
  $chats = Wait-SidebarChats -SessionName $SCAN_SESSION -Seconds 35 -MinCount 1
  if (@($chats).Count -eq 0) {
    Write-Warning "侧栏列表为空（可能水合未完成），可见重载后重试…"
    Reload-Visible $SCAN_SESSION (Get-HomeUrl $acctL.index) -Group "Gemini讨论：会话浏览"
    [void](Wait-PageReady -SessionName $SCAN_SESSION -Seconds 30)
    [void](Ensure-SidebarOpen -SessionName $SCAN_SESSION)
    $chats = Wait-SidebarChats -SessionName $SCAN_SESSION -Seconds 50 -MinCount 1
  }
  $chats = @($chats | Select-Object -First $Limit)
  Write-Output ("Gemini 账号 $($acctL.email)（u/$($acctL.index)）侧栏可见会话 $($chats.Count) 条（最多 $Limit）：")
  Write-Output ""
  $map = Get-LocalAnchorMap
  Write-Output ("{0,-40} {1}" -f "标题", "会话 id")
  foreach ($c in $chats) {
    $t = if ($c.title) { $c.title } else { "(无标题)" }
    if ($t.Length -gt 36) { $t = $t.Substring(0, 35) + "…" }
    $mark = if ($map.ContainsKey($c.id)) { "  ← 已锚定: " + $map[$c.id] } else { "" }
    Write-Output ("{0,-40} {1}{2}" -f $t, $c.id, $mark)
  }
  Write-Output ""
  Write-Output "想接管其中某条：ask-gemini.ps1 -Attach <标题关键字 或 会话id> -Session <你的讨论slug>"
  exit 0
}

# ---- -Attach 解析（标题关键字 / 裸 id / 链接 → ConvUrl） ----
if ($Attach) {
  $aid = Get-ConvId $Attach
  if (-not $aid -and $Attach -match '^[0-9a-f]{8,}$') { $aid = $Attach }
  if ($aid) {
    Write-Warning "Attach: 直接使用给出的会话 id $aid"
  } else {
    Connect-Daemon
    Assert-GeminiNetwork
    [void](Force-ActivateBrowser -Nuke -WbSession $SCAN_SESSION)
    $acctA = Ensure-Account -SessionName $SCAN_SESSION -AcctIndex $acctIndex -ExpectEmail $Account -Group "Gemini讨论：会话浏览"
    if (-not $acctA) { Fail 14 "浏览器里找不到目标账号（已扫描 u/0..u/4 与默认账号页）。" }
    $acctIndex = [int]$acctA.index
    [void](Wait-PageReady -SessionName $SCAN_SESSION -Seconds 30)
    [void](Ensure-SidebarOpen -SessionName $SCAN_SESSION)
    $chats = Wait-SidebarChats -SessionName $SCAN_SESSION -Seconds 35 -MinCount 1
    if (@($chats).Count -eq 0) {
      Write-Warning "侧栏列表为空（可能水合未完成），可见重载后重试…"
      Reload-Visible $SCAN_SESSION (Get-HomeUrl $acctIndex) -Group "Gemini讨论：会话浏览"
      [void](Wait-PageReady -SessionName $SCAN_SESSION -Seconds 30)
      [void](Ensure-SidebarOpen -SessionName $SCAN_SESSION)
      $chats = Wait-SidebarChats -SessionName $SCAN_SESSION -Seconds 50 -MinCount 1
    }
    $hits = @($chats | Where-Object { $_.title -and $_.title -like "*$Attach*" })
    if ($hits.Count -eq 0) { Fail 13 "侧栏没有标题包含 '$Attach' 的会话。先跑 -ListChats 看列表，或直接给 /app/<id>" }
    if ($hits.Count -gt 1) {
      Write-Output "标题 '$Attach' 匹配到 $($hits.Count) 条，请给更精确的关键字或直接给 id："
      foreach ($h in $hits) { Write-Output ("  {0}  {1}" -f $h.id, $h.title) }
      Fail 13 "Attach 目标不唯一"
    }
    $aid = $hits[0].id
    Write-Warning "Attach: '$Attach' → $($hits[0].title)  [$aid]"
  }
  $ConvUrl = Get-CanonicalConvUrl ("https://gemini.google.com/app/" + $aid) $acctIndex
}

# 锚点解析优先级: -ConvUrl > 文档标记 > state
$anchor = $null; $anchorSrc = $null
if ($ConvUrl) {
  $anchor = Get-CanonicalConvUrl $ConvUrl
  if (-not $anchor) { Fail 13 "-ConvUrl 不是合法的 gemini.google.com/.../app/<id> 链接: $ConvUrl" }
  $anchorSrc = "参数"
}
if (-not $anchor) {
  $mk = Get-DocMarker $DocPath
  if ($mk -and $mk['conv'] -and $mk['conv'] -ne 'none') {
    $anchor = Get-CanonicalConvUrl $mk['conv']
    if ($anchor) { $anchorSrc = "文档" }
  }
}
if (-not $anchor -and $state -and $state.convUrl) {
  $anchor = Get-CanonicalConvUrl $state.convUrl
  if ($anchor) { $anchorSrc = "state" }
}
# 旧格式文档：正文头部有 /app/<id> 链接 → 认领
if (-not $anchor) {
  $txt = Read-Text $DocPath
  if ($txt) {
    $head = if ($txt.Length -gt 3000) { $txt.Substring(0, 3000) } else { $txt }
    $m = [regex]::Match($head, 'gemini\.google\.com/(?:u/\d+/)?app/([0-9a-f]{8,})')
    if ($m.Success) {
      $anchor = Get-CanonicalConvUrl ("https://gemini.google.com/app/" + $m.Groups[1].Value)
      $anchorSrc = "文档(旧格式链接)"
      Write-Warning "该文档无 gemini-discuss 标记，已从正文认领会话链接作锚点: $anchor"
    }
  }
}
if ($anchor -and $state -and $state.convUrl) {
  $sc = Get-ConvId $state.convUrl
  if ($sc -and $sc -ne (Get-ConvId $anchor)) { Write-Warning "文档标记与 state 不一致，以 $anchorSrc 为准，已自愈 state" }
}

if ($anchor -and ($New -and -not $ForceNew)) {
  Fail 10 @"
讨论 '$Session' 已经有一条会话线程，拒绝新建。
  现有会话: $anchor
  要接着聊（推荐）: 去掉 -New 重跑同样的命令
  确实要开新线程  : 加 -ForceNew（旧链接会归档进 state 的 convHistory）
  想看看都有哪些   : pwsh -File ask-gemini.ps1 -Status
"@
}

$creating = (-not $anchor) -or $ForceNew
if ($state) {
  if (-not $GroupTitle -and $state.groupTitle) { $GroupTitle = $state.groupTitle }
  if (-not $Title -and $state.title) { $Title = $state.title }
}
if (-not $Title) { $Title = if ($GroupTitle) { $GroupTitle -replace '^Gemini讨论[：:]\s*', '' } else { $Session } }
if (-not $GroupTitle) { $GroupTitle = "Gemini讨论：$Title" }
if ($Title.Length -gt 60) { $Title = $Title.Substring(0, 60) }

Write-Warning "session=$Session | 文档=$DocPath"
Write-Warning "账号=$(if ($acctEmail) { $acctEmail } else { '自动检测（浏览器当前登录）' }) | 首选模式=$($MODEL_PREF[0]) + $($THINKING_PREF[0])"
Write-Warning ("模式=" + $(if ($creating) { "新建会话线程" } else { "续聊（锚点来自$anchorSrc）" }) + $(if ($anchor) { " | $anchor" } else { "" }))

# ---- -Attach 纯绑定 ----
if ($Attach -and -not $Question) {
  if (-not $anchor) { Fail 13 "-Attach 已解析但没拿到有效锚点" }
  $hist = @(); if ($state -and $state.convHistory) { $hist = @($state.convHistory) }
  if ($state -and $state.convUrl) {
    $oc = Get-CanonicalConvUrl $state.convUrl
    if ($oc -and (Get-ConvId $oc) -ne (Get-ConvId $anchor) -and $hist -notcontains $oc) { $hist += $oc; Write-Warning "旧锚点已归档进 convHistory: $oc" }
  }
  $rd = Get-DocRoundCount $DocPath
  Write-DiscussState $Session (@{
    session = $Session; convUrl = $anchor; convHistory = $hist; docPath = $DocPath
    title = $Title; groupTitle = $GroupTitle; rounds = $rd
    account = $acctEmail; accountIndex = $acctIndex; mode = $(if ($state) { $state.mode } else { $null })
    scopeConfirmedAt = $(if ($ScopeConfirmed) { (Get-Date).ToString("s") } elseif ($state -and $state.scopeConfirmedAt) { [string]$state.scopeConfirmedAt } else { $null })
    createdAt = $(if ($state -and $state.createdAt) { $state.createdAt } else { (Get-Date).ToString("s") })
    updatedAt = (Get-Date).ToString("s")
  })
  if (-not (Test-Path $DocPath)) { Write-DocHeader -Path $DocPath -DocTitle $Title -S $Session -Curl $anchor -Acct $acctEmail -Mode "-" }
  Update-DocMarker -Path $DocPath -S $Session -Curl $anchor -Acct $acctEmail -Mode $(if ($state) { $state.mode } else { "-" }) -Rounds $rd
  Write-Warning "已绑定（本轮未发问）: session=$Session → $anchor"
  Write-Warning "文档: $DocPath （已有 $rd 轮）"
  $anchor
  exit 0
}

# ---- 结构化提问组装（-Background / -Context / -ContextFile / -Expect） ----
$QuestionText = $Question
if ($Background -or $Context -or @($ContextFile).Count -gt 0 -or $Expect) {
  $QuestionText = Build-QuestionText -Q $Question -Bg $Background -Ctx $Context -CtxFiles $ContextFile -ExpectText $Expect -MaxChars $MaxContextChars
}
# 默认防止回答被放进 Canvas（Canvas 正文不在 .markdown 里，脚本只能读到摘要）
if (-not $NoCanvasGuard -and $QuestionText -notmatch 'Canvas|独立文档|artifact') {
  $QuestionText = $QuestionText.TrimEnd() + "`r`n`r`n（请直接在本轮对话正文中完整回答，不要创建 Canvas / 独立文档 / artifact。）"
}
if ($DryRun) {
  # 只打印最终提问全文：发问前核对上下文，不碰浏览器、不写文档、不耗额度
  Write-Output $QuestionText
  exit 0
}

# ---- 首轮讨论契约确认（只在新讨论、且确实要发问时要求一次） ----
# 目的：避免背景/目标/约束没对齐就开跑，后面越聊越歪。确认一次后不再问。
if ($creating -and $Question -and -not $ScopeConfirmed -and -not $SkipScopeConfirm) {
  Fail 15 @"
新建讨论前，先和用户确认一次“讨论契约”（只在首轮确认，后续不再问）：
  1. 背景：系统/项目、目标、硬约束（平台/版本/延迟/成本/合规）
  2. 目标：这次要做的决策或产出
  3. 资料与代码清单：哪些文件/模块/函数；Verilog 要列模块层次、端口、时钟/复位、连线关系
  4. 期望输出：方案/对比/代码骨架/评审；明确不要什么

确认后加 -ScopeConfirmed 重跑同一条命令。
一句话事实问答可加 -SkipScopeConfirm；后续轮次本来就不会再要求。
"@
}

# ---- 锁 + daemon ----
if (-not (Acquire-Lock $Session)) {
  Fail 12 "session '$Session' 已有另一个 ask-gemini 进程在运行（锁文件未过期）。等它跑完再试——不要并发。"
}
$script:ProgressPath = Join-Path $STATE_DIR "$Session.progress.json"
$script:ProgressSession = $Session
$pendingPath = Join-Path $STATE_DIR "$Session.pending.json"
Write-RoundProgress -Phase "opening"
Connect-Daemon
Assert-GeminiNetwork

$script:WbSession = $WB_SESSION
$script:ConvUrl = $anchor
[void](Force-ActivateBrowser -Nuke)

# ---- 账号确认 ----
$acct = Ensure-Account -SessionName $WB_SESSION -AcctIndex $acctIndex -ExpectEmail $acctEmail -Group $GroupTitle
if (-not $acct) { Fail 14 "浏览器里找不到目标账号（已扫描 u/0..u/4 与默认账号页）。请先在浏览器登录对应 Google 账号。" }
$acctEmail = [string]$acct.email
$acctIndex = [int]$acct.index
Write-Warning "账号确认: $acctEmail（u/$acctIndex）"

# 补全账号索引到会话 URL（Attach/裸 id 场景可能缺 /u/N）
if ($script:ConvUrl -and $script:ConvUrl -notmatch '/u/\d+/') {
  $script:ConvUrl = Get-CanonicalConvUrl $script:ConvUrl $acctIndex
  $anchor = $script:ConvUrl
  Write-Warning "已补全账号索引: $anchor"
}

# ---- 新建会话的 pending 闸门（防止失败后重跑又开一条新会话） ----
if ($creating -and $Question) {
  if ($ClearPending) {
    Remove-Item $pendingPath -Force -ErrorAction SilentlyContinue
    Write-Warning "已清除 pending: $pendingPath"
  }
  if ((Test-Path $pendingPath) -and -not $ForceNew) {
    Fail 18 @"
上一次“新建会话”没有确认完成（pending: $pendingPath）。
脚本不会自动再建一个新会话；请 agent 先检查浏览器里是否已经有本次问题/回答：
  - 已发出 / 已回答：把结果收回来（必要时用 -Attach / -ConvUrl 或手工整理文档），再清理 pending。
  - 未发出：确认后由 agent 决定是否加 -ClearPending 再跑一轮。
  - 确实要放弃旧线程：加 -ForceNew（会归档旧锚点并覆盖 pending）。
  - 只看标记：-Status（PENDING 行）。
"@
  }
  $pendingObj = @{
    session = $Session; phase = 'creating'; startedAt = (Get-Date).ToString("s")
    docPath = $DocPath; title = $Title; pid = $PID
  }
  Write-Utf8 $pendingPath ($pendingObj | ConvertTo-Json -Compress)
}

# ---- 打开目标页面 ----
if ($creating) {
  Write-Warning "打开 Gemini 新对话（/u/$acctIndex/app）"
  Reload-Visible $WB_SESSION (Get-HomeUrl $acctIndex) -Group $GroupTitle
  $st = Wait-PageReady -SessionName $WB_SESSION -Seconds 40
  if (-not $st -or -not $st.ed) { Fail 5 "Gemini 新对话页未就绪（40s 内没看到输入框）——可能是登录墙/加载失败/改版" }
  # 确保从零态开始（若恢复了上次会话，点“发起新对话”）
  if ($st.uq -gt 0) {
    Write-Warning "页面非零态，点击「发起新对话」"
    try { Invoke-WB "click" @{ selector = "a[aria-label=`"发起新对话`"], a[href$=`"/app`"]" } $WB_SESSION | Out-Null } catch {}
    Start-Sleep -Seconds 2
    [void](Wait-PageReady -SessionName $WB_SESSION -Seconds 20)
  }
} else {
  $convId = Get-ConvId $anchor
  $tab = Resolve-ConvTab -SessionName $WB_SESSION -ConvId $convId -MaxRecover $MaxRecover -Group $GroupTitle
  if (-not $tab) { Fail 6 "有锚点 $anchor，但既找不到标签也开不出标签。不要用 -New！可先跑 -Status 看记录。" }
  if (-not $NoDedupe) {
    $closed = Close-StrayTabs -SessionName $WB_SESSION -KeepConvId $convId
    if ($closed -gt 0) {
      $tab = Resolve-ConvTab -SessionName $WB_SESSION -ConvId $convId -MaxRecover 1 -Group $GroupTitle
      if (-not $tab) { Fail 6 "清理游离标签后无法回到锚定会话（不要用 -New）" }
    }
  }
  # 就绪检测：已有会话应能看到历史消息（uq>=1）；否则可见重载一次
  $st = Wait-PageReady -SessionName $WB_SESSION -Seconds 35 -MinUq 1
  if (-not $st -or [int]$st.uq -lt 1) {
    Write-Warning "会话内容未渲染（Gemini 后台加载降级态），执行可见重载…"
    Reload-Visible $WB_SESSION $anchor -Group $GroupTitle
    $st = Wait-PageReady -SessionName $WB_SESSION -Seconds 45 -MinUq 1
  }
  if (-not $st -or -not $st.ed) { Fail 5 "Gemini 页面未就绪（会话页加载失败）" }
  if ([int]$st.uq -lt 1) { Fail 6 "锚定会话 $anchor 打开后看不到任何消息（可能账号不符/会话被删）" }
}

# ---- CloseExtras / 无问题快速出口 ----
if ($CloseExtras) {
  $keepId = Get-ConvId $script:ConvUrl
  Write-Warning "CloseExtras: 关闭该 session 内不属于本讨论的 gemini 标签"
  $closed = 0
  foreach ($t in (Get-SessionGeminiTabs $WB_SESSION)) {
    if ($closed -ge 20) { break }
    if ($keepId -and (Get-ConvId $t.url) -eq $keepId) { continue }
    try { Invoke-WB "find_tab" @{ url = $t.url } $WB_SESSION | Out-Null; Invoke-WB "close_tab" @{} $WB_SESSION | Out-Null; $closed++ } catch {}
  }
  Write-Warning "CloseExtras: 关闭 $closed 个"
  if (-not $Question) { Release-Lock; exit 0 }
}

# ---- 发送前硬校验 ----
if (-not $creating) {
  $convId = Get-ConvId $anchor
  $deadline = (Get-Date).AddSeconds(30)
  $ok = $false; $href = ""
  while ((Get-Date) -lt $deadline) {
    try { $href = Eval-JS "location.href" $WB_SESSION } catch {}
    if ($href -and (Get-ConvId $href) -eq $convId) { $ok = $true; break }
    Start-Sleep -Milliseconds 1200
  }
  if (-not $ok) { Fail 11 "发送前校验失败：当前页面 '$href' 不是锚定会话 $anchor。请检查该标签是否被手动导航走了（不要用 -New 绕开）" }
}

# ---- 模式设置（尽力而为；失败只告警不阻断） ----
# 说明：会话页在隐藏态加载时可能不渲染模式选择器（可见才渲染家族）→ 短等待 + 沿用记录值
Write-RoundProgress -Phase "mode"
[void](Wait-PickerState $WB_SESSION 8)
$modeActual = $null
$modelActual = Set-ModelPreference $WB_SESSION
$thinkingActual = Set-ThinkingPreference $WB_SESSION
if ($modelActual -and $thinkingActual) { $modeActual = "$modelActual $thinkingActual" }
elseif ($modelActual) { $modeActual = $modelActual }
elseif ($thinkingActual) { $modeActual = $thinkingActual }
if (-not $modeActual) {
  $stNow = Get-PageState $WB_SESSION
  if ($stNow -and $stNow.picker) {
    $modeActual = ($stNow.picker -replace '\s', '')
  } elseif ($state -and $state.mode -and $state.mode -ne '未校验') {
    $modeActual = "$($state.mode)"
    Write-Warning "本轮未能复核模式（选择器未渲染），沿用记录值: $modeActual"
  } else {
    $modeActual = "未校验"
  }
}
$script:ProgressModel = $modeActual
Write-Warning "模式确认: $modeActual"

# ---- 填入 + 发送（不做自动重发；失败由 agent 检查后决定） ----

if (Test-GeminiLimited $WB_SESSION) {
  Fail 19 "Gemini 已显示限流/额度耗尽。脚本不会自动重试；等额度恢复或由 agent 决定下一步。"
}
$script:BaseUq = 0
$st0 = Get-PageState $WB_SESSION
if ($st0) { $script:BaseUq = [int]$st0.uq }

function Try-SendRound {
  param([string]$SessionName, [string]$TextValue)
  # 返回 @{ sent = $bool; st = (最新页面状态) }。
  # 不做自动重载/重发：失败的下一步由 agent 检查浏览器后决定，脚本不替它判断。
  [void](Ensure-Foreground)
  if (-not (Fill-Question $SessionName $TextValue)) { return @{ sent = $false; err = 'fill' } }
  if (-not (Wait-SendButton $SessionName 25)) { return @{ sent = $false; err = 'gate' } }
  Send-Enter $SessionName
  Start-Sleep -Milliseconds 1200
  # 核实发送：uq 是否 +1
  $dl = (Get-Date).AddSeconds(12)
  while ((Get-Date) -lt $dl) {
    $st = Get-PageState $SessionName
    if ($st -and [int]$st.uq -gt $script:BaseUq) { return @{ sent = $true; st = $st } }
    Start-Sleep -Milliseconds 1200
  }
  return @{ sent = $false; err = 'unverified' }
}

$script:Creating = $creating
if ($creating) { $script:ConvUrl = Get-HomeUrl $acctIndex }

$sendRes = Try-SendRound -SessionName $WB_SESSION -TextValue $QuestionText
if (-not $sendRes.sent -and $sendRes.err -eq 'fill') { Fail 7 "填入问题失败（.ql-editor 不可用，可能是页面改版）。不要盲重试；检查页面后由 agent 决定是否重跑。" }
if (-not $sendRes.sent -and $sendRes.err -eq 'gate') { Fail 7 "填入后发送键未出现（页面可能降级）。不要盲重试；检查浏览器后由 agent 决定是否重跑。" }
if (-not $sendRes.sent -and (Test-GeminiLimited $WB_SESSION)) { Fail 19 "Gemini 已显示限流/额度耗尽。脚本不会自动重试；等额度恢复或由 agent 决定下一步。" }
if (-not $sendRes.sent) { Fail 8 "发送后 12s 内未核实到新提问。不要盲重试；先检查浏览器/会话记录（必要时 -Attach 接管），由 agent 决定下一步。" }

# 发送成功：新建模式捕获会话链接
if ($creating) {
  $dl = (Get-Date).AddSeconds(30)
  $captured = $null
  while ((Get-Date) -lt $dl) {
    try {
      $href = Eval-JS "location.href" $WB_SESSION
      $c = Get-CanonicalConvUrl $href $acctIndex
      if ($c) { $captured = $c; break }
    } catch {}
    Start-Sleep -Milliseconds 1500
  }
  if ($captured) {
    $script:ConvUrl = $captured
    Write-Warning "已捕获会话链接: $captured"
  } else {
    Write-Warning "30s 内没捕获到 /app/<id> 链接——本轮照常记录；下一轮会用会话浏览标签认领"
  }
}

# ---- 等待生成完成 ----

$stWait = Get-PageState $WB_SESSION
$baseUq = if ($stWait) { [int]$stWait.uq } else { 1 }
$baseMr = if ($stWait) { [int]$stWait.mr } else { 0 }
$script:Answer = $null
$deadline = (Get-Date).AddSeconds($TimeoutSec)
$tStart = Get-Date
$lastLen = -1; $stableCount = 0
# 等待期最小打扰（2026-10-19 实测：窗口最小化后回答仍会写入 DOM）
# → 默认不抢焦点；仅当连续 120s 完全没有进展时才轻激活一次（最多 2 次）
$lastProgress = Get-Date
$lastProg = Get-Date
$lastMr = if ($stWait) { [int]$stWait.mr } else { 0 }
$stallNudges = 0
$seenStop = $false
$script:CanvasTitle = $null
Write-RoundProgress -Phase "waiting" -Mr $lastMr -Uq $baseUq
while ((Get-Date) -lt $deadline) {
  $elapsedNow = [int]((Get-Date) - $tStart).TotalSeconds
  # 自适应轮询：短问题快取，长思考降频（减少 webbridge HTTP 次数）
  $pollMs = if ($elapsedNow -lt 30) { 1200 } elseif ($elapsedNow -lt 120) { 2000 } else { 3000 }
  Start-Sleep -Milliseconds $pollMs
  $st = Get-PageState $WB_SESSION
  if (-not $st) { continue }
  if ($st.stop) { $seenStop = $true }
  if ([int]$st.mr -gt $baseMr -and $st.canvas -and $st.canvasTitle) { $script:CanvasTitle = [string]$st.canvasTitle }
  if ([int]$st.mr -ne $lastMr) { $lastMr = [int]$st.mr; $lastProgress = Get-Date }
  if (((Get-Date) - $lastProgress).TotalSeconds -gt 120 -and $stallNudges -lt 2) {
    $stallNudges++
    Write-Warning "等待生成超过 120s 无进展，轻激活一次以刷新渲染（第 $stallNudges 次）"
    [void](Force-ActivateBrowser)
    $lastProgress = Get-Date
  }
  if (((Get-Date) - $lastProg).TotalSeconds -ge [Math]::Max(5, $ProgressSec)) {
    $lastProg = Get-Date
    $curLen = if ($lastLen -gt 0) { $lastLen } else { 0 }
    Write-RoundProgress -Phase "waiting" -ElapsedSec $elapsedNow -AnswerChars $curLen -Mr ([int]$st.mr) -Uq ([int]$st.uq) -Stop ([bool]$st.stop) -Done ([bool]$st.done)
    if ($Progress) {
      [Console]::Error.WriteLine("[progress] waiting ${elapsedNow}s answer=$curLen mr=$($st.mr) uq=$($st.uq) stop=$($st.stop) done=$($st.done)")
    }
  }
  if ([int]$st.mr -ge [int]$st.uq -and [int]$st.uq -ge 1) {
    # 2026-11 UI：完成信号 = 最后一条 model-response 的 response-footer 带 complete，
    # 且停止按钮已消失。Deep Research 期间 footer 可能提前 complete，但停止按钮仍在；
    # 绝不能只凭 footer/文本稳定收口：最高思考档会在正文中途停顿，实测会截断（Q2 只拿到 68 字）。
    $canRead = -not $st.stop
    if ($canRead) {
      $md = Get-LastAnswerMarkdown $WB_SESSION
      $len = if ($md) { $md.Length } else { 0 }
      if ($len -gt 0) {
        if ($len -eq $lastLen) { $stableCount++ } else { $stableCount = 0 }
        $lastLen = $len
        if ($st.done -and -not $st.stop) {
          $final = Get-AnswerText $WB_SESSION
          if ($final) { $script:Answer = $final; break }
        }
        # 看到过“停止回答”且它已消失 = 本轮生成确实结束；此时才允许按稳定文本收口。
        if ($seenStop -and -not $st.stop -and $stableCount -ge 2) {
          $final = Get-AnswerText $WB_SESSION
          if ($final) { $script:Answer = $final; break }
        }
        # 旧 UI 没有 response-footer 时的兜底（新 UI 不启用，避免思考停顿误判）。
        if (-not $st.hasFooter -and -not $st.stop -and $stableCount -ge 2) {
          $final = Get-AnswerText $WB_SESSION
          if ($final) { $script:Answer = $final; break }
        }
      }
    }
  }
}
$elapsedWait = [int]((Get-Date) - $tStart).TotalSeconds
if ($script:CanvasTitle) {
  Write-Warning "本轮回答生成了 Canvas 文档卡片「$($script:CanvasTitle)」——脚本只能读取对话正文摘要，完整内容需在网页端打开该卡片。下一轮请在 -Expect 里明确：直接回答，不要创建 Canvas。"
}

if (-not $script:Answer) {
  Write-Warning "生成超时（已等 ${elapsedWait}s），最后再读一次…"
  $stF = Get-PageState $WB_SESSION
  if ($stF -and [int]$stF.mr -ge [int]$stF.uq -and [int]$stF.uq -ge 1) {
    $md = Get-AnswerText $WB_SESSION
    if ($md) { $script:Answer = $md }
  }
}
if (-not $script:Answer) {
  if (Test-GeminiLimited $WB_SESSION) {
    Fail 19 "Gemini 已显示限流/额度耗尽（生成超时）。脚本不会自动重试；等额度恢复或由 agent 决定下一步。"
  }
  Fail 9 "生成超时（$TimeoutSec s）且无可用回答；会话链接已记录。不要自动重发；先检查会话/浏览器，由 agent 决定下一步。"
}

# ---- 写文档 + 固化状态 ----

$anchorFinal = if ($script:ConvUrl) { $script:ConvUrl } else { $anchor }
if (-not $anchorFinal) { $anchorFinal = "unknown" }
Ensure-Dir (Split-Path $DocPath -Parent)
$round = (Get-DocRoundCount $DocPath) + 1
if (-not (Test-Path $DocPath)) {
  Write-DocHeader -Path $DocPath -DocTitle $Title -S $Session -Curl $anchorFinal -Acct $acctEmail -Mode $modeActual
  $round = 1
}
$ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$entry = "`r`n## Q$round $ts`r`n**Q:** $QuestionText`r`n`r`n**A:**`r`n$($script:Answer)`r`n"
if ($script:CanvasTitle) {
  $entry += "`r`n> ⚠️ 本轮回答生成了 Canvas 文档卡片「$($script:CanvasTitle)」；以上仅为对话正文摘要，完整内容请在网页端打开该卡片。`r`n"
}
[System.IO.File]::AppendAllText($DocPath, $entry, (New-Object System.Text.UTF8Encoding($false)))
Update-DocMarker -Path $DocPath -S $Session -Curl $anchorFinal -Acct $acctEmail -Mode $modeActual -Rounds $round
Write-RoundProgress -Phase "done" -ElapsedSec $elapsedWait -AnswerChars $script:Answer.Length -Done $true

$hist = @()
if ($state -and $state.convHistory) { $hist = @($state.convHistory) }
if ($state -and $state.convUrl) {
  $oc = Get-CanonicalConvUrl $state.convUrl
  if ($oc -and (Get-ConvId $oc) -ne (Get-ConvId $anchorFinal) -and $hist -notcontains $oc) { $hist += $oc }
}
Write-DiscussState $Session (@{
  session = $Session; convUrl = $anchorFinal; convHistory = $hist; docPath = $DocPath
  title = $Title; groupTitle = $GroupTitle; rounds = $round
  account = $acctEmail; accountIndex = $acctIndex; mode = $modeActual
  scopeConfirmedAt = $(if ($ScopeConfirmed) { (Get-Date).ToString("s") } elseif ($SkipScopeConfirm) { "skipped" } elseif ($state -and $state.scopeConfirmedAt) { [string]$state.scopeConfirmedAt } else { $null })
  createdAt = $(if ($state -and $state.createdAt) { $state.createdAt } else { (Get-Date).ToString("s") })
  updatedAt = (Get-Date).ToString("s")
})
if ($creating -and (Test-Path $pendingPath)) {
  Remove-Item $pendingPath -Force -ErrorAction SilentlyContinue
  Write-Warning "已清除 pending（本轮新建已确认完成）"
}

Write-Warning "Q&A 已追加: $DocPath (Q$round) | 会话: $anchorFinal | 模式: $modeActual"
Release-Lock
$script:Answer
