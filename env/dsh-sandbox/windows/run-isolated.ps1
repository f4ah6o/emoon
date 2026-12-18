<#
.SYNOPSIS
  Lightweight Intel Windows (windows/amd64) isolated-profile runner for dsh on emoon.
  Creates a disposable profile under %TEMP%, launches dummy-proxy.mjs on 127.0.0.1,
  runs smoke verification or emoon.exe, and deletes all temporary state on exit.

.EXAMPLE
  pwsh -File env/dsh-sandbox/windows/run-isolated.ps1 -Smoke

.EXAMPLE
  pwsh -File env/dsh-sandbox/windows/run-isolated.ps1 -EmoonBin C:\path\emoon.exe -DshAppDir C:\path\dsh\apps\desktop
#>
param(
  [switch]$Smoke,
  [string]$EmoonBin = $env:EMOON_BIN,
  [string]$DshAppDir = $env:DSH_APP_DIR,
  [int]$ProxyPort = 0,
  [switch]$KeepTemp
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SandboxDir = (Resolve-Path (Join-Path $ScriptDir "..")).Path
$ProxyScript = Join-Path $SandboxDir "dummy-proxy.mjs"
$SmokeScript = Join-Path $SandboxDir "smoke-check.mjs"

$NodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $NodeCmd) {
  throw "node.exe not found on PATH (Node.js 18+ is required for dummy-proxy.mjs)"
}

$TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("emoon-dsh-win-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 10))
$Dirs = @(
  "Documents\deepseek-harness\default-workspace",
  "AppData\Roaming",
  "AppData\Local",
  "tmp",
  "userdata",
  "primary",
  ".dsh",
  ".agents"
)
foreach ($d in $Dirs) {
  New-Item -ItemType Directory -Force -Path (Join-Path $TempRoot $d) | Out-Null
}

$ReadyFile = Join-Path $TempRoot "tmp\dummy-proxy-ready.json"
$TraceFile = Join-Path $TempRoot "tmp\dummy-proxy-trace.ndjson"
$ProxyLog = Join-Path $TempRoot "tmp\dummy-proxy.log"
$ProxyErr = Join-Path $TempRoot "tmp\dummy-proxy.err.log"

$ProxyProc = $null
$SavedEnv = @{}

function Set-ScopedEnv([string]$Key, [string]$Value) {
  if (-not $SavedEnv.ContainsKey($Key)) {
    $SavedEnv[$Key] = [Environment]::GetEnvironmentVariable($Key, "Process")
  }
  [Environment]::SetEnvironmentVariable($Key, $Value, "Process")
}

try {
  $ProxyArgs = @(
    $ProxyScript,
    "--host", "127.0.0.1",
    "--port", "$ProxyPort",
    "--ready-file", $ReadyFile,
    "--trace", $TraceFile
  )
  $ProxyProc = Start-Process -FilePath $NodeCmd.Source -ArgumentList $ProxyArgs -PassThru -NoNewWindow -RedirectStandardOutput $ProxyLog -RedirectStandardError $ProxyErr

  $Ready = $false
  for ($i = 0; $i -lt 100; $i++) {
    if ((Test-Path $ReadyFile) -and ((Get-Item $ReadyFile).Length -gt 0)) {
      $Ready = $true
      break
    }
    Start-Sleep -Milliseconds 50
  }
  if (-not $Ready) {
    $ErrText = if (Test-Path $ProxyErr) { Get-Content $ProxyErr -Raw } else { "" }
    throw "dummy-proxy failed to start: $ErrText"
  }

  $ReadyJson = Get-Content $ReadyFile -Raw | ConvertFrom-Json
  $ProxyUrl = $ReadyJson.url
  Write-Host "[dsh-sandbox:windows] dummy-proxy ready at $ProxyUrl (profile: $TempRoot)"

  Set-ScopedEnv "HOME" $TempRoot
  Set-ScopedEnv "USERPROFILE" $TempRoot
  Set-ScopedEnv "APPDATA" (Join-Path $TempRoot "AppData\Roaming")
  Set-ScopedEnv "LOCALAPPDATA" (Join-Path $TempRoot "AppData\Local")
  Set-ScopedEnv "TEMP" (Join-Path $TempRoot "tmp")
  Set-ScopedEnv "TMP" (Join-Path $TempRoot "tmp")
  Set-ScopedEnv "DSH_HOME" (Join-Path $TempRoot ".dsh")
  Set-ScopedEnv "DSH_AGENTS_HOME" (Join-Path $TempRoot ".agents")
  Set-ScopedEnv "DSH_DESKTOP_PRIMARY_RUNTIME_DIR" (Join-Path $TempRoot "primary")
  Set-ScopedEnv "EMOON_USER_DATA_DIR" (Join-Path $TempRoot "userdata")
  Set-ScopedEnv "DSH_DESKTOP_OPEN_DEVTOOLS" "0"
  Set-ScopedEnv "DSH_TELEMETRY_DISABLED" "1"
  Set-ScopedEnv "DEEPSEEK_BASE_URL" $ProxyUrl
  Set-ScopedEnv "DEEPSEEK_API_KEY" "dsh-sandbox-dummy-key"
  Set-ScopedEnv "HTTP_PROXY" $ProxyUrl
  Set-ScopedEnv "HTTPS_PROXY" $ProxyUrl
  Set-ScopedEnv "NO_PROXY" "127.0.0.1,localhost,::1"
  Set-ScopedEnv "DSH_PRODUCT_ANALYTICS_OTLP_URL" "$ProxyUrl/v1/logs"
  if ($EmoonBin) { Set-ScopedEnv "EMOON_BIN" $EmoonBin }

  if ($Smoke -or (-not $EmoonBin)) {
    & $NodeCmd.Source $SmokeScript
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  } else {
    if (-not (Test-Path $EmoonBin)) { throw "EMOON_BIN not found: $EmoonBin" }
    if (-not $DshAppDir -or -not (Test-Path $DshAppDir)) { throw "DshAppDir not found: $DshAppDir" }
    & $EmoonBin --app-dir $DshAppDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  }
}
finally {
  if ($ProxyProc -and (-not $ProxyProc.HasExited)) {
    Stop-Process -Id $ProxyProc.Id -Force -ErrorAction SilentlyContinue
  }
  foreach ($kv in $SavedEnv.GetEnumerator()) {
    [Environment]::SetEnvironmentVariable($kv.Key, $kv.Value, "Process")
  }
  if (-not $KeepTemp -and (Test-Path $TempRoot)) {
    Remove-Item -Recurse -Force $TempRoot -ErrorAction SilentlyContinue
  } elseif ($KeepTemp) {
    Write-Host "[dsh-sandbox:windows] kept temp dir: $TempRoot"
  }
}
