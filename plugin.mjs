import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

const executable = fileURLToPath(
  new URL("./bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar", import.meta.url),
);

export default {
  id: "magpie-touchbar",
  async server(_input, options = {}) {
    if (process.platform !== "darwin") {
      throw new Error("magpie-touchbar 需要 macOS。");
    }
    if (!existsSync(executable)) {
      throw new Error("Touch Bar 程序尚未构建，请在插件目录执行 bun run build 后重新启用插件。");
    }

    let stopping = false;
    let child;
    let heartbeat;
    let restart;
    const launch = () => {
      if (stopping) return;
      // No shell: plugin options are JSON over stdin, never command text.
      child = Bun.spawn([executable, "--managed"], {
        stdin: "pipe",
        stdout: "ignore",
        stderr: "inherit",
        env: { ...process.env },
      });
      const current = child;
      const send = (data) => {
        try {
          current.stdin.write(`${JSON.stringify(data)}\n`);
          current.stdin.flush();
        } catch {
          // The helper may already be shutting down with its host.
        }
      };
      send({ options });
      heartbeat = setInterval(() => send({ heartbeat: true }), 2000);
      heartbeat.unref?.();
      current.exited.then((code) => {
        clearInterval(heartbeat);
        if (stopping) return;
        // Respect Quit in the helper's menu until the plugin loads again.
        if (code === 0) return;
        // 73 means another host already owns the helper. Retry so a CLI
        // host loading beside the app cannot steal or strand its display.
        if (code !== 73) {
          console.error(`[magpie-touchbar] 小程序退出 (${code})，稍后重新启动。`);
        }
        restart = setTimeout(launch, code === 73 ? 3000 : 5000);
        restart.unref?.();
      });
    };
    const stop = () => {
      stopping = true;
      clearInterval(heartbeat);
      clearTimeout(restart);
      try { child?.stdin.end(); } catch {}
    };
    // Native EOF + heartbeat watchdog also handle SIGKILL and host reloads.
    process.once("exit", stop);
    launch();
    return {};
  },
};
