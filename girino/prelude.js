// ---- Symbol (un simbolo e' una stringa unica che comincia col byte 2) -------------------------
var __symn = 0;
function Symbol(d) { return "\x02" + (d === undefined ? "" : String(d)) + "\x03" + (++__symn); }
Symbol.iterator = "\x02Symbol.iterator\x03w";
Symbol.asyncIterator = "\x02Symbol.asyncIterator\x03w";
Symbol.hasInstance = "\x02Symbol.hasInstance\x03w";
Symbol.toPrimitive = "\x02Symbol.toPrimitive\x03w";
Symbol.toStringTag = "\x02Symbol.toStringTag\x03w";
Symbol.species = "\x02Symbol.species\x03w";
var __symreg = {};
Symbol.for = function (k) { return __symreg[k] || (__symreg[k] = Symbol(k)); };
Symbol.keyFor = function (s) { var k = __keys(__symreg), i; for (i = 0; i < k.length; i++) if (__symreg[k[i]] === s) return k[i]; return undefined; };
function __symDesc(s) { var i = s.lastIndexOf("\x03"); return s.slice(1, i); }

// Girino - prelude.js: la libreria standard in JavaScript, sopra le poche funzioni native.
// Strutture dati a byte (UTF-8): length di una stringa conta i byte.
function __def(o, name, f) { o[name] = f; }

// ---- Object -------------------------------------------------------------------------
Object.keys = function (o) { return __keys(o); };
Object.values = function (o) { var k = __keys(o), r = [], i; for (i = 0; i < k.length; i++) r.push(o[k[i]]); return r; };
Object.entries = function (o) { var k = __keys(o), r = [], i; for (i = 0; i < k.length; i++) r.push([k[i], o[k[i]]]); return r; };
Object.assign = function (t) {
  var i, j, k, s;
  for (i = 1; i < arguments.length; i++) {
    s = arguments[i];
    if (s === null || s === undefined) continue;
    k = __keys(s);
    for (j = 0; j < k.length; j++) t[k[j]] = s[k[j]];
  }
  return t;
};
Object.create = function (p) { return __create(p); };
Object.getPrototypeOf = function (o) { return __getProto(o); };
Object.setPrototypeOf = function (o, p) { __setProto(o, p); return o; };
Object.freeze = function (o) { return o; };
Object.isFrozen = function (o) { return false; };
Object.getOwnPropertyNames = function (o) { return __keys(o); };
Object.fromEntries = function (a) { var o = {}, i; for (i = 0; i < a.length; i++) o[a[i][0]] = a[i][1]; return o; };
Object.defineProperty = function (o, k, d) {
  if (d.get) __defacc(o, k, d.get, 1);
  if (d.set) __defacc(o, k, d.set, 2);
  if (!d.get && !d.set) o[k] = d.value;
  return o;
};
Object.prototype.hasOwnProperty = function (k) { return __hasOwn(this, k); };
Object.prototype.isPrototypeOf = function (o) {
  var p = __getProto(o);
  while (p !== null) { if (p === this) return true; p = __getProto(p); }
  return false;
};
Object.prototype.valueOf = function () { return this; };


// ---- Function ---------------------------------------------------------------------------
Function.prototype.bind = function (t) {
  var f = this, a = [], i;
  for (i = 1; i < arguments.length; i++) a.push(arguments[i]);
  return function () {
    var b = a.slice(), j;
    for (j = 0; j < arguments.length; j++) b.push(arguments[j]);
    return f.apply(t, b);
  };
};

