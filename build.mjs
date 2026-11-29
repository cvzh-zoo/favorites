/**
 * build.mjs —— 生成部署产物 dist/，并自动算版本号
 *
 * 干三件事：
 *   1. 自动算版本号：把 index.html 和 site-layout.js 里的 ?v=42 换成
 *      内容哈希。这样静态资源可以永久缓存（immutable），
 *      而内容一改哈希就变、URL 就变，浏览器自然重新下载，
 *      不会再出现「JS 是新的、数据是旧的」这种夹生缓存。
 *   2. 只把「站点需要的东西」拷进 dist/，运维脚本（site-server.py、
 *      启动站点.bat、tools/、说明.txt 等）留在仓库里给双机协作用，
 *      但不会传到线上。
 *   3. 版本号一致性自检。
 *
 * 用法：
 *   node build.mjs
 *
 * CF Pages 设置（需要手动改一次仪表盘）：
 *   Build command      : node build.mjs
 *   Build output       : dist
 *   Framework preset   : None
 *
 * ★ 不改仪表盘也完全没关系：CF 会照旧把整个仓库当静态目录发出去，
 *   站点功能一模一样，只是那些运维文件还会留在公网上（靠 _redirects 挡），
 *   而且版本号不会自动更新（要手动把 ?v=42 改成 ?v=43）。
 *
 * 零依赖，只用 Node 标准库。
 */
import { createHash } from "node:crypto";
import { cp, mkdir, readFile, readdir, rm, stat, writeFile } from "node:fs/promises";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = dirname(fileURLToPath(import.meta.url));
const DIST = join(ROOT, "dist");

/* 需要进 dist/ 的东西。
   目录整体拷贝，文件整个拷贝。 */
const DEPLOY_DIRS = ["_next", "icon", "images"];
const DEPLOY_FILES = [
  "index.html",
  "_headers",
  "_redirects",
  "404.html",
  "robots.txt",
  "sitemap.xml",
];

/* data/ 目录整体拷贝，但下面这些不要（备份/中间产物，不是站点数据） */
const DEPLOY_DATA_EXCLUDE = ["nav-merged-backup.json"];

/* 留在仓库里、不上线的东西（供双机协作和本地预览使用） */
const KEEP_LOCAL = [
  "site-server.py",
  "serve.mjs",
  "启动站点.bat",
  "双机同步.cmd",
  "tools",
  "说明.txt",
  "README.md",
  "build.mjs",
];

const log = (...a) => console.log("[build]", ...a);

/* ------------------------------------------------------------------
 * 版本号 = 内容哈希
 *
 * 参与计算的：index.html + _next/static/** + data/**
 * 只要这些里面任何一个字节变了，哈希就变，URL 就变，
 * 浏览器就会重新下载 —— 不用再靠人工记得把 42 改成 43。
 * ------------------------------------------------------------------ */
async function hashTree(dir) {
  const h = createHash("sha256");
  async function walk(current) {
    const entries = await readdir(current, { withFileTypes: true });
    entries.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
    for (const entry of entries) {
      const full = join(current, entry.name);
      const rel = relative(ROOT, full).replace(/\\/g, "/");
      if (entry.isDirectory()) {
        await walk(full);
      } else {
        h.update(rel);
        h.update(await readFile(full));
      }
    }
  }
  await walk(dir);
  return h.digest("hex");
}

async function computeVersion() {
  const h = createHash("sha256");
  for (const dir of ["_next/static", "data"]) {
    h.update(dir);
    h.update(await hashTree(join(ROOT, dir)));
  }
  h.update("index.html");
  h.update(await readFile(join(ROOT, "index.html")));
  return h.digest("hex").slice(0, 7);
}

/* ------------------------------------------------------------------
 * 把版本号写进产物
 *   index.html       : ?v=42  ->  ?v=<版本号>
 *   site-layout.js   : t="42"  ->  t="<版本号>"   （数据 JSON 的版本号）
 * ------------------------------------------------------------------ */
async function applyVersion(version) {
  const htmlSrc = await readFile(join(ROOT, "index.html"), "utf8");
  const htmlOut = htmlSrc.replace(/\?v=\d+/g, `?v=${version}`);
  const htmlHits = (htmlSrc.match(/\?v=\d+/g) || []).length;
  await writeFile(join(DIST, "index.html"), htmlOut, "utf8");

  const jsRel = join("_next/static/chunks/app/site-layout.js");
  const jsSrc = await readFile(join(ROOT, jsRel), "utf8");
  const jsOut = jsSrc.replace(/t="\d+"/g, `t="${version}"`);
  const jsHits = (jsSrc.match(/t="\d+"/g) || []).length;
  await writeFile(join(DIST, jsRel), jsOut, "utf8");

  log(`版本号: ${version}（index.html 改写 ${htmlHits} 处，site-layout.js 改写 ${jsHits} 处）`);
  if (htmlHits === 0 || jsHits === 0) {
    console.warn(
      "[build][警告] 没找到版本号占位符，说明产物结构变了，" +
        "请检查 index.html 里的 ?v= 和 site-layout.js 里的 t=\"\"。",
    );
  }
}

