#!/usr/bin/env pwsh
<#
.SYNOPSIS
  gemini-discuss 的自检（改完脚本跑这个，不依赖 AI 自己判断"改对没改对"）。
.DESCRIPTION
  三部分：
    A. 静态检查：对真实脚本跑 lint.ps1（必须 0 ERROR）
    B. 检查器自证：对故意注入坑的样本跑 lint.ps1（必须抓到 >=6 项）
    C. 离线行为：只测不碰浏览器的路径（用不可达 daemon 逼它提前失败），校验退出码
       T1 -Status 空状态            → 0
       T2 已有锚点 + -New           → 10（拒绝新建）
       T3 非法 -ConvUrl             → 13
       T4 既无 -Question 也无模式   → 13
       T5 锁被活跃进程持有          → 12
       T6 旧文档链接认领             → 3（但必须报"旧格式链接"）
       T7 -BindChat + daemon 不可达 → 3
       T8 -ListModels + daemon 不可达 → 3
       T9 -DryRun 结构化提问          → 0，且包含四段标题
       T10 新讨论未确认契约          → 15
       T11 -ScopeConfirmed + daemon 不可达 → 3
       T12 -SkipScopeConfirm + daemon 不可达 → 3
       T13 -SetMode + daemon 不可达 → 3
       T14 -ClearPending 清理 pending → 0 且文件消失
  退出码 0 = 全 PASS。
.EXAMPLE
  pwsh -File selftest.ps1