// ---- Array -------------------------------------------------------------------------------
Array.isArray = function (v) { return __isArray(v); };
Array.of = function () { var r = [], i; for (i = 0; i < arguments.length; i++) r.push(arguments[i]); return r; };
Array.from = function (src, fn) {
  var r = [], i, k;
  if (src === null || src === undefined) return r;
  if (__isArray(src)) { for (i = 0; i < src.length; i++) r.push(src[i]); }
  else if (typeof src === 'string' || typeof src[Symbol.iterator] === 'function') { for (var x of src) r.push(x); }
  else if (typeof src.length === 'number') { for (i = 0; i < src.length; i++) r.push(src[i]); }
  else { k = __keys(src); for (i = 0; i < k.length; i++) r.push(src[k[i]]); }
  if (fn) for (i = 0; i < r.length; i++) r[i] = fn(r[i], i);
  return r;
};
var __AP = Array.prototype;
__AP.shift = function () {
  if (this.length === 0) return undefined;
  var v = this[0], i, n = this.length;
  for (i = 1; i < n; i++) this[i - 1] = this[i];
  this.length = n - 1;
  return v;
};
__AP.unshift = function () {
  var n = arguments.length, i, len = this.length;
  if (n === 0) return len;
  this.length = len + n;
  for (i = len - 1; i >= 0; i--) this[i + n] = this[i];
  for (i = 0; i < n; i++) this[i] = arguments[i];
  return this.length;
};
function __clampIdx(i, len, dflt) {
  if (i === undefined) return dflt;
  i = Math.trunc(i);
  if (i !== i) return 0;
  if (i < 0) { i = len + i; if (i < 0) i = 0; }
  if (i > len) i = len;
  return i;
}
__AP.slice = function (a, b) {
  var n = this.length, r = [], i;
  a = __clampIdx(a, n, 0); b = __clampIdx(b, n, n);
  for (i = a; i < b; i++) r.push(this[i]);
  return r;
};
__AP.splice = function (start, del) {
  var n = this.length, r = [], i, items = [], tail;
  start = __clampIdx(start, n, 0);
  if (arguments.length < 2) del = n - start;
  if (del < 0) del = 0;
  if (del > n - start) del = n - start;
  for (i = 2; i < arguments.length; i++) items.push(arguments[i]);
  for (i = 0; i < del; i++) r.push(this[start + i]);
  tail = this.slice(start + del);
  this.length = start;
  for (i = 0; i < items.length; i++) this.push(items[i]);
  for (i = 0; i < tail.length; i++) this.push(tail[i]);
  return r;
};
__AP.concat = function () {
  var r = this.slice(), i, j, a;
  for (i = 0; i < arguments.length; i++) {
    a = arguments[i];
    if (__isArray(a)) { for (j = 0; j < a.length; j++) r.push(a[j]); }
    else r.push(a);
  }
  return r;
};
__AP.join = function (sep) {
  var s = '', i, v;
  if (sep === undefined) sep = ',';
  for (i = 0; i < this.length; i++) {
    if (i > 0) s += sep;
    v = this[i];
    if (v !== null && v !== undefined) s += String(v);
  }
  return s;
};
__AP.toString = function () { return this.join(','); };
__AP.indexOf = function (x, from) {
  var i = __clampIdx(from, this.length, 0);
  for (; i < this.length; i++) if (this[i] === x) return i;
  return -1;
};
__AP.lastIndexOf = function (x) {
  var i;
  for (i = this.length - 1; i >= 0; i--) if (this[i] === x) return i;
  return -1;
};
__AP.includes = function (x) {
  var i, v;
  for (i = 0; i < this.length; i++) { v = this[i]; if (v === x || (v !== v && x !== x)) return true; }
  return false;
};
__AP.reverse = function () {
  var i = 0, j = this.length - 1, t;
  while (i < j) { t = this[i]; this[i] = this[j]; this[j] = t; i++; j--; }
  return this;
};
__AP.forEach = function (f, t) { var i; for (i = 0; i < this.length; i++) f.call(t, this[i], i, this); };
__AP.map = function (f, t) { var r = [], i; for (i = 0; i < this.length; i++) r.push(f.call(t, this[i], i, this)); return r; };
__AP.filter = function (f, t) {
  var r = [], i;
  for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) r.push(this[i]);
  return r;
};
__AP.reduce = function (f, init) {
  var i = 0, acc;
  if (arguments.length < 2) {
    if (this.length === 0) throw new TypeError('Reduce of empty array with no initial value');
    acc = this[0]; i = 1;
  } else acc = init;
  for (; i < this.length; i++) acc = f(acc, this[i], i, this);
  return acc;
};
__AP.reduceRight = function (f, init) {
  var i = this.length - 1, acc;
  if (arguments.length < 2) {
    if (this.length === 0) throw new TypeError('Reduce of empty array with no initial value');
    acc = this[i]; i--;
  } else acc = init;
  for (; i >= 0; i--) acc = f(acc, this[i], i, this);
  return acc;
};
__AP.find = function (f, t) { var i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) return this[i]; return undefined; };
__AP.findIndex = function (f, t) { var i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) return i; return -1; };
__AP.findLast = function (f) { var i; for (i = this.length - 1; i >= 0; i--) if (f(this[i], i, this)) return this[i]; return undefined; };
__AP.some = function (f, t) { var i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) return true; return false; };
__AP.every = function (f, t) { var i; for (i = 0; i < this.length; i++) if (!f.call(t, this[i], i, this)) return false; return true; };
__AP.fill = function (v, a, b) {
  var n = this.length, i;
  a = __clampIdx(a, n, 0); b = __clampIdx(b, n, n);
  for (i = a; i < b; i++) this[i] = v;
  return this;
};
__AP.at = function (i) { if (i < 0) i += this.length; return this[i]; };
__AP.flat = function (d) {
  var r = [], i, v, j;
  if (d === undefined) d = 1;
  for (i = 0; i < this.length; i++) {
    v = this[i];
    if (__isArray(v) && d > 0) { v = v.flat(d - 1); for (j = 0; j < v.length; j++) r.push(v[j]); }
    else r.push(v);
  }
  return r;
};
__AP.flatMap = function (f) { return this.map(f).flat(1); };
__AP.keys = function () { var r = [], i; for (i = 0; i < this.length; i++) r.push(i); return r; };
__AP.entries = function () { var r = [], i; for (i = 0; i < this.length; i++) r.push([i, this[i]]); return r; };
function __defaultCmp(a, b) {
  var x = String(a), y = String(b);
  return x < y ? -1 : x > y ? 1 : 0;
}
function __msort(a, lo, hi, cmp, tmp) {
  if (hi - lo < 2) return;
  var mid = (lo + hi) >> 1, i, j, k;
  __msort(a, lo, mid, cmp, tmp);
  __msort(a, mid, hi, cmp, tmp);
  i = lo; j = mid; k = lo;
  while (i < mid && j < hi) {
    if (cmp(a[j], a[i]) < 0) tmp[k++] = a[j++]; else tmp[k++] = a[i++];
  }
  while (i < mid) tmp[k++] = a[i++];
  while (j < hi) tmp[k++] = a[j++];
  for (k = lo; k < hi; k++) a[k] = tmp[k];
}
__AP.sort = function (cmp) {
  var und = [], vals = [], i, tmp = [];
  for (i = 0; i < this.length; i++) { if (this[i] === undefined) und.push(undefined); else vals.push(this[i]); }
  if (cmp === undefined) cmp = __defaultCmp;
  tmp.length = vals.length;
  __msort(vals, 0, vals.length, cmp, tmp);
  for (i = 0; i < vals.length; i++) this[i] = vals[i];
  for (i = 0; i < und.length; i++) this[vals.length + i] = undefined;
  return this;
};

