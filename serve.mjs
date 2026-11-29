/**
 * serve.mjs —— favorites 本地预览服务器（Node 版）
 *
 * 和 site-server.py 是同一件事的两种实现，任选其一：
 *   - 有 Python 就用 site-server.py
 *   - 没有 Python 就用这个（Node 版）
 *
 * 为什么要有 Node 版：
 *   有些机器根本没装 Python（尤其是新装的），site-server.py 直接跑不起来。
 *   而 build.mjs 本身就需要 Node，所以 Node 反而是更稳的那个依赖。
 *
 * 行为和 site-server.py 保持一致：
 *   1. 强制 no-store 响应头 —— 浏览器不再缓存 CSS / chunk / JSON，
 *      改完代码直接刷新就能看到效果，不用按 Ctrl+F5 强刷，也不用换端口绕缓存；
 *   2. 每个请求一个连接（Node 天然并发），站点一次会并发请求 20 多个 JSON，
 *      不会像单线程那样排队，偶发「Failed to fetch」；
 *   3. 加 --open 参数：端口真正就绪之后再打开浏览器，
 *      避免浏览器比服务器先跑、抢不到连接；
 *   4. 端口被占用时先判断占用者是不是本站，是就直接开浏览器；
 *   5. 端口独占 —— 端口被别人占着就直接报出来，不会两个服务抢同一个端口。
 *
 * 用法：
 *   node serve.mjs [端口] [--open]   默认 8000
 *   双击 启动站点.bat 即可（会自动挑一个能用的解释器）
 *
 * 零依赖，只用 Node 标准库。
 */
import { createServer } from "node:http";
import { exec } from "node:child_process";
import { createReadStream } from "node:fs";
import { readFile, stat } from "node:fs/promises";
import { dirname, extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = dirname(fileURLToPath(import.meta.url));

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".ico": "image/x-icon",
  ".txt": "text/plain; charset=utf-8",
  ".xml": "application/xml; charset=utf-8",
  ".woff2": "font/woff2",
  ".woff": "font/woff",
  ".md": "text/markdown; charset=utf-8",
  ".py": "text/plain; charset=utf-8",
  ".ps1": "text/plain; charset=utf-8",
  ".cmd": "text/plain; charset=utf-8",
  ".bat": "text/plain; charset=utf-8",
};

/* ---------------- 启动参数 ---------------- */
const args = process.argv.slice(2);
const openBrowser = args.includes("--open");
const portArg = args.find((a) => !a.startsWith("--"));
const PORT = Number(portArg || 8000);
const URL_ = `http://127.0.0.1:${PORT}/`;

/* ---------------- 端口探测 ---------------- */
async function portReady(port, timeout = 10.0) {
  const deadline = Date.now() + timeout * 1000;
  while (Date.now() < deadline) {
    try {
      const ac = new AbortController();
      const timer = setTimeout(() => ac.abort(), 500);
      const r = await fetch(`http://127.0.0.1:${port}/data/nav.json`, {
        signal: ac.signal,
      });
      clearTimeout(timer);
      if (r.ok) return true;
    } catch {
      /* 还没起来，继续等 */
    }
    await new Promise((r) => setTimeout(r, 50));
  }
  return false;
}

/* 端口占用者是不是本站 —— 是的话直接开浏览器就行 */
async function alreadyOurs(port) {
  try {
    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), 2000);
    const r = await fetch(`http://127.0.0.1:${port}/data/nav.json`, {
      signal: ac.signal,
    });
    clearTimeout(timer);
    const body = await r.text();
    return body.includes("categories");
  } catch {
    return false;
  }
}

function openUrl(url) {
  const cmd =
    process.platform === "win32"
      ? `start "" "${url}"`
      : process.platform === "darwin"
        ? `open "${url}"`
        : `xdg-open "${url}"`;
  exec(cmd, () => {});
}

async function openWhenReady() {
  if (!(await portReady(PORT))) {
    console.log(`等待端口 ${PORT} 超时，仍然尝试打开浏览器。`);
  }
  openUrl(URL_);
}

/* ---------------- 请求处理 ---------------- */
function send(res, status, body, type) {
  res.writeHead(status, {
    "Content-Type": type || "text/plain; charset=utf-8",
    "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
    Pragma: "no-cache",
    Expires: "0",
  });
  res.end(body);
}

const server = createServer(async (req, res) => {
  let pathname;
  try {
    pathname = decodeURIComponent(new URL(req.url, `http://127.0.0.1:${PORT}`).pathname);
  } catch {
    return send(res, 400, "Bad Request");
  }

  // 防目录穿越：解析后必须还在 ROOT 里面
  const target = resolve(join(ROOT, normalize(pathname)));
  if (target !== ROOT && !target.startsWith(ROOT + sep)) {
    return send(res, 403, "Forbidden");
  }

  let filePath = target;
  try {
    const s = await stat(filePath);
    if (s.isDirectory()) filePath = join(filePath, "index.html");
  } catch {
    filePath = join(target, "index.html");
  }

  try {
    const s = await stat(filePath);
    if (s.isDirectory()) {
      const html = await readFile(join(filePath, "index.html"));
      return send(res, 200, html, MIME[".html"]);
    }
    res.writeHead(200, {
      "Content-Type": MIME[extname(filePath).toLowerCase()] || "application/octet-stream",
      "Cache-Control": "no-store, no-cache, must-revalidate, max-age=0",
      Pragma: "no-cache",
      Expires: "0",
      "Content-Length": s.size,
    });
    createReadStream(filePath).pipe(res);
  } catch {
    // 没有这个文件：给 404.html（和线上 CF Pages 的表现一致）
    try {
      const html = await readFile(join(ROOT, "404.html"));
      return send(res, 404, html, MIME[".html"]);
    } catch {
      return send(res, 404, "404 Not Found");
    }
  }
});

/* ---------------- 启动 ---------------- */
server.on("error", async (err) => {
  if (err.code !== "EADDRINUSE") {
    console.error(err);
    process.exit(1);
  }
  console.log(`端口 ${PORT} 已被占用。`);
  if (await alreadyOurs(PORT)) {
    console.log("占用者就是本站的服务，直接打开浏览器。");
    if (openBrowser) {
      await portReady(PORT, 2);
      openUrl(URL_);
    }
    // 退出码 2 = 「本站已经在跑，服务没停」
    process.exit(2);
  }
  console.log("请先关掉占用该端口的程序，或换一个端口启动。");
  // 退出码 3 = 端口被别的程序占着
  process.exit(3);
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`favorites 已启动: ${URL_}`);
  console.log("关闭本窗口即停止服务。");
  if (openBrowser) {
    openWhenReady();
  }
});

for (const sig of ["SIGINT", "SIGTERM"]) {
  process.on(sig, () => {
    server.close(() => process.exit(0));
  });
}
