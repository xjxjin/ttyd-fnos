# 下载 ttyd 静态二进制到 app/bin（在开发机的 PowerShell 中执行一次）
# 用法：pwsh -File .\app\bin\fetch-ttyd.ps1 [-Version 1.7.7] [-Arch x86_64,aarch64]
param(
    [string]$Version = "1.7.7",
    [string[]]$Arch = @("x86_64", "aarch64")
)

$ErrorActionPreference = "Stop"
$bin = Split-Path -Parent $MyInvocation.MyCommand.Path

foreach ($a in $Arch) {
    $asset = "ttyd.$a"
    $url = "https://github.com/tsl0922/ttyd/releases/download/$Version/$asset"
    $out = Join-Path $bin $asset
    Write-Host "下载 $asset ($Version) ..."
    Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
}

Get-ChildItem $bin -Filter "ttyd.*" |
    Select-Object Name, @{N = "SizeKB"; E = { [math]::Round($_.Length / 1KB) } } |
    Format-Table -AutoSize

Write-Host ""
Write-Host "提示：Windows 上无法保留 Linux 可执行位，cmd/install_callback 会在安装后统一 chmod 755。" -ForegroundColor Yellow
Write-Host "若只想出单架构包，用 -Arch x86_64 或 -Arch aarch64 只下载一个。" -ForegroundColor Yellow
