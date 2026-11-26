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
| `api/` | 云端接口服务 | TypeScript，部署在 Cloudflare Workers，数据存 Cloudflare D1 | 占位 |
| `admin/` | 管理后台 | 沿用 `~/code/keel` 的默认后台模板（workbench 主题：React + antd + `@keel/admin-ui`） | 占位 |
| `archive/bs-legacy/` | 旧版 B/S 实现（归档） | Bun + 原生 HTML/JS | 只读参考 |

### 模块约定

- **desktop-macos**：纯原生实现，不内嵌网页、不依赖本地 Node/Bun 服务。最低部署目标 macOS 13，不使用更高版本才有的 API（确需使用时用 `if #available` 兜底）。
- **desktop-windows**：纯原生 WPF 实现，最低 Windows 10。用户通知开工前只保留 `.gitkeep`，其他模块的设计也不必为 Windows 预留。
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
- 包名统一用主域名的反向域：`org.nsngc.bw-use`（macOS Bundle ID 即此值，发布后不得修改）。需要不含连字符的场合（如 Swift 模块名、C# 命名空间）写作 `BwUse`。

## 数据存放与旧数据导入

- macOS 客户端不开 App Sandbox，用 Developer ID 签名分发。数据位置：
  - 主数据（数据库、浏览器 profile）：`~/Library/Application Support/org.nsngc.bw-use/`；
  - 可重建的缓存：`~/Library/Caches/org.nsngc.bw-use/`；
  - 日志：`~/Library/Logs/bw-use/`；
  - 偏好设置：`UserDefaults`（`~/Library/Preferences/org.nsngc.bw-use.plist`）。
- 客户端必须支持用环境变量 `BW_USE_DATA_DIR`（或等价启动参数）覆盖主数据目录，测试一律指向临时目录。
- 旧版数据（仓库根目录 `data/`）通过客户端的“从旧版导入”一次性转入新目录，客户端不长期读取旧目录：
  - 只读复制旧库后转换浏览器、分组、代理库；代理密码转存钥匙串，新库不存明文；日志默认不导入。
  - profile 用 APFS 克隆（`clonefile`）复制，不移动、不改动旧目录；旧数据是否删除由用户决定。
  - 库里没有记录的 profile 目录列出来由用户选择跳过或导入。
  - 指纹扩展、自定义图标 `.app` 等与路径相关的产物在新位置重新生成。

## 数据安全（必须遵守）

- 开发、调试、联调、验收时，**禁止修改、删除、覆盖用户现有正式数据**。
- 正式数据包括但不限于：仓库根目录 `data/`（旧版的数据库、profile、浏览器实例记录）、各客户端在用户目录下的数据（`~/Library/Application Support/org.nsngc.bw-use/` 等）、线上 D1 数据库、用户手动创建的任何数据文件。
- 联调或端到端验证必须使用**隔离的临时数据目录、临时数据库、临时端口、临时进程**（旧版用 `BW_USE_DATA_DIR`；客户端与 api 需提供等价的数据目录或环境切换方式；D1 用本地或测试库）。
- 测试中产生的临时数据、目录、浏览器实例、日志、截图、快照、缓存，测试完成后立即清理。
- 除非用户明确授权，正式数据只允许只读检查。

## 开发流程

- 不在 `main` 上直接开发；从 `main` 切 `refactor/<主题>`、`feat/<主题>`、`fix/<主题>` 分支。
- 提交说明格式：`<类型>(<模块>): <中文说明>`，类型取 `feat`、`fix`、`refactor`、`docs`、`test`、`chore`；模块取 `macos`、`windows`、`api`、`admin`、`repo`。示例：`feat(macos): 新增浏览器列表页`。
- 一次提交只改一个模块；跨模块的接口变更先改 `api`，再改调用方。
- 提交前在改动所在模块跑通该模块的构建与测试。

## 文件与格式

- 统一 UTF-8、LF、末尾留空行；Swift、C# 缩进 4 空格，其余 2 空格；Windows 工程文件（`.cs`、`.xaml`、`.csproj`、`.sln`）用 CRLF（见 `.editorconfig`、`.gitattributes`）。
- 截图、Playwright 记录等临时产物放系统临时目录或仓库 `tmp/`（已忽略），用完清理，不放仓库根目录。
