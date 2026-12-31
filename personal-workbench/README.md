# 青序桌面端（Qingly）

青序桌面端仓库。应用代码位于本仓库的 `personal-workbench/` 子目录。

- 技术栈：单文件 HTML（`workbench-desktop.html`）+ Tauri 2（Rust / Windows WebView2）
- 当前版本：2.0.0（`package.json`、`src-tauri/tauri.conf.json`）
- 移动端代码与 PRD 在独立仓库 `TTamira/Qingly-mobile`（`https://github.com/TTamira/Qingly-mobile`），本仓库不再包含移动端 PRD。

## 目录说明

```
personal-workbench/
  workbench-desktop.html   桌面端单文件前端
  src-tauri/               Tauri 2 桌面壳与 Rust 后端
  scripts/                 构建辅助脚本（sync-web.js 等）
  web/                     同步后的前端产物目录（Tauri frontendDist）
  package.json             脚本与 Tauri CLI 依赖
  ARCHITECTURE.md          产品与技术架构
```

## 开发与构建

以下命令均在 `personal-workbench/` 目录下执行：

```bash
npm install                        # 安装 @tauri-apps/cli 等依赖
npm run sync:web                   # 执行 node scripts/sync-web.js，同步前端产物到 web/
npm run dev                        # tauri dev，启动开发环境
npm run build                      # tauri build，构建桌面端
npx tauri build --bundles nsis     # 构建 Windows NSIS 安装包
```

`src-tauri/tauri.conf.json` 已配置 `beforeDevCommand` / `beforeBuildCommand` 为 `node scripts/sync-web.js`，因此 `npm run dev` 与 `npm run build` 会自动先同步前端产物；需要单独同步时使用 `npm run sync:web`。