// ---- String ------------------------------------------------------------------------------
var __SP = String.prototype;
String.fromCharCode = function () {
  var s = '', i;
  for (i = 0; i < arguments.length; i++) s += __fromCharCode(arguments[i]);
  return s;
};
String.fromCodePoint = String.fromCharCode;
__SP.toString = function () { return this; };
__SP.valueOf = function () { return this; };
__SP.charAt = function (i) { i = Math.trunc(i) || 0; if (i < 0 || i >= this.length) return ''; return __slice(this, i, i + 1); };
__SP.charCodeAt = function (i) { i = Math.trunc(i) || 0; if (i < 0 || i >= this.length) return NaN; return __charCodeAt(this, i); };
__SP.codePointAt = __SP.charCodeAt;
__SP.at = function (i) { if (i < 0) i += this.length; return this.charAt(i); };
__SP.indexOf = function (s, from) {
  from = __clampIdx(from, this.length, 0);
  return __indexOf(this, String(s), from);
};
__SP.lastIndexOf = function (s) {
  s = String(s);
  var i;
  for (i = this.length - s.length; i >= 0; i--) if (__indexOf(this, s, i) === i) return i;
  return -1;
};
__SP.includes = function (s, from) { return this.indexOf(s, from) >= 0; };
__SP.startsWith = function (s, pos) {
  pos = pos || 0; s = String(s);
  return pos + s.length <= this.length && __slice(this, pos, pos + s.length) === s;
};
__SP.endsWith = function (s, end) {
  s = String(s);
  if (end === undefined || end > this.length) end = this.length;
  return end - s.length >= 0 && __slice(this, end - s.length, end) === s;
};
__SP.slice = function (a, b) {
  var n = this.length;
  a = __clampIdx(a, n, 0); b = __clampIdx(b, n, n);
  if (a >= b) return '';
  return __slice(this, a, b);
};
__SP.substring = function (a, b) {
  var n = this.length, t;
  a = Math.trunc(a) || 0; b = b === undefined ? n : (Math.trunc(b) || 0);
  if (a < 0) a = 0; if (b < 0) b = 0; if (a > n) a = n; if (b > n) b = n;
  if (a > b) { t = a; a = b; b = t; }
  return __slice(this, a, b);
};
__SP.substr = function (a, len) {
  var n = this.length;
  a = __clampIdx(a, n, 0);
  if (len === undefined || a + len > n) len = n - a;
  if (len <= 0) return '';
  return __slice(this, a, a + len);
};
__SP.toUpperCase = function () { return __upper(this); };
__SP.toLowerCase = function () { return __lower(this); };
__SP.toLocaleUpperCase = __SP.toUpperCase;
__SP.toLocaleLowerCase = __SP.toLowerCase;
function __isSpace(c) { return c === 32 || (c >= 9 && c <= 13) || c === 160; }
__SP.trim = function () {
  var a = 0, b = this.length;
  while (a < b && __isSpace(__charCodeAt(this, a))) a++;
  while (b > a && __isSpace(__charCodeAt(this, b - 1))) b--;
  return __slice(this, a, b);
};
__SP.trimStart = function () {
  var a = 0, b = this.length;
  while (a < b && __isSpace(__charCodeAt(this, a))) a++;
  return __slice(this, a, b);
};
__SP.trimEnd = function () {
  var b = this.length;
  while (b > 0 && __isSpace(__charCodeAt(this, b - 1))) b--;
  return __slice(this, 0, b);
};
__SP.concat = function () { var s = this, i; for (i = 0; i < arguments.length; i++) s += arguments[i]; return s; };
__SP.repeat = function (n) {
  var s = '', i;
  if (n < 0) throw new RangeError('Invalid count value: ' + n);
  for (i = 0; i < n; i++) s += this;
  return s;
};
__SP.padStart = function (n, p) {
  var s = String(this), fill = '';
  if (p === undefined) p = ' ';
  if (p === '') return s;
  while (fill.length + s.length < n) fill += p;
  return fill.slice(0, n - s.length) + s;
};
__SP.padEnd = function (n, p) {
  var s = String(this), fill = '';
  if (p === undefined) p = ' ';
  if (p === '') return s;
  while (fill.length + s.length < n) fill += p;
  return s + fill.slice(0, n - s.length);
};
__SP.split = function (sep, limit) {
  var r = [], i, j, n = this.length;
  if (limit === undefined) limit = 4294967295;
  if (sep === undefined) return [String(this)];
  sep = String(sep);
  if (sep === '') {
    for (i = 0; i < n && r.length < limit; i++) r.push(__slice(this, i, i + 1));
    return r;
  }
  i = 0;
  while (r.length < limit) {
    j = __indexOf(this, sep, i);
    if (j < 0) { r.push(__slice(this, i, n)); break; }
    r.push(__slice(this, i, j));
    i = j + sep.length;
  }
  return r;
};
function __expand(rep, m, idx, str) {
  if (typeof rep === 'function') return String(rep(m, idx, str));
  rep = String(rep);
  if (__indexOf(rep, '$', 0) < 0) return rep;
  var out = '', i, c;
  for (i = 0; i < rep.length; i++) {
    c = rep[i];
    if (c === '$' && i + 1 < rep.length) {
      if (rep[i + 1] === '&') { out += m; i++; continue; }
      if (rep[i + 1] === '$') { out += '$'; i++; continue; }
    }
    out += c;
  }
  return out;
}
__SP.replace = function (pat, rep) {
  if (typeof pat !== 'string') throw new TypeError('le espressioni regolari non sono supportate');
  var i = __indexOf(this, pat, 0);
  if (i < 0) return String(this);
  return __slice(this, 0, i) + __expand(rep, pat, i, this) + __slice(this, i + pat.length, this.length);
};
__SP.replaceAll = function (pat, rep) {
  if (typeof pat !== 'string') throw new TypeError('le espressioni regolari non sono supportate');
  var out = '', i = 0, j, n = this.length;
  if (pat === '') return String(this);
  while (true) {
    j = __indexOf(this, pat, i);
    if (j < 0) break;
    out += __slice(this, i, j) + __expand(rep, pat, j, this);
    i = j + pat.length;
  }
  return out + __slice(this, i, n);
};
__SP.localeCompare = function (o) { o = String(o); return this < o ? -1 : this > o ? 1 : 0; };
__SP.normalize = function () { return this; };

