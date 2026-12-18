<#
.SYNOPSIS
  Bootstrap script executed inside Windows Sandbox (dsh-sandbox.wsb).
  Delegates to run-isolated.ps1 against the read-only C:\ro\emoon mount.
#>
param(
  [switch]$Smoke,
  [string]$EmoonBin = "",
  [string]$DshAppDir = ""
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Runner = Join-Path $ScriptDir "run-isolated.ps1"

$InvokeParams = @{}
if ($Smoke) { $InvokeParams["Smoke"] = $true }
if ($EmoonBin) { $InvokeParams["EmoonBin"] = $EmoonBin }
if ($DshAppDir) { $InvokeParams["DshAppDir"] = $DshAppDir }

& $Runner @InvokeParams
