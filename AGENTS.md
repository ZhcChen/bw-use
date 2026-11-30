# bw-use 项目协作规范

`CLAUDE.md` 是本文件的软链接，规范只改 `AGENTS.md`。子模块有专属规则时，在模块目录下另放 `AGENTS.md`（并软链接 `CLAUDE.md`），只写该模块特有的内容，不重复本文件。

## 语言

- 讨论、说明、文档、代码注释、提交说明默认使用简体中文。
- 代码标识符、命令、路径、API 名称、日志原文保留英文。

## 项目形态

bw-use 是浏览器多开与指纹管理工具，正在从旧版 B/S 架构（本地 Bun 服务 + 网页）重构为**原生桌面客户端 + 云端服务**的多模块仓库。

## 目录与模块

根目录只做编排（规范、仓库级配置），不放任何语言的工程文件；每个模块自带工具链与依赖锁文件，互不共用。

| 目录 | 模块 | 技术栈 | 状态 |
| --- | --- | --- | --- |
| `desktop-macos/` | macOS 客户端 | Swift + SwiftUI，最低 macOS 13 | 优先开发 |
| `desktop-windows/` | Windows 客户端 | C# + WPF，最低 Windows 10 | 占位，**暂缓**：用户通知开工前不做任何开发与设计 |
| `ui/` | 界面设计稿 | 纯 HTML/CSS/原生 JS，`file://` 直接打开 | 进行中 |
| `brand/` | 品牌素材（logo、应用图标源文件与导出脚本），各客户端共用 | SVG + Swift 脚本（只依赖 AppKit） | 进行中 |
| `api/` | 云端接口服务 | TypeScript，部署在 Cloudflare Workers，数据存 Cloudflare D1 | 占位 |
| `admin/` | 管理后台 | 沿用 `~/code/keel` 的默认后台模板（workbench 主题：React + antd + `@keel/admin-ui`） | 占位 |
| `archive/bs-legacy/` | 旧版 B/S 实现（归档） | Bun + 原生 HTML/JS | 只读参考 |

### 模块约定

- **desktop-macos**：纯原生实现，不内嵌网页、不依赖本地 Node/Bun 服务。最低部署目标 macOS 13，不使用更高版本才有的 API（确需使用时用 `if #available` 兜底）。
  - 工程形式：本地 SwiftPM 包 `desktop-macos/Package.swift`（库 `BwUseMacFeatures` + 测试 `BwUseMacFeaturesTests`，Swift 6 语言模式、Swift Testing）放全部界面与业务代码；手写的 `BwUseMac.xcodeproj` 只有 App target「BwUse」，`App/` 目录只放 `@main` 入口、`Info.plist`、entitlements、`Assets.xcassets`。`App/` 是文件夹同步组，新增文件不用改 pbxproj；一般不需要改 pbxproj，确需修改时手工改并用 `plutil -lint` 校验。
  - 新代码按功能分目录放在 `Sources/BwUseMacFeatures/<功能>/`，纯逻辑与界面分开，纯逻辑必须有单元测试。
  - 命令（仓库根目录）：`make desktop-macos.test`（swift test）、`make desktop-macos.build`（Debug）、`make desktop-macos.run [BW_USE_DATA_DIR=<临时目录>]`、`make desktop-macos.build.release`（Release 通用二进制）。产物在 `.artifacts/desktop-macos/`。
  - 不开 App Sandbox，目前 ad-hoc 签名；Developer ID 签名与公证在发布前另行处理。
  - 启动浏览器（`Chrome/`）：用本机 Google Chrome，每个浏览器 `--user-data-dir=<数据目录>/profiles/<id>`、`--use-mock-keychain`；运行状态以进程列表为准（主进程参数带该目录且无 `--type=`）；带认证的代理由应用内本地转发（`Proxies/ProxyBridge.swift`）；退出应用时先关闭全部浏览器。
  - 指纹注入（`Chrome/FingerprintInjector.swift`、`FingerprintScript.swift`）：Chrome 带 `--remote-debugging-pipe`（不开端口）与 `--no-startup-window` 启动，先经管道开启自动附加（新目标暂停），UA 与 Client Hints、语言、时区、CPU 用 CDP Emulation，其余属性用 `Page.addScriptToEvaluateOnNewDocument` 注入（需先 `Page.enable`）；网页标签先以 `about:blank` 打开、注入完成后再跳转；标签页由应用记录在 `<profile>/bw-use-tabs.json`，下次启动恢复（不用 Chrome 自带的恢复，它会在注入前加载页面）。不调用 `Runtime.enable`。
  - 出口检测（`Proxies/ProxyChecker.swift`）：经与浏览器相同的代理链路（带认证时走本地转发）访问 `https://ipinfo.io/json`；配了代理或开了「跟随代理 IP」的浏览器启动前检测，代理不通则不启动；跟随时按出口改写语言（`LocaleGuess`）与时区。单元测试替换 `exitChecker`，不访问外网。
  - 测试用假 Chrome：环境变量 `BW_USE_CHROME_EXECUTABLE` 指定可执行文件；真实 Chrome 集成测试默认跳过，手动执行 `BW_USE_REAL_CHROME_TEST=1 swift test --package-path desktop-macos --filter "RealChrome|FingerprintInjection"`（无头、临时数据目录，含逐项指纹核对）；有界面检查 `BW_USE_REAL_CHROME_GUI_TEST=1 … --filter RealChromeGUI` 会弹出 Chrome 窗口，运行前先征得用户同意（见「桌面应用的操作、调试与验收」）。
  - 开发验收不得启动导入进来的真实浏览器（profile），一律用临时数据目录里新建的浏览器。