// ---- Number e Math -------------------------------------------------------------------------
Number.MAX_SAFE_INTEGER = 9007199254740991;
Number.MIN_SAFE_INTEGER = -9007199254740991;
Number.EPSILON = 2.220446049250313e-16;
Number.MAX_VALUE = 1.7976931348623157e308;
Number.MIN_VALUE = 5e-324;
Number.POSITIVE_INFINITY = Infinity;
Number.NEGATIVE_INFINITY = -Infinity;
Number.NaN = NaN;
Number.isNaN = function (v) { return typeof v === 'number' && v !== v; };
Number.isFinite = function (v) { return typeof v === 'number' && v === v && v !== Infinity && v !== -Infinity; };
Number.isInteger = function (v) { return Number.isFinite(v) && Math.trunc(v) === v; };
Number.isSafeInteger = function (v) { return Number.isInteger(v) && Math.abs(v) <= 9007199254740991; };
function isNaN(v) { v = Number(v); return v !== v; }
function isFinite(v) { v = Number(v); return v === v && v !== Infinity && v !== -Infinity; }
function parseInt(s, r) {
  s = String(s).trim();
  var neg = false, i = 0, v = 0, d, c, any = false;
  if (s[0] === '-') { neg = true; i = 1; } else if (s[0] === '+') i = 1;
  r = r | 0;
  if ((r === 0 || r === 16) && s[i] === '0' && (s[i + 1] === 'x' || s[i + 1] === 'X')) { i += 2; r = 16; }
  if (r === 0) r = 10;
  if (r < 2 || r > 36) return NaN;
  for (; i < s.length; i++) {
    c = s.charCodeAt(i);
    if (c >= 48 && c <= 57) d = c - 48;
    else if (c >= 97 && c <= 122) d = c - 87;
    else if (c >= 65 && c <= 90) d = c - 55;
    else break;
    if (d >= r) break;
    v = v * r + d; any = true;
  }
  if (!any) return NaN;
  return neg ? -v : v;
}
function parseFloat(s) {
  s = String(s).trim();
  var i = 0, n = s.length, c, any = false;
  if (s[i] === '-' || s[i] === '+') i++;
  if (s.slice(i, i + 8) === 'Infinity') return s[0] === '-' ? -Infinity : Infinity;
  while (i < n && (c = s.charCodeAt(i)) >= 48 && c <= 57) { i++; any = true; }
  if (s[i] === '.') { i++; while (i < n && (c = s.charCodeAt(i)) >= 48 && c <= 57) { i++; any = true; } }
  if (!any) return NaN;
  if (s[i] === 'e' || s[i] === 'E') {
    var j = i + 1;
    if (s[j] === '-' || s[j] === '+') j++;
    if (j < n && (c = s.charCodeAt(j)) >= 48 && c <= 57) {
      while (j < n && (c = s.charCodeAt(j)) >= 48 && c <= 57) j++;
      i = j;
    }
  }
  return Number(s.slice(0, i));
}
Number.parseInt = parseInt;
Number.parseFloat = parseFloat;
var __NP = Number.prototype;
__NP.valueOf = function () { return this; };
__NP.toString = function (r) {
  if (r === undefined || r === 10) return __str(this);
  var x = this, neg = x < 0, ip, fp, s = '', d, k;
  if (x !== x) return 'NaN';
  if (neg) x = -x;
  if (x === Infinity) return neg ? '-Infinity' : 'Infinity';
  ip = Math.floor(x); fp = x - ip;
  if (ip === 0) s = '0';
  while (ip > 0) { d = ip % r; s = '0123456789abcdefghijklmnopqrstuvwxyz'[d] + s; ip = Math.floor(ip / r); }
  if (fp > 0) {
    s += '.';
    for (k = 0; k < 20 && fp > 0; k++) { fp *= r; d = Math.floor(fp); s += '0123456789abcdefghijklmnopqrstuvwxyz'[d]; fp -= d; }
  }
  return neg ? '-' + s : s;
};
__NP.toFixed = function (d) {
  var x = this, neg, p, n, s;
  d = d || 0;
  if (x !== x) return 'NaN';
  if (Math.abs(x) >= 1e21) return __str(x);
  neg = x < 0;
  if (neg) x = -x;
  p = Math.pow(10, d);
  n = Math.floor(x * p + 0.5);
  s = __str(n);
  if (d > 0) {
    while (s.length <= d) s = '0' + s;
    s = s.slice(0, s.length - d) + '.' + s.slice(s.length - d);
  }
  return (neg && n !== 0) ? '-' + s : s;
};
__NP.toPrecision = function (p) { return __str(Number(this.toFixed(Math.max(0, p - 1 - Math.floor(Math.log10(Math.abs(this) || 1)))))); };
__NP.toLocaleString = function () { return __str(this); };
Boolean.prototype.toString = function () { return this ? 'true' : 'false'; };
Boolean.prototype.valueOf = function () { return this; };
Math.abs = function (x) { x = Number(x); return x < 0 ? -x : (x === 0 ? 0 : x); };
Math.max = function () {
  var m = -Infinity, i, v;
  for (i = 0; i < arguments.length; i++) { v = Number(arguments[i]); if (v !== v) return NaN; if (v > m) m = v; }
  return m;
};
Math.min = function () {
  var m = Infinity, i, v;
  for (i = 0; i < arguments.length; i++) { v = Number(arguments[i]); if (v !== v) return NaN; if (v < m) m = v; }
  return m;
};
Math.round = function (x) { x = Number(x); return Math.floor(x + 0.5); };
Math.sign = function (x) { x = Number(x); return x > 0 ? 1 : x < 0 ? -1 : x; };
Math.tan = function (x) { return Math.sin(x) / Math.cos(x); };
Math.atan = function (x) { return Math.atan2(x, 1); };
Math.asin = function (x) { return Math.atan2(x, Math.sqrt(1 - x * x)); };
Math.acos = function (x) { return Math.atan2(Math.sqrt(1 - x * x), x); };
Math.hypot = function () { var s = 0, i; for (i = 0; i < arguments.length; i++) s += arguments[i] * arguments[i]; return Math.sqrt(s); };
Math.cbrt = function (x) { return x < 0 ? -Math.pow(-x, 1 / 3) : Math.pow(x, 1 / 3); };
Math.LN2 = 0.6931471805599453;
Math.LN10 = 2.302585092994046;
Math.SQRT2 = 1.4142135623730951;
Math.LOG2E = 1.4426950408889634;
Math.LOG10E = 0.4342944819032518;

