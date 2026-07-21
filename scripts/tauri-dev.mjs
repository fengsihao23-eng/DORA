#!/usr/bin/env node
import { createWriteStream, existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawn } from "node:child_process";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const desktopDir = join(repoRoot, "apps", "desktop");
const vitePort = 3130;
const viteUrl = `http://127.0.0.1:${vitePort}/`;
const viteLog = join(repoRoot, ".dora-vite-dev.log");
const vitePidFile = join(repoRoot, ".dora-vite.pid");
const isWindows = process.platform === "win32";
const pnpm = "pnpm";

function spawnPnpm(args, options) {
  if (isWindows) {
    return spawn("cmd.exe", ["/d", "/s", "/c", [pnpm, ...args].join(" ")], {
      ...options,
      shell: false,
    });
  }
  return spawn(pnpm, args, options);
}

function sleep(ms) {
  return new Promise((resolveSleep) => setTimeout(resolveSleep, ms));
}

async function viteReady() {
  try {
    const response = await fetch(viteUrl, { signal: AbortSignal.timeout(2000) });
    if (response.status < 200 || response.status >= 500) {
      return false;
    }
    const body = await response.text();
    return body.includes("<title>DORA");
  } catch {
    return false;
  }
}

function tailLog(lines = 30) {
  if (!existsSync(viteLog)) {
    return "";
  }
  return readFileSync(viteLog, "utf8").split(/\r?\n/).slice(-lines).join("\n");
}

async function startVite() {
  const logStream = createWriteStream(viteLog, { flags: "w" });
  const child = spawnPnpm(["run", "dev"], {
    cwd: desktopDir,
    env: process.env,
    stdio: ["ignore", "pipe", "pipe"],
    windowsHide: true,
  });
  writeFileSync(vitePidFile, String(child.pid ?? ""), "utf8");
  child.stdout.pipe(logStream);
  child.stderr.pipe(logStream);
  return child;
}

async function ensureVite() {
  if (await viteReady()) {
    console.log(`[tauri-dev] Reusing existing DORA Vite on :${vitePort}`);
    return null;
  }

  const child = await startVite();
  for (let index = 0; index < 120; index += 1) {
    if (await viteReady()) {
      console.log(`[tauri-dev] Vite ready at ${viteUrl} (pid ${child.pid}, log ${viteLog})`);
      return child;
    }
    if (child.exitCode !== null) {
      console.error(`[tauri-dev] Vite exited before :${vitePort} became ready. Log:`);
      console.error(tailLog());
      process.exit(child.exitCode || 1);
    }
    await sleep(250);
  }

  console.error(`[tauri-dev] Timed out waiting for DORA Vite on :${vitePort}. Log:`);
  console.error(tailLog());
  child.kill();
  process.exit(1);
}

function runTauri(startedVite) {
  const env = { ...process.env };
  env.DORA_RUNTIME_MODE = env.DORA_RUNTIME_MODE || env.CLUTCH_RUNTIME_MODE || "hybrid";
  env.CLUTCH_RUNTIME_MODE = env.DORA_RUNTIME_MODE;

  const child = spawnPnpm(["tauri", "dev", "--no-dev-server-wait"], {
    cwd: desktopDir,
    env,
    stdio: "inherit",
    windowsHide: false,
  });

  const stopStartedVite = () => {
    if (startedVite && startedVite.exitCode === null) {
      startedVite.kill();
    }
  };

  for (const signal of ["SIGINT", "SIGTERM"]) {
    process.on(signal, () => {
      stopStartedVite();
      child.kill(signal);
    });
  }

  child.on("exit", (code, signal) => {
    stopStartedVite();
    if (signal) {
      process.kill(process.pid, signal);
    }
    process.exit(code ?? 0);
  });
}

const startedVite = await ensureVite();
runTauri(startedVite);
