# Magpie Touch Bar

在 macOS Touch Bar 上监测 Magpie 路由会话，重点显示路由页面的回答状态：

```text
botcf / gpt-6.2-sol    ● 回答中… · 364.7 KiB · ≈ 2.7k token · 1 秒前           1/3 ‹ ›
```

数据直接来自本机 Magpie 的 `GET /v1/magpie/trace`。插件启动 Swift/AppKit 小程序，由小程序读取路由增量；关闭插件、重载插件宿主或退出 Magpie 时，小程序随之退出。已在本机 Magpie **0.1.5298** 验证接口。

## 使用

需要 macOS 12 及以上、Magpie，以及构建时使用的 Xcode 命令行工具。Magpie 已自带插件宿主 Bun；在命令行执行下列 `bun run` 命令时，需要 PATH 中也有 Bun。

```bash
cd /Users/awalol/Code/magpie-touchbar
bun run build
bun run install:magpie
```

也可以直接执行 `./scripts/install.sh`，它会在缺少程序时先构建。`MAGPIE_BIN` 可以指定 Magpie 可执行文件，默认寻找 `/Applications/magpie.app/Contents/MacOS/magpie` 和 PATH 中的 `magpie`。

安装后，在 Touch Bar 的 Control Strip 中点击 Magpie 图标打开状态栏。默认在第一次检测到活跃会话时自动展示一次。菜单栏也使用 Magpie 图标，可以打开或收起 Touch Bar、查看桌面预览、打开 Magpie，或退出小程序。Touch Bar 使用 28pt 的 Magpie 透明底图标和系统关闭按钮。图标与模型信息、状态文字、会话切换各占一个原生项目。状态项填满两侧之间的可用宽度，用 15pt 居中显示，文字过长时从中间省略。右侧切换区按 `1/3 ‹ ›` 排列，使用 macOS 原生 Touch Bar 箭头按钮。

- 菜单栏的「跟随正在回答的会话」默认勾选，自动切换到最近开始的活跃会话。没有活跃会话时，显示请求结束未满 12 秒的会话。取消勾选会固定当前会话，直到手动切换、恢复自动跟随或网关淘汰该会话。
- `‹`、`›` 可切换正在请求的会话和请求结束未满 12 秒的会话。手动切换会关闭自动跟随，点击 `1/3` 这类计数或重新勾选菜单项即可恢复。
- 同一个会话只显示一个请求；仍在回答的请求优先于同会话已经完成的请求。
- 默认排除标题、分类、探测等辅助请求。
- 没有 Touch Bar 硬件时会自动打开桌面预览。
- 点击菜单中的「退出」后，本次插件宿主运行期间不再自动重启小程序；重新启用插件可以再次启动。

## 状态含义

| 显示 | 数据与含义 |
| --- | --- |
| 回答中… | 已经收到回复字节 |
| 等待回答… | 请求已发送，尚未收到回复字节 |
| 路由中… / 排队中… / 隐私处理… | 尚在路由、等待槽位或进行脱敏 |
| `364.7 KiB` | 回复已到达客户端的字节数，含协议 framing，与 Magpie 路由页面一致 |
| `≈ 2.7k token` | Magpie 根据提供商和模型估算的输出 token；没有估算值时不显示 |
| `1 秒前` | 模型最后写入内容距今多久，每秒更新 |
| 黄色圆点 | 超过 15 秒未收到新内容，仍保留实际请求状态 |
| 已完成 | 请求结束，改为显示实际输出 token（若有） |
| 回答失败 / 已取消 | 依据请求的 HTTP 状态、流中断错误及取消标记 |
| 无法连接，正在重连… | 状态源暂时不可达；重连后重新读取完整列表 |

模型/提供商标签依据最后一次路由尝试选取，发生 fallback 时会显示对应提供商。数据口径是 **网关请求**：代理执行本地工具期间没有新网关请求，界面会显示上一请求已完成；这不表示整个代理任务已经结束。

## 配置

Magpie → Plugins → Installed → magpie-touchbar → Options，保存 JSON：

```json
{
  "gatewayURL": "auto",
  "agents": [],
  "showAuxiliary": false,
  "quietAfterSeconds": 15,
  "autoShow": true,
  "preview": false
}
```

`gatewayURL: "auto"` 读取 `$XDG_CONFIG_HOME/magpie/gateway.json`，默认是 `~/.config/magpie/gateway.json`。也支持 `MAGPIE_ADDR`；找不到配置时使用 `http://127.0.0.1:3425`。仅支持本机 HTTP 地址，不跟随 HTTP 重定向。

`agents: ["codex"]` 只显示 Codex，空数组显示全部。`preview: true` 在启动时打开预览窗口；`autoShow: false` 保留 Control Strip 图标，由你手动打开 Touch Bar。

命令行保存选项：

```bash
/Applications/magpie.app/Contents/MacOS/magpie plugin options magpie-touchbar \
  '{"agents":["codex"],"preview":true}'
```

修改源码后重新执行 `bun run build`，再在 Magpie 中关闭并开启插件。移除：

```bash
/Applications/magpie.app/Contents/MacOS/magpie plugin rm magpie-touchbar
```

## 本地调试

```bash
bun run start                  # 真实数据 + 桌面预览；已运行时打开现有实例的预览
bun run demo                   # 独立演示数据，不占用全局 Touch Bar
bun run test                   # 通用构建、Swift 状态测试、真实 HTTP 客户端测试

bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar --check
bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar --watch
bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar \
  --demo --snapshot /tmp/magpie-touchbar.png
bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar \
  --demo --preview-width 600 --snapshot /tmp/magpie-touchbar-600.png
```

`--check` 输出一次 JSON 后退出，`--watch` 在收到路由增量或已结束会话退场时输出 JSON，适合接到外部显示程序。两者不创建窗口，也不操作 Touch Bar。`--gateway http://127.0.0.1:3425` 可显式指定地址。`status` 的时间按输出时计算；原生界面另有每秒更新的时间计数。预览默认使用 685pt 的状态条宽度，`--preview-width` 可以检查更窄的布局。

构建产物是 Intel / Apple Silicon 通用 `.app`，位于 `bin/MagpieTouchBar.app`。在另一台 Mac 上使用时可以复制整个插件目录（含构建产物），或重新构建；不要只复制 `plugin.mjs`。

## 实现

- `plugin.mjs`：Magpie 插件入口，通过 JSON stdin 传递配置及心跳。
- `Sources/MagpieStatus`：路由解码、增量合并、会话分组和状态格式。
- `Sources/MagpieTouchBar`：本机 HTTP 客户端、原生界面和菜单栏。
- `Sources/TouchBarBridge`：对全局 Touch Bar 和 Control Strip 的桥接。
- `Sources/MagpieTouchBar/Resources/MagpieTray.png`：Magpie 官方 `internal/gui/tray.png`，透明底状态栏图标；与本机 Magpie 0.1.5298 内嵌资源逐字节一致。

全局展示使用 macOS 私有 Touch Bar API，并在调用前检查 API 是否存在；它适合本地插件使用，系统升级后可能需要适配。普通 `NSTouchBar` 与桌面预览也已接入。多个插件宿主通过文件锁保持只有一个小程序；stdin EOF 和心跳超时让已关闭的宿主不会遗留小程序。

接口与插件入口依据 Magpie 官方源码：

- https://github.com/yetone/magpie/blob/main/internal/gateway/trace.go
- https://github.com/yetone/magpie/blob/main/internal/gui/assets/plugins/routing/client.js
- https://github.com/yetone/magpie/blob/main/internal/plugin/host.js
- https://usemagpie.ai/docs/plugins