// ---- Date (UTC, essenziale) ------------------------------------------------------------------------
function Date(t) {
  if (!(this instanceof Date)) return new Date().toISOString();
  this._t = t === undefined ? __now() : Number(t);
}
Date.now = function () { return __now(); };
Date.prototype.getTime = function () { return this._t; };
Date.prototype.valueOf = function () { return this._t; };
Date.prototype.getTimezoneOffset = function () { return 0; };
function __civil(t) {
  var days = Math.floor(t / 86400000), z = days + 719468, era = Math.floor(z / 146097), doe = z - era * 146097;
  var yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
  var y = yoe + era * 400, doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
  var mp = Math.floor((5 * doy + 2) / 153), d = doy - Math.floor((153 * mp + 2) / 5) + 1;
  var m = mp < 10 ? mp + 3 : mp - 9;
  return [m <= 2 ? y + 1 : y, m, d];
}
Date.prototype.getFullYear = function () { return __civil(this._t)[0]; };
Date.prototype.getMonth = function () { return __civil(this._t)[1] - 1; };
Date.prototype.getDate = function () { return __civil(this._t)[2]; };
Date.prototype.getDay = function () { return ((Math.floor(this._t / 86400000) % 7) + 11) % 7; };
Date.prototype.getHours = function () { return Math.floor(this._t / 3600000) % 24; };
Date.prototype.getMinutes = function () { return Math.floor(this._t / 60000) % 60; };
Date.prototype.getSeconds = function () { return Math.floor(this._t / 1000) % 60; };
Date.prototype.getMilliseconds = function () { return this._t % 1000; };
Date.prototype.getUTCFullYear = Date.prototype.getFullYear;
Date.prototype.getUTCMonth = Date.prototype.getMonth;
Date.prototype.getUTCDate = Date.prototype.getDate;
Date.prototype.getUTCHours = Date.prototype.getHours;
Date.prototype.getUTCMinutes = Date.prototype.getMinutes;
Date.prototype.getUTCSeconds = Date.prototype.getSeconds;
function __p2(n) { return n < 10 ? '0' + n : String(n); }
Date.prototype.toISOString = function () {
  var c = __civil(this._t), ms = this._t % 1000;
  return c[0] + '-' + __p2(c[1]) + '-' + __p2(c[2]) + 'T' + __p2(this.getHours()) + ':' + __p2(this.getMinutes()) + ':' + __p2(this.getSeconds()) + '.' + (ms < 10 ? '00' + ms : ms < 100 ? '0' + ms : ms) + 'Z';
};
Date.prototype.toString = Date.prototype.toISOString;
Date.prototype.toJSON = Date.prototype.toISOString;

