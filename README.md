# Magpie Touch Bar

在 Mac 的 Touch Bar 上查看 Magpie 路由会话的回答进度。你可以直接看到当前使用的模型和提供商、已接收的回复大小、输出 token 数，以及距离上次收到内容的时间。

![Touch Bar 实机截图，显示 Magpie 的模型和已完成请求](docs/touchbar.png)

Magpie Touch Bar 是一个独立的 macOS 菜单栏应用。它通过本机 Magpie 网关的 `GET /v1/magpie/trace` 读取状态，网关暂时断开时会自动重连。项目已用 Magpie `0.1.5298` 验证过该接口。

## 安装与启动

需要 macOS 12 或更高版本、本机 Magpie 网关，以及构建所需的 Xcode 命令行工具。运行下列命令前，先启动 Magpie。

在仓库根目录运行：

```bash
./scripts/build.sh
open bin/MagpieTouchBar.app
```

构建生成的 `bin/MagpieTouchBar.app` 同时支持 Intel 和 Apple Silicon。可以将它复制到「应用程序」文件夹，之后从访达启动。

如果用过旧版 `magpie-touchbar` 插件，先备份插件的 Options JSON，再从 Magpie 的插件管理中移除旧插件。备份的 JSON 可以用作下方的配置文件。

## 使用

- 点击 Touch Bar 右侧 Control Strip 里的 Magpie 图标即可展开状态栏。默认在首次检测到活跃会话时自动展开一次。
- 点击菜单栏的 Magpie 图标，可显示或收起 Touch Bar、打开桌面预览、启动 Magpie，或退出应用。没有 Touch Bar 的 Mac 会自动打开桌面预览。
- 「跟随正在回答的会话」默认开启，优先显示最新的活跃会话。`‹` 和 `›` 用于切换会话，右侧的 `1/3` 表示当前是第 1 个，共 3 个。点击计数即可恢复自动跟随。
- 自动跟随开启时，手动切换会临时选中该会话，直到请求结束。选中已结束的会话会立即恢复跟随。关闭自动跟随后，当前会话会保持选中，直到你手动切换、恢复跟随，或网关移除该会话。
- 每个会话显示一个请求，进行中的请求优先。切换列表通常包含进行中的会话和请求结束未满 12 秒的会话。标题生成、分类和探测等辅助请求默认隐藏。

## 状态怎么看

| 显示 | 含义 |
| --- | --- |
| 路由中…／排队中…／隐私处理… | 正在选择路由、等待处理或进行脱敏。 |
| 等待回答…／回答中… | 请求已发出，正在等待首批回复。收到回复字节后显示「回答中…」。 |
| `364.7 KiB` | 客户端已收到的回复字节数，包含协议开销，与 Magpie 路由页面一致。 |
| `≈ 2.7k token` | Magpie 估算的输出 token 数。请求结束后，若网关提供实际输出 token 数，则显示实际值。 |
| `1 秒前`／黄色圆点 | 时间表示距上次收到新内容的间隔，每秒更新。默认间隔达到 15 秒时，圆点变黄。 |
| 已完成／回答失败／已取消 | 当前请求已结束。失败和取消根据 HTTP 状态、错误信息及取消标记判断。 |

应用按网关请求显示进度。模型或提供商发生回退时，标签会随路由更新。代理在本地执行工具期间，上一条网关请求可能已显示「已完成」，整个代理任务仍可能在继续。

## 配置

应用启动时读取 `~/.config/magpie-touchbar/config.json`。如果设置了 `XDG_CONFIG_HOME`，则读取 `$XDG_CONFIG_HOME/magpie-touchbar/config.json`。文件和各项均可省略，默认值如下：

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

| 字段 | 用途 |
| --- | --- |
| `gatewayURL` | `"auto"` 依次使用 `MAGPIE_ADDR`、配置根目录下 `magpie/gateway.json` 的 `addr`、`http://127.0.0.1:3425`。可以直接填写本机 HTTP 地址。 |
| `agents` | 按代理筛选，例如 `["codex"]`。空数组显示全部代理。 |
| `showAuxiliary` | 设为 `true` 后显示标题生成、分类和探测等辅助请求。 |
| `quietAfterSeconds` | 距上次收到新内容达到多少秒后显示黄色圆点。 |
| `autoShow` | 设为 `false` 后，改为通过 Control Strip 或菜单栏手动打开 Touch Bar。 |
| `preview` | 设为 `true` 后，启动时打开桌面预览。 |

保存配置后，退出并重新打开应用。

## 本地开发

在仓库根目录运行以下命令。`bun run` 需要 Bun，修改源码后可先用 `./scripts/build.sh` 重新构建应用。

```bash
bun run start  # 使用真实网关数据，打开桌面预览
bun run demo   # 使用演示数据，打开独立预览
bun run test   # 构建通用二进制，运行 Swift 和 HTTP 客户端测试
```

`bun run start` 在应用已运行时会打开现有实例的预览。也可以直接调用可执行文件读取状态或导出桌面预览：

```bash
app=bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar
"$app" --check
"$app" --watch
"$app" --demo --preview-width 600 --snapshot /tmp/magpie-touchbar.png
```

`--check` 输出一次 JSON 后退出，`--watch` 在状态更新或已结束会话移出列表时输出一行 JSON。这两种模式都可通过 `--gateway http://127.0.0.1:3425` 临时指定网关地址。桌面预览默认宽度为 685 pt。

全局 Touch Bar 和 Control Strip 通过 macOS 私有 API 接入，系统升级后可能需要适配。路由状态处理、AppKit 界面和 Touch Bar 桥接分别位于 [`Sources/MagpieStatus`](Sources/MagpieStatus)、[`Sources/MagpieTouchBar`](Sources/MagpieTouchBar) 和 [`Sources/TouchBarBridge`](Sources/TouchBarBridge)。

## 许可证

[MIT](LICENSE)