- **ui**：客户端界面以本模块的设计稿为准，先改设计稿、确认后再在客户端实现。设计稿不引入框架、不加构建步骤、不访问网络；颜色、间距等改动只改 `styles.css` 里的设计令牌；示例数据只用虚构内容。信息架构参考 RoxyBrowser，但视觉与品牌保持原创。验收用 Playwright 无头 Chromium 截图，截图放临时目录、用完删除。
- **brand**：logo 与应用图标只在这里改，源文件是 SVG；各客户端的图标由 `make brand.export.<平台>` 生成后随客户端提交，客户端不自行绘制或修改图标。模块细则见 `brand/AGENTS.md`。
- **desktop-windows**：纯原生 WPF 实现，最低 Windows 10。用户通知开工前只保留 `.gitkeep`，其他模块的设计也不必为 Windows 预留（品牌素材除外：由 `brand/` 统一提供，Windows 图标在开工时导出）。
- **api**：只面向 Cloudflare Workers 运行时编写，不使用 Node 专有 API；持久化用 D1，表结构变更走 D1 迁移文件，不手改线上库。密钥用 Wrangler secrets，本地用 `.dev.vars`（不进版本库）。
- **admin**：从 keel 模板取后台前端，接口改为对接本仓库 `api`（keel 自带的 Go 后端不搬过来）。工具链跟随 keel 模板（Vite + npm），不强行改成 Bun。
- **后台账号与 RBAC**：参考 keel 的设计在 `api`（Workers + D1）里用 TypeScript 重新实现，不另起一套思路。参考位置：
  - 权限点登记与校验：`~/code/keel/api/pkg/rbac`；
  - 账号、角色、会话、审计：`~/code/keel/api/internal/platform/adminauth`；
  - 登录、改密、二次验证、账号与角色、审计接口：`~/code/keel/api/internal/platform/adminapi`；
  - 前端页面：`~/code/keel/web/admin-web/src`（`accountsPage.tsx`、`rolesPage.tsx`）与 `~/code/keel/web/admin-shared`。
  - 沿用的约定：权限码 `<资源>:read` / `<资源>:write`，在代码里登记权限点（不靠迁移或种子）；内置角色 admin 拥有 `*`、viewer 拥有 `*:read`；首个管理员走命令行初始化；敏感写操作二次验证；写操作同事务写审计。keel 依赖 PostgreSQL 的部分（行锁、分区、SKIP LOCKED 等）按 D1 的能力改写。
- 各客户端与后台只通过 `api` 的 HTTP 接口通信，不直接访问 D1。

### 旧版归档