// ---- JSON -----------------------------------------------------------------------------------------------------
function __jsonQuote(s) {
  var out = '"', i, c, n = s.length;
  for (i = 0; i < n; i++) {
    c = s[i];
    if (c === '"') out += '\\"';
    else if (c === '\\') out += '\\\\';
    else if (c === '\n') out += '\\n';
    else if (c === '\r') out += '\\r';
    else if (c === '\t') out += '\\t';
    else if (__charCodeAt(s, i) < 32) out += '\\u00' + __p2(__charCodeAt(s, i));
    else out += c;
  }
  return out + '"';
}
function __jsonStr(v, ind, cur, key, holder) {
  var t = typeof v, parts = [], k, i, inner, r, pad;
  if (v !== null && (t === 'object' || t === 'function') && typeof v.toJSON === 'function') v = v.toJSON(key);
  t = typeof v;
  if (v === null) return 'null';
  if (t === 'string') return __jsonQuote(v);
  if (t === 'number') return (v === v && v !== Infinity && v !== -Infinity) ? String(v) : 'null';
  if (t === 'boolean') return v ? 'true' : 'false';
  if (t === 'undefined' || t === 'function') return undefined;
  inner = cur + ind;
  if (__isArray(v)) {
    for (i = 0; i < v.length; i++) { r = __jsonStr(v[i], ind, inner, String(i), v); parts.push(r === undefined ? 'null' : r); }
    if (parts.length === 0) return '[]';
    if (ind === '') return '[' + parts.join(',') + ']';
    return '[\n' + inner + parts.join(',\n' + inner) + '\n' + cur + ']';
  }
  k = __keys(v);
  for (i = 0; i < k.length; i++) {
    r = __jsonStr(v[k[i]], ind, inner, k[i], v);
    if (r !== undefined) parts.push(__jsonQuote(k[i]) + (ind === '' ? ':' : ': ') + r);
  }
  if (parts.length === 0) return '{}';
  if (ind === '') return '{' + parts.join(',') + '}';
  return '{\n' + inner + parts.join(',\n' + inner) + '\n' + cur + '}';
}
var JSON = {};
JSON.stringify = function (v, replacer, space) {
  var ind = '';
  if (typeof space === 'number') { while (ind.length < space && ind.length < 10) ind += ' '; }
  else if (typeof space === 'string') ind = space;
  return __jsonStr(v, ind, '', '', undefined);
};
var __jp, __jt;
function __jsErr() { throw new SyntaxError('JSON non valido alla posizione ' + __jp); }
function __jws() { var c; while (__jp < __jt.length) { c = __jt.charCodeAt(__jp); if (c === 32 || c === 10 || c === 13 || c === 9) __jp++; else break; } }
function __jval() {
  var c, r, k, s, start;
  __jws();
  c = __jt[__jp];
  if (c === '{') {
    r = {}; __jp++; __jws();
    if (__jt[__jp] === '}') { __jp++; return r; }
    while (true) {
      __jws();
      if (__jt[__jp] !== '"') __jsErr();
      k = __jstr(); __jws();
      if (__jt[__jp] !== ':') __jsErr();
      __jp++;
      r[k] = __jval(); __jws();
      if (__jt[__jp] === ',') { __jp++; continue; }
      if (__jt[__jp] === '}') { __jp++; return r; }
      __jsErr();
    }
  }
  if (c === '[') {
    r = []; __jp++; __jws();
    if (__jt[__jp] === ']') { __jp++; return r; }
    while (true) {
      r.push(__jval()); __jws();
      if (__jt[__jp] === ',') { __jp++; continue; }
      if (__jt[__jp] === ']') { __jp++; return r; }
      __jsErr();
    }
  }
  if (c === '"') return __jstr();
  if (__jt.slice(__jp, __jp + 4) === 'true') { __jp += 4; return true; }
  if (__jt.slice(__jp, __jp + 5) === 'false') { __jp += 5; return false; }
  if (__jt.slice(__jp, __jp + 4) === 'null') { __jp += 4; return null; }
  start = __jp;
  while (__jp < __jt.length && '+-0123456789.eE'.indexOf(__jt[__jp]) >= 0) __jp++;
  if (start === __jp) __jsErr();
  return Number(__jt.slice(start, __jp));
}
function __jstr() {
  var out = '', c, n;
  __jp++;
  while (__jp < __jt.length) {
    c = __jt[__jp];
    if (c === '"') { __jp++; return out; }
    if (c === '\\') {
      __jp++; c = __jt[__jp];
      if (c === 'n') out += '\n'; else if (c === 't') out += '\t'; else if (c === 'r') out += '\r';
      else if (c === 'b') out += '\b'; else if (c === 'f') out += '\f';
      else if (c === 'u') { n = parseInt(__jt.slice(__jp + 1, __jp + 5), 16); out += __fromCharCode(n); __jp += 4; }
      else out += c;
      __jp++;
    } else { out += c; __jp++; }
  }
  __jsErr();
}
JSON.parse = function (s) {
  var v;
  __jt = String(s); __jp = 0;
  v = __jval(); __jws();
  if (__jp < __jt.length) __jsErr();
  return v;
};

