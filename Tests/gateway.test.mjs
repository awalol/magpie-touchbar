import { afterEach, beforeEach, test, expect } from "bun:test";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const executable = fileURLToPath(
  new URL("../bin/MagpieTouchBar.app/Contents/MacOS/MagpieTouchBar", import.meta.url),
);
let configRoot;

beforeEach(async () => {
  configRoot = await mkdtemp(join(tmpdir(), "magpie-touchbar-test-"));
});

afterEach(async () => {
  await rm(configRoot, { recursive: true, force: true });
});

test("真实 HTTP 客户端合并增量、完成会话、清理淘汰请求并同步重启的网关", async () => {
  expect(existsSync(executable)).toBe(true);
  const row = (id, seq, extra = {}) => ({
    id, seq, time: new Date().toISOString(), agent: "codex",
    provider: "botcf", model: "botcf/gpt-6.2-sol",
    session: `session-${id}`, done: false, ...extra,
  });
  let state = { seq: 50, pid: 1, routes: [row(1, 50)], ids: [1] };
  const requests = [];
  let resumePolling;
  const pollResumed = new Promise((resolve) => { resumePolling = resolve; });
  const server = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    async fetch(request) {
      const url = new URL(request.url);
      expect(url.pathname).toBe("/v1/magpie/trace");
      requests.push(url);
      const after = Number(url.searchParams.get("after") ?? 0);
      if (after === 52 && state.seq === 52) await pollResumed;
      return Response.json({
        object: "trace", ...state, now: new Date().toISOString(),
        routes: state.routes.filter((r) => !after || r.seq > after),
      });
    },
  });
  const process = Bun.spawn([executable, "--watch", "--gateway", `http://127.0.0.1:${server.port}`], {
    stdout: "pipe", stderr: "pipe", env: { ...Bun.env, XDG_CONFIG_HOME: configRoot },
  });
  const reader = process.stdout.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  async function readUntil(predicate) {
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline) {
      const newline = buffer.indexOf("\n");
      if (newline >= 0) {
        const line = buffer.slice(0, newline);
        buffer = buffer.slice(newline + 1);
        const value = JSON.parse(line);
        if (predicate(value)) return value;
        continue;
      }
      let timeout;
      const result = await Promise.race([
        reader.read(),
        new Promise((_, reject) => {
          timeout = setTimeout(() => reject(new Error("status output timed out")), 5000);
        }),
      ]).finally(() => clearTimeout(timeout));
      if (result.done) throw new Error("status process exited");
      buffer += decoder.decode(result.value, { stream: true });
    }
    throw new Error("expected state not received");
  }
  try {
    const initial = await readUntil((x) => x.connected && x.seq === 50);
    expect(initial.active).toBe(1);
    state = {
      seq: 51, pid: 1,
      routes: [row(1, 51, {
        bytes: 373453, estTok: 2700, contentAt: Date.now() - 1000,
      }), row(2, 51)],
      ids: [1, 2],
    };
    const answering = await readUntil((x) => x.connected && x.seq === 51);
    expect(answering.active).toBe(2);
    expect(answering.sessions.find((r) => r.id === 1).status)
      .toContain("回答中… · 364.7 KiB · ≈ 2.7k token");
    state = {
      seq: 52, pid: 1,
      routes: [row(1, 52, {
        done: true, status: 200, out: 2800, ms: 60_000,
        time: new Date(Date.now() - 70_000).toISOString(),
      })],
      ids: [1],
    };
    const completed = await readUntil((x) => x.connected && x.seq === 52);
    expect(completed.active).toBe(0);
    expect(completed.sessions).toHaveLength(1);
    expect(completed.sessions[0].status).toBe("已完成 · 2.8k token");
    await readUntil((x) => x.connected && x.seq === 52 && x.sessions.length === 0);
    // New owner: one of its retained rows predates our old cursor.
    state = { seq: 100, pid: 2, routes: [row(40, 1), row(50, 100)], ids: [40, 50] };
    resumePolling();
    const restarted = await readUntil((x) => x.connected && x.pid === 2 && x.sessions.length === 2);
    expect(restarted.sessions.map((r) => r.id).sort()).toEqual([40, 50]);
    expect(requests.some((u) => u.searchParams.get("wait") === "1")).toBe(true);
    expect(requests.filter((u) => u.searchParams.get("after") === "0").length).toBeGreaterThanOrEqual(2);
  } finally {
    resumePolling();
    process.kill();
    await process.exited;
    await reader.cancel();
    server.stop(true);
  }
}, 15000);

test("客户端拒绝将本机会话接口重定向到另一个服务", async () => {
  let followed = false;
  const destination = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    fetch() { followed = true; return Response.json({ object: "trace" }); },
  });
  const redirect = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    fetch() { return Response.redirect(`http://127.0.0.1:${destination.port}/trace`, 302); },
  });
  try {
    const process = Bun.spawn([executable, "--check", "--gateway", `http://127.0.0.1:${redirect.port}`],
      { stdout: "pipe", stderr: "pipe", env: { ...Bun.env, XDG_CONFIG_HOME: configRoot } });
    const output = JSON.parse(await new Response(process.stdout).text());
    expect(await process.exited).toBe(1);
    expect(output.connected).toBe(false);
    expect(followed).toBe(false);
  } finally {
    redirect.stop(true);
    destination.stop(true);
  }
});

test("独立应用从配置文件读取网关和会话筛选条件，命令行网关优先", async () => {
  const now = new Date().toISOString();
  const server = Bun.serve({
    hostname: "127.0.0.1", port: 0,
    fetch() {
      return Response.json({
        object: "trace", seq: 2, pid: 1, now, ids: [1, 2],
        routes: ["codex", "claude"].map((agent, index) => ({
          id: index + 1, seq: index + 1, time: now, agent, provider: "test", model: "test", done: false,
        })),
      });
    },
  });
  try {
    const configDirectory = join(configRoot, "magpie-touchbar");
    await mkdir(configDirectory);
    await writeFile(join(configDirectory, "config.json"), JSON.stringify({
      gatewayURL: `http://127.0.0.1:${server.port}`, agents: ["codex"],
    }));
    const env = { ...Bun.env, XDG_CONFIG_HOME: configRoot };
    const configured = Bun.spawn([executable, "--check"], { stdout: "pipe", env });
    const output = JSON.parse(await new Response(configured.stdout).text());
    expect(await configured.exited).toBe(0);
    expect(output.sessions.map((route) => route.agent)).toEqual(["codex"]);

    const overridden = Bun.spawn([executable, "--check", "--gateway", "https://127.0.0.1"], {
      stdout: "pipe", env,
    });
    const error = JSON.parse(await new Response(overridden.stdout).text());
    expect(await overridden.exited).toBe(1);
    expect(error).toEqual({ connected: false, error: "网关地址须为本机 HTTP 地址" });
  } finally {
    server.stop(true);
  }
});
