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
  const timeoutMs = Number(options.timeout) > 0
    ? (Number(options.timeout) > 1000 ? Number(options.timeout)
       : Number(options.timeout) * 1000)
    : 20000;
  const args = ['-sS', '--max-time', String(Math.max(1, Math.ceil(timeoutMs / 1000))),
    '-X', method,
    '-A', headers['User-Agent'] || headers['user-agent'] ||
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Safari/537.36'];
  if (options.redirect !== false && options.redirect !== 0) args.push('-L');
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
  const headerFile = path.join(sandboxDir,
    '.headers-' + Math.random().toString(36).slice(2));
  args.push('-D', headerFile);
  args.push('-w', '\n__MUSE_STATUS__:%{http_code}', String(url));
  try {
    const out = execFileSync('curl', args, {
      maxBuffer: 32 << 20, timeout: timeoutMs + 5000 });
    const marker = Buffer.from('\n__MUSE_STATUS__:');
    const mark = out.lastIndexOf(marker);
    const raw = mark >= 0 ? out.subarray(0, mark) : out;
    const code = mark >= 0
      ? parseInt(out.subarray(mark + marker.length).toString('utf8'), 10)
      : 200;
    const responseHeaders = {};
    try {
      const blocks = fs.readFileSync(headerFile, 'utf8')
        .split(/\r?\n\r?\n/).filter((b) => /^HTTP\//.test(b));
      const last = blocks[blocks.length - 1] || '';
      for (const line of last.split(/\r?\n/).slice(1)) {
        const colon = line.indexOf(':');
        if (colon <= 0) continue;
        const name = line.slice(0, colon).trim().toLowerCase();
        const value = line.slice(colon + 1).trim();
        responseHeaders[name] = responseHeaders[name]
          ? responseHeaders[name] + '; ' + value : value;
      }
    } catch {}
    let content;
    if (Number(options.buffer) > 0) {
      content = raw.toString('base64');
    } else if (options.charset) {
      try {
        content = new TextDecoder(String(options.charset)).decode(raw);
      } catch { content = raw.toString('utf8'); }
    } else {
      content = raw.toString('utf8');
      if (content.includes('\uFFFD')) {
        try { content = new TextDecoder('gb18030').decode(raw); } catch {}
      }
    }
    return { code, content, headers: responseHeaders };
  } catch (e) {
    return { code: 0, content: '', headers: {}, error: String(e.message || e) };
  } finally {
    try { fs.unlinkSync(headerFile); } catch {}
  }
}

function fetchScriptSync(url) {
  const r = req(url, {});
  if (!r.content || r.code >= 400) {
    throw new Error('HTTP ' + r.code + ' ' + url);
  }
  return r.content;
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

const HOST_EXTRA = String.raw`// CatVod/drpy host extras shared by App JSContext and gateway Node worker.
// Requires host globals: req, pdfh, pdfa, __md5, __sha1, __sha256, __aesBytes.
function __utf8Bytes(text) {
  var s = unescape(encodeURIComponent(String(text)));
  var out = [];
  for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i) & 255);
  return out;
}
function __bytesUtf8(bytes) {
  var s = '';
  for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i] & 255);
  try { return decodeURIComponent(escape(s)); } catch (e) { return s; }
}
function __bytesHex(bytes) {
  return bytes.map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
}
function __hexBytes(hex) {
  var s = String(hex).replace(/[^0-9a-fA-F]/g, '');
  if (s.length % 2) s = '0' + s;
  var out = [];
  for (var i = 0; i < s.length; i += 2) out.push(parseInt(s.substr(i, 2), 16));
  return out;
}
var __B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function __bytesB64(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0;
    var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += __B64.charAt(a >> 2) + __B64.charAt(((a & 3) << 4) | (b >> 4));
    out += i + 1 < bytes.length ? __B64.charAt(((b & 15) << 2) | (c >> 6)) : '=';
    out += i + 2 < bytes.length ? __B64.charAt(c & 63) : '=';
  }
  return out;
}
function __b64Bytes(text) {
  var s = String(text).replace(/[^A-Za-z0-9+\/=]/g, '');
  var out = [];
  for (var i = 0; i < s.length; i += 4) {
    var a = __B64.indexOf(s.charAt(i)), b = __B64.indexOf(s.charAt(i + 1));
    var c = s.charAt(i + 2) === '=' ? -1 : __B64.indexOf(s.charAt(i + 2));
    var d = s.charAt(i + 3) === '=' ? -1 : __B64.indexOf(s.charAt(i + 3));
    if (a < 0 || b < 0) break;
    out.push(((a << 2) | (b >> 4)) & 255);
    if (c >= 0) out.push((((b & 15) << 4) | (c >> 2)) & 255);
    if (d >= 0) out.push((((c & 3) << 6) | d) & 255);
  }
  return out;
}
function __wordArray(bytes) {
  var words = [];
  for (var i = 0; i < bytes.length; i += 4) {
    words.push(((bytes[i] || 0) << 24) | ((bytes[i + 1] || 0) << 16) |
      ((bytes[i + 2] || 0) << 8) | (bytes[i + 3] || 0));
  }
  return {
    __bytes: bytes.slice(), words: words, sigBytes: bytes.length,
    toString: function (enc) {
      if (enc && enc.__name === 'Utf8') return __bytesUtf8(bytes);
      if (enc && enc.__name === 'Base64') return __bytesB64(bytes);
      if (enc && enc.__name === 'Latin1') {
        return bytes.map(function (b) { return String.fromCharCode(b); }).join('');
      }
      return __bytesHex(bytes);
    }
  };
}
function __toBytes(value) {
  if (value == null) return [];
  if (Array.isArray(value)) return value.map(function (b) { return b & 255; });
  if (value.__bytes) return value.__bytes.slice();
  if (value.words && typeof value.sigBytes === 'number') {
    var out = [];
    for (var i = 0; i < value.sigBytes; i++) {
      out.push((value.words[i >> 2] >>> (24 - (i % 4) * 8)) & 255);
    }
    return out;
  }
  if (typeof value === 'object' && typeof value.length === 'number') {
    var arr = [];
    for (var j = 0; j < value.length; j++) arr.push(value[j] & 255);
    return arr;
  }
  return __utf8Bytes(String(value));
}
function __encObj(name, parse, stringify) {
  return { __name: name, parse: parse, stringify: stringify };
}
var __cryptoEnc = {
  Utf8: __encObj('Utf8', function (t) { return __wordArray(__utf8Bytes(t)); },
    function (w) { return __bytesUtf8(__toBytes(w)); }),
  Hex: __encObj('Hex', function (t) { return __wordArray(__hexBytes(t)); },
    function (w) { return __bytesHex(__toBytes(w)); }),
  Base64: __encObj('Base64', function (t) { return __wordArray(__b64Bytes(t)); },
    function (w) { return __bytesB64(__toBytes(w)); }),
  Latin1: __encObj('Latin1', function (t) {
      var s = String(t), out = [];
      for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i) & 255);
      return __wordArray(out);
    }, function (w) {
      return __toBytes(w).map(function (b) { return String.fromCharCode(b); }).join('');
    })
};
function __evpKdf(passwordBytes, saltBytes, keyLen, ivLen) {
  var out = [], prev = [];
  while (out.length < keyLen + ivLen) {
    var input = prev.concat(passwordBytes).concat(saltBytes);
    prev = __hexBytes(__md5(__bytesUtf8(input)));
    // __md5 hashes UTF-8 text; binary password/salt bytes above 127 would
    // be re-encoded. Recompute via Latin1-safe path when host allows:
    out = out.concat(prev);
  }
  return { key: out.slice(0, keyLen), iv: out.slice(keyLen, keyLen + ivLen) };
}
function __aesCrypt(encrypt, dataBytes, keyBytes, ivBytes, modeName, padName) {
  var mode = String(modeName || 'CBC').toUpperCase().indexOf('ECB') >= 0 ? 'ECB' : 'CBC';
  var pad = 'pkcs7';
  var p = String(padName || '').toLowerCase();
  if (p.indexOf('nopadding') >= 0) pad = 'none';
  else if (p.indexOf('zero') >= 0) pad = 'zero';
  var outB64 = __aesBytes(mode, !!encrypt, __bytesB64(dataBytes),
    __bytesB64(keyBytes), __bytesB64(ivBytes || []), pad);
  return __b64Bytes(outB64 || '');
}
var __cryptoStub = {
  enc: __cryptoEnc,
  mode: { CBC: { name: 'CBC' }, ECB: { name: 'ECB' }, CFB: { name: 'CFB' },
          OFB: { name: 'OFB' }, CTR: { name: 'CTR' } },
  pad: { Pkcs7: { name: 'Pkcs7' }, NoPadding: { name: 'NoPadding' },
         ZeroPadding: { name: 'ZeroPadding' }, Iso10126: { name: 'Iso10126' },
         AnsiX923: { name: 'AnsiX923' }, Iso97971: { name: 'Iso97971' } },
  lib: { WordArray: { create: function (words, sigBytes) {
      if (Array.isArray(words) && typeof sigBytes === 'number') {
        return __wordArray(__toBytes({ words: words, sigBytes: sigBytes }));
      }
      return __wordArray(__toBytes(words || []));
    }, random: function (n) {
      var out = [];
      for (var i = 0; i < n; i++) out.push(Math.floor(Math.random() * 256));
      return __wordArray(out);
    } } },
  MD5: function (t) { return __wordArray(__hexBytes(__md5(String(t)))); },
  SHA1: function (t) { return __wordArray(__hexBytes(__sha1(String(t)))); },
  SHA256: function (t) { return __wordArray(__hexBytes(__sha256(String(t)))); },
  SHA512: function (t) { return __wordArray(__hexBytes(__sha256(String(t)))); },
  AES: {
    encrypt: function (message, key, cfg) {
      cfg = cfg || {};
      var data = __toBytes(message);
      var keyBytes, ivBytes, salt = null;
      if (typeof key === 'string') {
        salt = [];
        for (var i = 0; i < 8; i++) salt.push(Math.floor(Math.random() * 256));
        var derived = __evpKdf(__utf8Bytes(key), salt, 32, 16);
        keyBytes = derived.key; ivBytes = derived.iv;
      } else {
        keyBytes = __toBytes(key);
        ivBytes = cfg.iv ? __toBytes(cfg.iv) : [];
      }
      var cipher = __aesCrypt(true, data, keyBytes, ivBytes,
        cfg.mode && cfg.mode.name, cfg.padding && cfg.padding.name);
      var full = salt ? __utf8Bytes('Salted__').concat(salt).concat(cipher) : cipher;
      var result = __wordArray(full);
      var plainToString = result.toString;
      result.toString = function (enc) {
        return enc ? plainToString(enc) : __bytesB64(full);
      };
      result.ciphertext = __wordArray(cipher);
      result.salt = salt ? __wordArray(salt) : undefined;
      result.key = __wordArray(keyBytes);
      result.iv = __wordArray(ivBytes);
      return result;
    },
    decrypt: function (cipherParams, key, cfg) {
      cfg = cfg || {};
      var cipher;
      if (typeof cipherParams === 'string') cipher = __b64Bytes(cipherParams);
      else if (cipherParams && cipherParams.ciphertext) cipher = __toBytes(cipherParams.ciphertext);
      else cipher = __toBytes(cipherParams);
      var keyBytes, ivBytes;
      if (typeof key === 'string') {
        var salt = [];
        if (cipher.length > 16 &&
            __bytesUtf8(cipher.slice(0, 8)) === 'Salted__') {
          salt = cipher.slice(8, 16);
          cipher = cipher.slice(16);
        } else if (cipherParams && cipherParams.salt) {
          salt = __toBytes(cipherParams.salt);
        }
        var derived = __evpKdf(__utf8Bytes(key), salt, 32, 16);
        keyBytes = derived.key; ivBytes = cfg.iv ? __toBytes(cfg.iv) : derived.iv;
      } else {
        keyBytes = __toBytes(key);
        ivBytes = cfg.iv ? __toBytes(cfg.iv) : [];
      }
      return __wordArray(__aesCrypt(false, cipher, keyBytes, ivBytes,
        cfg.mode && cfg.mode.name, cfg.padding && cfg.padding.name));
    }
  }
};
__cryptoStub.DES = __cryptoStub.AES;
__cryptoStub.TripleDES = __cryptoStub.AES;
var CryptoJS = __cryptoStub;

function __importStub(name) {
  var cache = {};
  var fn = function () { return __importStub(name); };
  if (typeof Proxy === 'undefined') return fn;
  return new Proxy(fn, {
    get: function (target, prop) {
      if (prop === 'then') return undefined;
      if (prop === Symbol.toPrimitive) return function () { return ''; };
      if (prop === 'toString') return function () { return ''; };
      if (!(prop in cache)) cache[prop] = __importStub(name);
      return cache[prop];
    },
    set: function (target, prop, value) { cache[prop] = value; return true; },
    apply: function () { return __importStub(name); }
  });
}
var __templateStub = __importStub('template');
var __gbkStub = {
  encode: function (t) { return String(t); },
  decode: function (t) { return String(t); },
  gbkTool: null
};
__gbkStub.gbkTool = __gbkStub;

function __jsonPath(data, path) {
  var current = [data];
  var rest = String(path || '$');
  if (rest.charAt(0) === '$') rest = rest.slice(1);
  while (rest.length) {
    var recursive = false;
    if (rest.indexOf('..') === 0) { recursive = true; rest = rest.slice(2); }
    else if (rest.charAt(0) === '.') rest = rest.slice(1);
    if (!rest.length) break;
    var token = null, filter = null;
    if (rest.charAt(0) === '[') {
      var end = rest.indexOf(']');
      if (end < 0) break;
      var inside = rest.slice(1, end).trim();
      rest = rest.slice(end + 1);
      if (inside === '*') token = '*';
      else if (inside.indexOf('?(') === 0) filter = inside.slice(2, -1);
      else if (/^-?\d+$/.test(inside)) token = parseInt(inside, 10);
      else token = inside.replace(/^['"]|['"]$/g, '');
    } else if (rest.charAt(0) === '*') {
      token = '*'; rest = rest.slice(1);
    } else {
      var m = rest.match(/^[^.\[]+/);
      token = m ? m[0] : '';
      rest = rest.slice(token.length);
    }
    var next = [];
    function collect(value, depth) {
      if (filter != null) {
        var items = Array.isArray(value) ? value : [value];
        items.forEach(function (item) { if (__jpFilter(item, filter)) next.push(item); });
        return;
      }
      if (token === '*') {
        if (Array.isArray(value)) value.forEach(function (v) { next.push(v); });
        else if (value && typeof value === 'object') {
          Object.keys(value).forEach(function (k) { next.push(value[k]); });
        }
      } else if (typeof token === 'number') {
        if (Array.isArray(value)) {
          var idx = token < 0 ? value.length + token : token;
          if (idx >= 0 && idx < value.length) next.push(value[idx]);
        }
      } else if (value && typeof value === 'object' && token in value) {
        next.push(value[token]);
      }
      if (recursive && value && typeof value === 'object' && depth < 30) {
        var children = Array.isArray(value) ? value :
          Object.keys(value).map(function (k) { return value[k]; });
        children.forEach(function (child) { collect(child, depth + 1); });
      }
    }
    current.forEach(function (value) { collect(value, 0); });
    current = next;
  }
  return current;
}
function __jpFilter(item, expr) {
  var m = String(expr).match(/@\.([\w$]+)\s*(==|!=|>=|<=|>|<|=~)\s*(.+)$/);
  if (!m || !item || typeof item !== 'object') return false;
  var left = item[m[1]];
  var rightRaw = m[3].trim().replace(/^['"]|['"]$/g, '');
  var right = /^-?\d+(\.\d+)?$/.test(rightRaw) ? Number(rightRaw) : rightRaw;
  switch (m[2]) {
    case '==': return left == right;
    case '!=': return left != right;
    case '>': return left > right;
    case '<': return left < right;
    case '>=': return left >= right;
    case '<=': return left <= right;
    case '=~': return new RegExp(rightRaw).test(String(left));
  }
  return false;
}
function __jp(a, b) {
  var data = a, path = b;
  if (typeof a === 'string' && a.charAt(0) === '$') { path = a; data = b; }
  if (typeof data === 'string') { try { data = JSON.parse(data); } catch (e) {} }
  return __jsonPath(data, path);
}
function __jinjaValue(expr, vars) {
  expr = String(expr).trim();
  if (/^['"]/.test(expr)) return expr.replace(/^['"]|['"]$/g, '');
  if (/^-?\d+(\.\d+)?$/.test(expr)) return Number(expr);
  var parts = expr.split('.');
  var value = vars ? vars[parts[0]] : undefined;
  for (var i = 1; i < parts.length && value != null; i++) value = value[parts[i]];
  return value;
}
function __jinja2(template, vars) {
  var text = String(template || '');
  text = text.replace(/\{%\s*for\s+(\w+)\s+in\s+([\w.]+)\s*%\}([\s\S]*?)\{%\s*endfor\s*%\}/g,
    function (all, name, listExpr, inner) {
      var list = __jinjaValue(listExpr, vars) || [];
      if (!Array.isArray(list)) return '';
      return list.map(function (item) {
        var scope = {};
        Object.keys(vars || {}).forEach(function (k) { scope[k] = vars[k]; });
        scope[name] = item;
        return __jinja2(inner, scope);
      }).join('');
    });
  text = text.replace(/\{%\s*if\s+([^%]+?)\s*%\}([\s\S]*?)(?:\{%\s*else\s*%\}([\s\S]*?))?\{%\s*endif\s*%\}/g,
    function (all, cond, yes, no) {
      var neg = false;
      cond = cond.trim();
      if (cond.indexOf('not ') === 0) { neg = true; cond = cond.slice(4); }
      var value = __jinjaValue(cond, vars);
      var ok = !!value;
      if (neg) ok = !ok;
      return ok ? __jinja2(yes, vars) : __jinja2(no || '', vars);
    });
  return text.replace(/\{\{\s*([^}]+?)\s*\}\}/g, function (all, expr) {
    var value = __jinjaValue(expr.split('|')[0], vars);
    return value == null ? '' : String(value);
  });
}
function __cheerioCollection(html, elements) {
  var els = elements || [];
  var coll = {
    length: els.length,
    text: function () {
      return els.map(function (e) { return pdfh(e, '&&Text'); }).join('');
    },
    html: function () { return els.length ? pdfh(els[0], '&&Html') : ''; },
    attr: function (name) { return els.length ? pdfh(els[0], '&&' + name) : ''; },
    each: function (cb) { els.forEach(function (e, i) { cb(i, e); }); return coll; },
    map: function (cb) {
      return __cheerioCollection(html, els.map(function (e, i) { return cb(i, e); }));
    },
    eq: function (i) {
      var idx = i < 0 ? els.length + i : i;
      return __cheerioCollection(html, els[idx] ? [els[idx]] : []);
    },
    first: function () { return coll.eq(0); },
    last: function () { return coll.eq(-1); },
    find: function (selector) {
      var found = [];
      els.forEach(function (e) { found = found.concat(pdfa(e, selector)); });
      return __cheerioCollection(html, found);
    },
    children: function (selector) { return coll.find(selector || '*'); },
    get: function (i) { return i == null ? els.slice() : els[i < 0 ? els.length + i : i]; },
    toArray: function () { return els.slice(); },
    val: function () { return coll.attr('value'); }
  };
  els.forEach(function (e, i) { coll[i] = e; });
  return coll;
}
var __cheerioStub = {
  load: function (html) {
    var source = String(html || '');
    var dollar = function (selector) {
      if (!selector) return __cheerioCollection(source, [source]);
      if (typeof selector === 'string' && selector.trim().charAt(0) === '<') {
        return __cheerioCollection(source, [selector]);
      }
      return __cheerioCollection(source, pdfa(source, String(selector)));
    };
    dollar.html = function () { return source; };
    dollar.text = function () { return pdfh(source, '&&Text'); };
    dollar.root = function () { return __cheerioCollection(source, [source]); };
    dollar.load = __cheerioStub.load;
    dollar.jp = __jp;
    dollar.jinja2 = __jinja2;
    return dollar;
  },
  jp: __jp,
  jinja2: __jinja2
};

function request(url, options) {
  var r = req(String(url), options || {});
  return r && r.content != null ? String(r.content) : '';
}
function post(url, data, options) {
  var opts = options || {};
  opts.method = 'POST';
  if (data !== undefined) opts.data = data;
  var r = req(String(url), opts);
  return r && r.content != null ? String(r.content) : '';
}
function getProxyUrl() { return ''; }
var __intervals = {};
function setInterval(fn, ms) {
  var id = 'i' + Math.random().toString(36).slice(2);
  var tick = function () {
    if (!__intervals[id]) return;
    try { fn(); } catch (e) {}
    __intervals[id] = setTimeout(tick, ms || 0);
  };
  __intervals[id] = setTimeout(tick, ms || 0);
  return id;
}
function clearInterval(id) {
  if (__intervals[id]) clearTimeout(__intervals[id]);
  delete __intervals[id];
}
if (typeof Buffer === 'undefined') {
  var Buffer = {
    from: function (input, encoding) {
      var bytes;
      if (typeof input === 'string') {
        bytes = encoding === 'base64' ? __b64Bytes(input) :
          encoding === 'hex' ? __hexBytes(input) : __utf8Bytes(input);
      } else bytes = __toBytes(input);
      var view = new Uint8Array(bytes);
      view.toString = function (enc) {
        if (enc === 'base64') return __bytesB64(bytes);
        if (enc === 'hex') return __bytesHex(bytes);
        return __bytesUtf8(bytes);
      };
      return view;
    },
    alloc: function (n) { return new Uint8Array(n || 0); },
    concat: function (list) {
      var all = [];
      (list || []).forEach(function (item) { all = all.concat(__toBytes(item)); });
      return Buffer.from(all);
    },
    isBuffer: function (value) { return value instanceof Uint8Array; }
  };
}
if (typeof process === 'undefined') {
  var process = { env: {}, platform: 'ios', version: '' };
}
if (typeof navigator === 'undefined') {
  var navigator = { userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)' };
}
var window = globalThis;
var self = globalThis;
if (typeof URLSearchParams === 'undefined') {
  var URLSearchParams = function (init) {
    this._pairs = [];
    if (typeof init === 'string') {
      var selfParams = this;
      init.replace(/^\?/, '').split('&').forEach(function (part) {
        if (!part) return;
        var kv = part.split('=');
        selfParams._pairs.push([decodeURIComponent(kv[0] || ''),
          decodeURIComponent((kv[1] || '').replace(/\+/g, ' '))]);
      });
    } else if (init && typeof init === 'object') {
      var selfObj = this;
      Object.keys(init).forEach(function (k) { selfObj._pairs.push([k, String(init[k])]); });
    }
  };
  URLSearchParams.prototype.get = function (name) {
    for (var i = 0; i < this._pairs.length; i++) {
      if (this._pairs[i][0] === name) return this._pairs[i][1];
    }
    return null;
  };
  URLSearchParams.prototype.set = function (name, value) {
    this.delete(name); this._pairs.push([name, String(value)]);
  };
  URLSearchParams.prototype.append = function (name, value) {
    this._pairs.push([name, String(value)]);
  };
  URLSearchParams.prototype.delete = function (name) {
    this._pairs = this._pairs.filter(function (p) { return p[0] !== name; });
  };
  URLSearchParams.prototype.has = function (name) { return this.get(name) != null; };
  URLSearchParams.prototype.toString = function () {
    return this._pairs.map(function (p) {
      return encodeURIComponent(p[0]) + '=' + encodeURIComponent(p[1]);
    }).join('&');
  };
  URLSearchParams.prototype.forEach = function (cb) {
    this._pairs.forEach(function (p) { cb(p[1], p[0]); });
  };
}
if (typeof URL === 'undefined') {
  var URL = function (url, base) {
    var href = String(url || '');
    if (base && !/^[a-z][a-z0-9+.-]*:/i.test(href)) {
      href = joinUrl(String(base), href);
    }
    var m = href.match(/^([a-z][a-z0-9+.-]*:)\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/i);
    this.href = href;
    this.protocol = m ? m[1] : '';
    this.host = m ? m[2] : '';
    this.hostname = this.host.split(':')[0];
    this.port = this.host.indexOf(':') >= 0 ? this.host.split(':')[1] : '';
    this.pathname = m ? (m[3] || '/') : href;
    this.search = m ? (m[4] || '') : '';
    this.hash = m ? (m[5] || '') : '';
    this.origin = this.protocol && this.host ? this.protocol + '//' + this.host : '';
    this.searchParams = new URLSearchParams(this.search);
  };
  URL.prototype.toString = function () { return this.href; };
}
`;

// ES module -> async IIFE transform. Compressed drpy engines put many
// imports and the whole engine on one line; only the import statements
// themselves are removed, same-line code after them is preserved.
function parseNamedList(text) {
  return String(text || '').split(',').map((part) => part.trim()).filter(Boolean)
    .map((part) => {
      const m = part.match(/^([^\s]+)\s+as\s+([^\s]+)$/);
      return m ? { imported: m[1], local: m[2] }
               : { imported: part, local: part };
    });
}
function parseImportClause(clause) {
  const result = { defaultName: null, namespace: null, named: [] };
  let rest = String(clause || '').trim();
  if (!rest) return result;
  if (rest.startsWith('{')) {
    result.named = parseNamedList(rest.replace(/^\{/, '').replace(/\}\s*$/, ''));
    return result;
  }
  if (rest.startsWith('*')) {
    const m = rest.match(/^\*\s+as\s+([^\s,;]+)$/);
    if (m) result.namespace = m[1];
    return result;
  }
  const comma = rest.indexOf(',');
  const first = (comma >= 0 ? rest.slice(0, comma) : rest).trim();
  if (first) result.defaultName = first;
  if (comma >= 0) {
    rest = rest.slice(comma + 1).trim();
    if (rest.startsWith('{')) {
      result.named = parseNamedList(rest.replace(/^\{/, '').replace(/\}\s*$/, ''));
    } else if (rest.startsWith('*')) {
      const m = rest.match(/^\*\s+as\s+([^\s,;]+)$/);
      if (m) result.namespace = m[1];
    }
  }
  return result;
}
function parseLeadingImports(code) {
  const imports = [];
  let rest = String(code).replace(/^\uFEFF/, '');
  for (;;) {
    rest = rest.replace(/^\s+/, '').replace(/^;+/, '');
    if (rest.startsWith('//')) {
      const nl = rest.indexOf('\n');
      rest = nl >= 0 ? rest.slice(nl + 1) : '';
      continue;
    }
    if (rest.startsWith('/*')) {
      const end = rest.indexOf('*/');
      rest = end >= 0 ? rest.slice(end + 2) : '';
      continue;
    }
    const strict = rest.match(/^(['"])use strict\1\s*;?/);
    if (strict) { rest = rest.slice(strict[0].length); continue; }
    const m = rest.match(/^import\s*(?:([^'";]+?)\s+from\s*)?(['"])([^'"]+)\2\s*;?/);
    if (!m) break;
    const clause = parseImportClause(m[1] || '');
    imports.push({ spec: m[3], ...clause, kind: 'import' });
    rest = rest.slice(m[0].length);
  }
  return { imports, body: rest };
}
function transformExports(body, imports) {
  const assignments = [];
  body = body.replace(/(^|[;\n])\s*export\s+\*\s+as\s+([^\s;]+)\s+from\s+(['"])([^'"]+)\3\s*;?/g,
    (all, prefix, name, quote, spec) => {
      imports.push({ spec, kind: 'reexportNamespace', local: name });
      return prefix;
    });
  body = body.replace(/(^|[;\n])\s*export\s+\*\s+from\s+(['"])([^'"]+)\2\s*;?/g,
    (all, prefix, quote, spec) => {
      imports.push({ spec, kind: 'reexportStar' });
      return prefix;
    });
  body = body.replace(/(^|[;\n])\s*export\s*\{([^}]*)\}\s+from\s+(['"])([^'"]+)\3\s*;?/g,
    (all, prefix, list, quote, spec) => {
      imports.push({ spec, kind: 'reexportNamed', named: parseNamedList(list) });
      return prefix;
    });
  body = body.replace(/(^|[;\n])\s*export\s*\{([^}]*)\}\s*;?/g,
    (all, prefix, list) => {
      for (const item of parseNamedList(list)) {
        assignments.push(item.local === 'default'
          ? `try { exports.default = ${item.imported}; } catch (e) {}`
          : `try { exports[${JSON.stringify(item.local)}] = ${item.imported}; } catch (e) {}`);
      }
      return prefix;
    });
  body = body.replace(/(^|[;\n])\s*export\s+(async\s+function|function|class|const|let|var)\s+([^\s({=;]+)/g,
    (all, prefix, kind, name) => {
      assignments.push(
        `try { exports[${JSON.stringify(name)}] = ${name}; } catch (e) {}`);
      return `${prefix}${kind} ${name}`;
    });
  body = body.replace(/\bexport\s+default\s+/g, 'exports.default = ');
  assignments.push(
    "try { if (typeof rule !== 'undefined') exports.__rule = rule; } catch (e) {}",
    "exports.__functions = {};",
    "['init','home','homeVod','category','detail','search','play','__jsEvalReturn']" +
      ".forEach(function (n) { try { var f = eval(n);" +
      " if (typeof f === 'function') exports.__functions[n] = f; } catch (e) {} });",
    "try { if (module.exports && module.exports !== exports) {" +
      " if (typeof module.exports === 'object') Object.assign(exports, module.exports);" +
      " else if (exports.default === undefined) exports.default = module.exports; } } catch (e) {}",
    "try { if (exports.default === undefined && globalThis.__spider_default)" +
      " exports.default = globalThis.__spider_default; } catch (e) {}");
  return { body, assignments };
}
function stubModuleCode(key, spec) {
  const lower = String(spec).toLowerCase();
  let value;
  if (lower.includes('cheerio') || lower.includes('cat.js') ||
      lower.includes('catvod')) {
    value = '{ default: __cheerioStub, load: __cheerioStub.load,' +
      ' jp: __cheerioStub.jp, jinja2: __cheerioStub.jinja2 }';
  } else if (lower.includes('crypto')) {
    value = '{ default: __cryptoStub }';
  } else if (lower.includes('gbk')) {
    value = '{ default: __gbkStub, gbkTool: __gbkStub,' +
      ' encode: __gbkStub.encode, decode: __gbkStub.decode }';
  } else if (lower.includes('template') || lower.includes('模板')) {
    value = '__templateStub';
  } else {
    value = '__importStub(' + JSON.stringify(spec) + ')';
  }
  return 'globalThis.__muse_modules = globalThis.__muse_modules || {};\n' +
    'if (!globalThis.__muse_modules[' + JSON.stringify(key) + ']) {' +
    ' globalThis.__muse_modules[' + JSON.stringify(key) +
    '] = Promise.resolve(' + value + '); }\n';
}
function resolveSpecifier(spec, baseUrl) {
  if (/^https?:\/\//i.test(spec)) return spec;
  try { return new URL(spec, baseUrl).href; } catch { return spec; }
}
function transformModule(code, baseUrl, depth = 0, visited = new Set()) {
  const key = baseUrl;
  if (visited.has(key)) return '';
  visited.add(key);
  const parsed = parseLeadingImports(code);
  const imports = parsed.imports;
  const exported = transformExports(parsed.body, imports);
  const deps = [];
  const bindings = [];
  imports.forEach((imp, index) => {
    const isAsset = imp.spec.startsWith('assets://');
    const resolved = isAsset ? imp.spec : resolveSpecifier(imp.spec, baseUrl);
    if (isAsset || depth >= 6) {
      deps.push(stubModuleCode(resolved, imp.spec));
    } else if (!visited.has(resolved)) {
      try {
        const imported = fetchScriptSync(resolved);
        deps.push(transformModule(imported, resolved, depth + 1,
          new Set(visited)));
      } catch (e) {
        console.error('[js-spider] import failed, stubbed:', resolved,
          String(e.message || e));
        deps.push(stubModuleCode(resolved, imp.spec));
      }
    }
    const dep = '__dep' + index;
    bindings.push('const ' + dep + ' = await globalThis.__muse_modules[' +
      JSON.stringify(resolved) + '];');
    if (imp.kind === 'reexportStar') {
      bindings.push('if (' + dep + ') Object.keys(' + dep + ').forEach(' +
        'function (k) { if (k !== "default") exports[k] = ' + dep + '[k]; });');
    } else if (imp.kind === 'reexportNamespace') {
      bindings.push('exports[' + JSON.stringify(imp.local) + '] = ' + dep + ';');
    } else if (imp.kind === 'reexportNamed') {
      for (const item of imp.named || []) {
        bindings.push('exports[' + JSON.stringify(item.local) + '] = ' +
          dep + ' ? ' + dep + '[' + JSON.stringify(item.imported) + '] : undefined;');
      }
    } else {
      if (imp.defaultName) {
        bindings.push('const ' + imp.defaultName + ' = (' + dep +
          ' && ' + dep + '.default !== undefined) ? ' + dep + '.default : ' + dep + ';');
      }
      if (imp.namespace) {
        bindings.push('const ' + imp.namespace + ' = ' + dep + ' || {};');
      }
      for (const item of imp.named || []) {
        bindings.push('const ' + item.local + ' = ' + dep + ' ? ' + dep +
          '[' + JSON.stringify(item.imported) + '] : undefined;');
      }
    }
  });
  return deps.join('\n') +
    '\nglobalThis.__muse_modules = globalThis.__muse_modules || {};\n' +
    'if (!globalThis.__muse_modules[' + JSON.stringify(key) + ']) {\n' +
    'globalThis.__muse_modules[' + JSON.stringify(key) +
    '] = (async function () {\n' +
    'var exports = {}; var module = { exports: exports };\n' +
    bindings.join('\n') + '\n' + exported.body + '\n' +
    exported.assignments.join('\n') + '\nreturn exports;\n})();\n}\n';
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
  const sha1 = (t) => crypto.createHash('sha1').update(String(t)).digest('hex');
  const aesBytes = (mode, encrypt, inputB64, keyB64, ivB64, padding) => {
    let key = Buffer.from(keyB64 || '', 'base64');
    if (![16, 24, 32].includes(key.length)) {
      const target = key.length <= 16 ? 16 : key.length <= 24 ? 24 : 32;
      key = Buffer.concat([key, Buffer.alloc(target)]).subarray(0, target);
    }
    let iv = Buffer.from(ivB64 || '', 'base64');
    iv = Buffer.concat([iv, Buffer.alloc(16)]).subarray(0, 16);
    const ecb = String(mode).toUpperCase().includes('ECB');
    const algo = 'aes-' + (key.length * 8) + '-' + (ecb ? 'ecb' : 'cbc');
    const cipher = encrypt
      ? crypto.createCipheriv(algo, key, ecb ? null : iv)
      : crypto.createDecipheriv(algo, key, ecb ? null : iv);
    cipher.setAutoPadding(padding === 'pkcs7');
    let data = Buffer.from(inputB64 || '', 'base64');
    if (padding !== 'pkcs7' && encrypt && data.length % 16) {
      data = Buffer.concat([data, Buffer.alloc(16 - (data.length % 16))]);
    }
    let out = Buffer.concat([cipher.update(data), cipher.final()]);
    if (padding === 'zero' && !encrypt) {
      let end = out.length;
      while (end > 0 && out[end - 1] === 0) end--;
      out = out.subarray(0, end);
    }
    return out.toString('base64');
  };

  const ctx = {
    console: { log: (...a) => console.error('[js-spider]', ...a),
               error: (...a) => console.error('[js-spider]', ...a) },
    req, local, pdfh, pdfa, pd,
    __md5: md5, __sha1: sha1, __sha256: sha256, __aesBytes: aesBytes,
    md5X: md5, sha1X: sha1, sha256X: sha256,
    aesX: (mode, encrypt, input, key, iv) => {
      const ecb = String(mode || '').toUpperCase().includes('ECB');
      const data = encrypt ? Buffer.from(String(input || ''))
        : Buffer.from(String(input || ''), 'base64');
      const out = aesBytes(ecb ? 'ECB' : 'CBC', !!encrypt,
        data.toString('base64'),
        Buffer.from(String(key || '')).toString('base64'),
        Buffer.from(String(iv || '')).toString('base64'), 'pkcs7');
      return encrypt ? out : Buffer.from(out, 'base64').toString('utf8');
    },
    rsaX: () => '',
    Buffer, process: { env: {}, platform: 'linux', version: process.version },
    navigator: { userAgent: 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36' },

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
               headers: { get: (k) => r.headers[String(k).toLowerCase()] || null },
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
  ctx.self = ctx;
  const context = vm.createContext(ctx);
  vm.runInContext(HOST_EXTRA, context, { timeout: 10000 });
  return context;
}

async function initSpider(payload) {
  sandboxDir = payload.sandbox || process.cwd();
  const code = fs.readFileSync(payload.scriptPath, 'utf8');
  const apiUrl = payload.apiUrl || payload.scriptPath;
  const transformed = transformModule(code, apiUrl, 0, new Set());
  const ctx = makeContext();
  vm.runInContext(transformed, ctx, { timeout: 10000 });
  const exports = await ctx.__muse_modules[apiUrl];
  spider = (exports && exports.default) || null;
  if (!spider && exports && (exports.home || exports.category)) spider = exports;
  if (!spider && exports && exports.__functions &&
      (exports.__functions.home || exports.__functions.category)) {
    spider = exports.__functions;
  }
  if (!spider && exports && typeof exports.__jsEvalReturn === 'function') {
    spider = exports.__jsEvalReturn();
  }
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
  if (exports && exports.__rule) ctx.rule = exports.__rule;
  if (!spider || (!spider.home && !spider.category)) {
    throw new Error(exports && exports.__rule
      ? 'JS 源只有 drpy 规则、没有引擎，请在 App 内跑或换带引擎的源'
      : 'JS 源没有导出 home/category');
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
