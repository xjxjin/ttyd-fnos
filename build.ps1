# 按架构出包：只把目标架构的 ttyd 二进制放进包里，并自动改写 manifest 的 platform，
# 避免「platform 与包内二进制架构不一致」导致开发者中心解析失败。
#
# 用法：
#   pwsh -File .\build.ps1                      # 出 arm 包（默认）
#   pwsh -File .\build.ps1 -Arch x86            # 出 x86 包
#   pwsh -File .\build.ps1 -Arch both           # 两个都出
#   pwsh -File .\build.ps1 -NoSign              # 本地调试包（不能提交审核）

param(
    [ValidateSet("arm", "x86", "both")]
    [string]$Arch = "arm",
    [switch]$NoSign
)

$ErrorActionPreference = "Stop"

$pkg = $PSScriptRoot
$dist = Join-Path $pkg "dist"
$stageRoot = Join-Path $pkg ".build"
$archMap = @{ "arm" = "ttyd.aarch64"; "x86" = "ttyd.x86_64" }

if (!(Test-Path $dist)) { New-Item -ItemType Directory -Path $dist | Out-Null }
if (!(Test-Path $stageRoot)) { New-Item -ItemType Directory -Path $stageRoot | Out-Null }

$fnpackCmd = Get-Command fnpack -ErrorAction SilentlyContinue
if ($fnpackCmd) {
    $fnpackExe = $fnpackCmd.Source
}
else {
    $candidate = Join-Path (Split-Path $pkg -Parent) "tools\fnpack.exe"
    if (!(Test-Path $candidate)) {
        throw "未找到 fnpack。请下载 fnpack-1.3.4-windows-amd64 放到 tools\fnpack.exe，或加入 PATH。"
    }
    $fnpackExe = $candidate
}
Write-Host "fnpack: $fnpackExe" -ForegroundColor Cyan

$targets = if ($Arch -eq "both") { @("arm", "x86") } else { @($Arch) }

foreach ($a in $targets) {
    $binName = $archMap[$a]
    $binSrc = Join-Path $pkg "app\bin\$binName"
    if (!(Test-Path $binSrc)) {
        Write-Host "缺少 $binName，自动调用 fetch-ttyd.ps1 下载..." -ForegroundColor Yellow
        & pwsh -NoProfile -File (Join-Path $pkg "app\bin\fetch-ttyd.ps1") -Arch $binName.Substring(5)
        if (!(Test-Path $binSrc)) { throw "下载失败：$binSrc 仍不存在" }
    }

    $stage = Join-Path $stageRoot "ttyd-$a"
    if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage | Out-Null

    Get-ChildItem $pkg -Force |
        Where-Object { $_.Name -notin @(".build", "dist") } |
        Copy-Item -Destination $stage -Recurse -Force

    # 清掉非目标架构的二进制，避免包内混入异构文件
    Get-ChildItem (Join-Path $stage "app\bin") -Filter "ttyd.*" -File |
        Where-Object { $_.Name -ne $binName } |
        Remove-Item -Force

    # 改写 platform
    $mf = Join-Path $stage "manifest"
    $text = [System.IO.File]::ReadAllText($mf)
    $text = [regex]::Replace($text, "(?m)^platform=.*$", "platform=$a")
    [System.IO.File]::WriteAllText($mf, $text, (New-Object System.Text.UTF8Encoding($false)))

    $platform = (Select-String -Path $mf -Pattern "^platform=").Line
    Write-Host ""
    Write-Host "=== 打包 $a（$platform，二进制 $binName）===" -ForegroundColor Cyan

    $buildArgs = @("build")
    if ($NoSign) { $buildArgs += "--nosign" }

    Push-Location $stage
    try {
        & $fnpackExe @buildArgs
        $code = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }
    if ($code -ne 0) { throw "fnpack build 失败（退出码 $code）" }

    $fpk = Get-ChildItem $stage -Filter "*.fpk" -File -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if (!$fpk) { throw "未找到生成的 .fpk 文件" }

    $suffix = if ($NoSign) { "-nosign" } else { "" }
    $outName = "ttyd-$a$suffix.fpk"
    Move-Item $fpk.FullName (Join-Path $dist $outName) -Force
    $size = [math]::Round((Get-Item (Join-Path $dist $outName)).Length / 1MB, 2)
    Write-Host "-> dist\$outName  ($size MB)" -ForegroundColor Green
}

Write-Host ""
Write-Host "产物目录：$dist" -ForegroundColor Cyan
if ($NoSign) {
    Write-Host "注意：这是 --nosign 调试包，不能提交审核。正式包去掉 -NoSign 重新打包。" -ForegroundColor Yellow
}