#>
param(
  [string]$SkillDir = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = "Continue"
# 子进程 ask-gemini.ps1 现在固定用 UTF-8 写控制台；父进程也必须按 UTF-8 解码，
# 否则中文 Windows 上会把子进程输出读成乱码，导致断言误判。
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch {}
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$scriptPath = Join-Path $SkillDir "scripts\ask-gemini.ps1"
$lintPath   = Join-Path $SkillDir "tools\lint.ps1"
$badSample  = Join-Path $SkillDir "tools\lint-testdata-bad.ps1"
$pwshExe    = (Get-Process -Id $PID).Path

$results = New-Object System.Collections.Generic.List[object]
function Add-Result {
  param([string]$Name, [bool]$Ok, [string]$Detail = "")
  [void]$results.Add([pscustomobject]@{ 项 = $Name; 结果 = $(if ($Ok) { "PASS" } else { "FAIL" }); 说明 = $Detail })
  $color = if ($Ok) { "Green" } else { "Red" }
  Write-Host ("  [{0}] {1}  {2}" -f $(if ($Ok) { "PASS" } else { "FAIL" }), $Name, $Detail) -ForegroundColor $color
}

function Invoke-Target {
  param([string[]]$TargetArgs, [hashtable]$Env)
  $saved = @{}
  foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process'); [Environment]::SetEnvironmentVariable($k, $Env[$k], 'Process') }
  try {
    $raw = & $pwshExe -NoProfile -File $scriptPath @TargetArgs 2>&1
    return @{ code = $LASTEXITCODE; out = ($raw | ForEach-Object { $_.ToString() }) -join "`n" }
  } finally {
    foreach ($k in $Env.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process') }
  }
}

$tmpRoot = Join-Path $env:TEMP ("gem-selftest-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$tmpState = Join-Path $tmpRoot "state"
$tmpWork  = Join-Path $tmpRoot "work"
$tmpDocs  = Join-Path $tmpWork "docs\gemini_qa"
New-Item -ItemType Directory -Path $tmpState, $tmpDocs -Force | Out-Null
$envMap = @{ GEMINI_DISCUSS_STATE = $tmpState }
$deadDaemon = @("-Daemon", "http://127.0.0.1:19999")   # 不可达：逼脚本在碰浏览器之前失败

Write-Host ""
Write-Host "=== A. 静默检查（真实脚本） ===" -ForegroundColor Cyan
& $pwshExe -NoProfile -File $lintPath -Path $scriptPath 2>&1 | Out-Null
Add-Result "A1 lint 真实脚本 0 ERROR" ($LASTEXITCODE -eq 0) "exit=$LASTEXITCODE"

Write-Host ""
Write-Host "=== B. 检查器自证（故意注入坑的样本）===" -ForegroundColor Cyan
$badOut = (& $pwshExe -NoProfile -File $lintPath -Path $badSample 2>&1) -join "`n"
$badCount = ([regex]::Matches($badOut, '(?m)^\s+(E\d|W\d) ')).Count
Add-Result "B1 样本被拦下（>=6 项）" ($badCount -ge 6 -and $LASTEXITCODE -ne 0) "抓到 $badCount 项"
foreach ($need in @('E1 ', 'E2 ', 'E3 ', 'E4 ')) {
  Add-Result "B2 抓到 $need" ($badOut -match [regex]::Escape($need)) ""
}

Write-Host ""
Write-Host "=== C. 离线行为（不碰浏览器） ===" -ForegroundColor Cyan
Push-Location $tmpWork
try {
  # T1
  $r = Invoke-Target -TargetArgs @("-Status") -Env $envMap
  Add-Result "T1 -Status 空状态 → 0" ($r.code -eq 0) "exit=$($r.code)"

  # T2：先放一个已有锚点的 state
  $docPath = Join-Path $tmpDocs "t2.md"
  @{
    session = 't2'; convUrl = 'https://gemini.google.com/u/2/app/0123456789abcdef'
    convHistory = @(); docPath = $docPath; title = 't2'; groupTitle = 'Gemini讨论：t2'
    rounds = 1; account = 'x@y.com'; accountIndex = 2; mode = '4 Argon 高点'
    createdAt = '2026-10-15T00:00:00'; updatedAt = '2026-10-15T00:00:00'
  } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $tmpState "t2.json") -Encoding UTF8
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t2", "-New", "-DocPath", $docPath) + $deadDaemon) -Env $envMap
  Add-Result "T2 已有锚点 + -New → 10" ($r.code -eq 10) "exit=$($r.code)"

  # T3
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t3", "-ConvUrl", "not-a-url", "-DocPath", (Join-Path $tmpDocs "t3.md")) + $deadDaemon) -Env $envMap
  Add-Result "T3 非法 -ConvUrl → 13" ($r.code -eq 13) "exit=$($r.code)"

  # T4
  $r = Invoke-Target -TargetArgs @("-Session", "t4") -Env $envMap
  Add-Result "T4 既无 -Question 也无模式 → 13" ($r.code -eq 13) "exit=$($r.code)"

  # T5：伪造一个"活跃进程持有"的锁
  $lockPath = Join-Path $tmpState "t5.lock"
  @{ pid = $PID; time = (Get-Date).ToString("o"); session = 't5' } | ConvertTo-Json -Compress |
    ForEach-Object { [System.IO.File]::WriteAllText($lockPath, $_, (New-Object System.Text.UTF8Encoding($false))) }
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t5", "-DocPath", (Join-Path $tmpDocs "t5.md"), "-SkipScopeConfirm") + $deadDaemon) -Env $envMap
  Add-Result "T5 锁被活跃进程持有 → 12" ($r.code -eq 12) "exit=$($r.code)"
  Remove-Item $lockPath -Force -ErrorAction SilentlyContinue

  # T6：旧格式文档（无标记但有 /app/<id> 链接）
  $legacyDoc = Join-Path $tmpDocs "legacy.md"
  @(
    "# Gemini 讨论：老文档（2026-10-01）"
    "- 会话: rigol-xaxis | 模式: 4 Argon 高点 | 链接: https://gemini.google.com/u/2/app/0123456789abcdef"
    ""
    "## Q1"
    "**Q:** 老问题"
  ) -join "`r`n" | Set-Content $legacyDoc -Encoding UTF8
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t6", "-DocPath", $legacyDoc) + $deadDaemon) -Env $envMap
  $adopted = $r.out -match '旧格式链接' -and $r.out -match '0123456789abcdef'
  Add-Result "T6 旧文档链接被认领" $adopted "exit=$($r.code)"

  # T7：Attach 关键词 + 不可达 daemon → 3（daemon 先失败）
  $r = Invoke-Target -TargetArgs (@("-BindChat", "某会话", "-Session", "t7", "-DocPath", (Join-Path $tmpDocs "t7.md")) + $deadDaemon) -Env $envMap
  Add-Result "T7 -BindChat + daemon 不可达 → 3" ($r.code -eq 3) "exit=$($r.code)"

  # T8：-ListModels + 不可达 daemon → 3（不需要 -Question）
  $r = Invoke-Target -TargetArgs (@("-ListModels") + $deadDaemon) -Env $envMap
  Add-Result "T8 -ListModels + daemon 不可达 → 3" ($r.code -eq 3) "exit=$($r.code)"

  # T9：-DryRun 结构化提问 → 0，且四段齐全（不碰浏览器、不写文档）
  $ctxFile = Join-Path $tmpWork "ctx.md"
  $ctxText = @'
# 示例

```c
int add(int a,int b){return a+b;}
```
'@
  $ctxText | Set-Content $ctxFile -Encoding UTF8
  $r = Invoke-Target -TargetArgs @("-DryRun", "-Session", "t9", "-Background", "背景X", "-Context", "片段Y", "-ContextFile", $ctxFile, "-Question", "问题Z", "-Expect", "期望W") -Env $envMap
  $hasAll = ($r.out -match '## 背景') -and ($r.out -match '## 相关资料 / 代码') -and ($r.out -match '## 问题') -and ($r.out -match '## 期望的回答')
  Add-Result "T9 -DryRun 结构化提问 → 0 且四段齐全" ($r.code -eq 0 -and $hasAll) "exit=$($r.code)"

  # T10：新讨论未确认契约 → 15（在 daemon 之前拦截）
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t10", "-DocPath", (Join-Path $tmpDocs "t10.md")) + $deadDaemon) -Env $envMap
  Add-Result "T10 新讨论未确认契约 → 15" ($r.code -eq 15) "exit=$($r.code)"

  # T11：确认契约后放行 → daemon 先失败 3
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t11", "-DocPath", (Join-Path $tmpDocs "t11.md"), "-ScopeConfirmed") + $deadDaemon) -Env $envMap
  Add-Result "T11 -ScopeConfirmed + daemon 不可达 → 3" ($r.code -eq 3) "exit=$($r.code)"

  # T12：显式跳过契约（事实问答）→ daemon 先失败 3
  $r = Invoke-Target -TargetArgs (@("-Question", "x", "-Session", "t12", "-DocPath", (Join-Path $tmpDocs "t12.md"), "-SkipScopeConfirm") + $deadDaemon) -Env $envMap
  Add-Result "T12 -SkipScopeConfirm + daemon 不可达 → 3" ($r.code -eq 3) "exit=$($r.code)"

  # T13：-SetMode + 不可达 daemon → 3（不提问、不开浏览器）
  $r = Invoke-Target -TargetArgs (@("-SetMode", "-SkipNetworkCheck") + $deadDaemon) -Env $envMap
  Add-Result "T13 -SetMode + daemon 不可达 → 3" ($r.code -eq 3) "exit=$($r.code)"

  # T14：-ClearPending 只清理 pending，不碰浏览器
  $pendingPath = Join-Path $tmpState "t14.pending.json"
  [System.IO.File]::WriteAllText($pendingPath, '{"session":"t14","phase":"creating","startedAt":"2026-11-30T00:00:00","pid":1}', (New-Object System.Text.UTF8Encoding($false)))
  $r = Invoke-Target -TargetArgs @("-ClearPending", "-Session", "t14") -Env $envMap
  Add-Result "T14 -ClearPending 清理 pending → 0 且文件消失" ($r.code -eq 0 -and -not (Test-Path $pendingPath)) "exit=$($r.code)"
} finally {
  Pop-Location
  Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
$pass = @($results | Where-Object { $_.结果 -eq 'PASS' }).Count
$fail = @($results | Where-Object { $_.结果 -eq 'FAIL' }).Count
Write-Host "=== 汇总: $pass PASS / $fail FAIL ===" -ForegroundColor $(if ($fail -eq 0) { "Green" } else { "Red" })
$results | Format-Table -AutoSize
if ($fail -gt 0) { exit 1 }
exit 0
