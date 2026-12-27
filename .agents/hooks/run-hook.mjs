#!/usr/bin/env node
// Cross-platform hook launcher for Antigravity (.agents/hooks.json).
// Antigravity runs hooks via `sh -c` on Unix and `cmd /c` on Windows;
// invoking `node ./hooks/run-hook.mjs` works in both and delegates to
// Git Bash (.sh) or Python (.py).
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const args = process.argv.slice(2);
const failClosed = args[0] === "--fail-closed" && (args.shift(), true);
const scriptName = args[0];

const fail = (reason) => {
  process.stdout.write(failClosed ? `${JSON.stringify({ decision: "deny", reason })}\n` : "{}\n");
  process.exit(0);
};

if (!scriptName || /[/\\]|\.\./.test(scriptName)) fail("run-hook.mjs: invalid hook script name");

const hooksDir = path.dirname(fileURLToPath(import.meta.url));
const target = path.resolve(hooksDir, scriptName);
const rel = path.relative(hooksDir, target);
if (rel.startsWith("..") || path.isAbsolute(rel) || !fs.existsSync(target)) {
  fail(`run-hook.mjs: hook script not found: ${scriptName}`);
}

let stdin = Buffer.alloc(0);
try { stdin = fs.readFileSync(0); } catch {}

const ext = path.extname(target);
const bins = ext === ".sh"
  ? process.platform === "win32"
    ? [
        process.env.GIT_BASH,
        "C:\\Program Files\\Git\\bin\\bash.exe",
        "C:\\Program Files\\Git\\usr\\bin\\bash.exe",
        "C:\\Program Files (x86)\\Git\\bin\\bash.exe",
        "C:\\Program Files (x86)\\Git\\usr\\bin\\bash.exe",
      ].filter((p) => p && fs.existsSync(p)).concat("bash")
    : fs.existsSync("/bin/bash") ? ["/bin/bash", "bash"] : ["bash"]
  : ext === ".py"
    ? process.platform === "win32" ? ["python3", "python", "py"] : ["python3", "python"]
    : [];

if (!bins.length) fail(`run-hook.mjs: unsupported hook extension: ${ext}`);

// Forward slashes keep BASH_SOURCE[0]%/* working inside Git Bash on Windows.
const targetArg = ext === ".sh" ? target.replaceAll("\\", "/") : target;

let lastErr = "no interpreter found";
for (const bin of bins) {
  const res = spawnSync(bin, [targetArg], { input: stdin, encoding: "utf8", maxBuffer: 16 * 1024 * 1024 });
  if (res.error) { lastErr = `${bin}: ${res.error.code || res.error.message}`; continue; }
  if (res.status === 0 && res.stdout?.trim()) {
    if (res.stderr) process.stderr.write(res.stderr);
    process.stdout.write(res.stdout);
    process.exit(0);
  }
  if (res.status === 0 && !failClosed) {
    if (res.stderr) process.stderr.write(res.stderr);
    process.stdout.write("{}\n");
    process.exit(0);
  }
  if (ext === ".py" && bin !== bins[bins.length - 1] && !res.stdout?.trim()) {
    lastErr = `${bin}: exited ${res.status}`;
    continue;
  }
  const detail = (res.stderr || "").trim().slice(0, 300);
  fail(`run-hook.mjs: ${scriptName} failed (status ${res.status ?? res.signal})${detail ? `: ${detail}` : ""}`);
}
fail(`run-hook.mjs: could not start ${scriptName} (${lastErr})`);