/* ------------------------------------------------------------------
 * 一致性自检：index.html 和 site-layout.js 必须用同一个版本号
 *
 * 为什么要查这个：
 *   index.html 里 28 处 ?v=42 是静态资源（CSS/JS）的版本号，
 *   site-layout.js 里数据 JSON 的版本号也是 42。
 *   两边不一致的话，改完 JSON 会出现「JS 是新的、数据是旧的」
 *   或者反过来这种夹生情况，很难排查。
 * ------------------------------------------------------------------ */
async function checkVersion() {
  const html = await readFile(join(ROOT, "index.html"), "utf8");
  const js = await readFile(
    join(ROOT, "_next/static/chunks/app/site-layout.js"),
    "utf8",
  );

  const htmlVer = [...new Set(html.match(/\?v=\d+/g) || [])].sort();
  const jsVer = [...new Set(js.match(/t="\d+"/g) || [])].sort();

  log("index.html 版本号:", htmlVer.join(", ") || "(无)");
  log("site-layout.js 版本号:", jsVer.join(", ") || "(无)");

  if (htmlVer.length !== 1 || jsVer.length !== 1) {
    console.warn(
      "[build][警告] 版本号不唯一 —— 静态资源和数据可能会对不上，" +
        "建议全仓库统一成同一个数字。",
    );
    return;
  }
  const a = htmlVer[0].replace("?v=", "");
  const b = jsVer[0].replace(/t="|"/g, "");
  if (a !== b) {
    console.warn(
      `[build][警告] 版本号不一致：静态资源是 ${a}，数据是 ${b}。` +
        "两边改成同一个再提交。",
    );
  } else {
    log(`版本号一致：${a} ✓`);
  }
}

/* ------------------------------------------------------------------
 * 拷贝：目录递归、文件单个
 * ------------------------------------------------------------------ */
async function copyInto(src, dest) {
  await cp(src, dest, { recursive: true });
}

async function stage() {
  // 先清空 dist/，避免上一次的残留文件混进来
  await rm(DIST, { recursive: true, force: true });
  await mkdir(DIST, { recursive: true });

  for (const dir of DEPLOY_DIRS) {
    await copyInto(join(ROOT, dir), join(DIST, dir));
  }

  for (const file of DEPLOY_FILES) {
    const src = join(ROOT, file);
    try {
      await stat(src);
    } catch {
      console.warn(`[build][警告] 缺少 ${file}，已跳过`);
      continue;
    }
    await copyInto(src, join(DIST, file));
  }

  // data/ 目录：整个拷过去，再把排除项删掉
  await copyInto(join(ROOT, "data"), join(DIST, "data"));
  for (const name of DEPLOY_DATA_EXCLUDE) {
    await rm(join(DIST, "data", name), { force: true });
  }

  log("已生成 dist/，包含：");
  for (const dir of DEPLOY_DIRS) {
    log("  ", dir + "/");
  }
  for (const file of DEPLOY_FILES) {
    log("  ", file);
  }
  log("  data/（已排除 " + DEPLOY_DATA_EXCLUDE.join(", ") + "）");
}

/* ------------------------------------------------------------------
 * 统计一下 dist/ 有多大，方便跟线上的体积对账
 * ------------------------------------------------------------------ */
async function reportSize() {
  let files = 0;
  let bytes = 0;
  async function walk(dir) {
    for (const entry of await readdir(dir, { withFileTypes: true })) {
      const full = join(dir, entry.name);
      if (entry.isDirectory()) {
        await walk(full);
      } else {
        files += 1;
        bytes += (await stat(full)).size;
      }
    }
  }
  await walk(DIST);
  log(`dist/ 共 ${files} 个文件，${(bytes / 1024 / 1024).toFixed(2)} MB`);
  log("以下文件按设计不会上线（只留在仓库里给双机协作用）：");
  for (const name of KEEP_LOCAL) {
    log("  ", name);
  }
}

await checkVersion();
await stage();
await applyVersion(await computeVersion());
await reportSize();
log("完成 ✓");
