#!/usr/bin/env pwsh
<#
.SYNOPSIS
  只读/设置 Gemini 的模型与思考档（不提问、不写文档）。
.DESCRIPTION
  薄封装 ask-gemini.ps1 的 -ListModels / -SetMode：
    * -List        只读枚举当前账号可用模型/思考档与当前选择
    * 默认         设置模型/思考档；可用 -Session 复用讨论标签，或 -ConvUrl 指定会话
  不发送问题、不创建/修改文档；同一时间只有一个模式设置进程（mode.lock）。
.PARAMETER List
  只读枚举；等价于 ask-gemini.ps1 -ListModels。
.PARAMETER Model
  目标模型，默认 "4 Neon"；可写模型名或菜单标签。
.PARAMETER Thinking
  目标思考档，默认 "高"；英文界面会自动映射 High/Medium/Low。
.PARAMETER Session
  讨论 slug；设置时复用 gem-<slug> 标签，避免另开页面。也可从中读取 state 的会话链接/账号。
.PARAMETER ConvUrl
  显式指定要设置模式的会话 URL；优先于 -Session/state。
.PARAMETER Account
  目标 Google 账号 email；留空自动检测当前标签账号。多账号时建议显式指定。
.PARAMETER Json
  配合 -List，输出机器可读 JSON。
.PARAMETER SkipNetworkCheck
  跳过代理/TUN/直连 Gemini 预检（已知网络正常时用）。
.EXAMPLE
  pwsh -File gemini-mode.ps1 -List
.EXAMPLE
  pwsh -File gemini-mode.ps1 -List -Account someone@gmail.com
.EXAMPLE
  pwsh -File gemini-mode.ps1 -Session bridge-arch -Model "4 Neon" -Thinking "高"
.EXAMPLE
  pwsh -File gemini-mode.ps1 -ConvUrl https://gemini.google.com/u/0/app/<id> -Model "4 Hydrogen" -Thinking "中"
#>
param(
  [switch]$List,
  [string]$Model = "4 Neon",
  [string]$Thinking = "高",
  [string]$Session = "",
  [string]$ConvUrl = "",
  [string]$Account = "",
  [switch]$Json,
  [switch]$SkipNetworkCheck
)

$ErrorActionPreference = "Stop"
$ask = Join-Path (Split-Path $PSScriptRoot -Parent) "scripts\ask-gemini.ps1"
if (-not (Test-Path $ask)) {
  [Console]::Error.WriteLine("找不到主脚本: $ask")
  exit 2
}

# 注意：PowerShell 的数组 splatting 是按位置传参，不是命名参数；这里必须用 hashtable。
if ($List) {
  $params = @{ ListModels = $true }
  if ($Json) { $params.Json = $true }
  if ($Account) { $params.Account = $Account }
  if ($SkipNetworkCheck) { $params.SkipNetworkCheck = $true }
  & $ask @params
  exit $LASTEXITCODE
}

$params = @{
  SetMode  = $true
  Model    = $Model
  Thinking = $Thinking
}
if ($Session) { $params.Session = $Session }
if ($ConvUrl) { $params.ConvUrl = $ConvUrl }
if ($Account) { $params.Account = $Account }
if ($SkipNetworkCheck) { $params.SkipNetworkCheck = $true }
& $ask @params
exit $LASTEXITCODE
