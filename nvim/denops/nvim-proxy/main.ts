import * as vars from "@denops/std/variable";
import * as fn from "@denops/std/function";
import type { Denops } from "@denops/std";
const REGISTER_RETRY_LIMIT = 5;
const REGISTER_BACKOFF_BASE_MS = 200;

export async function main(denops: Denops): Promise<void> {
  const pid = await fn.getpid(denops);

  // The Lua plugin publishes the PID and URL to the initiating tmux session.
  await startLocalServer(denops, pid);
}

async function startLocalServer(denops: Denops, pid: number) {
  const { finished } = Deno.serve({
    hostname: "127.0.0.1",
    port: 0,
    handler: async (req) => {
      const { pathname } = new URL(req.url);
      if (pathname === "/health") {
        return json({ status: "ok" });
      }
      if (pathname === "/env") {
        return await handleEnvRequest(denops, req);
      }
      if (pathname === "/notify") {
        return await handleNotifyRequest(denops, req);
      }
      if (pathname === "/setreg") {
        return await handleSetregRequest(denops, req);
      }
      if (pathname === "/getreg") {
        return await handleGetregRequest(denops, req);
      }
      if (pathname === "/open") {
        return await handleOpenRequest(denops, req);
      }
      if (pathname === "/scratch") {
        return await handleScratchRequest(denops, req);
      }
      if (pathname === "/focus-edge") {
        return await handleFocusEdgeRequest(denops, req);
      }
      return json({ error: "Not found" }, 404);
    },
    onListen: async ({ port }) => {
      await registerLocalRoutesToProxy(denops, { pid, port });
    },
  });
  await finished;
}

async function handleEnvRequest(denops: Denops, req: Request) {
  const names = await readEnvNames(req);
  if (names === undefined) {
    return json({ error: "Invalid body" }, 400);
  }
  const env: Record<string, string> = {};
  for (const name of names) {
    const value = await vars.e.get(denops, name, "");
    if (typeof value === "string" && value.length > 0) {
      env[name] = value;
    }
  }
  return json({ env });
}

async function handleNotifyRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const event = readStringField(body, "event");
  if (!event || !isSafeUserEvent(event)) {
    return json({ error: "Invalid event" }, 400);
  }
  await denops.cmd(`doautocmd <nomodeline> User ${event}`);
  return json({ ok: true });
}

async function handleSetregRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const register = readStringField(body, "register");
  const value = readStringField(body, "value");
  if (!register || !isSafeRegisterName(register)) {
    return json({ error: "Invalid register" }, 400);
  }
  if (value === undefined) {
    return json({ error: "Invalid value" }, 400);
  }
  await denops.call("setreg", register, value, "v");
  return json({ ok: true });
}

async function handleGetregRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const register = readStringField(body, "register");
  if (!register || !isSafeRegisterName(register)) {
    return json({ error: "Invalid register" }, 400);
  }
  const value = await denops.call("getreg", register) as string;
  return json({ value });
}

async function handleOpenRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const kind = readStringField(body, "kind");
  const target = readStringField(body, "target") ?? "";
  if (!kind || !isSafeOpenKind(kind)) {
    return json({ error: "Invalid open request" }, 400);
  }
  const line = readStringField(body, "line") ?? "";
  const cursorCol = readNumberField(body, "cursor_col") ?? 0;

  if (kind === "extra") {
    if (target !== "") {
      await denops.call(
        "luaeval",
        "require('kyoh86.conf.open_extra').open_extra(_A.target)",
        { target },
      );
      return json({ ok: true });
    }
    await denops.call(
      "luaeval",
      "require('kyoh86.conf.open_extra').open_extra_at(_A.line, _A.cursor_col)",
      { line, cursor_col: cursorCol },
    );
    return json({ ok: true });
  }

  const split = readStringField(body, "split") ?? "none";
  const cwd = readStringField(body, "cwd") ?? "";
  if (!isSafeOpenSplit(split)) {
    return json({ error: "Invalid split" }, 400);
  }
  if (target !== "") {
    await denops.call(
      "luaeval",
      "require('kyoh86.conf.open_buffer').open_buffer(_A.target, _A.opener, _A.cwd)",
      { target, opener: { reuse: true, split }, cwd },
    );
  } else {
    await denops.call(
      "luaeval",
      "require('kyoh86.conf.open_buffer').open_buffer_at(_A.line, _A.cursor_col, _A.opener, _A.cwd)",
      { line, cursor_col: cursorCol, opener: { reuse: true, split }, cwd },
    );
  }
  return json({ ok: true });
}

