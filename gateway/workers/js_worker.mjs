// JS spider worker（Node）：JSON Lines 协议，常驻一个站点实例。
// 支持 T3 形状：export default {init,home,homeVod,category,detail,search,play}
// / __jsEvalReturn() / 全局函数；桥接 req(同步)、local、pdfh/pdfa/pd、
// md5X、base64、joinUrl、fetch、console，与 App 内 JS 环境对齐。
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import vm from 'node:vm';

const send = (obj) => process.stdout.write(JSON.stringify(obj) + '\n');
let spider = null;
let sandboxDir = process.cwd();

function req(url, options = {}) {
  const method = (options.method || 'GET').toUpperCase();
  const headers = options.headers || {};
  const args = ['-sS', '-L', '--max-time', '20', '-X', method,
    '-A', headers['User-Agent'] || headers['user-agent'] ||
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Safari/537.36'];
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() !== 'user-agent') args.push('-H', `${k}: ${v}`);
  }
  let body = options.body ?? options.data;
  if (body != null) {
    if (typeof body === 'object') {
      const ct = headers['Content-Type'] || headers['content-type'] || '';
      body = ct.includes('json') ? JSON.stringify(body)
        : new URLSearchParams(body).toString();
    }
    args.push('--data-binary', String(body));
  }
  args.push('-w', '\n__MUSE_STATUS__:%{http_code}', String(url));
  try {
    const out = execFileSync('curl', args, {
      encoding: 'utf8', maxBuffer: 32 << 20, timeout: 25000 });
    const mark = out.lastIndexOf('\n__MUSE_STATUS__:');
    const content = mark >= 0 ? out.slice(0, mark) : out;
    const code = mark >= 0 ? parseInt(out.slice(mark + 17), 10) : 200;
    return { code, content, headers: {} };
  } catch (e) {
    return { code: 0, content: '', headers: {}, error: String(e.message || e) };
  }
}

