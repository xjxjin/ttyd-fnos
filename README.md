# TTYD 终端 · 飞牛 fnOS 应用包

基于 [tsl0922/ttyd](https://github.com/tsl0922/ttyd) 1.7.7（MIT）封装的 fnOS 第三方应用：通过飞牛统一网关在浏览器里使用命令行终端，终端以应用专用用户（`ttyd`）身份运行，设备内所有登录用户可访问（可在应用设置里调整可见范围），支持用户名密码保护与授权目录访问。封装仓库：<https://github.com/xjxjin/ttyd-fnos>，包版本号跟随上游 1.7.7。

**当前默认出 arm（aarch64）包**，x86 包用同一套脚本切换架构即可。

## 目录结构

```
ttyd-fnos/
├── build.ps1             # 按架构出包（自动改写 platform、清理异构二进制）
├── manifest              # platform=arm；maintainer=tsl0922 / distributor=xiaojin
├── ICON.PNG              # 64 x 64
├── ICON_256.PNG          # 256 x 256
├── LICENSE               # ttyd 上游 MIT 许可证
├── README.md
├── config/
│   ├── privilege         # run-as=package，专用用户 ttyd
│   └── resource          # 无额外资源声明
├── wizard/
│   └── install           # 安装时的一页「使用前须知」（fnpack 要求 wizard/ 存在）
├── cmd/                  # fnpack 要求 9 个生命周期脚本齐全
│   ├── install_init      # 安装前：校验包内二进制与本机架构一致
│   ├── install_callback  # 安装后：chmod 755、清残留 socket
│   ├── main              # start / stop / status
│   ├── upgrade_init      # 升级前：停旧进程、清 socket
│   ├── upgrade_callback  # 升级后：同 install_callback
│   ├── uninstall_init    # 卸载前：按 PID 停进程
│   ├── uninstall_callback
│   ├── config_init
│   └── config_callback
├── app/
│   ├── bin/
│   │   ├── fetch-ttyd.ps1    # 下载 ttyd 静态二进制
│   │   ├── admin-guard.py    # 网关前置守卫：校验管理员 + 透传 HTTP/WebSocket
│   │   ├── ttyd.aarch64      # 已下载（arm）
│   │   └── ttyd.x86_64       # 出 x86 包前先跑 fetch
│   └── ui/
│       ├── config            # 桌面入口（统一网关 /app/ttyd-fnos）
│       └── images/icon_64.png, icon_256.png
├── .build/               # 构建暂存目录（自动生成，不必提交）
└── dist/                 # 产物 .fpk
```

## 一、准备工作

1. **fnpack**：下载 `fnpack-1.3.4-windows-amd64`（官方地址 <https://static2.fnnas.com/fnpack/fnpack-1.3.4-windows-amd64>），重命名为 `fnpack.exe` 放到包目录同级的 `tools\` 下，或加入 `PATH`。`build.ps1` 会优先用 `PATH` 里的，找不到就用 `..\tools\fnpack.exe`。

   > 注意：`fnpack --version` 不是合法参数（会报 unknown flag），用 `fnpack --help` 看版本号。

2. **ttyd 二进制**：arm 版已下载好（`app/bin/ttyd.aarch64`，ELF 64-bit ARM aarch64）。要出 x86 包时补下：

   ```powershell
   pwsh -File .\app\bin\fetch-ttyd.ps1 -Arch x86_64
   ```

3. **manifest 署名**：`maintainer=tsl0922`（上游作者）、`maintainer_url=https://github.com/tsl0922/ttyd`、`distributor=xiaojin`（你，打包发布者）、`distributor_url=https://github.com/xjxjin/ttyd-fnos`。`version` 跟随上游 ttyd 版本号（当前 1.7.7）。

4. **导入开发者证书**（正式包才需要）：

   ```powershell
   .\tools\fnpack.exe cert import -key C:\Users\xjxjin-win\fnos-signature\developer.key -crt C:\Users\xjxjin-win\fnos-signature\developer.crt
   .\tools\fnpack.exe cert status
   ```

## 二、出包

```powershell
pwsh -File .\build.ps1              # arm 包（默认）
pwsh -File .\build.ps1 -Arch x86    # x86 包
pwsh -File .\build.ps1 -Arch both   # 两个都出
pwsh -File .\build.ps1 -NoSign      # 本地调试包（不能提交审核）
```

脚本会为每个架构建独立暂存目录 `.build/ttyd-<arch>`，只放目标架构的二进制、把 `manifest` 的 `platform` 改成 `arm` / `x86`，然后调用 fnpack，产物落到 `dist\ttyd-<arch>.fpk`。

不想要脚本时，手动等价操作：

```powershell
cd .\ttyd-fnos
.\tools\fnpack.exe build --nosign      # 调试
.\tools\fnpack.exe build               # 签名正式包
```

## 三、装机验证清单

- 应用中心能安装、卡片图标正常显示（非管理员账号看不到该图标）
- 点入口能在窗口内打开终端，能输入命令、能 `clear`、能上下翻历史
- 执行 `id` 确认身份是 `ttyd` 而不是 root
- 应用中心「停止」后入口打不开，「启动」后恢复；状态显示正确
- NAS 重启后应用能自启
- 手机 App 打开同一入口，WebSocket 能连上、键盘可输入
- 覆盖升级后终端仍可用（不会因旧 socket 启动失败）
- 卸载后 `/var/apps/ttyd` 下无残留 socket、`ps` 无残留进程
- 非管理员账号直接访问 `/app/ttyd-fnos` 返回 403「无权限访问」

## 四、实现说明

- **访问方式**：统一网关。入口注册 `/app/ttyd-fnos` → `app.sock`，`manifest` 不声明 `service_port`，不对局域网暴露任何端口。
- **打开方式**：入口 `type` 为 `url`，点击图标在浏览器**新标签页整页打开**终端；若改回 `iframe` 则会在飞牛桌面内嵌窗口打开，受弹窗尺寸限制（见文档「应用入口」）。
- **Socket 结构（两种模式）**：`cmd/main` 顶部 `ADMIN_ONLY` 决定。
  - `ADMIN_ONLY=0`（当前默认，对应入口 `allUsers=true`）：ttyd 直接监听 `app.sock`，**不启动守卫、不需要 python312**，包更小、链路更短。
  - `ADMIN_ONLY=1`（仅管理员）：网关连 `app.sock`（`admin-guard.py` 校验 `X-Trim-Isadmin`）→ 转发到 `ttyd.sock`。切回这个模式时：把 `ADMIN_ONLY` 改为 `1`、入口 `allUsers` 改 `false`、并在 `manifest` 补回 `install_dep_apps=python312`、恢复 `os_min_version=1.1.3100` 之后重新打包。
- **ttyd 启动参数要点**：
  - `--interface <unix socket>`：监听本地 Socket，不占端口
  - `--base-path /app/ttyd-fnos`：适配网关挂载前缀，否则静态资源与 `/ws` 全部 404
  - `--writable`：ttyd 1.7.4 起默认只读，不加等于只能看
  - 刻意**不加** `--url-arg`（避免 URL 传参变成任意命令执行），也不加 `--check-origin`（反向代理下 Origin 与 Host 可能不一致，会误杀 WebSocket）
- **执行权限**：fnpack 打出的包内所有文件都是 `0666`、目录 `0777`（Windows 无法保留可执行位），所以 `install_init` / `install_callback` 必须 `chmod 755`，否则启动会 Permission denied。
- **权限**：`run-as=package`。终端能操作的范围仅限应用自己的目录与用户授权目录，这是刻意的安全边界。
- **授权目录（访问 NAS 其他目录的正规方式）**：`manifest` 里 `disable_authorization_path=false`，管理员可在「应用设置 → 授权目录」添加具体目录；系统为应用用户开通 ACL 后，`TRIM_DATA_ACCESSIBLE_PATHS`（多路径 `:` 分隔）会传进 `cmd/main`，终端默认落在第一个授权目录，全部授权路径同时写入 `${TRIM_PKGVAR}/authorized-paths.txt`。未授权目录依然 `Permission denied`。
  - 这是「管理员配置固定目录」模式（对应 `TRIM_DATA_ACCESSIBLE_PATHS`）。若要按不同 NAS 用户分别授权不同目录，需要前端调 `pickUserFile(directory:true)` + 后端 `trim.file.getUserAccessibleFolders`，ttyd 只有一个 shell 进程，无法承担按用户隔离，属于另一套设计。
- **中文显示**：生命周期脚本默认没有 UTF-8 locale，终端里中文目录会显示成 `M-eM-0M-g…` 这类转义。`cmd/main` 启动前会检测系统是否装了 `zh_CN.UTF-8`，有就用它，否则退回 `C.UTF-8`，并导出 `LANG`/`LC_ALL`。
- **登录密码（可选）**：`wizard/config` 收集「登录用户名 / 登录密码」，`cmd/config_callback` 写入 `${TRIM_PKGETC}/ttyd.conf`（权限 600、属主为应用用户）并重启服务；`cmd/main` 读取后给 ttyd 加 `-c 用户名:密码`。效果是打开终端时出现浏览器原生登录框。两项都留空保存 = 清除密码，回到「仅网关管理员、免密进入」。
  - 密码是 HTTP Basic Auth：**必须走 HTTPS 才安全**（局域网用 HTTP 时密码可被同网段抓包看到）。
  - 密码会出现在 `ps` 的进程参数里，本机有 SSH 权限的其他用户能看到，属于 ttyd 的固有限制。
  - 它不是网页登录页，而是浏览器弹窗；关闭标签页再打开通常要重新输入（取决于浏览器缓存）。

## 五、已知限制

1. 终端以 `ttyd` 包用户运行，**不能**直接管理整机（`systemctl`、改 `/etc` 等会被拒）。若目标是「NAS 管理终端」，需另设计最小权限方案（sudo 白名单 / `join-groups`），并在审核说明里解释。
2. 当前 `ADMIN_ONLY=0`：入口对设备内所有登录用户可见，**任何能登录 fnOS 的账号都能进入终端**。此时 `admin-guard.py` 只是纯透传（默认不启用），真正的门禁靠「应用设置 → 配置」里的登录密码，请务必设置。若要恢复仅管理员，按第二节的模式说明改 `ADMIN_ONLY=1` 并补回 python 依赖。
3. `admin-guard.py` 是最小实现，只处理 HTTP/1.1 与 WebSocket 升级，仅在开发机上用 TCP 方式验证过（无 Header → 403、`X-Trim-Isadmin: false` → 403、`true` → 透传），未在真机验证。

   ```powershell
   # 终端 A：ttyd 监听 TCP
   ./app/bin/ttyd.aarch64 -p 7681 -W bash
   # 终端 B：守卫指向 TCP 上游
   python .\app\bin\admin-guard.py --listen tcp:127.0.0.1:7080 --upstream tcp:127.0.0.1:7681 --require-admin 0
   ```

4. `manifest` 的 `platform` 必须与包内二进制架构一致，`build.ps1` 已自动处理；手工打包时要自己改。
5. 只做了 aarch64 / x86_64（fnOS 机型都是 64 位）。32 位 armhf 机型需另下 `ttyd.armhf` 并调整 `cmd/main` 的架构分支。

## 六、开发者中心创建应用时怎么填

- **注册包名**：`ttyd-fnos`（开发者中心已注册的就是这个）。必须与 `manifest` 的 `appname` **完全一致**，否则上传时会报「安装文件不属于当前应用，请上传包名一致的文件」；创建后不可修改；长度 5–30，允许字母/数字/`.`/`-`。
- **应用名称**：`TTYD 终端`。上传版本后商店名称以包内 `display_name` 为准，这里保持与之一致即可。包名 `ttyd-fnos` 与显示名称是两回事。
- **两个架构同属一个应用**：`ttyd-arm.fpk` 与 `ttyd-x86.fpk` 的 `appname`/`version` 相同，只有 `platform` 不同（`arm` / `x86`），在同一个版本下一起上传即可。
- **不要用带点号的包名**（如 `com.xxx.ttyd`）：包名会成为访问前缀 `/app/{appname}`，网关要求公开路径避免点号。

## 七、上传到 GitHub 的目录与文件

**把 `ttyd-fnos/` 目录里的内容作为仓库根目录上传**，即仓库里直接就是 `manifest`、`cmd/`、`app/`、`config/`、`wizard/`、`build.ps1`。不要上传整个父目录（那里还有 `tools/fnpack.exe`、`ttyd-fnos.zip`）。

| 上传 | 说明 |
|---|---|
| `manifest` `build.ps1` `README.md` `LICENSE` | 必须 |
| `ICON.PNG` `ICON_256.PNG` | 必须 |
| `app/ui/`（config + images） | 必须 |
| `app/bin/fetch-ttyd.ps1` `app/bin/admin-guard.py` | 必须 |
| `cmd/`（9 个脚本） `config/` `wizard/` | 必须 |
| `.gitignore` `.gitattributes` | 强烈建议（见下） |

**不要上传**：

- `app/bin/ttyd.x86_64`、`ttyd.aarch64`：1.3 MB 的第三方二进制，不入库，由 `fetch-ttyd.ps1` 按需下载（`build.ps1` 现在会自动调用它）
- `dist/`、`.build/`、`*.fpk`：构建产物，`.fpk` 应该挂到 GitHub **Releases** 里
- 任何 `*.key` / `*.crt` / `*.csr`：签名私钥泄露等于身份被盗用
- `tools/fnpack.exe`：官方工具，README 里给下载链接即可

`.gitattributes` 里的 `* text=auto eol=lf` 很关键：Windows 上 git 默认会把 `cmd/*` 转成 CRLF，提交后到 fnOS 上会报 `$'\r': command not found`，生命周期脚本直接失效。

## 八、日志位置

- 运行日志：`/vol{n}/@appdata/ttyd-fnos/ttyd.log`（即脚本里的 `$TRIM_PKGVAR`）
- 启动/安装错误提示：生命周期脚本写入 `$TRIM_TEMP_LOGFILE`，会显示在应用中心界面