async function handleScratchRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const text = readStringField(body, "text");
  if (text === undefined) {
    return json({ error: "Invalid scratch request" }, 400);
  }
  await denops.call(
    "luaeval",
    "require('kyoh86.conf.tmux_capture').open(_A)",
    {
      kind: readStringField(body, "kind") ?? "",
      format: readStringField(body, "format") ?? "",
      pane: readStringField(body, "pane") ?? "",
      cwd: readStringField(body, "cwd") ?? "",
      title: readStringField(body, "title") ?? "",
      text,
    },
  );
  return json({ ok: true });
}

async function handleFocusEdgeRequest(denops: Denops, req: Request) {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object") {
    return json({ error: "Invalid body" }, 400);
  }
  const direction = readStringField(body, "direction");
  if (!direction || !isSafeDirection(direction)) {
    return json({ error: "Invalid direction" }, 400);
  }
  await denops.call(
    "luaeval",
    "require('kyoh86.lib.tmux').focus_edge(_A.direction)",
    { direction },
  );
  return json({ ok: true });
}

function readStringField(body: object, key: string) {
  if (!(key in body)) {
    return undefined;
  }
  const value = (body as Record<string, unknown>)[key];
  return typeof value === "string" ? value : undefined;
}

function readNumberField(body: object, key: string) {
  if (!(key in body)) {
    return undefined;
  }
  const value = (body as Record<string, unknown>)[key];
  return typeof value === "number" && Number.isFinite(value)
    ? value
    : undefined;
}

async function readEnvNames(req: Request) {
  const url = new URL(req.url);
  const raw = [
    ...url.searchParams.getAll("name"),
    ...url.searchParams.getAll("names").flatMap((value) => value.split(",")),
  ];
  if (req.method !== "GET" && req.method !== "HEAD") {
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object" || !("names" in body)) {
      return undefined;
    }
    if (!Array.isArray(body.names)) {
      return undefined;
    }
    raw.push(...body.names);
  }
  const names = raw
    .filter((name): name is string => typeof name === "string")
    .map((name) => name.trim())
    .filter(isSafeEnvName);
  return Array.from(new Set(names));
}

function isSafeEnvName(name: string) {
  return /^[A-Za-z_][A-Za-z0-9_]*$/.test(name);
}

function isSafeUserEvent(name: string) {
  return /^[A-Za-z0-9_:+/=-]+$/.test(name);
}

function isSafeRegisterName(name: string) {
  return /^["*+0-9A-Za-z._:%#/@-]$/.test(name);
}

function isSafeOpenKind(name: string) {
  return name === "extra" || name === "file";
}

function isSafeOpenSplit(name: string) {
  return [
    "none",
    "left",
    "right",
    "rightmost",
    "leftmost",
    "above",
    "below",
    "top",
    "bottom",
    "tab",
  ].includes(name);
}

function isSafeDirection(name: string) {
  return ["h", "j", "k", "l"].includes(name);
}

async function registerLocalRoutesToProxy(
  denops: Denops,
  options: { pid: number; port: number },
) {
  const routes = [
    { proxyPath: "/env", reversePath: "/env" },
    { proxyPath: "/notify", reversePath: "/notify" },
    { proxyPath: "/setreg", reversePath: "/setreg" },
    { proxyPath: "/getreg", reversePath: "/getreg" },
    { proxyPath: "/open", reversePath: "/open" },
    { proxyPath: "/scratch", reversePath: "/scratch" },
    { proxyPath: "/focus-edge", reversePath: "/focus-edge" },
  ];
  for (let attempt = 0; attempt < REGISTER_RETRY_LIMIT; attempt += 1) {
    const results = await Promise.all(
      routes.map((route) =>
        registerLocalRouteOnce(denops, {
          ...options,
          ...route,
        })
      ),
    );
    const ok = results.every((result) => result);
    if (ok) {
      return;
    }
    if (attempt < REGISTER_RETRY_LIMIT - 1) {
      await delay(REGISTER_BACKOFF_BASE_MS * 2 ** attempt);
    }
  }
  console.error("Failed to register local server to nvim-proxy.");
}

async function registerLocalRouteOnce(
  denops: Denops,
  options: {
    pid: number;
    port: number;
    proxyPath: string;
    reversePath: string;
  },
) {
  const proxyUrl = await vars.e.get(denops, "NVIM_PROXY_URL", "");
  if (!proxyUrl) {
    return false;
  }
  const registerUrl = `${proxyUrl.replace(/\/+$/, "")}/register`;
  const payload = {
    pid: options.pid,
    proxy_path: options.proxyPath,
    reverse_path: options.reversePath,
    reverse_port: options.port,
  };
  try {
    const res = await fetch(registerUrl, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(payload),
    });
    return res.ok || res.status === 410;
  } catch {
    return false;
  }
}

function delay(ms: number) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function json(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}