- `archive/bs-legacy/` 保存重构前的全部代码、测试、文档与本地产物（`local-artifacts/` 不进版本库），只作为功能与行为的参考，不再新增功能。
- 原生客户端移植旧功能时，以旧版代码与测试为行为依据，迁移完成的功能在对应模块中重新实现，不从客户端调用旧服务。
- 需要运行旧版时，在 `archive/bs-legacy/` 下执行，并显式指定数据目录（见该目录 `README.md`）。

## 标识与域名

- 主域名：`bw-use.nsngc.org`（`nsngc.org` 托管在 Cloudflare，可通过 ego-browser 中已登录的 Cloudflare 控制台操作）。`api`、`admin` 的具体路由在开始开发对应模块时确定。
- 包名统一用主域名的反向域：`org.nsngc.bw-use`（macOS Release 的 Bundle ID 即此值，发布后不得修改；Debug 用 `org.nsngc.bw-use.dev`，显示名 `bw-use Dev`，数据目录与正式版自然分开）。需要不含连字符的场合（如 Swift 模块名、C# 命名空间）写作 `BwUse`。

## 数据存放与旧数据导入

- macOS 客户端不开 App Sandbox，用 Developer ID 签名分发。数据位置：
  - 主数据（数据库、浏览器 profile）：`~/Library/Application Support/org.nsngc.bw-use/`；
  - 可重建的缓存：`~/Library/Caches/org.nsngc.bw-use/`；
  - 日志：`~/Library/Logs/bw-use/`（Debug 为 `bw-use-dev/`）；
  - 偏好设置：`UserDefaults`（`~/Library/Preferences/org.nsngc.bw-use.plist`）。
- 客户端支持用环境变量 `BW_USE_DATA_DIR` 覆盖数据目录（主数据、缓存、日志都放到该目录下，解析逻辑在 `AppPaths`），测试一律指向临时目录。手动启动应用验收后，同时清理系统为 Debug 版生成的 `~/Library/Preferences/org.nsngc.bw-use.dev.plist` 与 `~/Library/Saved Application State/org.nsngc.bw-use.dev.savedState`。
- 旧版数据（仓库根目录 `data/`）通过客户端的“从旧版导入”一次性转入新目录，客户端不长期读取旧目录：
  - 只读复制旧库后转换浏览器、分组、代理库；代理密码随其他字段写入新库；日志默认不导入。
  - profile 用 APFS 克隆（`clonefile`）复制，不移动、不改动旧目录；旧数据是否删除由用户决定。
  - 库里没有记录的 profile 目录列出来由用户选择跳过或导入。
  - 指纹扩展、自定义图标 `.app` 等与路径相关的产物在新位置重新生成。
  - 实现位于 `desktop-macos/Sources/BwUseMacFeatures/Import/`：先把数据目录克隆到 `profiles/.import-<uuid>/` 暂存，数据库一个事务写完后再挪到正式位置，任何一步失败新库不变；同 id 的浏览器跳过，可重复导入。
  - 入口：菜单「文件 › 从旧版导入…」与列表为空时的引导按钮。
  - 真实数据演练（只读、导入到 `/tmp` 临时目录、结束后自动删除）：`BW_USE_IMPORT_REHEARSAL=<旧版 data 目录> swift test --package-path desktop-macos --filter LegacyImportRehearsal`。
- 不使用钥匙串：代理密码等与其他字段一起存在应用数据目录内的数据库里（正式版、开发版各自一份）。

## 正式版与开发版隔离（必须遵守）