// ---- console e inspect --------------------------------------------------------------------------------------------
function __quote(s) {
  var q = "'";
  if (s.indexOf("'") >= 0) { if (s.indexOf('"') < 0) q = '"'; else if (s.indexOf('`') < 0) q = '`'; }
  return q + s.replaceAll('\n', '\\n') + q;
}
function __isIdent(k) {
  var i, c;
  if (k.length === 0) return false;
  for (i = 0; i < k.length; i++) {
    c = k.charCodeAt(i);
    if (!((c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c === 95 || c === 36 || (i > 0 && c >= 48 && c <= 57))) return false;
  }
  return true;
}
function __inspect(v, d, top) {
  var t = typeof v, c, n, parts, k, i, s, total, pre;
  if (t === 'string') return top ? v : __quote(v);
  if (t === 'number') return (v === 0 && 1 / v < 0) ? '-0' : String(v);
  if (v === null) return 'null';
  if (t !== 'object' && t !== 'function') return String(v);
  c = __classOf(v);
  if (c === 2 || c === 3) {
    n = __fname(v);
    s = n ? '[Function: ' + n + ']' : '[Function (anonymous)]';
    if (__keys(v).length === 0) return s;
  }
  if (c === 5) return v.name + (v.message ? ': ' + v.message : '') + '\n    at <anonymous>';
  if (c === 6) return v.toISOString();
  if (c === 4) return '[object Element]';
  if (d > 2) return c === 1 ? '[Array]' : '[Object]';
  parts = [];
  if (c === 1) {
    for (i = 0; i < v.length; i++) parts.push(__inspect(v[i], d + 1, false));
    k = __keys(v);
    for (i = v.length; i < k.length; i++) parts.push(k[i] + ': ' + __inspect(v[k[i]], d + 1, false));
    pre = '[';
    s = ']';
  } else {
    k = __keys(v);
    for (i = 0; i < k.length; i++) parts.push((__isIdent(k[i]) ? k[i] : __quote(k[i])) + ': ' + __inspect(v[k[i]], d + 1, false));
    pre = '{';
    s = '}';
    n = v.constructor;
    if (n && n !== Object && typeof n === 'function' && __fname(n)) pre = __fname(n) + ' {';
  }
  if (parts.length === 0) return pre + s;
  total = parts.length;
  for (i = 0; i < parts.length; i++) { total += parts[i].length; if (parts[i].indexOf('\n') >= 0) total += 1000; }
  if (total + pre.length <= 72) return pre + ' ' + parts.join(', ') + ' ' + s;
  n = '';
  for (i = 0; i <= d; i++) n += '  ';
  return pre + '\n' + n + parts.join(',\n' + n) + '\n' + n.slice(2) + s;
}
function __format() {
  var out = '', i, a, first = arguments[0], idx = 1;
  if (typeof first === 'string' && first.indexOf('%') >= 0) {
    var j, c, res = '';
    for (j = 0; j < first.length; j++) {
      c = first[j];
      if (c === '%' && j + 1 < first.length) {
        var f = first[j + 1];
        if (f === '%') { res += '%'; j++; continue; }
        if ((f === 's' || f === 'd' || f === 'i' || f === 'f' || f === 'o' || f === 'O' || f === 'j') && idx < arguments.length) {
          a = arguments[idx++];
          if (f === 's') res += typeof a === 'string' ? a : __inspect(a, 1, false);
          else if (f === 'd' || f === 'i') res += String(f === 'i' ? parseInt(a) : Number(a));
          else if (f === 'f') res += String(parseFloat(a));
          else res += __inspect(a, 0, false);
          j++; continue;
        }
      }
      res += c;
    }
    out = res;
    i = idx;
  } else {
    out = __inspect(first, 0, true);
    i = 1;
  }
  if (arguments.length === 0) return '';
  for (; i < arguments.length; i++) out += ' ' + __inspect(arguments[i], 0, true);
  return out;
}
var console = {
  log: function () { __print(__format.apply(undefined, arguments), 1); },
  info: function () { __print(__format.apply(undefined, arguments), 1); },
  debug: function () { __print(__format.apply(undefined, arguments), 1); },
  warn: function () { __print(__format.apply(undefined, arguments), 2); },
  error: function () { __print(__format.apply(undefined, arguments), 2); }
};
function alert(m) { __print('[alert] ' + m, 1); }

// ---- iteratori per array e stringhe, Map, Set ------------------------------------------------
function __arrIter(a, kind) {
  var i = 0;
  var it = {
    next: function () {
      if (i >= a.length) return { value: undefined, done: true };
      var k = i++;
      return { value: kind === 0 ? a[k] : kind === 1 ? k : [k, a[k]], done: false };
    }
  };
  it[Symbol.iterator] = function () { return this; };
  return it;
}
Array.prototype[Symbol.iterator] = function () { return __arrIter(this, 0); };
Array.prototype.values = function () { return __arrIter(this, 0); };
Array.prototype.keys = function () { return __arrIter(this, 1); };
Array.prototype.entries = function () { return __arrIter(this, 2); };
String.prototype[Symbol.iterator] = function () { return __arrIter(Array.from(String(this)), 0); };

function __mkey(k) {
  var t = typeof k;
  if (t === "object" || t === "function") return k === null ? "n" : "o" + __id(k);
  if (t === "number") return k !== k ? "nan" : "d" + k;
  return t.charAt(0) + k;
}
function __listIter(m, kind) {
  var i = 0;
  var it = {
    next: function () {
      while (i < m._k.length && m._d[i]) i++;
      if (i >= m._k.length) return { value: undefined, done: true };
      var k = i++;
      return { value: kind === 0 ? m._k[k] : kind === 1 ? m._v[k] : [m._k[k], m._v[k]], done: false };
    }
  };
  it[Symbol.iterator] = function () { return this; };
  return it;
}
class Map {
  constructor(init) {
    this._k = []; this._v = []; this._d = []; this._ix = {}; this._n = 0;
    if (init !== undefined && init !== null) for (var e of init) this.set(e[0], e[1]);
  }
  get size() { return this._n; }
  has(k) { return __mkey(k) in this._ix; }
  get(k) { var i = this._ix[__mkey(k)]; return i === undefined ? undefined : this._v[i]; }
  set(k, v) {
    var h = __mkey(k), i = this._ix[h];
    if (i === undefined) { this._ix[h] = this._k.length; this._k.push(k === 0 ? 0 : k); this._v.push(v); this._d.push(false); this._n++; }
    else this._v[i] = v;
    return this;
  }
  delete(k) {
    var h = __mkey(k), i = this._ix[h];
    if (i === undefined) return false;
    delete this._ix[h]; this._d[i] = true; this._k[i] = undefined; this._v[i] = undefined; this._n--;
    return true;
  }
  clear() { this._k = []; this._v = []; this._d = []; this._ix = {}; this._n = 0; }
  forEach(f, t) { for (var i = 0; i < this._k.length; i++) if (!this._d[i]) f.call(t, this._v[i], this._k[i], this); }
  keys() { return __listIter(this, 0); }
  values() { return __listIter(this, 1); }
  entries() { return __listIter(this, 2); }
  [Symbol.iterator]() { return __listIter(this, 2); }
}
class Set {
  constructor(init) {
    this._k = []; this._v = this._k; this._d = []; this._ix = {}; this._n = 0;
    if (init !== undefined && init !== null) for (var e of init) this.add(e);
  }
  get size() { return this._n; }
  has(k) { return __mkey(k) in this._ix; }
  add(k) {
    var h = __mkey(k);
    if (!(h in this._ix)) { this._ix[h] = this._k.length; this._k.push(k === 0 ? 0 : k); this._d.push(false); this._n++; }
    return this;
  }
  delete(k) {
    var h = __mkey(k), i = this._ix[h];
    if (i === undefined) return false;
    delete this._ix[h]; this._d[i] = true; this._k[i] = undefined; this._n--;
    return true;
  }
  clear() { this._k = []; this._v = this._k; this._d = []; this._ix = {}; this._n = 0; }
  forEach(f, t) { for (var i = 0; i < this._k.length; i++) if (!this._d[i]) f.call(t, this._k[i], this._k[i], this); }
  values() { return __listIter(this, 0); }
  keys() { return __listIter(this, 0); }
  entries() { var it = __listIter(this, 0), n = it.next; it.next = function () { var r = n(); if (!r.done) r.value = [r.value, r.value]; return r; }; return it; }
  [Symbol.iterator]() { return __listIter(this, 0); }
}
class WeakMap {
  constructor() { this._m = new Map(); }
  get(k) { return this._m.get(k); }
  set(k, v) { this._m.set(k, v); return this; }
  has(k) { return this._m.has(k); }
  delete(k) { return this._m.delete(k); }
}
class WeakSet {
  constructor() { this._s = new Set(); }
  add(k) { this._s.add(k); return this; }
  has(k) { return this._s.has(k); }
  delete(k) { return this._s.delete(k); }
}

// ---- Promise, micro-attivita', async/await ------------------------------------------------------
var __mq = [], __mqi = 0;
function __enqueue(f) { __mq.push(f); }
function __drain() {
  while (__mqi < __mq.length) {
    var f = __mq[__mqi++];
    try { f(); } catch (e) { console.error("Uncaught (in promise) " + (e && e.message !== undefined ? e.message : e)); }
  }
  __mq = []; __mqi = 0;
}
function queueMicrotask(f) { __enqueue(f); }
class Promise {
  constructor(executor) {
    if (typeof executor !== "function") throw new TypeError("Promise resolver is not a function");
    this._s = 0; this._v = undefined; this._h = []; this._handled = false;
    var self = this, done = false;
    function resolve(v) { if (done) return; done = true; __resolvePromise(self, v); }
    function reject(e) { if (done) return; done = true; __settle(self, 2, e); }
    try { executor(resolve, reject); } catch (e) { reject(e); }
  }
  then(onOk, onErr) {
    var self = this;
    return new Promise(function (resolve, reject) {
      function run(fn, v, isErr) {
        if (typeof fn !== "function") { if (isErr) reject(v); else resolve(v); return; }
        try { resolve(fn(v)); } catch (e) { reject(e); }
      }
      var h = function () { if (self._s === 1) run(onOk, self._v, false); else run(onErr, self._v, true); };
      self._handled = true;
      if (self._s === 0) self._h.push(h); else __enqueue(h);
    });
  }
  catch(onErr) { return this.then(undefined, onErr); }
  finally(f) {
    return this.then(function (v) { return Promise.resolve(f()).then(function () { return v; }); },
                     function (e) { return Promise.resolve(f()).then(function () { throw e; }); });
  }
  static resolve(v) { if (v instanceof Promise) return v; return new Promise(function (r) { r(v); }); }
  static reject(e) { return new Promise(function (_, r) { r(e); }); }
  static all(it) {
    var items = Array.from(it);
    return new Promise(function (resolve, reject) {
      var out = new Array(items.length), left = items.length, i;
      if (left === 0) { resolve(out); return; }
      items.forEach(function (p, i) {
        Promise.resolve(p).then(function (v) { out[i] = v; if (--left === 0) resolve(out); }, reject);
      });
    });
  }
  static allSettled(it) {
    return Promise.all(Array.from(it).map(function (p) {
      return Promise.resolve(p).then(function (v) { return { status: "fulfilled", value: v }; },
                                     function (e) { return { status: "rejected", reason: e }; });
    }));
  }
  static race(it) {
    return new Promise(function (resolve, reject) {
      Array.from(it).forEach(function (p) { Promise.resolve(p).then(resolve, reject); });
    });
  }
  static any(it) {
    var items = Array.from(it);
    return new Promise(function (resolve, reject) {
      var left = items.length, errs = [];
      if (left === 0) { reject(new Error("All promises were rejected")); return; }
      items.forEach(function (p, i) {
        Promise.resolve(p).then(resolve, function (e) { errs[i] = e; if (--left === 0) reject(new Error("All promises were rejected")); });
      });
    });
  }
}
function __settle(p, state, v) {
  if (p._s !== 0) return;
  p._s = state; p._v = v;
  var hs = p._h; p._h = [];
  for (var i = 0; i < hs.length; i++) __enqueue(hs[i]);
  if (state === 2 && hs.length === 0) {
    __enqueue(function () {
      if (!p._handled) console.error("Uncaught (in promise) " + (v && v.message !== undefined ? v.message : v));
    });
  }
}
function __resolvePromise(p, v) {
  if (v === p) { __settle(p, 2, new TypeError("Chaining cycle detected for promise")); return; }
  if (v !== null && (typeof v === "object" || typeof v === "function")) {
    var then;
    try { then = v.then; } catch (e) { __settle(p, 2, e); return; }
    if (typeof then === "function") {
      var used = false;
      __enqueue(function () {
        try {
          then.call(v, function (x) { if (!used) { used = true; __resolvePromise(p, x); } },
                       function (e) { if (!used) { used = true; __settle(p, 2, e); } });
        } catch (e) { if (!used) { used = true; __settle(p, 2, e); } }
      });
      return;
    }
  }
  __settle(p, 1, v);
}
function __asyncRun(g) {
  return new Promise(function (resolve, reject) {
    function step(method, arg) {
      var r;
      try { r = g[method](arg); } catch (e) { reject(e); return; }
      if (r.done) resolve(r.value);
      else Promise.resolve(r.value).then(function (v) { step("next", v); }, function (e) { step("throw", e); });
    }
    step("next", undefined);
  });
}