// 极简 HTML 选择器：支持 tag/.class/#id/[attr=val] 后代组合，
// 规则尾部 &&Text / &&Html / &&属性名。复杂选择器请以 App 内引擎为准。
function selectAll(html, selector) {
  const parts = selector.trim().split(/\s+/).filter(Boolean);
  let scopes = [html];
  for (const part of parts) {
    const m = part.match(/^([a-zA-Z][\w-]*)?((?:[.#][\w-]+|\[[^\]]+\])*)$/);
    if (!m) return [];
    const tag = (m[1] || '[a-zA-Z][\\w-]*');
    const conds = [...(m[2] || '').matchAll(/([.#])([\w-]+)|\[([\w-]+)(?:=["']?([^"'\]]*)["']?)?\]/g)];
    const next = [];
    for (const scope of scopes) {
      const re = new RegExp(`<(${tag})\\b([^>]*)>([\\s\\S]*?)</\\1>|<(${tag})\\b([^>]*)/?>`, 'gi');
      let hit;
      while ((hit = re.exec(scope)) !== null) {
        const attrs = hit[2] ?? hit[5] ?? '';
        const ok = conds.every((c) => {
          if (c[1] === '.') return new RegExp(`class=["'][^"']*\\b${c[2]}\\b`).test(attrs);
          if (c[1] === '#') return new RegExp(`id=["']${c[2]}["']`).test(attrs);
          if (c[4] != null) return new RegExp(`${c[3]}=["']${c[4]}["']`).test(attrs);
          return new RegExp(`\\b${c[3]}\\b`).test(attrs);
        });
        if (ok) next.push(hit[0]);
        if (next.length > 500) break;
      }
    }
    scopes = next;
    if (!scopes.length) break;
  }
  return scopes;
}

function pdfh(html, rule) {
  if (!rule) return '';
  const [selector, field] = rule.split('&&').map((s) => s.trim());
  const els = selector ? selectAll(String(html), selector) : [String(html)];
  if (!els.length) return '';
  const el = els[0];
  if (!field || field === 'Html') return el;
  if (field === 'Text') return el.replace(/<[^>]+>/g, '').trim();
  const m = el.match(new RegExp(`${field}=["']([^"']*)["']`, 'i'));
  return m ? m[1] : '';
}

function pdfa(html, selector) {
  return selectAll(String(html), String(selector || ''));
}

function pd(html, rule, base) {
  const value = pdfh(html, rule);
  if (!value) return '';
  try { return new URL(value, base).href; } catch { return value; }
}

function makeContext() {
  const storePath = path.join(sandboxDir, 'local.json');
  const readStore = () => {
    try { return JSON.parse(fs.readFileSync(storePath, 'utf8')); }
    catch { return {}; }
  };
  const writeStore = (data) =>
    fs.writeFileSync(storePath, JSON.stringify(data));
  const local = {
    get: (k) => readStore()[k] ?? null,
    set: (k, v) => { const d = readStore(); d[k] = String(v); writeStore(d); },
    delete: (k) => { const d = readStore(); delete d[k]; writeStore(d); },
  };
  local.getItem = local.get; local.setItem = local.set;
  local.removeItem = local.delete;
  const md5 = (t) => crypto.createHash('md5').update(String(t)).digest('hex');
  const sha256 = (t) =>
    crypto.createHash('sha256').update(String(t)).digest('hex');
  const ctx = {
    console: { log: (...a) => console.error('[js-spider]', ...a),
               error: (...a) => console.error('[js-spider]', ...a) },
    req, local, pdfh, pdfa, pd,
    md5X: md5, sha256X: sha256,
    base64Encode: (t) => Buffer.from(String(t)).toString('base64'),
    base64Decode: (t) => Buffer.from(String(t), 'base64').toString('utf8'),
    btoa: (t) => Buffer.from(String(t), 'binary').toString('base64'),
    atob: (t) => Buffer.from(String(t), 'base64').toString('binary'),
    joinUrl: (base, rel) => { try { return new URL(rel, base).href; }
                               catch { return rel; } },
    getProxy: () => '', js2Proxy: () => '',
    setTimeout, clearTimeout, setInterval, clearInterval,
    TextEncoder, TextDecoder, URL, URLSearchParams,
    fetch: async (url, options = {}) => {
      const r = req(url, options);
      return { status: r.code, ok: r.code >= 200 && r.code < 300,
               headers: { get: () => null },
               text: async () => r.content,
               json: async () => JSON.parse(r.content) };
    },
    CryptoJS: {
      MD5: (t) => ({ toString: () => md5(t) }),
      SHA256: (t) => ({ toString: () => sha256(t) }),
      enc: { Utf8: { parse: (t) => String(t), stringify: (t) => String(t) },
             Base64: { parse: (t) => Buffer.from(String(t), 'base64').toString('utf8'),
                       stringify: (t) => Buffer.from(String(t)).toString('base64') } },
    },
    log: (...a) => console.error('[js-spider]', ...a),
  };
  ctx.globalThis = ctx;
  ctx.window = ctx;
  return vm.createContext(ctx);
}

async function initSpider(payload) {
  sandboxDir = payload.sandbox || process.cwd();
  let code = fs.readFileSync(payload.scriptPath, 'utf8');
  code = code
    .replace(/export\s+default\s+/, 'globalThis.__spider_default = ')
    .replace(/^export\s+(async\s+function|function|const|let|var|class)\s/gm, '$1 ')
    .replace(/^export\s*\{[^}]*\};?\s*$/gm, '');
  const ctx = makeContext();
  vm.runInContext(code, ctx, { timeout: 10000 });
  spider = ctx.__spider_default || null;
  if (!spider && typeof ctx.__jsEvalReturn === 'function') {
    spider = ctx.__jsEvalReturn();
  }
  if (!spider) {
    spider = {};
    for (const name of ['init', 'home', 'homeVod', 'category',
                        'detail', 'search', 'play']) {
      if (typeof ctx[name] === 'function') spider[name] = ctx[name];
    }
  }
  if (!spider || (!spider.home && !spider.category)) {
    throw new Error('JS 源没有导出 home/category（drpy 引擎脚本请在 App 内跑）');
  }
  if (typeof spider.init === 'function') await spider.init(payload.ext || '');
}

async function callSpider(action, args) {
  const fn = { home: 'home', category: 'category', search: 'search',
               detail: 'detail', play: 'play' }[action];
  if (!fn || typeof spider[fn] !== 'function') {
    throw new Error(`JS 源没有实现 ${fn || action}()`);
  }
  let result;
  if (action === 'home') {
    result = await spider.home(Boolean(args.filter ?? true));
    const obj = typeof result === 'string' ? safeParse(result) : result;
    if (obj && !obj.list?.length && typeof spider.homeVod === 'function') {
      const videos = await spider.homeVod();
      const vobj = typeof videos === 'string' ? safeParse(videos) : videos;
      if (vobj?.list?.length) result = { ...obj, ...vobj };
    }
  } else if (action === 'category') {
    result = await spider.category(String(args.tid ?? ''),
      String(args.page ?? 1), Boolean(args.filter ?? true),
      args.extend || {});
  } else if (action === 'search') {
    result = await spider.search(String(args.keyword ?? ''),
      Boolean(args.quick), String(args.page ?? 1));
  } else if (action === 'detail') {
    result = await spider.detail(String((args.ids || [])[0] ?? ''));
  } else {
    result = await spider.play(String(args.flag ?? ''),
      String(args.id ?? ''), args.vipFlags || []);
  }
  return typeof result === 'string' ? result : JSON.stringify(result ?? {});
}

function safeParse(text) {
  try { return JSON.parse(text); } catch { return null; }
}

const rl = readline.createInterface({ input: process.stdin });
for await (const line of rl) {
  if (!line.trim()) continue;
  try {
    const payload = JSON.parse(line);
    if (!spider) {
      await initSpider(payload);
      send({ ok: true });
    } else {
      const result = await callSpider(payload.action,
                                      payload.arguments || {});
      send({ ok: true, result });
    }
  } catch (e) {
    console.error(e);
    send({ ok: false, error: `JS 源出错: ${e.message || e}` });
  }
}