- macOS 客户端的正式版（Release，`org.nsngc.bw-use`，显示名 `bw-use`）与开发版（Debug，`org.nsngc.bw-use.dev`，显示名 `bw-use Dev`）可同时安装、同时运行，二者的数据必须完全隔离，开发调试不得读写正式版的任何数据。
- 身份由 `AppIdentity`（`desktop-macos/Sources/BwUseMacFeatures/App/AppIdentity.swift`）按 Bundle ID 决定；只有 Bundle ID 恰好是 `org.nsngc.bw-use` 才是正式版，读不到或其他值一律按开发版处理。
- 文件类数据（数据库、浏览器 profile、缓存、日志）只能经 `AppPaths` 取路径；`AppPaths.validate` 会拒绝落在另一个版本缺省目录里的位置（包括经 `BW_USE_DATA_DIR` 指过去），新增数据位置必须纳入这个校验。
- 偏好设置（`UserDefaults`）、窗口状态由系统按 Bundle ID 自动分开，不得改用共享域（`UserDefaults(suiteName:)`、App Group）。
- 其他系统级标识一律从 `AppIdentity` 派生，不得在代码里写死 `org.nsngc.bw-use`：给浏览器生成的辅助 App、Dock 图标、通知、临时目录名、LaunchAgent 等用 `scoped(_:)`。
- 本地监听端口（如代理转发）一律由系统分配空闲端口，不用固定端口，避免两个版本同时运行时冲突。
- 开发版在状态栏显示「开发版」标识；开发与验收只运行开发版，正式版只在发布验收时使用独立的临时数据目录运行。

## 桌面应用的操作、调试与验收（必须遵守）

- 用户在本机同时工作：AI 对桌面应用（bw-use 客户端、Chrome、系统面板等）的操作、调试、开发验收，一律通过 `agent-desktop`（`agent-desktop skills get desktop` 查看用法）进行，不得占用用户前台。
- 默认用 agent-desktop 的无头语义操作（snapshot / find / click / type / set-value 等），不抢焦点、不移动鼠标、不模拟按键；需要 `--headed`（物理点击、拖拽、悬停等）时先征得用户同意。
- 不再用 `osascript` 的 `keystroke` / `set frontmost`、`CGEvent` 模拟鼠标、`open -a` 把窗口切到前台等方式操作界面；截图用 `agent-desktop screenshot`。
- 直接在用户桌面上使用即可：启动应用用 `agent-desktop launch`（不加 `--activate`，不切到前台），退出用 `agent-desktop close-app`，重启调试、界面验收都这样做。
- 可能抢前台的操作（`--headed` 物理输入、会让 Chrome 自己弹出并激活窗口的测试如 `RealChromeGUI`）先征得用户同意，或改用无头 Chrome；agent-desktop 的沙盒（独立 macOS 虚拟机）只是可选项。

## 数据安全（必须遵守）

- 开发、调试、联调、验收时，**禁止修改、删除、覆盖用户现有正式数据**。
- 正式数据包括但不限于：仓库根目录 `data/`（旧版的数据库、profile、浏览器实例记录）、各客户端在用户目录下的数据（`~/Library/Application Support/org.nsngc.bw-use/` 等）、线上 D1 数据库、用户手动创建的任何数据文件。
- 联调或端到端验证必须使用**隔离的临时数据目录、临时数据库、临时端口、临时进程**（旧版用 `BW_USE_DATA_DIR`；客户端与 api 需提供等价的数据目录或环境切换方式；D1 用本地或测试库）。
- 测试中产生的临时数据、目录、浏览器实例、日志、截图、快照、缓存，测试完成后立即清理。
- 除非用户明确授权，正式数据只允许只读检查。

## 开发流程

- 不在 `main` 上直接开发；从 `main` 切 `refactor/<主题>`、`feat/<主题>`、`fix/<主题>` 分支。
- 提交说明格式：`<类型>(<模块>): <中文说明>`，类型取 `feat`、`fix`、`refactor`、`docs`、`test`、`chore`；模块取 `macos`、`windows`、`api`、`admin`、`brand`、`repo`。示例：`feat(macos): 新增浏览器列表页`。
- 一次提交只改一个模块；跨模块的接口变更先改 `api`，再改调用方。
- 提交前在改动所在模块跑通该模块的构建与测试。

## 文件与格式

- 统一 UTF-8、LF、末尾留空行；Swift、C# 缩进 4 空格，其余 2 空格；Windows 工程文件（`.cs`、`.xaml`、`.csproj`、`.sln`）用 CRLF（见 `.editorconfig`、`.gitattributes`）。
- 截图、Playwright 记录等临时产物放系统临时目录或仓库 `tmp/`（已忽略），用完清理，不放仓库根目录。
