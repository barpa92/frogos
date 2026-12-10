// ---- Symbol (un simbolo e' una stringa unica che comincia col byte 2) -------------------------
var __symn = 0;
function Symbol(d) { return "\x02" + (d === undefined ? "" : String(d)) + (d === undefined ? "\x04" : "\x03") + (++__symn); }
Symbol.iterator = "\x02Symbol.iterator\x03w";
Symbol.asyncIterator = "\x02Symbol.asyncIterator\x03w";
Symbol.hasInstance = "\x02Symbol.hasInstance\x03w";
Symbol.toPrimitive = "\x02Symbol.toPrimitive\x03w";
Symbol.toStringTag = "\x02Symbol.toStringTag\x03w";
Symbol.species = "\x02Symbol.species\x03w";
Symbol.match = "\x02Symbol.match\x03w"; Symbol.matchAll = "\x02Symbol.matchAll\x03w"; Symbol.replace = "\x02Symbol.replace\x03w"; Symbol.search = "\x02Symbol.search\x03w"; Symbol.split = "\x02Symbol.split\x03w"; Symbol.isConcatSpreadable = "\x02Symbol.isConcatSpreadable\x03w";
var __symreg = {};
Symbol.for = function (k) { return __symreg[k] || (__symreg[k] = Symbol(k)); };
Symbol.keyFor = function (s) { var k = __keys(__symreg), i; for (i = 0; i < k.length; i++) if (__symreg[k[i]] === s) return k[i]; return undefined; };
function __symDesc(s) { var i = __indexOf(s, "\x03", 0); if (i < 0) i = __indexOf(s, "\x04", 0); return i < 0 ? "" : __slice(s, 1, i); }

// Girino - prelude.js: la libreria standard in JavaScript, sopra le poche funzioni native.
// Strutture dati a byte (UTF-8): length di una stringa conta i byte.
function __def(o, name, f) { o[name] = f; }

// ---- Object -------------------------------------------------------------------------
// ordine delle chiavi come in JS: prima gli indici interi in ordine crescente, poi le altre come sono state inserite
var __keys0 = __keys;
__keys = function (o) {
  var k = __keys0(o), i, c, num = null, str;
  for (i = 0; i < k.length; i++) { c = k[i].charCodeAt(0); if (c >= 48 && c <= 57) { num = []; break; } }
  if (num === null || __isArray(o)) return k;
  str = [];
  for (i = 0; i < k.length; i++) {
    if (/^(0|[1-9][0-9]*)$/.test(k[i]) && k[i].length < 11 && +k[i] < 4294967295) num.push(k[i]); else str.push(k[i]);
  }
  num.sort(function (a, b) { return a - b; });
  return num.concat(str);
};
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
    if (typeof s === 'object' || typeof s === 'function') { k = __symkeys(s); for (j = 0; j < k.length; j++) t[k[j]] = s[k[j]]; }
  }
  return t;
};
Object.getOwnPropertySymbols = function (o) { return __symkeys(o); };
Object.create = function (p) { return __create(p); };
Object.getPrototypeOf = function (o) { return __getProto(o); };
Object.setPrototypeOf = function (o, p) { __setProto(o, p); return o; };
Object.freeze = function (o) { return o; };
Object.isFrozen = function (o) { return false; };
Object.getOwnPropertyNames = function (o) { return __allkeys(o); };
Object.fromEntries = function (a) { var o = {}, i; for (i = 0; i < a.length; i++) o[a[i][0]] = a[i][1]; return o; };
Object.defineProperty = function (o, k, d) {
  // get/set presenti ma undefined tolgono la funzione (il decoratore @computed di Polymer fa get = undefined)
  var hg = 'get' in d && (d.get !== undefined || __getacc(o, k) !== undefined), hs = 'set' in d && (d.set !== undefined || __getacc(o, k) !== undefined);
  if (hg) __defacc(o, k, d.get, 1);
  if (hs) __defacc(o, k, d.set, 2);
  if (!hg && !hs && ('value' in d || !__hasOwn(o, k))) {   // {writable:false} da solo non cancella il valore
    // un oggetto semplice: il valore sostituisce l'accessore senza chiamarne il setter (anche ereditato)
    if (typeof o === 'object' && o !== null && !Array.isArray(o) && !(typeof ArrayBuffer === "function" && ArrayBuffer.isView(o)) && !(typeof __EP === 'object' && __EP.isPrototypeOf(o)) && o !== globalThis
        || typeof o === 'function') __defacc(o, k, d.value, 0);
    else { var r = __getacc(o, k); if (r !== undefined && r.length === 2) delete o[k]; o[k] = d.value; }   // window, elementi, array
  }
  return o;
};
Object.getOwnPropertyDescriptor = function (o, k) {
  if (o === null || o === undefined) throw new TypeError("Cannot convert undefined or null to object");
  var r = __getacc(o, k);
  if (r !== undefined && r.length === 2) return { get: r[0], set: r[1], enumerable: true, configurable: true };
  if (r !== undefined) return { value: r[0], writable: true, enumerable: true, configurable: true };
  if (typeof o === "object" || typeof o === "function") {
    if (!__hasOwn(o, k)) return undefined;
  } else if (typeof o !== "string" || !(k === "length" || (k >= 0 && k < o.length))) return undefined;
  return { value: o[k], writable: typeof o !== "string", enumerable: k !== "length", configurable: typeof o !== "string" };
};
Object.getOwnPropertyDescriptors = function (o) {
  var r = {}, ks = __allkeys(o), i;
  for (i = 0; i < ks.length; i++) r[ks[i]] = Object.getOwnPropertyDescriptor(o, ks[i]);
  return r;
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
  var g = function () {
    var b = a.slice(), j;
    for (j = 0; j < arguments.length; j++) b.push(arguments[j]);
    // new su una funzione legata: si costruisce la funzione vera, il this legato non conta
    // (l'iniettore di YouTube fa new (Function.prototype.bind.apply(C, [null].concat(arg))))
    if (new.target !== undefined) return new.target === g ? new f(...b) : __newNT(f, b, new.target);
    return f.apply(t, b);
  };
  if (f.prototype !== undefined) Object.defineProperty(g, "prototype", { value: f.prototype, writable: true, configurable: false });   // instanceof
  Object.defineProperty(g, "name", { value: "bound " + (typeof f.name === "string" ? f.name : ""), configurable: true });
  Object.defineProperty(g, "length", { value: Math.max(0, (f.length | 0) - a.length), configurable: true });
  return g;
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
// lunghezza di un oggetto qualsiasi (anche "simile ad array", come gli oggetti jQuery)
function __len(o) { var n = Math.floor(Number(o.length)); return n > 0 ? Math.min(n, 4294967295) : 0; }
function __pushGeneric() {        // chiamate dai nativi push/pop quando this non e' un vero array
  var n = __len(this), i;
  for (i = 0; i < arguments.length; i++) this[n + i] = arguments[i];
  this.length = n + arguments.length;
  return n + arguments.length;
}
function __popGeneric() {
  var n = __len(this), v;
  if (n === 0) { this.length = 0; return undefined; }
  v = this[n - 1]; delete this[n - 1]; this.length = n - 1;
  return v;
}
__AP.shift = function () {
  var n = __len(this), v, i;
  if (n === 0) { this.length = 0; return undefined; }
  v = this[0];
  for (i = 1; i < n; i++) this[i - 1] = this[i];
  if (!__isArray(this)) delete this[n - 1];
  this.length = n - 1;
  return v;
};
__AP.unshift = function () {
  var n = arguments.length, i, len = __len(this);
  if (n === 0) { this.length = len; return len; }
  if (__isArray(this)) this.length = len + n;
  for (i = len - 1; i >= 0; i--) this[i + n] = this[i];
  for (i = 0; i < n; i++) this[i] = arguments[i];
  this.length = len + n;
  return len + n;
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
  var n = __len(this), r = [], i;
  a = __clampIdx(a, n, 0); b = __clampIdx(b, n, n);
  if (__holes(this)) { r.length = b > a ? b - a : 0; for (i = a; i < b; i++) if (i in this) r[i - a] = this[i]; return r; }
  for (i = a; i < b; i++) r.push(this[i]);
  return r;
};
__AP.splice = function (start, del) {
  // generico: anche su oggetti simili ad array
  var n = __len(this), r = [], i, items = [], tail, k;
  start = __clampIdx(start, n, 0);
  if (arguments.length === 0) del = 0;
  else if (arguments.length < 2) del = n - start;
  else { del = Math.trunc(Number(del)) || 0; if (del < 0) del = 0; if (del > n - start) del = n - start; }
  for (i = 2; i < arguments.length; i++) items.push(arguments[i]);
  for (i = 0; i < del; i++) r.push(this[start + i]);
  tail = __AP.slice.call(this, start + del);
  k = start;
  for (i = 0; i < items.length; i++) this[k++] = items[i];
  for (i = 0; i < tail.length; i++) this[k++] = tail[i];
  if (!__isArray(this)) for (i = k; i < n; i++) delete this[i];
  this.length = k;
  return r;
};
__AP.concat = function () {
  var r = this.slice(), i, j, a;
  for (i = 0; i < arguments.length; i++) {
    a = arguments[i];
    if (__isArray(a)) { if (__holes(a)) { var b = r.length; r.length = b + a.length; for (j = 0; j < a.length; j++) if (j in a) r[b + j] = a[j]; } else for (j = 0; j < a.length; j++) r.push(a[j]); }
    else r.push(a);
  }
  return r;
};
var __oldJoin = function (sep) {
  var s = '', i, v;
  if (sep === undefined) sep = ',';
  for (i = 0; i < this.length; i++) {
    if (i > 0) s += sep;
    v = this[i];
    if (v !== null && v !== undefined) s += String(v);
  }
  return s;
};
var __joining = [];      // array in corso di unione: un riferimento ciclico diventa '' (come i browser)
__AP.join = function (sep) {
  if (!__isArray(this)) return __oldJoin.call(this, sep);
  if (__joining.indexOf(this) >= 0) return '';
  __joining.push(this);
  try { return __join(this, sep === undefined ? ',' : String(sep)); } finally { __joining.pop(); }
};
__AP.toString = function () { return this.join(','); };
__AP.indexOf = function (x, from) {
  var i = __clampIdx(from, this.length, 0);
  var h = __holes(this);
  for (; i < this.length; i++) if (this[i] === x && (!h || i in this)) return i;
  return -1;
};
__AP.lastIndexOf = function (x) {
  var i;
  var h = __holes(this);
  for (i = this.length - 1; i >= 0; i--) if (this[i] === x && (!h || i in this)) return i;
  return -1;
};
__AP.includes = function (x) {
  var i, v;
  for (i = 0; i < this.length; i++) { v = this[i]; if (v === x || (v !== v && x !== x)) return true; }
  return false;
};
__AP.reverse = function () {
  var i = 0, j = __len(this) - 1, t;
  while (i < j) { t = this[i]; this[i] = this[j]; this[j] = t; i++; j--; }
  return this;
};
__AP.forEach = function (f, t) { var i, h = __holes(this); for (i = 0; i < this.length; i++) if (!h || i in this) f.call(t, this[i], i, this); };
__AP.map = function (f, t) {
  var r = [], i;
  if (__holes(this)) { r.length = this.length; for (i = 0; i < this.length; i++) if (i in this) r[i] = f.call(t, this[i], i, this); return r; }
  for (i = 0; i < this.length; i++) r.push(f.call(t, this[i], i, this));
  return r;
};
__AP.filter = function (f, t) {
  var r = [], i, h = __holes(this);
  for (i = 0; i < this.length; i++) if ((!h || i in this) && f.call(t, this[i], i, this)) r.push(this[i]);
  return r;
};
__AP.reduce = function (f, init) {
  var i = 0, acc, h = __holes(this);
  if (arguments.length < 2) {
    if (h) while (i < this.length && !(i in this)) i++;
    if (i >= this.length) throw new TypeError('Reduce of empty array with no initial value');
    acc = this[i]; i++;
  } else acc = init;
  for (; i < this.length; i++) if (!h || i in this) acc = f(acc, this[i], i, this);
  return acc;
};
__AP.reduceRight = function (f, init) {
  var i = this.length - 1, acc, h = __holes(this);
  if (arguments.length < 2) {
    if (h) while (i >= 0 && !(i in this)) i--;
    if (i < 0) throw new TypeError('Reduce of empty array with no initial value');
    acc = this[i]; i--;
  } else acc = init;
  for (; i >= 0; i--) if (!h || i in this) acc = f(acc, this[i], i, this);
  return acc;
};
__AP.find = function (f, t) { var i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) return this[i]; return undefined; };
__AP.findIndex = function (f, t) { var i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) return i; return -1; };
__AP.findLast = function (f) { var i; for (i = this.length - 1; i >= 0; i--) if (f(this[i], i, this)) return this[i]; return undefined; };
__AP.some = function (f, t) { var i, h = __holes(this); for (i = 0; i < this.length; i++) if ((!h || i in this) && f.call(t, this[i], i, this)) return true; return false; };
__AP.every = function (f, t) { var i, h = __holes(this); for (i = 0; i < this.length; i++) if ((!h || i in this) && !f.call(t, this[i], i, this)) return false; return true; };
__AP.fill = function (v, a, b) {
  var n = this.length, i;
  a = __clampIdx(a, n, 0); b = __clampIdx(b, n, n);
  for (i = a; i < b; i++) this[i] = v;
  return this;
};
__AP.at = function (i) { if (i < 0) i += this.length; return this[i]; };
__AP.flat = function (d) {
  var r = [], i, v, j, h = __holes(this);
  if (d === undefined) d = 1;
  for (i = 0; i < this.length; i++) {
    if (h && !(i in this)) continue;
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
__SP.codePointAt = function (i) { i = Math.trunc(i) || 0; if (i < 0 || i >= this.length) return undefined; return __codePointAt(this, i); };
__SP.at = function (i) { if (i < 0) i += this.length; return this.charAt(i); };
__SP.indexOf = function (s, from) {
  from = Math.min(Math.max(Math.trunc(from) || 0, 0), this.length);   // negativo: da 0, non dalla fine
  return __indexOf(this, String(s), from);
};
__SP.lastIndexOf = function (s, from) {
  // in avanti da un'occorrenza all'altra: lineare (prima: quadratico e senza fromIndex,
  // 110 s di calcolo su un modulo minificato di github)
  var str = String(this), f = Number(from), last = -1, p;
  s = String(s);
  f = from === undefined || f !== f ? str.length : Math.min(Math.max(Math.trunc(f), 0), str.length);
  if (s.length === 0) return f;
  var q = 0;
  while (q <= f) {
    p = __indexOf(str, s, q);
    if (p < 0 || p > f) break;
    if (p <= last) { q++; continue; }   // partenza a meta' di una coppia surrogata: si riprende dopo
    last = p; q = p + 1;
  }
  return last;
};
__SP.includes = function (s, from) { return this.indexOf(s, from) >= 0; };
__SP.startsWith = function (s, pos) {
  pos = Math.max(Math.trunc(pos) || 0, 0); s = String(s);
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
function __ucode(c, up) {
  if (c < 128) return up ? (c >= 97 && c <= 122 ? c - 32 : c) : (c >= 65 && c <= 90 ? c + 32 : c);
  if (up) {
    if ((c >= 0xE0 && c <= 0xFE && c !== 0xF7) || (c >= 0x3B1 && c <= 0x3C9 && c !== 0x3C2) || (c >= 0x430 && c <= 0x44F)) return c - 32;
    if (c >= 0x450 && c <= 0x45F) return c - 80;
    if (c === 0xFF) return 0x178;
    if (c >= 0x100 && c <= 0x17F && c !== 0x131 && c !== 0x138 && c !== 0x149 && c !== 0x17F) {
      if ((c >= 0x139 && c <= 0x148) || (c >= 0x179 && c <= 0x17E)) return (c & 1) ? c : c - 1;
      return (c & 1) ? c - 1 : c;
    }
    return c;
  }
  if ((c >= 0xC0 && c <= 0xDE && c !== 0xD7) || (c >= 0x391 && c <= 0x3A9) || (c >= 0x410 && c <= 0x42F)) return c + 32;
  if (c >= 0x400 && c <= 0x40F) return c + 80;
  if (c === 0x178) return 0xFF;
  if (c >= 0x100 && c <= 0x17F && c !== 0x130 && c !== 0x138 && c !== 0x149 && c !== 0x17F) {
    if ((c >= 0x139 && c <= 0x148) || (c >= 0x179 && c <= 0x17E)) return (c & 1) ? c + 1 : c;
    return (c & 1) ? c : c + 1;
  }
  return c;
}
function __recase(s, up) {
  var out = [], i, c;
  for (i = 0; i < s.length; i++) {
    c = s.charCodeAt(i);
    if (up && c === 223) out.push('SS'); else if (!up && c === 304) out.push('i\u0307'); else out.push(__fromCharCode(__ucode(c, up)));
  }
  return out.join('');
}
__SP.toUpperCase = function () { var s = String(this); return __isAscii(s) ? __upper(s) : __recase(s, true); };
__SP.toLowerCase = function () { var s = String(this); return __isAscii(s) ? __lower(s) : __recase(s, false); };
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
  var s = '', p = String(this);
  n = Math.trunc(Number(n)) || 0;
  if (n < 0 || n === Infinity) throw new RangeError('Invalid count value: ' + n);
  while (n > 0) { if (n & 1) s += p; n = Math.floor(n / 2); if (n) p += p; }   // per raddoppi: log2(n) concatenazioni
  return s;
};
__SP.padStart = function (n, p) {
  var s = String(this), fill = '';
  p = p === undefined ? ' ' : String(p);
  n = Math.trunc(Number(n)) || 0;
  if (p === '' || n <= s.length) return s;
  fill = p.repeat(Math.ceil((n - s.length) / p.length));
  return fill.slice(0, n - s.length) + s;
};
__SP.padEnd = function (n, p) {
  var s = String(this), fill = '';
  p = p === undefined ? ' ' : String(p);
  n = Math.trunc(Number(n)) || 0;
  if (p === '' || n <= s.length) return s;
  fill = p.repeat(Math.ceil((n - s.length) / p.length));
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
  var x = Number(this);
  r = r === undefined ? 10 : Math.trunc(Number(r));
  if (!(r >= 2 && r <= 36)) throw new RangeError("toString() radix must be between 2 and 36");
  if (r === 10) return __str(x);
  if (x !== x) return 'NaN';
  if (x === 0) return '0';
  var neg = x < 0, C = '0123456789abcdefghijklmnopqrstuvwxyz', ip, fp, fr = [], delta, e, d, s = '', rem;
  if (neg) x = -x;
  if (x === Infinity) return neg ? '-Infinity' : 'Infinity';
  ip = Math.floor(x); fp = x - ip;
  // come V8 (DoubleToRadixCString): cifre frazionarie finche' bastano a ritrovare il numero
  e = Math.floor(Math.log2(x));
  if (Math.pow(2, e) > x) e--; else if (Math.pow(2, e + 1) <= x) e++;
  delta = 0.5 * Math.pow(2, Math.max(e - 52, -1074));
  if (delta < 5e-324) delta = 5e-324;
  if (fp >= delta) {
    do {
      fp *= r; delta *= r;
      d = Math.floor(fp); fr.push(d); fp -= d;
      if (fp > 0.5 || (fp === 0.5 && (d & 1))) {
        if (fp + delta > 1) {
          while (true) {
            if (fr.length === 0) { ip += 1; break; }
            d = fr.pop();
            if (d + 1 < r) { fr.push(d + 1); break; }
          }
          break;
        }
      }
    } while (fp >= delta);
  }
  var zeros = '';
  while (ip / r >= 9007199254740992) { ip /= r; zeros += '0'; }
  do { rem = ip % r; s = C[rem | 0] + s; ip = (ip - rem) / r; } while (ip > 0);
  s += zeros;
  if (fr.length) { s += '.'; for (d = 0; d < fr.length; d++) s += C[fr[d]]; }
  return neg ? '-' + s : s;
};
// cifre decimali esatte di un double x > 0 finito: [D, P] con x = 0.D * 10^P ... cioe' D con la virgola dopo P cifre
function __exactDec(x) {
  var m = x, k = 0, L = [], i, n, q, s, D, P, z;
  while (m !== Math.floor(m)) { m *= 2; k--; }
  while (m > 9007199254740991) { m /= 2; k++; }
  s = __str(m);
  for (i = s.length; i > 0; i -= 7) L.push(Number(s.slice(i - 7 < 0 ? 0 : i - 7, i)));
  function mul(f) {
    var c = 0, j, t;
    for (j = 0; j < L.length; j++) { t = L[j] * f + c; c = Math.floor(t / 1e7); L[j] = t - c * 1e7; }
    while (c > 0) { L.push(c % 1e7); c = Math.floor(c / 1e7); }
  }
  if (k > 0) for (n = k; n > 0; n -= q) { q = n > 23 ? 23 : n; mul(Math.pow(2, q)); }
  else if (k < 0) for (n = -k; n > 0; n -= q) { q = n > 10 ? 10 : n; mul(Math.pow(5, q)); }
  D = String(L[L.length - 1]);
  for (i = L.length - 2; i >= 0; i--) { s = String(L[i]); D += "0000000".slice(s.length) + s; }
  P = D.length + (k < 0 ? k : 0);
  z = D.length; while (z > 1 && D.charCodeAt(z - 1) === 48) z--;
  return [D.slice(0, z), P];
}
// arrotonda D (virgola dopo P cifre) a n cifre iniziali, meta' verso l'alto (valore esatto: i pari merito sono veri)
// -> [cifre, P]; con il riporto le cifre sono n + 1 e P cresce di 1
function __rnd(D, P, n) {
  if (n < 0) return ["", P];
  if (D.length <= n) return [D + "0".repeat(n - D.length), P];
  var r = D.slice(0, n);
  if (D.charCodeAt(n) < 53) return [r, P];
  var a = r.split(""), i = n - 1;
  while (i >= 0 && a[i] === "9") { a[i] = "0"; i--; }
  if (i < 0) return ["1" + a.join(""), P + 1];
  a[i] = String.fromCharCode(a[i].charCodeAt(0) + 1);
  return [a.join(""), P];
}
function __shortDec(x) {            // le cifre della rappresentazione piu' corta (come String(x))
  var s = __str(x), m = s.indexOf("e"), ex = 0, dot, ip, D, P;
  if (m >= 0) { ex = Number(s.slice(m + 1)); s = s.slice(0, m); }
  dot = s.indexOf("."); ip = dot < 0 ? s : s.slice(0, dot);
  D = ip + (dot < 0 ? "" : s.slice(dot + 1)); P = ip.length + ex;
  while (D.length > 1 && D.charCodeAt(0) === 48) { D = D.slice(1); P--; }
  m = D.length; while (m > 1 && D.charCodeAt(m - 1) === 48) m--;
  return [D.slice(0, m), P];
}
__NP.toFixed = function (f) {
  var x = Number(this), sg = "", I, F, r, D, P;
  f = Math.trunc(Number(f)) || 0;
  if (f < 0 || f > 100) throw new RangeError("toFixed() digits argument must be between 0 and 100");
  if (x !== x) return "NaN";
  if (x >= 1e21 || x <= -1e21) return __str(x);
  if (x < 0) { sg = "-"; x = -x; }
  if (x === 0) r = [""];
  else { r = __exactDec(x); r = __rnd(r[0], r[1], r[1] + f); }
  D = r[0]; P = r[1];
  if (D === "") { I = "0"; F = "0".repeat(f); }
  else if (P <= 0) { I = "0"; F = "0".repeat(-P) + D; }
  else { I = D.slice(0, P); F = D.slice(P); }
  return sg + I + (f > 0 ? "." + F : "");
};
__NP.toExponential = function (f) {
  var x = Number(this), sg = "", fu = f === undefined, r, D, e;
  f = fu ? 0 : (Math.trunc(Number(f)) || 0);
  if (x !== x || x === Infinity || x === -Infinity) return __str(x);
  if (f < 0 || f > 100) throw new RangeError("toExponential() argument must be between 0 and 100");
  if (x < 0) { sg = "-"; x = -x; }
  if (x === 0) { D = "0".repeat(f + 1); e = 0; }
  else if (fu) { r = __shortDec(x); D = r[0]; e = r[1] - 1; }
  else { r = __exactDec(x); r = __rnd(r[0], r[1], f + 1); D = r[0].slice(0, f + 1); e = r[1] - 1; }
  return sg + D.charAt(0) + (D.length > 1 ? "." + D.slice(1) : "") + "e" + (e < 0 ? "-" : "+") + Math.abs(e);
};
__NP.toPrecision = function (p) {
  var x = Number(this), sg = "", r, D, e;
  if (p === undefined) return __str(x);
  p = Math.trunc(Number(p)) || 0;
  if (x !== x || x === Infinity || x === -Infinity) return __str(x);
  if (p < 1 || p > 100) throw new RangeError("toPrecision() argument must be between 1 and 100");
  if (x < 0) { sg = "-"; x = -x; }
  if (x === 0) { D = "0".repeat(p); e = 0; }
  else { r = __exactDec(x); r = __rnd(r[0], r[1], p); D = r[0].slice(0, p); e = r[1] - 1; }
  if (e < -6 || e >= p) return sg + D.charAt(0) + (p > 1 ? "." + D.slice(1) : "") + "e" + (e < 0 ? "-" : "+") + Math.abs(e);
  if (e >= 0) return sg + D.slice(0, e + 1) + (p > e + 1 ? "." + D.slice(e + 1) : "");
  return sg + "0." + "0".repeat(-(e + 1)) + D;
};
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
Math.round = function (x) { x = Number(x); if (x !== x || x === Infinity || x === -Infinity) return x; var r = Math.floor(x); if (x - r >= 0.5) r += 1; return (r === 0 && (x < 0 || 1 / x < 0)) ? -0 : r; };
Math.sign = function (x) { x = Number(x); return x > 0 ? 1 : x < 0 ? -1 : x; };
Object.is = function (a, b) { if (a === b) return a !== 0 || 1 / a === 1 / b; return a !== a && b !== b; };
Math.imul = function (a, b) {
  a = a | 0; b = b | 0;
  var ah = (a >>> 16) & 0xffff, al = a & 0xffff, bh = (b >>> 16) & 0xffff, bl = b & 0xffff;
  return ((al * bl) + (((ah * bl + al * bh) << 16) >>> 0)) | 0;
};
Math.clz32 = function (x) { x = x >>> 0; if (x === 0) return 32; var n = 0; while (x < 0x80000000) { x = x * 2; n++; } return n; };
Math.fround = function (x) {
  x = Number(x);
  if (x !== x || x === 0 || x === Infinity || x === -Infinity) return x;
  var s = x < 0 ? -1 : 1, e, q, m, r, d;
  x = Math.abs(x);
  e = Math.floor(Math.log2(x));
  if (Math.pow(2, e) > x) e--; else if (Math.pow(2, e + 1) <= x) e++;
  if (e < -126) e = -126;
  q = Math.pow(2, e - 23); m = x / q; r = Math.floor(m); d = m - r;
  if (d > 0.5 || (d === 0.5 && r % 2 === 1)) r++;
  r = r * q;
  return s * (r > 3.4028234663852886e38 ? Infinity : r);
};
Math.expm1 = function (x) { x = Number(x); return Math.abs(x) < 1e-5 ? x + x * x / 2 + x * x * x / 6 : Math.exp(x) - 1; };
Math.log1p = function (x) { x = Number(x); return Math.abs(x) < 1e-5 ? x - x * x / 2 + x * x * x / 3 : Math.log(1 + x); };
Math.sinh = function (x) { x = Number(x); return x === 0 ? x : (Math.exp(x) - Math.exp(-x)) / 2; };
Math.cosh = function (x) { x = Number(x); return (Math.exp(x) + Math.exp(-x)) / 2; };
Math.tanh = function (x) { x = Number(x); if (x > 20) return 1; if (x < -20) return -1; if (x === 0) return x; var a = Math.exp(2 * x); return (a - 1) / (a + 1); };
Math.asinh = function (x) { x = Number(x); if (x === 0 || x !== x || x === Infinity || x === -Infinity) return x; var a = Math.abs(x); return (x < 0 ? -1 : 1) * Math.log(a + Math.sqrt(a * a + 1)); };
Math.acosh = function (x) { x = Number(x); return Math.log(x + Math.sqrt(x * x - 1)); };
Math.atanh = function (x) { x = Number(x); return x === 0 ? x : 0.5 * Math.log((1 + x) / (1 - x)); };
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

// ---- Date (ora locale = UTC: FrogOS non ha fusi orari) -----------------------------------------------
function Date(a, b, c, d, e, f, g) {
  if (!(this instanceof Date)) return new Date().toString();
  var n = arguments.length;
  if (n === 0) this._t = __now();
  else if (n === 1) {
    if (a instanceof Date) this._t = a._t;
    else { a = typeof a === "object" && a !== null ? a.valueOf() : a; this._t = typeof a === "string" ? Date.parse(a) : __tclip(Number(a)); }
  } else this._t = Date.UTC.apply(null, arguments);
}
function __tclip(t) { return isFinite(t) && Math.abs(t) <= 8.64e15 ? (t < 0 ? Math.ceil(t) : Math.floor(t)) + 0 : NaN; }
function __dfc(y, m, d) {        // giorni dal 1970-01-01 (m da 1 a 12)
  y -= m <= 2 ? 1 : 0;
  var era = Math.floor(y / 400), yoe = y - era * 400, doy = Math.floor((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1;
  return era * 146097 + yoe * 365 + Math.floor(yoe / 4) - Math.floor(yoe / 100) + doy - 719468;
}
Date.UTC = function (y, m, d, h, mi, s, ms) {
  y = Number(y);
  return __mkt(y >= 0 && y <= 99 && Math.trunc(y) === y ? y + 1900 : y, m, d, h, mi, s, ms);
};
function __mkt(y, m, d, h, mi, s, ms) {     // come Date.UTC, ma l'anno e' quello (0-99 compresi)
  var a = [y, m === undefined ? 0 : m, d === undefined ? 1 : d, h || 0, mi || 0, s || 0, ms || 0].map(Number), k;
  for (k = 0; k < 7; k++) if (!isFinite(a[k])) return NaN;
  for (k = 0; k < 7; k++) a[k] = Math.trunc(a[k]);
  a[0] += Math.floor(a[1] / 12); a[1] = ((a[1] % 12) + 12) % 12;
  return __tclip((__dfc(a[0], a[1] + 1, 1) + a[2] - 1) * 86400000 + a[3] * 3600000 + a[4] * 60000 + a[5] * 1000 + a[6]);
};
Date.now = function () { return __now(); };
var __MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"],
    __DAY = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
Date.parse = function (s) {
  var m, t, k, mon, z;
  s = String(s).trim();
  m = /^([+-]\d{6}|\d{4})(?:-(\d\d)(?:-(\d\d))?)?(?:[T ](\d\d):(\d\d)(?::(\d\d)(?:[.,](\d{1,9}))?)?)?\s*(Z|[+-]\d\d:?\d\d)?$/i.exec(s);
  if (m) {
    t = __mkt(+m[1], m[2] ? m[2] - 1 : 0, m[3] ? +m[3] : 1, +(m[4] || 0), +(m[5] || 0), +(m[6] || 0), m[7] ? +(m[7] + "00").slice(0, 3) : 0);
    if (m[8] && m[8].toUpperCase() !== "Z") { z = m[8].replace(":", ""); t -= (z[0] === "-" ? -1 : 1) * (+z.slice(1, 3) * 60 + +z.slice(3, 5)) * 60000; }
    if (m[2] && (+m[2] < 1 || +m[2] > 12) || m[3] && (+m[3] < 1 || +m[3] > 31) || +(m[4] || 0) > 24 || +(m[5] || 0) > 59) return NaN;
    return t;
  }
  // "Fri, 13 Nov 2026 15:04:05 GMT", "13 Nov 2026", "Nov 13, 2026 10:00", "2026/11/13 10:00:00 +0100"
  m = /^(?:[a-z]+,?\s+)?(?:(\d{1,2})\s+([a-z]{3})[a-z]*\.?|([a-z]{3})[a-z]*\.?\s+(\d{1,2}),?)\s+(\d{4})(?:\s+(\d{1,2}):(\d\d)(?::(\d\d))?)?\s*(?:(?:GMT|UTC|Z)?\s*([+-]\d\d:?\d\d)?)?(?:\s*\(.*\))?$/i.exec(s);
  if (m) {
    mon = m[2] || m[3]; k = __MON.indexOf(mon.charAt(0).toUpperCase() + mon.slice(1, 3).toLowerCase());
    if (k < 0) return NaN;
    t = Date.UTC(+m[5], k, +(m[1] || m[4]), +(m[6] || 0), +(m[7] || 0), +(m[8] || 0));
    if (m[9]) { z = m[9].replace(":", ""); t -= (z[0] === "-" ? -1 : 1) * (+z.slice(1, 3) * 60 + +z.slice(3, 5)) * 60000; }
    return t;
  }
  m = /^(\d{4})\/(\d{1,2})\/(\d{1,2})(?:\s+(\d{1,2}):(\d\d)(?::(\d\d))?)?$/.exec(s);
  if (m) return Date.UTC(+m[1], m[2] - 1, +m[3], +(m[4] || 0), +(m[5] || 0), +(m[6] || 0));
  return NaN;
};
function __civil(t) {
  var days = Math.floor(t / 86400000), z = days + 719468, era = Math.floor(z / 146097), doe = z - era * 146097;
  var yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
  var y = yoe + era * 400, doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
  var mp = Math.floor((5 * doy + 2) / 153), d = doy - Math.floor((153 * mp + 2) / 5) + 1;
  var m = mp < 10 ? mp + 3 : mp - 9;
  return [m <= 2 ? y + 1 : y, m, d];
}
(function (P) {
  function tod(t) { return t - Math.floor(t / 86400000) * 86400000; }      // millisecondi nel giorno
  function g(f) { return function () { return isNaN(this._t) ? NaN : f(this._t); }; }
  var get = {
    FullYear: function (t) { return __civil(t)[0]; }, Month: function (t) { return __civil(t)[1] - 1; },
    Date: function (t) { return __civil(t)[2]; }, Day: function (t) { return ((Math.floor(t / 86400000) % 7) + 11) % 7; },
    Hours: function (t) { return Math.floor(tod(t) / 3600000); }, Minutes: function (t) { return Math.floor(tod(t) / 60000) % 60; },
    Seconds: function (t) { return Math.floor(tod(t) / 1000) % 60; }, Milliseconds: function (t) { return tod(t) % 1000; }
  }, k;
  for (k in get) { P["get" + k] = g(get[k]); P["getUTC" + k] = P["get" + k]; }
  P.getTime = P.valueOf = function () { return this._t; };
  P.getYear = function () { return this.getFullYear() - 1900; };
  P.getTimezoneOffset = function () { return isNaN(this._t) ? NaN : 0; };
  // setter: si scompone, si cambia il pezzo, si ricompone
  function parts(t) { var c = __civil(t); return [c[0], c[1] - 1, c[2], get.Hours(t), get.Minutes(t), get.Seconds(t), get.Milliseconds(t)]; }
  function setter(first, max) {
    return function () {
      var a = isNaN(this._t) ? (first === 0 ? [NaN, 0, 1, 0, 0, 0, 0] : null) : parts(this._t), i;
      if (a === null) return NaN;
      if (first === 0 && isNaN(a[0])) a[0] = 1970;
      for (i = 0; i < max && i < arguments.length; i++) a[first + i] = Number(arguments[i]);
      if (arguments.length === 0) a[first] = NaN;
      return this._t = __mkt(a[0], a[1], a[2], a[3], a[4], a[5], a[6]);
    };
  }
  var sets = { FullYear: [0, 3], Month: [1, 2], Date: [2, 1], Hours: [3, 4], Minutes: [4, 3], Seconds: [5, 2], Milliseconds: [6, 1] };
  for (k in sets) { P["set" + k] = setter(sets[k][0], sets[k][1]); P["setUTC" + k] = P["set" + k]; }
  P.setTime = function (t) { return this._t = __tclip(Number(t)); };
  P.setYear = function (y) { y = Number(y); return this.setFullYear(y >= 0 && y <= 99 ? 1900 + y : y); };
  function hms(t) { return __p2(get.Hours(t)) + ":" + __p2(get.Minutes(t)) + ":" + __p2(get.Seconds(t)); }
  function ymd(t) { var c = __civil(t), y = c[0]; return (y < 0 ? "-" + ("00000" + -y).slice(-6) : y > 9999 ? "+" + ("00000" + y).slice(-6) : ("000" + y).slice(-4)); }
  P.toISOString = function () {
    if (isNaN(this._t)) throw new RangeError("Invalid time value");
    var c = __civil(this._t), ms = get.Milliseconds(this._t);
    return ymd(this._t) + "-" + __p2(c[1]) + "-" + __p2(c[2]) + "T" + hms(this._t) + "." + ("00" + ms).slice(-3) + "Z";
  };
  P.toJSON = function () { return isNaN(this._t) ? null : this.toISOString(); };
  function y4(t) { var y = __civil(t)[0]; return y < 0 ? "-" + ("00000" + -y).slice(-6) : ("000" + y).slice(-4); }
  P.toDateString = function () { if (isNaN(this._t)) return "Invalid Date"; var c = __civil(this._t); return __DAY[get.Day(this._t)] + " " + __MON[c[1] - 1] + " " + __p2(c[2]) + " " + y4(this._t); };
  P.toTimeString = function () { return isNaN(this._t) ? "Invalid Date" : hms(this._t) + " GMT+0000 (Coordinated Universal Time)"; };
  P.toString = function () { return isNaN(this._t) ? "Invalid Date" : this.toDateString() + " " + this.toTimeString(); };
  P.toUTCString = P.toGMTString = function () {
    if (isNaN(this._t)) return "Invalid Date";
    var c = __civil(this._t);
    return __DAY[get.Day(this._t)] + ", " + __p2(c[2]) + " " + __MON[c[1] - 1] + " " + y4(this._t) + " " + hms(this._t) + " GMT";
  };
})(Date.prototype);
Object.defineProperty(Date.prototype, Symbol.toPrimitive, { configurable: true, value: function (h) { if (h !== "number" && h !== "string" && h !== "default") throw new TypeError("Invalid hint: " + h); return h === "number" ? this._t : this.toString(); } });
function __p2(n) { return n < 10 ? '0' + n : String(n); }

// ---- JSON -----------------------------------------------------------------------------------------------------
var JSON = {};
JSON.stringify = function (value, replacer, space) {
  // cicli -> TypeError (prima: stack esaurito), replacer funzione o elenco di chiavi (prima ignorato)
  var ind = '', stack = [], rep = typeof replacer === 'function' ? replacer : null, allow = null, i, x;
  if (__isArray(replacer)) {
    allow = [];
    for (i = 0; i < replacer.length; i++) {
      x = replacer[i];
      if (typeof x === 'number' || typeof x === 'string' || x instanceof String || x instanceof Number) { x = String(x); if (allow.indexOf(x) < 0) allow.push(x); }
    }
  }
  if (space instanceof Number) space = Number(space); else if (space instanceof String) space = String(space);
  if (typeof space === 'number') ind = ' '.repeat(Math.max(0, Math.min(10, Math.trunc(space) || 0)));
  else if (typeof space === 'string') ind = space.slice(0, 10);
  function str(key, holder, cur) {
    var v = holder[key], t, parts = [], k, i, inner, r;
    if (v !== null && (typeof v === 'object' || typeof v === 'function') && typeof v.toJSON === 'function') v = v.toJSON(key);
    if (rep) v = rep.call(holder, key, v);
    if (v instanceof Number) v = Number(v); else if (v instanceof String) v = String(v); else if (v instanceof Boolean) v = v.valueOf();
    t = typeof v;
    if (v === null) return 'null';
    if (t === 'string') return __jsonQuote(v);
    if (t === 'number') return (v === v && v !== Infinity && v !== -Infinity) ? String(v) : 'null';
    if (t === 'boolean') return v ? 'true' : 'false';
    if (t !== 'object') return undefined;
    if (stack.indexOf(v) >= 0) throw new TypeError('Converting circular structure to JSON');
    stack.push(v);
    inner = cur + ind;
    if (__isArray(v)) {
      for (i = 0; i < v.length; i++) { r = str(String(i), v, inner); parts.push(r === undefined ? 'null' : r); }
      stack.pop();
      if (parts.length === 0) return '[]';
      if (ind === '') return '[' + parts.join(',') + ']';
      return '[\n' + inner + parts.join(',\n' + inner) + '\n' + cur + ']';
    }
    k = allow || __keys(v);
    for (i = 0; i < k.length; i++) {
      r = str(k[i], v, inner);
      if (r !== undefined) parts.push(__jsonQuote(k[i]) + (ind === '' ? ':' : ': ') + r);
    }
    stack.pop();
    if (parts.length === 0) return '{}';
    if (ind === '') return '{' + parts.join(',') + '}';
    return '{\n' + inner + parts.join(',\n' + inner) + '\n' + cur + '}';
  }
  return str('', { '': value }, '');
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
function __jwalk(holder, key, rev) {
  var val = holder[key], k, i, nv;
  if (typeof val === 'object' && val !== null) {
    k = Object.keys(val);
    for (i = 0; i < k.length; i++) { nv = __jwalk(val, k[i], rev); if (nv === undefined) delete val[k[i]]; else val[k[i]] = nv; }
  }
  return rev.call(holder, key, val);
}
JSON.parse = function (s, reviver) {
  var v = __jsonParse(s);
  if (v === undefined) throw new SyntaxError('JSON non valido');
  if (typeof reviver === 'function') return __jwalk({ '': v }, '', reviver);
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
  if (t === 'bigint') return String(v) + 'n';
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
    var hl = __holes(v), ne = 0, nh = 0;
    for (i = 0; i < v.length; i++) {
      if (hl && !(i in v)) { nh++; continue; }
      if (nh) { parts.push('<' + nh + ' empty item' + (nh > 1 ? 's' : '') + '>'); nh = 0; }
      parts.push(__inspect(v[i], d + 1, false)); ne++;
    }
    if (nh) parts.push('<' + nh + ' empty item' + (nh > 1 ? 's' : '') + '>');
    k = __keys(v);
    for (i = ne; i < k.length; i++) parts.push(k[i] + ': ' + __inspect(v[k[i]], d + 1, false));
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
    function reject(e) { if (done) return; done = true; if (typeof __traceHere === 'function' && __traceOn()) __traceHere('rifiuto: ' + (e && e.message !== undefined ? e.message : e)); __settle(self, 2, e); }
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

// async function*: il generatore produce { "\x01agy": v } per yield e il valore nudo per await
var __AGP = Object.create(Object.prototype);
__AGP[Symbol.asyncIterator] = function () { return this; };
__AGP.next = function (a) { return this.__r("next", a); };
__AGP.throw = function (a) { return this.__r("throw", a); };
__AGP.return = function (a) { return this.__r("return", a); };
__AGP[Symbol.toStringTag] = "AsyncGenerator";
function __asyncGenRun(g) {
  var q = [], busy = false, done = false, it = Object.create(__AGP);
  function isY(v) { return v !== null && typeof v === "object" && __hasOwn(v, "\x01agy"); }
  function finish(req, ok, v) { busy = false; q.shift(); if (ok) req.res(v); else req.rej(v); pump(); }
  function pump() {
    if (busy || !q.length) return;
    var req = q[0];
    if (done) {
      if (req.m === "throw") finish(req, false, req.a);
      else if (req.m === "return") { busy = true; Promise.resolve(req.a).then(function (v) { finish(req, true, { value: v, done: true }); }, function (e) { finish(req, false, e); }); }
      else finish(req, true, { value: undefined, done: true });
      return;
    }
    busy = true;
    (function step(m, a) {
      var r;
      try { r = g[m](a); } catch (e) { done = true; finish(req, false, e); return; }
      if (r.done) { done = true; Promise.resolve(r.value).then(function (v) { finish(req, true, { value: v, done: true }); }, function (e) { finish(req, false, e); }); return; }
      var v = r.value;
      if (isY(v)) Promise.resolve(v["\x01agy"]).then(function (x) { finish(req, true, { value: x, done: false }); }, function (e) { step("throw", e); });
      else Promise.resolve(v).then(function (x) { step("next", x); }, function (e) { step("throw", e); });
    })(req.m, req.a);
  }
  Object.defineProperty(it, "__r", { value: function (m, a) { return new Promise(function (res, rej) { q.push({ m: m, a: a, res: res, rej: rej }); pump(); }); } });
  return it;
}

// ---- RegExp: motore a backtracking (continuazioni), compilato in funzioni --------------------------
var __rxLastS = null, __rxLastA = [];
// \p{...}: proprieta' Unicode per intervalli (approssimate: le scritture e le categorie principali)
var __UP = (function () {
  function R(a) { return function (c) { for (var i = 0; i < a.length; i += 2) { if (c < a[i]) return false; if (c <= a[i + 1]) return true; } return false; }; }
  var Lu = function (c) { return (c >= 65 && c <= 90) || (c >= 0xC0 && c <= 0xDE && c !== 0xD7) || (c >= 0x100 && c <= 0x17F && c % 2 === 0 && c !== 0x138) || (c >= 0x391 && c <= 0x3A9) || (c >= 0x400 && c <= 0x42F) || (c >= 0x460 && c <= 0x4FF && c % 2 === 0) || (c >= 0x1E00 && c <= 0x1EFF && c % 2 === 0) || (c >= 0x1F08 && c <= 0x1F0F) || (c >= 0x1F18 && c <= 0x1F1D) || (c >= 0x1F28 && c <= 0x1F2F) || (c >= 0x1F38 && c <= 0x1F3F) || (c >= 0x1F48 && c <= 0x1F4D) || (c >= 0x1F68 && c <= 0x1F6F) || (c >= 0xFF21 && c <= 0xFF3A); };
  var Ll = function (c) { return (c >= 97 && c <= 122) || c === 0xB5 || (c >= 0xDF && c <= 0xFF && c !== 0xF7) || (c >= 0x100 && c <= 0x17F && (c % 2 === 1 || c === 0x138)) || (c >= 0x3AC && c <= 0x3CE) || (c >= 0x430 && c <= 0x45F) || (c >= 0x460 && c <= 0x4FF && c % 2 === 1) || (c >= 0x1E00 && c <= 0x1EFF && c % 2 === 1) || (c >= 0x1F00 && c <= 0x1F07) || (c >= 0x1F10 && c <= 0x1F15) || (c >= 0x1F20 && c <= 0x1F27) || (c >= 0x1F30 && c <= 0x1F37) || (c >= 0x1F40 && c <= 0x1F45) || (c >= 0x1F50 && c <= 0x1F57) || (c >= 0x1F60 && c <= 0x1F67) || (c >= 0x1F70 && c <= 0x1F7D) || (c >= 0x1FB0 && c <= 0x1FB7) || (c >= 0x1FC2 && c <= 0x1FC7) || (c >= 0x1FD0 && c <= 0x1FD7) || (c >= 0x1FE0 && c <= 0x1FE7) || (c >= 0x1FF2 && c <= 0x1FF7) || (c >= 0xFF41 && c <= 0xFF5A); };
  var L = R([65, 90, 97, 122, 0xAA, 0xAA, 0xB5, 0xB5, 0xBA, 0xBA, 0xC0, 0xD6, 0xD8, 0xF6, 0xF8, 0x2C1, 0x2C6, 0x2D1, 0x370, 0x374, 0x376, 0x37D, 0x386, 0x386, 0x388, 0x3FF,
    0x400, 0x481, 0x48A, 0x52F, 0x531, 0x587, 0x5D0, 0x5EA, 0x620, 0x64A, 0x671, 0x6D3, 0x904, 0x939, 0x93D, 0x93D, 0x950, 0x950, 0x958, 0x961, 0x980, 0xDFF, 0xE01, 0xE30,
    0x10A0, 0x10FF, 0x1100, 0x11FF, 0x1E00, 0x1FFF, 0x2C00, 0x2DFF, 0x3041, 0x3096, 0x30A1, 0x30FA, 0x3105, 0x312F, 0x3400, 0x4DBF, 0x4E00, 0x9FFF, 0xA000, 0xA48C,
    0xAC00, 0xD7A3, 0xF900, 0xFAFF, 0xFF21, 0xFF3A, 0xFF41, 0xFF5A, 0xFF66, 0xFFDC, 0x20000, 0x3134F]);
  var Nd = R([48, 57, 0x660, 0x669, 0x6F0, 0x6F9, 0x966, 0x96F, 0x9E6, 0x9EF, 0xE50, 0xE59, 0xFF10, 0xFF19, 0x1D7CE, 0x1D7FF]);
  var N = function (c) { return Nd(c) || c === 0xB2 || c === 0xB3 || c === 0xB9 || (c >= 0xBC && c <= 0xBE) || (c >= 0x2150 && c <= 0x2189) || (c >= 0x2460 && c <= 0x249B) || (c >= 0x3021 && c <= 0x3029); };
  var P = R([33, 35, 37, 42, 44, 47, 58, 59, 63, 64, 91, 93, 95, 95, 123, 123, 125, 125, 0xA1, 0xA1, 0xA7, 0xA7, 0xAB, 0xAB, 0xB6, 0xB7, 0xBB, 0xBB, 0xBF, 0xBF,
    0x37E, 0x37E, 0x387, 0x387, 0x55A, 0x55F, 0x589, 0x58A, 0x5BE, 0x5BE, 0x60C, 0x60D, 0x61B, 0x61F, 0x964, 0x965, 0x2010, 0x2027, 0x2030, 0x2043, 0x2045, 0x2051, 0x2053, 0x205E,
    0x2308, 0x230B, 0x2329, 0x232A, 0x3001, 0x3003, 0x3008, 0x3011, 0x3014, 0x301F, 0xFF01, 0xFF03, 0xFF05, 0xFF0A, 0xFF0C, 0xFF0F, 0xFF1A, 0xFF1B, 0xFF1F, 0xFF20]);
  var S = R([36, 36, 43, 43, 60, 62, 94, 94, 96, 96, 124, 124, 126, 126, 0xA2, 0xA6, 0xA8, 0xA9, 0xAC, 0xAC, 0xAE, 0xB1, 0xB4, 0xB4, 0xB8, 0xB8, 0xD7, 0xD7, 0xF7, 0xF7,
    0x2C2, 0x2C5, 0x20A0, 0x20C0, 0x2100, 0x2101, 0x2103, 0x2106, 0x2108, 0x2109, 0x2114, 0x2114, 0x2116, 0x2118, 0x2190, 0x2307, 0x230C, 0x2328, 0x232B, 0x2426,
    0x2500, 0x2767, 0x2794, 0x27C4, 0x27C7, 0x27E5, 0x27F0, 0x2982, 0x2B00, 0x2BFF, 0x3004, 0x3004, 0x3012, 0x3013, 0x3020, 0x3020, 0x1F000, 0x1FAFF]);
  var Z = function (c) { return c === 32 || c === 0xA0 || c === 0x1680 || (c >= 0x2000 && c <= 0x200A) || c === 0x2028 || c === 0x2029 || c === 0x202F || c === 0x205F || c === 0x3000; };
  var WS = function (c) { return Z(c) || (c >= 9 && c <= 13) || c === 0x85; };
  var EP = R([0xA9, 0xA9, 0xAE, 0xAE, 0x203C, 0x203C, 0x2049, 0x2049, 0x2122, 0x2122, 0x2139, 0x2139, 0x2194, 0x21AA, 0x231A, 0x23FF, 0x24C2, 0x24C2, 0x25AA, 0x25FE,
    0x2600, 0x27BF, 0x2934, 0x2935, 0x2B05, 0x2B55, 0x3030, 0x3030, 0x303D, 0x303D, 0x3297, 0x3297, 0x3299, 0x3299, 0x1F000, 0x1FAFF]);
  var sc = {
    Latin: R([65, 90, 97, 122, 0xAA, 0xAA, 0xBA, 0xBA, 0xC0, 0xD6, 0xD8, 0xF6, 0xF8, 0x24F, 0x1E00, 0x1EFF, 0x2C60, 0x2C7F, 0xA720, 0xA7FF, 0xFF21, 0xFF3A, 0xFF41, 0xFF5A]),
    Greek: R([0x370, 0x373, 0x375, 0x377, 0x37A, 0x37D, 0x37F, 0x37F, 0x384, 0x384, 0x386, 0x386, 0x388, 0x3E1, 0x3F0, 0x3FF, 0x1F00, 0x1FFE]),
    Cyrillic: R([0x400, 0x52F, 0x1C80, 0x1C88, 0x2DE0, 0x2DFF, 0xA640, 0xA69F]),
    Armenian: R([0x531, 0x58A]), Hebrew: R([0x591, 0x5F4, 0xFB1D, 0xFB4F]), Arabic: R([0x600, 0x604, 0x606, 0x6FF, 0x750, 0x77F, 0x8A0, 0x8FF, 0xFB50, 0xFDFF, 0xFE70, 0xFEFC]),
    Devanagari: R([0x900, 0x97F]), Thai: R([0xE01, 0xE5B]), Georgian: R([0x10A0, 0x10FF]), Hangul: R([0x1100, 0x11FF, 0x3131, 0x318E, 0xAC00, 0xD7A3]),
    Hiragana: R([0x3041, 0x309F]), Katakana: R([0x30A0, 0x30FF, 0x31F0, 0x31FF, 0xFF66, 0xFF9D]),
    Han: R([0x2E80, 0x2FDF, 0x3005, 0x3005, 0x3007, 0x3007, 0x3021, 0x3029, 0x3038, 0x303B, 0x3400, 0x4DBF, 0x4E00, 0x9FFF, 0xF900, 0xFAFF, 0x20000, 0x3134F])
  };
  var t = { L: L, Letter: L, Lu: Lu, Uppercase_Letter: Lu, Ll: Ll, Lowercase_Letter: Ll, Lt: function () { return false; }, Lm: R([0x2B0, 0x2C1, 0x2C6, 0x2D1, 0x3005, 0x3005]),
    Lo: function (c) { return L(c) && !Lu(c) && !Ll(c); }, N: N, Number: N, Nd: Nd, Decimal_Number: Nd, digit: Nd, Nl: R([0x2160, 0x2188, 0x3007, 0x3007, 0x3021, 0x3029]), No: function (c) { return N(c) && !Nd(c); },
    P: P, Punctuation: P, Pc: R([95, 95, 0x203F, 0x2040]), Pd: R([45, 45, 0x2010, 0x2015]), Ps: R([40, 40, 91, 91, 123, 123]), Pe: R([41, 41, 93, 93, 125, 125]),
    S: S, Symbol: S, Sm: R([43, 43, 60, 62, 124, 124, 126, 126, 0xAC, 0xAC, 0xB1, 0xB1, 0xD7, 0xD7, 0xF7, 0xF7, 0x2190, 0x21FF, 0x2200, 0x22FF]),
    Sc: R([36, 36, 0xA2, 0xA5, 0x20A0, 0x20C0]), Sk: R([94, 94, 96, 96, 0xA8, 0xA8, 0xAF, 0xAF, 0xB4, 0xB4, 0xB8, 0xB8]), So: function (c) { return S(c) && !t.Sm(c) && !t.Sc(c) && !t.Sk(c); },
    Z: Z, Separator: Z, Zs: function (c) { return Z(c) && c !== 0x2028 && c !== 0x2029; }, Zl: function (c) { return c === 0x2028; }, Zp: function (c) { return c === 0x2029; },
    C: function (c) { return c < 32 || (c >= 0x7F && c < 0xA0) || (c >= 0xD800 && c <= 0xDFFF); }, Cc: function (c) { return c < 32 || (c >= 0x7F && c < 0xA0); },
    M: R([0x300, 0x36F, 0x483, 0x489, 0x591, 0x5BD, 0x610, 0x61A, 0x64B, 0x65F, 0x900, 0x903, 0x93A, 0x94F, 0x1AB0, 0x1AFF, 0x1DC0, 0x1DFF, 0x20D0, 0x20FF, 0xFE00, 0xFE0F, 0xFE20, 0xFE2F]),
    Alphabetic: L, Alpha: L, Uppercase: Lu, Lowercase: Ll, White_Space: WS, space: WS, ASCII: function (c) { return c < 128; }, Any: function () { return true; },
    Emoji: function (c) { return EP(c) || (c >= 48 && c <= 57) || c === 35 || c === 42; }, Extended_Pictographic: EP,
    Emoji_Presentation: R([0x231A, 0x231B, 0x23E9, 0x23EC, 0x23F0, 0x23F0, 0x23F3, 0x23F3, 0x25FD, 0x25FE, 0x2614, 0x2615, 0x2648, 0x2653, 0x267F, 0x267F, 0x2693, 0x2693, 0x26A1, 0x26A1, 0x26AA, 0x26AB, 0x26BD, 0x26BE, 0x26C4, 0x26C5, 0x26CE, 0x26CE, 0x26D4, 0x26D4, 0x26EA, 0x26EA, 0x26F2, 0x26F5, 0x26FA, 0x26FA, 0x26FD, 0x26FD, 0x2705, 0x2705, 0x270A, 0x270B, 0x2728, 0x2728, 0x274C, 0x274C, 0x2753, 0x2755, 0x2757, 0x2757, 0x2795, 0x2797, 0x27B0, 0x27B0, 0x27BF, 0x27BF, 0x2B1B, 0x2B1C, 0x2B50, 0x2B50, 0x2B55, 0x2B55, 0x1F004, 0x1F004, 0x1F300, 0x1FAFF]),
    Emoji_Modifier: R([0x1F3FB, 0x1F3FF]), Regional_Indicator: R([0x1F1E6, 0x1F1FF]) };
  return function (name) {
    var i = name.indexOf("="), k = i < 0 ? name : name.slice(0, i), v = i < 0 ? null : name.slice(i + 1);
    if (v !== null) { if (k === "Script" || k === "sc" || k === "Script_Extensions" || k === "scx") return sc[v] || null; if (k === "General_Category" || k === "gc") return t[v] || null; return null; }
    return t[k] || sc[k] || null;
  };
})();
function __rxCompile(src, flags) {
  var S = "", A = [], N = 0, C = [], pos = 0, plen = src.length, ng = 0, names = [];
  var uni = flags.indexOf("u") >= 0 || flags.indexOf("v") >= 0, vmode = flags.indexOf("v") >= 0, depth = 0, seenFirst = false, topFirst = null;
  var ic = flags.indexOf("i") >= 0, ml = flags.indexOf("m") >= 0, da = flags.indexOf("s") >= 0;
  var total = 0, q;
  for (q = 0; q < plen; q++) {              // quanti gruppi di cattura ci sono (serve per \1)
    var ch = src.charCodeAt(q);
    if (ch === 92) { q++; continue; }
    if (ch === 91) { while (q < plen && src.charCodeAt(q) !== 93) { if (src.charCodeAt(q) === 92) q++; q++; } continue; }
    if (ch === 40) {
      if (src.charCodeAt(q + 1) !== 63) total++;
      else if (src.charCodeAt(q + 2) === 60 && src.charCodeAt(q + 3) !== 61 && src.charCodeAt(q + 3) !== 33) total++;
    }
  }
  function fail(m) { throw new SyntaxError("Invalid regular expression: /" + src + "/: " + m); }
  function clen(c) { return 1; }
  function fold(c) { return (c >= 65 && c <= 90) || (c >= 192 && c <= 222 && c !== 215) ? c + 32 : c; }
  function isWord(c) { return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || c === 95 || (c >= 97 && c <= 122); }
  function isDigit(c) { return c >= 48 && c <= 57; }
  function isSpace(c) {
    return c === 32 || (c >= 9 && c <= 13) || c === 160 || c === 5760 || (c >= 8192 && c <= 8202) || c === 8232 || c === 8233 || c === 8239 || c === 8287 || c === 12288 || c === 65279;
  }
  function isLT(c) { return c === 10 || c === 13 || c === 8232 || c === 8233; }
  function more() { return pos < plen; }
  function peek() { return src.charCodeAt(pos); }
  function eat(c) { if (pos < plen && src.charCodeAt(pos) === c) { pos++; return true; } return false; }
  function hexv(c) { return c >= 48 && c <= 57 ? c - 48 : c >= 97 && c <= 102 ? c - 87 : c >= 65 && c <= 70 ? c - 55 : -1; }

  // atomo a un carattere: { s: function (i) -> indice dopo, oppure -1 }
  function one(pred) {
    if (uni) return { s: function (i) {
      if (i >= N) return -1; var c = A[i];
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < N) { var d = A[i + 1]; if (d >= 0xDC00 && d <= 0xDFFF) return pred(((c - 0xD800) << 10) + (d - 0xDC00) + 0x10000) ? i + 2 : -1; }
      return pred(c) ? i + 1 : -1; }, u: true };
    return { s: function (i) { if (i >= N) return -1; return pred(A[i]) ? i + 1 : -1; } };
  }
  function srcCp() {              // un carattere del modello (con u: anche una coppia di surrogati)
    var c = src.charCodeAt(pos++);
    if (uni && c >= 0xD800 && c <= 0xDBFF) { var d = src.charCodeAt(pos); if (d >= 0xDC00 && d <= 0xDFFF) { pos++; return ((c - 0xD800) << 10) + (d - 0xDC00) + 0x10000; } }
    return c;
  }
  function lit(c) {
    var f = ic ? fold(c) : c;
    return one(ic ? function (x) { return fold(x) === f; } : function (x) { return x === c; });
  }
  function classEsc(c) {          // \d \D \w \W \s \S (\p{..} \P{..} con u/v) -> predicato, oppure null
    if (uni && (c === 112 || c === 80) && src.charCodeAt(pos + 1) === 123) {
      var e = src.indexOf("}", pos), pr = __UP(src.slice(pos + 2, e));
      if (!pr) fail("Invalid property name");
      pos = e;                    // il chiamante fa pos++
      return c === 80 ? function (x) { return !pr(x); } : pr;
    }
    switch (c) {
      case 100: return isDigit;
      case 68: return function (x) { return !isDigit(x); };
      case 119: return isWord;
      case 87: return function (x) { return !isWord(x); };
      case 115: return isSpace;
      case 83: return function (x) { return !isSpace(x); };
    }
    return null;
  }
  function escChar() {            // dopo il backslash: un carattere letterale (codice) oppure -1
    var c = src.charCodeAt(pos++);
    switch (c) {
      case 110: return 10; case 114: return 13; case 116: return 9; case 118: return 11; case 102: return 12;
      case 48: return 0;
      case 120: { var a = hexv(src.charCodeAt(pos)), b = hexv(src.charCodeAt(pos + 1)); if (a < 0 || b < 0) return 120; pos += 2; return a * 16 + b; }
      case 117: {
        if (src.charCodeAt(pos) === 123) {
          var e = src.indexOf("}", pos), v = parseInt(src.slice(pos + 1, e), 16); pos = e + 1; return v;
        }
        var h = 0, k;
        for (k = 0; k < 4; k++) { var d = hexv(src.charCodeAt(pos + k)); if (d < 0) return 117; h = h * 16 + d; }
        pos += 4; return h;
      }
      case 99: { var l = src.charCodeAt(pos); pos++; return l % 32; }
    }
    return c;
  }
  function parseSet() {           // dopo '['
    var neg = eat(94), ranges = [], subs = [], ops = [];
    while (true) {
      if (!more()) fail("Unterminated character class");
      var c = src.charCodeAt(pos);
      if (c === 93) { pos++; break; }
      if (vmode && (c === 45 || c === 38) && src.charCodeAt(pos + 1) === c) {   // v: A--B, A&&B
        pos += 2;
        var rhs;
        if (eat(91)) rhs = parseSet().pr;
        else if (eat(92)) { var e3 = src.charCodeAt(pos), c3 = classEsc(e3); if (c3) { pos++; rhs = c3; } else { var l3 = escChar(); rhs = function (x) { return x === l3; }; } }
        else { var l4 = srcCp(); rhs = function (x) { return x === l4; }; }
        ops.push(c, rhs); continue;
      }
      if (vmode && c === 91) { pos++; subs.push(parseSet().pr); continue; }   // v: classi annidate
      var lo;
      if (c !== 92) { lo = srcCp(); c = -1; } else pos++;
      if (c === 92) {
        var e = src.charCodeAt(pos), ce = classEsc(e);
        if (ce) { pos++; subs.push(ce); continue; }
        if (e === 98) { pos++; lo = 8; } else lo = escChar();
      }
      if (src.charCodeAt(pos) === 45 && pos + 1 < plen && src.charCodeAt(pos + 1) !== 93 && !(vmode && src.charCodeAt(pos + 1) === 45)) {
        var save = pos; pos++;
        var h = src.charCodeAt(pos), hi;
        if (h === 92) pos++;
        if (h === 92) {
          var e2 = src.charCodeAt(pos);
          if (classEsc(e2)) { pos = save; ranges.push(lo, lo); continue; }
          hi = escChar();
        } else hi = srcCp();
        if (hi < lo) fail("Range out of order in character class");
        ranges.push(lo, hi);
      } else ranges.push(lo, lo);
    }
    var nr = ranges.length, ns = subs.length;
    function inSet(c) {
      var j;
      for (j = 0; j < nr; j += 2) if (c >= ranges[j] && c <= ranges[j + 1]) return true;
      for (j = 0; j < ns; j++) if (subs[j](c)) return true;
      return false;
    }
    var test0 = ic ? function (c) { return inSet(c) || inSet(fold(c)) || (c >= 97 && c <= 122 && inSet(c - 32)) || (c >= 224 && c <= 254 && inSet(c - 32)); } : inSet, test = test0;
    if (ops.length) test = function (c) { var r = test0(c), j; for (j = 0; j < ops.length; j += 2) r = ops[j] === 45 ? r && !ops[j + 1](c) : r && ops[j + 1](c); return r; };
    var pr = neg ? function (c) { return !test(c); } : test, at = one(pr);
    at.pr = pr; return at;
  }
  function anyAtom() { return one(da ? function () { return true; } : function (c) { return !isLT(c); }); }

  function asM(a) {               // atomo -> matcher (i, k)
    if (a.m) return a.m;
    var st = a.s;
    return function (i, k) { var j = st(i); return j >= 0 && k(j); };
  }
  function seq(ms) {
    if (ms.length === 0) return function (i, k) { return k(i); };
    if (ms.length === 1) return ms[0];
    var a = ms[0], b = seq(ms.slice(1));
    return function (i, k) { return a(i, function (j) { return b(j, k); }); };
  }
  function alt(ms) {
    if (ms.length === 1) return ms[0];
    return function (i, k) { var j; for (j = 0; j < ms.length; j++) if (ms[j](i, k)) return true; return false; };
  }
  function quant(a, min, max, greedy, g0) {
    if (a.s) {                    // un solo carattere: ciclo senza ricorsione
      var st = a.s;
      if (greedy && !a.u) return function (i, k) {
        var j = i, n = 0;
        while (n < max && st(j) >= 0) { j++; n++; }
        while (n >= min) { if (k(i + n)) return true; n--; if (++steps > 1000000) tooSlow(); }
        return false;
      };
      if (greedy) return function (i, k) {
        var ps = [i], j = i, n = 0, nx;
        while (n < max && (nx = st(j)) >= 0) { j = nx; n++; ps.push(j); }
        while (n >= min) { if (k(ps[n])) return true; n--; if (++steps > 1000000) tooSlow(); }
        return false;
      };
      return function (i, k) {
        var j = i, n = 0, nx;
        while (n < min) { nx = st(j); if (nx < 0) return false; j = nx; n++; }
        while (true) {
          if (k(j)) return true;
          if (n >= max) return false;
          nx = st(j); if (nx < 0) return false;
          j = nx; n++;
        }
      };
    }
    var m = a.m, gs = g0 + 1, ge = ng;
    if (ge >= gs) {                 // i gruppi dentro il ciclo ripartono vuoti a ogni giro
      var inner0 = m;
      m = function (i, k) {
        var sv = C.slice(2 * gs, 2 * ge + 2), t;
        for (t = 2 * gs; t < 2 * ge + 2; t++) C[t] = undefined;
        if (inner0(i, k)) return true;
        for (t = 0; t < sv.length; t++) C[2 * gs + t] = sv[t];
        return false;
      };
    }
    return function (i, k) {
      function loop(n, i0) {
        if (++steps > 1000000) tooSlow();
        if (greedy) {
          if (n < max && m(i0, function (j) { return (j === i0 && n >= min) ? false : loop(n + 1, j); })) return true;
          return n >= min ? k(i0) : false;
        }
        if (n >= min && k(i0)) return true;
        return n < max ? m(i0, function (j) { return (j === i0 && n >= min) ? false : loop(n + 1, j); }) : false;
      }
      return loop(0, i);
    };
  }
  function parseDisj() {
    var alts = [parseSeq()];
    while (eat(124)) { if (depth === 0) topFirst = null, seenFirst = true; alts.push(parseSeq()); }
    return alt(alts);
  }
  function parseSeq() {
    var ms = [];
    while (more()) {
      var c = peek();
      if (c === 124 || c === 41) break;
      ms.push(parseTerm());
    }
    return seq(ms);
  }
  function parseCount() {         // {n}, {n,}, {n,m}: restituisce [min, max] o null (non e' una quantita')
    var e = src.indexOf("}", pos);
    if (e < 0) return null;
    var body = src.slice(pos + 1, e), c = body.indexOf(",");
    var a = c < 0 ? body : body.slice(0, c), b = c < 0 ? body : body.slice(c + 1);
    if (a === "" || !/^[0-9]+$/.test(a) || (c >= 0 && b !== "" && !/^[0-9]+$/.test(b))) return null;
    pos = e + 1;
    return [parseInt(a, 10), c < 0 ? parseInt(a, 10) : b === "" ? Infinity : parseInt(b, 10)];
  }
  function parseTerm() {
    var c = peek(), atom, g0 = ng;
    if (c === 94) { pos++; return function (i, k) { return (i === 0 || (ml && isLT(A[i - 1]))) && k(i); }; }
    if (c === 36) { pos++; return function (i, k) { return (i === N || (ml && isLT(A[i]))) && k(i); }; }
    if (c === 40) {
      pos++; depth++;
      var r40 = parseGroup(g0); depth--;
      return r40 === true ? finishQuant(atomG, g0) : r40;
    }
    return parseTerm2(c, g0);
  }
  var atomG;
  function parseGroup(g0) {
    var atom;
    {
      if (eat(63)) {
        var t = src.charCodeAt(pos);
        if (t === 58) { pos++; atom = { m: parseDisj() }; if (!eat(41)) fail("Unterminated group"); }
        else if (t === 61 || t === 33) {
          pos++;
          var inner = parseDisj(), neg = t === 33;
          if (!eat(41)) fail("Unterminated group");
          atom = { m: function (i, k) {
            var saved = C.slice(), ok = inner(i, function () { return true; });
            if (neg) { C = saved; return ok ? false : k(i); }
            if (!ok) { C = saved; return false; }
            if (k(i)) return true;
            C = saved; return false;
          } };
          depth--; var rq = finishQuant(atom, g0, true); depth++; return rq;
        } else if (t === 60 && (src.charCodeAt(pos + 1) === 61 || src.charCodeAt(pos + 1) === 33)) {
          var nb = src.charCodeAt(pos + 1) === 33; pos += 2;
          var inb = parseDisj();
          if (!eat(41)) fail("Unterminated group");
          return function (i, k) {
            var saved = C.slice(), found = false, j;
            for (j = i; j >= 0 && !found; j--) found = inb(j, function (e) { return e === i; });
            if (nb) { C = saved; return found ? false : k(i); }
            if (!found) { C = saved; return false; }
            if (k(i)) return true;
            C = saved; return false;
          };
        } else if (t === 60) {
          var e = src.indexOf(">", pos), name = src.slice(pos + 1, e);
          pos = e + 1;
          var gi = ++ng; names.push({ name: name, idx: gi });
          atom = { m: group(gi, parseDisj()) };
          if (!eat(41)) fail("Unterminated group");
        } else fail("Invalid group");
      } else {
        var gi2 = ++ng;
        atom = { m: group(gi2, parseDisj()) };
        if (!eat(41)) fail("Unterminated group");
      }
      atomG = atom; return true;
    }
  }
  function parseTerm2(c, g0) {
    var atom;
    if (c === 46) { pos++; return finishQuant(anyAtom(), g0); }
    if (c === 91) { pos++; return finishQuant(parseSet(), g0); }
    if (c === 92) {
      pos++;
      var e1 = src.charCodeAt(pos);
      if (e1 === 98) { pos++; return function (i, k) { var a = i > 0 && isWord(A[i - 1]), b = i < N && isWord(A[i]); return a !== b && k(i); }; }
      if (e1 === 66) { pos++; return function (i, k) { var a = i > 0 && isWord(A[i - 1]), b = i < N && isWord(A[i]); return a === b && k(i); }; }
      var ce = classEsc(e1);
      if (ce) { pos++; return finishQuant(one(ce), g0); }
      if (e1 >= 49 && e1 <= 57) {
        var st = pos, num = 0;
        while (pos < plen && src.charCodeAt(pos) >= 48 && src.charCodeAt(pos) <= 57) { num = num * 10 + src.charCodeAt(pos) - 48; pos++; }
        if (num <= total) return finishQuant({ m: backref(num) }, g0);
        pos = st;
      }
      if (e1 === 107 && src.charCodeAt(pos + 1) === 60) {
        var e2 = src.indexOf(">", pos), nm = src.slice(pos + 2, e2);
        pos = e2 + 1;
        return finishQuant({ m: function (i, k) {
          var j, idx = -1;
          for (j = 0; j < names.length; j++) if (names[j].name === nm) idx = names[j].idx;
          return backref(idx)(i, k);
        } }, g0);
      }
      return finishQuant(lit(escChar()), g0);
    }
    if (c === 42 || c === 43 || c === 63) fail("Nothing to repeat");
    if (c === 123) { var save = pos, qq = parseCount(); if (qq) fail("Nothing to repeat"); pos = save; }
    return finishQuant(lit(srcCp()), g0);
  }
  function finishQuant(atom, g0, zw) {
    var r = finishQuant0(atom, g0);
    if (depth === 0 && !seenFirst && !zw) { seenFirst = true; if (atom.s && fqMin >= 1) topFirst = atom.s; }
    return r;
  }
  var fqMin = 1;
  function finishQuant0(atom, g0) {
    var c = more() ? peek() : -1, min, max;
    fqMin = 1;
    if (c === 42) { min = 0; max = Infinity; pos++; }
    else if (c === 43) { min = 1; max = Infinity; pos++; }
    else if (c === 63) { min = 0; max = 1; pos++; }
    else if (c === 123) {
      var qq = parseCount();
      if (!qq) return asM(atom);
      min = qq[0]; max = qq[1];
    } else return asM(atom);
    fqMin = min;
    var greedy = !eat(63);
    return quant(atom, min, max, greedy, g0);
  }
  function group(g, inner) {
    return function (i, k) {
      return inner(i, function (j) {
        var ps = C[2 * g], pe = C[2 * g + 1];
        C[2 * g] = i; C[2 * g + 1] = j;
        if (k(j)) return true;
        C[2 * g] = ps; C[2 * g + 1] = pe;
        return false;
      });
    };
  }
  function backref(g) {
    return function (i, k) {
      var s = C[2 * g], e = C[2 * g + 1];
      if (s === undefined || e === undefined) return k(i);
      var len = e - s;
      if (i + len > N) return false;
      var a = S.slice(s, e), b = S.slice(i, i + len);
      if (ic) { a = a.toLowerCase(); b = b.toLowerCase(); }
      return a === b && k(i + len);
    };
  }

  var steps = 0;
  function tooSlow() { throw new RangeError("Girino: espressione regolare troppo costosa (backtracking esponenziale): /" + src + "/"); }
  var root = parseDisj();
  if (pos < plen) fail("Unmatched ')'");
  var endpos = 0, first = "";
  var fin = function (j) { endpos = j; return true; };
  if (!ic && src.indexOf("|") < 0 && plen > 0) {         // se comincia con una lettera fissa si salta con indexOf
    var f0 = src.charAt(0), f1 = src.charAt(1);
    if ("\\^$.*+?()[]{}|".indexOf(f0) < 0 && f1 !== "*" && f1 !== "?" && f1 !== "{" && !(f0.charCodeAt(0) >= 0xD800 && f0.charCodeAt(0) <= 0xDFFF)) first = f0;
  }
  return {
    groups: ng, names: names,
    exec: function (s, start, sticky) {
      if (s !== __rxLastS) { __rxLastS = s; __rxLastA = __codes(s); }
      S = s; A = __rxLastA; N = A.length; steps = 0;
      var st = start;
      while (st <= N) {
        if (!sticky) {
          if (first !== "") { st = S.indexOf(first, st); if (st < 0) return null; }
          else if (topFirst) { while (st < N && topFirst(st) < 0) st++; if (st >= N) return null; }
        }
        if (C.length) C = [];
        if (root(st, fin)) { var cs = C; C = []; return { index: st, end: endpos, caps: cs }; }
        if (sticky) return null;
        st += (uni && st + 1 < N && A[st] >= 0xD800 && A[st] <= 0xDBFF && A[st + 1] >= 0xDC00 && A[st + 1] <= 0xDFFF) ? 2 : 1;
      }
      return null;
    }
  };
}
function RegExp(p, f) {
  if (p instanceof RegExp) { if (f === undefined) f = p.flags; p = p.source; }
  p = p === undefined ? "(?:)" : String(p);
  f = f === undefined ? "" : String(f);
  var o = this instanceof RegExp ? this : Object.create(RegExp.prototype);
  var esc = "", ci = 0, incls = false;
  while (ci < p.length) {
    var cc = p.charAt(ci);
    if (cc === "\\") { esc += cc + p.charAt(ci + 1); ci += 2; continue; }
    if (cc === "[") incls = true; else if (cc === "]") incls = false;
    esc += (cc === "/" && !incls) ? "\\/" : cc;
    ci++;
  }
  o.source = esc === "" ? "(?:)" : esc; o.flags = f; o.lastIndex = 0;
  o.global = f.indexOf("g") >= 0; o.ignoreCase = f.indexOf("i") >= 0; o.multiline = f.indexOf("m") >= 0;
  o.sticky = f.indexOf("y") >= 0; o.unicode = f.indexOf("u") >= 0; o.dotAll = f.indexOf("s") >= 0; o.hasIndices = f.indexOf("d") >= 0;
  Object.defineProperty(o, "_c", { value: __rxCompile(p, f) });
  return o;
}
RegExp.prototype.exec = function (str) {
  str = String(str);
  var useLast = this.global || this.sticky, start = useLast ? this.lastIndex : 0;
  if (start > str.length) { this.lastIndex = 0; return null; }
  var r = this._c.exec(str, start, this.sticky);
  if (!r) { if (useLast) this.lastIndex = 0; return null; }
  if (useLast) this.lastIndex = r.end;
  var a = [str.slice(r.index, r.end)], g, nm = this._c.names;
  for (g = 1; g <= this._c.groups; g++) a.push(r.caps[2 * g] === undefined || r.caps[2 * g + 1] === undefined ? undefined : str.slice(r.caps[2 * g], r.caps[2 * g + 1]));
  a.index = r.index; a.input = str;
  if (nm.length) { a.groups = {}; for (g = 0; g < nm.length; g++) a.groups[nm[g].name] = a[nm[g].idx]; } else a.groups = undefined;
  if (this.hasIndices) {                  // flag d: [inizio, fine] di ogni gruppo
    var ix = [[r.index, r.end]];
    for (g = 1; g <= this._c.groups; g++) ix.push(a[g] === undefined ? undefined : [r.caps[2 * g], r.caps[2 * g + 1]]);
    if (nm.length) { ix.groups = {}; for (g = 0; g < nm.length; g++) ix.groups[nm[g].name] = ix[nm[g].idx]; } else ix.groups = undefined;
    a.indices = ix;
  }
  return a;
};
RegExp.prototype.test = function (str) { return this.exec(str) !== null; };
// anche per gli oggetti che ereditano da Error senza esserlo (DOMException, errori di Closure)
Object.defineProperty(Error.prototype, "toString", { configurable: true, writable: true, enumerable: false, value: function () {
  if (this === null || this === undefined || (typeof this !== "object" && typeof this !== "function")) throw new TypeError("Error.prototype.toString requires that 'this' be a JSReceiver");
  var n = this.name, m = this.message;
  n = n === undefined ? "Error" : String(n); m = m === undefined ? "" : String(m);
  return n === "" ? m : m === "" ? n : n + ": " + m;
} });
RegExp.prototype.toString = function () { return "/" + this.source + "/" + this.flags; };
function __regex(lit) { var i = lit.lastIndexOf("/"); return new RegExp(lit.slice(1, i), lit.slice(i + 1)); }

function __rxExpand(rep, m, str) {      // $1 $& $` $' $$ $<nome>
  var out = "", i = 0, n = rep.length;
  while (i < n) {
    var c = rep.charAt(i);
    if (c !== "$" || i + 1 >= n) { out += c; i++; continue; }
    var d = rep.charAt(i + 1);
    if (d === "$") { out += "$"; i += 2; }
    else if (d === "&") { out += m[0]; i += 2; }
    else if (d === "`") { out += str.slice(0, m.index); i += 2; }
    else if (d === "'") { out += str.slice(m.index + m[0].length); i += 2; }
    else if (d >= "0" && d <= "9") {
      var num = d.charCodeAt(0) - 48, len = 2;
      var d2 = rep.charAt(i + 2);
      if (d2 >= "0" && d2 <= "9" && num * 10 + d2.charCodeAt(0) - 48 < m.length) { num = num * 10 + d2.charCodeAt(0) - 48; len = 3; }
      if (num >= 1 && num < m.length) { out += m[num] === undefined ? "" : m[num]; i += len; } else { out += "$"; i++; }
    }
    else if (d === "<" && m.groups) {
      var e = rep.indexOf(">", i);
      if (e < 0) { out += "$"; i++; } else { var v = m.groups[rep.slice(i + 2, e)]; out += v === undefined ? "" : v; i = e + 1; }
    }
    else { out += "$"; i++; }
  }
  return out;
}
function __rxAll(re, str) {             // tutte le corrispondenze di una regex globale
  var res = [], m, last = re.lastIndex;
  re.lastIndex = 0;
  while ((m = re.exec(str)) !== null) {
    res.push(m);
    if (m[0].length === 0) re.lastIndex = m.index + 1 > str.length ? str.length + 1 : m.index + 1;
  }
  re.lastIndex = last;
  return res;
}
var __oldReplace = __SP.replace, __oldReplaceAll = __SP.replaceAll, __oldSplit = __SP.split;
function __rxReplace(str, re, rep, all) {
  var ms = re.global ? __rxAll(re, str) : (function () { re.lastIndex = 0; var m = re.exec(str); return m ? [m] : []; })();
  if (all && !re.global) throw new TypeError("replaceAll must be called with a global RegExp");
  var out = [], pos = 0, i, m;
  for (i = 0; i < ms.length; i++) {
    m = ms[i];
    out.push(str.slice(pos, m.index));
    if (typeof rep === "function") {
      var args = m.slice(0); args.push(m.index, str);
      if (m.groups) args.push(m.groups);
      out.push(String(rep.apply(undefined, args)));
    } else out.push(__rxExpand(String(rep), m, str));
    pos = m.index + m[0].length;
  }
  out.push(str.slice(pos));
  return out.join("");
}
__SP.replace = function (pat, rep) {
  if (pat instanceof RegExp) return __rxReplace(String(this), pat, rep, false);
  if (typeof rep === "function") {
    var s = String(this), p = String(pat), i = s.indexOf(p);
    if (i < 0) return s;
    return s.slice(0, i) + String(rep(p, i, s)) + s.slice(i + p.length);
  }
  if (String(rep).indexOf("$") >= 0) {
    var s2 = String(this), p2 = String(pat), j = s2.indexOf(p2);
    if (j < 0) return s2;
    var mm = [p2]; mm.index = j;
    return s2.slice(0, j) + __rxExpand(String(rep), mm, s2) + s2.slice(j + p2.length);
  }
  return __oldReplace.call(this, pat, rep);
};
__SP.replaceAll = function (pat, rep) {
  if (pat instanceof RegExp) return __rxReplace(String(this), pat, rep, true);
  if (typeof rep === "function") {
    var s = String(this), p = String(pat), out = "", pos = 0, i;
    if (p === "") return __oldReplaceAll.call(this, pat, rep);
    while ((i = s.indexOf(p, pos)) >= 0) { out += s.slice(pos, i) + String(rep(p, i, s)); pos = i + p.length; }
    return out + s.slice(pos);
  }
  return __oldReplaceAll.call(this, pat, rep);
};
__SP.match = function (re) {
  var s = String(this);
  if (!(re instanceof RegExp)) re = new RegExp(re);
  if (!re.global) return re.exec(s);
  var ms = __rxAll(re, s), r = [], i;
  if (ms.length === 0) return null;
  for (i = 0; i < ms.length; i++) r.push(ms[i][0]);
  return r;
};
__SP.matchAll = function (re) {
  var s = String(this);
  if (!(re instanceof RegExp)) re = new RegExp(re, "g");
  if (!re.global) throw new TypeError("String.prototype.matchAll called with a non-global RegExp argument");
  return __arrIter(__rxAll(re, s), 0);
};
__SP.search = function (re) {
  if (!(re instanceof RegExp)) re = new RegExp(re);
  var c = new RegExp(re.source, re.flags.replace("g", "").replace("y", "")), m = c.exec(String(this));
  return m ? m.index : -1;
};
__SP.split = function (sep, limit) {
  if (sep != null && !(sep instanceof RegExp) && typeof sep[Symbol.split] === "function") return sep[Symbol.split](this, limit);
  if (!(sep instanceof RegExp)) return __oldSplit.call(this, sep, limit);
  var s = String(this), out = [], lim = limit === undefined ? 4294967295 : limit >>> 0, len = s.length;
  if (lim === 0) return out;
  var c = new RegExp(sep.source, sep.flags.replace("g", "").replace("y", "") + "g"), p = 0, q = 0, m, g;
  if (len === 0) { c.lastIndex = 0; m = c.exec(s); return m && m.index === 0 && m[0].length === 0 ? out : [s]; }
  while (q < len) {
    c.lastIndex = q;
    m = c.exec(s);
    if (m === null) break;
    var mi = m.index, e = mi + m[0].length;
    if (mi >= len) break;
    if (e === p || (m[0].length === 0 && mi === p)) { q = mi + 1; continue; }
    out.push(s.slice(p, mi));
    if (out.length === lim) return out;
    for (g = 1; g < m.length; g++) { out.push(m[g]); if (out.length === lim) return out; }
    p = e; q = e === mi ? e + 1 : e;
  }
  out.push(s.slice(p));
  return out;
};
// i metodi di String passano agli oggetti con Symbol.replace/split/match/search (e le regex li hanno)
(function () {
  var R0 = __SP.replace, RA = __SP.replaceAll, M0 = __SP.match, MA = __SP.matchAll, SE = __SP.search;
  function custom(o, sym) { return o != null && !(o instanceof RegExp) && (typeof o === "object" || typeof o === "function") && typeof o[sym] === "function"; }
  __SP.replace = function (p, r) { return custom(p, Symbol.replace) ? p[Symbol.replace](this, r) : R0.call(this, p, r); };
  __SP.replaceAll = function (p, r) { return custom(p, Symbol.replace) ? p[Symbol.replace](this, r) : RA.call(this, p, r); };
  __SP.match = function (p) { return custom(p, Symbol.match) ? p[Symbol.match](this) : M0.call(this, p); };
  __SP.matchAll = function (p) { return custom(p, Symbol.matchAll) ? p[Symbol.matchAll](this) : MA.call(this, p); };
  __SP.search = function (p) { return custom(p, Symbol.search) ? p[Symbol.search](this) : SE.call(this, p); };
  var RP = RegExp.prototype;
  RP[Symbol.replace] = function (s, r) { return __rxReplace(String(s), this, r, false); };
  RP[Symbol.split] = function (s, l) { return __SP.split.call(String(s), this, l); };
  RP[Symbol.match] = function (s) { return M0.call(String(s), this); };
  RP[Symbol.matchAll] = function (s) { return MA.call(String(s), this); };
  RP[Symbol.search] = function (s) { return SE.call(String(s), this); };
})();
function __tagged(fn, strs, vals, raw) { Object.defineProperty(strs, "raw", { value: raw }); return fn.apply(undefined, [strs].concat(vals)); }
String.raw = function (s) { var r = s.raw, o = ""; for (var i = 0; i < r.length; i++) { o += r[i]; if (i + 1 < r.length && i + 1 < arguments.length) o += String(arguments[i + 1]); } return o; };

// ---- codifica URI -----------------------------------------------------------------------------------------------
if (typeof URIError === 'undefined') { var URIError = class URIError extends Error {}; }
function __hex2(n) { return (n < 16 ? '0' : '') + n.toString(16).toUpperCase(); }
function __uriEnc(s, keep) {
  var out = '', i, c, cp, ch;
  s = String(s);
  for (i = 0; i < s.length; i++) {
    ch = s[i]; c = s.charCodeAt(i);
    if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || keep.indexOf(ch) >= 0) { out += ch; continue; }
    cp = s.codePointAt(i); if (cp > 0xFFFF) i++;
    if (cp < 0x80) out += '%' + __hex2(cp);
    else if (cp < 0x800) out += '%' + __hex2(0xC0 | (cp >> 6)) + '%' + __hex2(0x80 | (cp & 63));
    else if (cp < 0x10000) out += '%' + __hex2(0xE0 | (cp >> 12)) + '%' + __hex2(0x80 | ((cp >> 6) & 63)) + '%' + __hex2(0x80 | (cp & 63));
    else out += '%' + __hex2(0xF0 | (cp >> 18)) + '%' + __hex2(0x80 | ((cp >> 12) & 63)) + '%' + __hex2(0x80 | ((cp >> 6) & 63)) + '%' + __hex2(0x80 | (cp & 63));
  }
  return out;
}
function __uriDec(s, reserved) {
  var out = '', i, b, n, cp, j, t;
  s = String(s);
  for (i = 0; i < s.length; i++) {
    if (s[i] !== '%') { out += s[i]; continue; }
    b = parseInt(s.slice(i + 1, i + 3), 16);
    if (b !== b) throw new URIError('URI malformed');
    n = b < 0x80 ? 0 : b < 0xE0 ? 1 : b < 0xF0 ? 2 : 3;
    cp = n === 0 ? b : n === 1 ? b & 31 : n === 2 ? b & 15 : b & 7;
    t = s.slice(i, i + 3); i += 2;
    for (j = 0; j < n; j++) {
      if (s[i + 1] !== '%') throw new URIError('URI malformed');
      b = parseInt(s.slice(i + 2, i + 4), 16);
      if (b !== b) throw new URIError('URI malformed');
      cp = (cp << 6) | (b & 63); t += s.slice(i + 1, i + 4); i += 3;
    }
    out += (n === 0 && reserved.indexOf(String.fromCharCode(cp)) >= 0) ? t : String.fromCodePoint(cp);
  }
  return out;
}
function encodeURIComponent(s) { return __uriEnc(s, "-_.!~*'()"); }
function encodeURI(s) { return __uriEnc(s, "-_.!~*'();/?:@&=+$,#"); }
function decodeURIComponent(s) { return __uriDec(s, ''); }
function decodeURI(s) { return __uriDec(s, ';/?:@&=+$,#'); }
function escape(s) { return encodeURIComponent(s); }
function unescape(s) { return decodeURIComponent(s); }

// ---- moduli ES -------------------------------------------------------------------------------------------------
// Il sorgente di un modulo viene riscritto in una funzione (__exports, __import, __meta): gli import diventano
// letture dall'oggetto esportato dal modulo (copiate all'import), gli export diventano accessori (binding vivi).
var __modules = {}, __modCount = 0;
function __urlJoin(base, spec) {
  var i = spec.indexOf(":"), j = spec.indexOf("/"), s, e, origin, path, k, parts, out = [];
  if (i > 0 && (j < 0 || i < j)) return spec;
  s = base.indexOf("://");
  if (s < 0) { origin = ""; path = base; }
  else { e = base.indexOf("/", s + 3); if (e < 0) { origin = base; path = "/"; } else { origin = base.slice(0, e); path = base.slice(e); } }
  k = path.indexOf("?"); if (k >= 0) path = path.slice(0, k);
  k = path.indexOf("#"); if (k >= 0) path = path.slice(0, k);
  if (spec.slice(0, 2) === "//") return base.slice(0, s + 1) + spec;
  if (spec[0] === "/") path = spec; else path = path.slice(0, path.lastIndexOf("/") + 1) + spec;
  parts = path.split("/");
  for (k = 0; k < parts.length; k++) {
    if (parts[k] === ".") continue;
    if (parts[k] === "..") { if (out.length > 1) out.pop(); continue; }
    out.push(parts[k]);
  }
  return origin + out.join("/");
}
function __isIdc(c) { return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 36 || c > 127; }
function __skipWs(S, i) { var c; while (i < S.length) { c = S.charCodeAt(i); if (c === 32 || c === 9 || c === 10 || c === 13) i++; else break; } return i; }
function __ident(S, i) { var j = i; while (j < S.length && __isIdc(S.charCodeAt(j))) j++; return S.slice(i, j); }
function __atStmtStart(S, k) {
  var i = k - 1, c, ls;
  while (i >= 0) { c = S.charCodeAt(i); if (c === 32 || c === 9) i--; else break; }
  if (i < 0) return true;
  c = S.charCodeAt(i);
  if (c === 10 || c === 13 || c === 59 || c === 125) {
    ls = S.lastIndexOf("\n", k - 1) + 1;                  // dentro un commento di riga? (le // dentro
    var q = 0, j, p = 59, cls;                             // le stringhe e le regex non contano: codice minificato)
    for (j = ls; j < k; j++) {
      c = S.charCodeAt(j);
      if (q) { if (c === 92) j++; else if (c === q) { q = 0; p = 34; } continue; }
      if (c === 34 || c === 39 || c === 96) { q = c; continue; }
      if (c === 47) {
        if (S.charCodeAt(j + 1) === 47) return false;
        if (S.charCodeAt(j + 1) === 42) { j = S.indexOf("*/", j + 2); if (j < 0 || j > k) return false; j++; p = 59; continue; }
        if ("(,=:[!&|?{};+-*%<>~^".indexOf(String.fromCharCode(p)) >= 0) {   // una regex: fino alla / che la chiude
          cls = false;
          for (j++; j < k; j++) {
            c = S.charCodeAt(j);
            if (c === 92) j++; else if (c === 91) cls = true; else if (c === 93) cls = false; else if (c === 47 && !cls) break;
          }
          p = 41; continue;
        }
      }
      if (c !== 32 && c !== 9) p = c;
    }
    return true;
  }
  return false;
}
function __splitList(t) {
  var r = t.split(","), o = [], i, a, p;
  for (i = 0; i < r.length; i++) {
    a = r[i].trim(); if (a === "") continue;
    p = a.split(/\s+as\s+/);
    o.push(p.length > 1 ? [p[0].trim(), p[1].trim()] : [a, a]);
  }
  return o;
}
function __nl(t) { var n = 0, i = -1; while ((i = t.indexOf("\n", i + 1)) >= 0) n++; return "\n".repeat(n); }
function __modTransform(S) {
  var out = '', pos = 0, imports = '', exps = [], mn = 0, specs = [], binds = [], ia = -2, ib = -2, k, w, wl, j, q, spec, clause, end, e, nm, inner, d, r, tail;
  while (true) {
    // si cerca di nuovo solo la parola gia' superata (prima: due ricerche fino in fondo a ogni giro,
    // quadratico sui moduli minificati da centinaia di KB: github 110 s di calcolo)
    if (ia !== -1 && ia < pos) ia = S.indexOf("import", pos);
    if (ib !== -1 && ib < pos) ib = S.indexOf("export", pos);
    if (ia < 0 && ib < 0) break;
    if (ib < 0 || (ia >= 0 && ia < ib)) { k = ia; w = "import"; } else { k = ib; w = "export"; }
    wl = k + 6;
    if (__isIdc(S.charCodeAt(wl)) || (k > 0 && __isIdc(S.charCodeAt(k - 1))) || !__atStmtStart(S, k)) { out += S.slice(pos, wl); pos = wl; continue; }
    j = __skipWs(S, wl);
    if (w === "import") {
      if (S[j] === "(" || S[j] === ".") { out += S.slice(pos, wl); pos = wl; continue; }
      q = j; while (q < S.length && S[q] !== '"' && S[q] !== "'") q++;
      e = S.indexOf(S[q], q + 1); spec = S.slice(q + 1, e);
      end = __skipWs(S, e + 1); if (S[end] === ";") end++;
      clause = S.slice(j, q).trim();
      if (clause.slice(-4) === "from") clause = clause.slice(0, -4).trim();
      var si = specs.length; imports += "var __m" + mn + " = __mods[" + si + "];"; specs.push(spec);
      if (clause !== "") {
        var br = clause.indexOf("{"), dflt = clause, lst = null;
        if (br >= 0) { dflt = clause.slice(0, br); lst = clause.slice(br + 1, clause.indexOf("}")); }
        dflt = dflt.trim(); if (dflt.slice(-1) === ",") dflt = dflt.slice(0, -1).trim();
        if (dflt.indexOf(",") > 0) {                       // "d, * as ns"
          var parts2 = dflt.split(",");
          binds.push([parts2[0].trim(), si, "default"], [parts2[1].slice(parts2[1].indexOf("as") + 2).trim(), si, "*"]);
        } else if (dflt.charAt(0) === "*") binds.push([dflt.slice(dflt.indexOf("as") + 2).trim(), si, "*"]);
        else if (dflt !== "") binds.push([dflt, si, "default"]);
        if (lst !== null) { d = __splitList(lst); for (r = 0; r < d.length; r++) binds.push([d[r][1], si, d[r][0].replace(/^["']|["']$/g, "")]); }
      }
      mn++;
      out += S.slice(pos, k) + __nl(S.slice(k, end)); pos = end; continue;
    }
    // export
    if (S.substr(j, 7) === "default" && !__isIdc(S.charCodeAt(j + 7))) {
      e = __skipWs(S, j + 7); tail = S.slice(e, e + 20);
      var m2 = tail.indexOf("function") === 0 ? e + 8 : tail.indexOf("async function") === 0 ? e + 14 : tail.indexOf("class") === 0 ? e + 5 : -1;
      if (m2 > 0) {
        m2 = __skipWs(S, m2); if (S[m2] === "*") m2 = __skipWs(S, m2 + 1);
        nm = __ident(S, m2);
        if (nm !== "" && nm !== "extends") { exps.push(["default", nm]); out += S.slice(pos, k) + S.slice(e, e); pos = e; continue; }
      }
      out += S.slice(pos, k) + "__exports.default = "; pos = e; continue;
    }
    if (S[j] === "{") {
      e = S.indexOf("}", j); inner = S.slice(j + 1, e); end = __skipWs(S, e + 1); d = __splitList(inner);
      if (S.substr(end, 4) === "from") {
        q = end + 4; while (q < S.length && S[q] !== '"' && S[q] !== "'") q++;
        var e2 = S.indexOf(S[q], q + 1); spec = S.slice(q + 1, e2); end = __skipWs(S, e2 + 1);
        imports += "__reexp(__exports, __import(" + JSON.stringify(spec) + "), " + JSON.stringify(d) + ");"; specs.push(spec);
      } else for (r = 0; r < d.length; r++) exps.push([d[r][1], d[r][0]]);
      if (S[end] === ";") end++;
      out += S.slice(pos, k) + __nl(S.slice(k, end)); pos = end; continue;
    }
    if (S[j] === "*") {
      e = __skipWs(S, j + 1); var asn = null;
      if (S.substr(e, 2) === "as") { e = __skipWs(S, e + 2); asn = __ident(S, e); e = __skipWs(S, e + asn.length); }
      e += 4; q = e; while (q < S.length && S[q] !== '"' && S[q] !== "'") q++;
      var e3 = S.indexOf(S[q], q + 1); spec = S.slice(q + 1, e3); end = __skipWs(S, e3 + 1); if (S[end] === ";") end++;
      imports += asn ? "__exports." + asn + " = __import(" + JSON.stringify(spec) + ");" : "__expstar(__exports, __import(" + JSON.stringify(spec) + "));"; specs.push(spec);
      out += S.slice(pos, k) + __nl(S.slice(k, end)); pos = end; continue;
    }
    // export const|let|var|function|async function|class ...
    w = __ident(S, j); d = j + w.length;
    if (w === "async") { d = __skipWs(S, d); d += 8; w = "function"; }
    if (w === "const" || w === "let" || w === "var") {
      e = __skipWs(S, d);
      if (S[e] === "{" || S[e] === "[") { inner = S.slice(e + 1, Math.max(S.indexOf("}", e), S.indexOf("]", e))); d = __splitList(inner); for (r = 0; r < d.length; r++) exps.push([d[r][1], d[r][1]]); }
      else { nm = __ident(S, e); exps.push([nm, nm]); }
    } else if (w === "function" || w === "class") {
      e = __skipWs(S, d); if (S[e] === "*") e = __skipWs(S, e + 1);
      nm = __ident(S, e); exps.push([nm, nm]);
    }
    out += S.slice(pos, k); pos = j;
  }
  out += S.slice(pos);
  // import.meta e import() dinamico
  out = out.split("import.meta").join("__meta");
  pos = 0; k = '';
  while (true) {
    j = out.indexOf("import(", pos);
    if (j < 0) break;
    if (j > 0 && (__isIdc(out.charCodeAt(j - 1)) || out.charCodeAt(j - 1) === 46)) { k += out.slice(pos, j + 7); pos = j + 7; continue; }
    k += out.slice(pos, j) + "__dynimport(__meta.url, "; pos = j + 7;
  }
  out = k + out.slice(pos);
  k = '';
  for (r = 0; r < exps.length; r++) k += (r ? "," : "") + JSON.stringify(exps[r][0]) + ": function () { return " + exps[r][1] + "; }";
  // gli export (accessori) prima degli import: in un ciclo chi ci importa trova gia' i nomi
  return { pre: (exps.length ? "__expo(__exports, {" + k + "});" : "") + imports, binds: binds, body: out, specs: specs };
}
function __expo(ex, getters) {
  var k;
  for (k in getters) Object.defineProperty(ex, k, { get: getters[k], enumerable: true, configurable: true });
}
function __reget(src, k) { return function () { return src[k]; }; }
function __expstar(ex, src) {            // export * from: accessori anche qui (binding vivi, cicli)
  var ks = Object.keys(src), i;
  for (i = 0; i < ks.length; i++) if (ks[i] !== "default" && !(ks[i] in ex)) Object.defineProperty(ex, ks[i], { get: __reget(src, ks[i]), enumerable: true, configurable: true });
}
function __reexp(ex, src, list) {
  var i;
  for (i = 0; i < list.length; i++) Object.defineProperty(ex, list[i][1], { get: __reget(src, list[i][0]), enumerable: true, configurable: true });
}
function __lv(imp, name, f) { Object.defineProperty(imp, name, { get: f, enumerable: true, configurable: true }); }
// Caricamento in due tempi: prima si scarica e si trasforma tutto il grafo (__modPrepare), si trovano i cicli
// (componenti fortemente connesse); poi si esegue. Nei moduli di un ciclo gli import nominati sono vivi (un
// oggetto di accessori visto con with); negli altri sono copiati all'import (piu' veloce).
function __modPrepare(url, text) {
  var m = __modules[url], i;
  if (m) return m;
  if (text === undefined) { text = __fetch(url); if (text === null) throw new TypeError("Failed to fetch module " + url); }
  m = __modules[url] = { exports: {}, url: url, t: __modTransform(text), deps: [], state: 0, idx: -1, low: 0, async: text.indexOf("await ") >= 0 };
  for (i = 0; i < m.t.specs.length; i++) { try { m.deps.push(__resolveSpec(url, m.t.specs[i])); } catch (e) { } }
  for (i = 0; i < m.deps.length; i++) __modPrepare(m.deps[i]);
  return m;
}
function __modSCC(root) {                // Tarjan: segna m.cyc nei moduli che stanno in un ciclo
  var idx = 0, st = [];
  function visit(m) {
    m.idx = m.low = idx++; st.push(m); m.on = true;
    for (var i = 0; i < m.deps.length; i++) {
      var d = __modules[m.deps[i]];
      if (!d || d.state !== 0 && d.idx < 0) continue;
      if (d === m) m.cyc = true;
      if (d.idx < 0) { visit(d); if (d.low < m.low) m.low = d.low; }
      else if (d.on && d.idx < m.low) m.low = d.idx;
    }
    if (m.low === m.idx) {
      var c = [], x;
      do { x = st.pop(); x.on = false; c.push(x); } while (x !== m);
      if (c.length > 1) for (var j = 0; j < c.length; j++) c[j].cyc = true;
    }
  }
  if (root.idx < 0) visit(root);
}
function __modExec(m) {
  if (m.state !== 0) return m.exports;
  m.state = 1;
  var t = m.t, b = t.binds, i, a = m.async ? "async " : "", fn, mods = [], lv = [], ns = "";
  // gli import si risolvono prima del corpo (in un ciclo si ottengono le esportazioni non ancora eseguite)
  for (i = 0; i < t.specs.length; i++) mods.push(__loadModule(__resolveSpec(m.url, t.specs[i])));
  for (i = 0; i < b.length; i++) {
    if (b[i][2] === "*") ns += "var " + b[i][0] + " = __mods[" + b[i][1] + "];";
    else lv.push(b[i][0], mods[b[i][1]], b[i][2]);     // binding vivo: legge ogni volta esportazioni[nome]
  }
  __runScript("var __modfn = " + a + "function (__exports, __import, __meta, __mods) {\"use strict\";" + ns + t.pre + t.body + "\n};", m.url);   // i moduli sono strict
  fn = __modfn;
  if (lv.length) __liveScope(fn, lv);
  m.t = null;
  fn(m.exports, function (spec) { return __loadModule(__resolveSpec(m.url, spec)); }, { url: m.url }, mods);
  m.state = 2;
  return m.exports;
}
function __loadModule(url, text) {
  var m = __modules[url];
  if (m && m.state !== 0) return m.exports;
  m = __modPrepare(url, text);
  __modSCC(m);
  return __modExec(m);
}
// specificatori dei moduli: relativi/assoluti come URL, gli altri ("react-dom/client") dalla import map
var __importMap = [];   // coppie [chiave, URL] in ordine di lunghezza decrescente della chiave
function __addImportMap(src, base) {
  var m, k;
  try { m = JSON.parse(src); } catch (e) { console.error("Uncaught SyntaxError: import map non valida"); return; }
  if (!m || typeof m.imports !== "object" || m.imports === null) return;
  for (k in m.imports) if (typeof m.imports[k] === "string") __importMap.push([k, __urlJoin(base, m.imports[k])]);
  __importMap.sort(function (a, b) { return b[0].length - a[0].length; });
}
function __resolveSpec(base, spec) {
  var i, k, rel = /^(\/|\.\/|\.\.\/|[a-zA-Z][a-zA-Z0-9+.-]*:)/.test(spec), url = rel ? __urlJoin(base, spec) : null;
  for (i = 0; i < __importMap.length; i++) {
    k = __importMap[i][0];
    if (spec === k || (url !== null && url === k)) return __importMap[i][1];
    if (k.charAt(k.length - 1) === "/" && (spec.indexOf(k) === 0 || (url !== null && url.indexOf(k) === 0)))
      return __importMap[i][1] + (spec.indexOf(k) === 0 ? spec : url).slice(k.length);
  }
  if (url === null) throw new TypeError('Failed to resolve module specifier "' + spec + '". Relative references must start with either "/", "./", or "../".');
  return url;
}
function __evalModule(text, url) { return __loadModule(url, text); }
function __runModule(src, url) {
  if (typeof url !== "string" || url === "") url = location.href;
  __evalModule(src, __modules[url] ? url + "#inline" + (++__modCount) : url);
}
function __dynimport(base, spec) {
  return new Promise(function (resolve, reject) {
    try { resolve(__loadModule(__resolveSpec(base, String(spec)))); } catch (e) { reject(e); }
  });
}
// Function(...) costruisce una funzione da testo
var __F0 = Function;
Function = function Function() {
  var n = arguments.length, params = [], i, body = n ? String(arguments[n - 1]) : '';
  for (i = 0; i < n - 1; i++) params.push(String(arguments[i]));
  __runScript("var __fnctor = function anonymous(" + params.join(",") + "\n) {\n" + body + "\n};");
  return __fnctor;
};
Function.prototype = __F0.prototype;
// ---- controlli sugli argomenti di Object.* (prima: crash o successo silenzioso) e Reflect ------------------------
(function () {
  function need(o) { if (o === null || o === undefined) throw new TypeError("Cannot convert undefined or null to object"); }
  function isObj(o) { return (typeof o === "object" && o !== null) || typeof o === "function"; }
  var K = Object.keys, V = Object.values, E = Object.entries, A = Object.assign, GP = Object.getPrototypeOf,
      GN = Object.getOwnPropertyNames, SP = Object.setPrototypeOf, DP = Object.defineProperty, CR = Object.create;
  Object.keys = function (o) { need(o); return K(o); };
  Object.values = function (o) { need(o); return V(o); };
  Object.entries = function (o) { need(o); return E(o); };
  Object.assign = function (t) { need(t); return A.apply(Object, arguments); };
  Object.getOwnPropertyNames = function (o) { need(o); return GN(o); };
  Object.getPrototypeOf = function (o) {
    need(o);
    if (typeof o === "number") return Number.prototype;
    if (typeof o === "string") return String.prototype;
    if (typeof o === "boolean") return Boolean.prototype;
    return GP(o);
  };
  Object.setPrototypeOf = function (o, p) {
    need(o);
    if (p !== null && !isObj(p)) throw new TypeError("Object prototype may only be an Object or null: " + p);
    return isObj(o) ? SP(o, p) : o;
  };
  Object.defineProperty = function (o, k, d) {
    if (!isObj(o)) throw new TypeError("Object.defineProperty called on non-object");
    if (!isObj(d)) throw new TypeError("Property description must be an object: " + d);
    return DP(o, k, d);
  };
  Object.defineProperties = function (o, ps) { var ks = Object.keys(ps), i; for (i = 0; i < ks.length; i++) Object.defineProperty(o, ks[i], ps[ks[i]]); return o; };
  Object.create = function (p, ps) {
    if (p !== null && !isObj(p)) throw new TypeError("Object prototype may only be an Object or null: " + p);
    var o = CR(p);
    if (ps !== undefined) Object.defineProperties(o, ps);
    return o;
  };
  globalThis.Reflect = {
    ownKeys: function (o) { if (!isObj(o)) throw new TypeError("Reflect.ownKeys called on non-object"); return GN(o).concat(__symkeys(o)); },
    has: function (o, k) { if (!isObj(o)) throw new TypeError("Reflect.has called on non-object"); return k in o; },
    get: function (o, k) { if (!isObj(o)) throw new TypeError("Reflect.get called on non-object"); return o[k]; },
    set: function (o, k, v) { if (!isObj(o)) throw new TypeError("Reflect.set called on non-object"); o[k] = v; return true; },
    deleteProperty: function (o, k) { if (!isObj(o)) throw new TypeError("Reflect.deleteProperty called on non-object"); return delete o[k]; },
    getPrototypeOf: function (o) { if (!isObj(o)) throw new TypeError("Reflect.getPrototypeOf called on non-object"); return GP(o); },
    setPrototypeOf: function (o, p) { if (!isObj(o)) throw new TypeError("Reflect.setPrototypeOf called on non-object"); SP(o, p); return true; },
    defineProperty: function (o, k, d) { Object.defineProperty(o, k, d); return true; },
    getOwnPropertyDescriptor: function (o, k) { if (!isObj(o)) throw new TypeError("Reflect.getOwnPropertyDescriptor called on non-object"); return Object.getOwnPropertyDescriptor(o, k); },
    isExtensible: function (o) { return isObj(o); },
    preventExtensions: function (o) { return true; },
    apply: function (f, t, a) { return Function.prototype.apply.call(f, t, a); },
    construct: function (F, a, nt) {
      if (typeof F !== 'function') throw new TypeError('Reflect.construct: target is not a constructor');
      if (nt === undefined || nt === F) return new F(...a);
      if (typeof nt !== 'function') throw new TypeError('Reflect.construct: newTarget is not a constructor');
      var r = __newNT(F, Array.from(a), nt);
      if (isObj(r) && Object.getPrototypeOf(r) === F.prototype) { var np = nt.prototype; if (isObj(np)) SP(r, np); }   // nativi
      return r;
    }
  };
  // get/set con il "ricevente": i getter/setter trovati lo ricevono come this
  Reflect.get = function (o, k, r) {
    if (!isObj(o)) throw new TypeError("Reflect.get called on non-object");
    return r === undefined || r === o ? o[k] : __getr(o, k, r);
  };
  Reflect.set = function (o, k, v, r) {
    if (!isObj(o)) throw new TypeError("Reflect.set called on non-object");
    if (r === undefined || r === o) { o[k] = v; return true; }
    var p = o, a;
    while (p !== null && p !== undefined && __pxTarget(p) === undefined) {
      a = __getacc(p, k);
      if (a !== undefined) { if (a.length === 2) { if (!a[1]) return false; a[1].call(r, v); return true; } break; }
      p = __getProto(p);
    }
    var t = __pxTarget(r);
    if (t !== undefined) { var h = __pxH(r); if (h.defineProperty) return !!h.defineProperty(t, k, { value: v, writable: true, enumerable: true, configurable: true }); t[k] = v; }
    else if (isObj(r)) r[k] = v; else return false;
    return true;
  };
})();
// ---- Object.prototype.toString: "[object Tipo]" (la nativa nat_objtag chiama questa) ----------------------
function __objTag() {
  "use strict";
  var o = this, t = typeof o, tag;
  if (o === undefined) return "[object Undefined]";
  if (o === null) return "[object Null]";
  if (t === "object" || t === "function") {
    tag = o[Symbol.toStringTag];
    if (typeof tag === "string") return "[object " + tag + "]";
    if (Array.isArray(o)) return "[object Array]";
    if (t === "function") return "[object Function]";
    var c = __classOf(o);
    if (c === 5) return "[object Error]";
    if (c === 6 || o instanceof Date) return "[object Date]";
    if (o instanceof RegExp) return "[object RegExp]";
    if (o instanceof Boolean) return "[object Boolean]";
    if (o instanceof Number) return "[object Number]";
    if (o instanceof String) return "[object String]";
    return "[object Object]";
  }
  return t === "number" ? "[object Number]" : t === "string" ? "[object String]" : t === "boolean" ? "[object Boolean]" :
    t === "symbol" ? "[object Symbol]" : t === "bigint" ? "[object BigInt]" : "[object Object]";
}
// ---- Proxy: le trappole. Il motore chiama __pxGet, __pxSet... (vedi px_call in jslib.asm) -------------------
function __pxH(p, op) { var h = __pxHandler(p); if (h === null) throw new TypeError("Cannot perform '" + (op || "get") + "' on a proxy that has been revoked"); return h; }
function __pxIsObj(o) { return (typeof o === "object" && o !== null) || typeof o === "function"; }
function __pxGet(p, k, r) {
  var h = __pxH(p), t = __pxTarget(p), f = h.get;
  if (r === undefined) r = p;
  return f == null ? Reflect.get(t, k, r) : f.call(h, t, k, r);
}
function __pxSet(p, k, v) {
  var h = __pxH(p, "set"), t = __pxTarget(p), f = h.set;
  return f == null ? Reflect.set(t, k, v, p) : !!f.call(h, t, k, v, p);
}
function __pxHas(p, k) { var h = __pxH(p, "has"), t = __pxTarget(p), f = h.has; return f == null ? (k in t) : !!f.call(h, t, k); }
function __pxDel(p, k) { var h = __pxH(p, "deleteProperty"), t = __pxTarget(p), f = h.deleteProperty; return f == null ? delete t[k] : !!f.call(h, t, k); }
function __pxGOPD(p, k) {
  var h = __pxH(p, "getOwnPropertyDescriptor"), t = __pxTarget(p), f = h.getOwnPropertyDescriptor;
  return f == null ? Object.getOwnPropertyDescriptor(t, k) : f.call(h, t, k);
}
function __pxKeys(p, mode) {        // modo 0: chiavi enumerabili, 1: tutte le stringhe, 2: i simboli
  var h = __pxH(p, "ownKeys"), t = __pxTarget(p), f = h.ownKeys, ks, r = [], i, k, d;
  if (f == null) return mode === 2 ? __symkeys(t) : mode === 1 ? __allkeys(t) : __keys(t);
  ks = f.call(h, t);
  for (i = 0; i < ks.length; i++) {
    k = ks[i];
    if ((mode === 2) !== (typeof k === "symbol")) continue;
    if (mode === 0) { d = __pxGOPD(p, k); if (!d || !d.enumerable) continue; }
    r.push(k);
  }
  return r;
}
function __pxApply(p, th, a) { var h = __pxH(p, "apply"), t = __pxTarget(p), f = h.apply; return f == null ? Reflect.apply(t, th, a) : f.call(h, t, th, a); }
function __pxConstruct(p, a, nt) {
  var h = __pxH(p, "construct"), t = __pxTarget(p), f = h.construct;
  if (nt === undefined) nt = p;
  if (f == null) return Reflect.construct(t, a, nt === p ? t : nt);
  var r = f.call(h, t, a, nt);
  if (!__pxIsObj(r)) throw new TypeError("proxy [[Construct]] must return an object");
  return r;
}
function Proxy(t, h) {
  if (new.target === undefined) throw new TypeError("Constructor Proxy requires 'new'");
  if (!__pxIsObj(t) || !__pxIsObj(h)) throw new TypeError("Cannot create proxy with a non-object as target or handler");
  return __pxNew(t, h);
}
Proxy.revocable = function (t, h) { var p = new Proxy(t, h); return { proxy: p, revoke: function () { __pxRevoke(p); } }; };
(function () {
  var IA = Array.isArray, GOPD = Object.getOwnPropertyDescriptor, DP = Object.defineProperty, GP = Object.getPrototypeOf,
      SP = Object.setPrototypeOf, HO = Object.prototype.hasOwnProperty;
  Array.isArray = function (v) { if (IA(v)) return true; var t = __pxTarget(v); return t !== undefined && Array.isArray(t); };
  Object.getOwnPropertyDescriptor = function (o, k) { return __pxTarget(o) !== undefined ? __pxGOPD(o, k) : GOPD(o, k); };
  Reflect.getOwnPropertyDescriptor = function (o, k) {
    if (!__pxIsObj(o)) throw new TypeError("Reflect.getOwnPropertyDescriptor called on non-object");
    return Object.getOwnPropertyDescriptor(o, k);
  };
  Object.defineProperty = function (o, k, d) {
    var t = __pxTarget(o);
    if (t === undefined) return DP(o, k, d);
    var h = __pxH(o);
    if (h.defineProperty) h.defineProperty(t, k, d); else Object.defineProperty(t, k, d);
    return o;
  };
  Reflect.defineProperty = function (o, k, d) {
    var t = __pxTarget(o);
    if (t === undefined) { Object.defineProperty(o, k, d); return true; }
    var h = __pxH(o);
    if (h.defineProperty) return !!h.defineProperty(t, k, d);
    Object.defineProperty(t, k, d); return true;
  };
  Object.getPrototypeOf = function (o) {
    var t = __pxTarget(o);
    if (t === undefined) return GP(o);
    var h = __pxH(o);
    return h.getPrototypeOf ? h.getPrototypeOf(t) : Object.getPrototypeOf(t);
  };
  Reflect.getPrototypeOf = function (o) {
    if (!__pxIsObj(o)) throw new TypeError("Reflect.getPrototypeOf called on non-object");
    return Object.getPrototypeOf(o);
  };
  Object.setPrototypeOf = function (o, p) {
    var t = __pxTarget(o);
    if (t === undefined) return SP(o, p);
    var h = __pxH(o);
    if (h.setPrototypeOf) h.setPrototypeOf(t, p); else Object.setPrototypeOf(t, p);
    return o;
  };
  Object.prototype.hasOwnProperty = function (k) {
    var t = __pxTarget(this);
    if (t === undefined) return HO.call(this, k);
    return __pxGOPD(this, k) !== undefined;
  };
  Reflect.ownKeys = function (o) {
    if (!__pxIsObj(o)) throw new TypeError("Reflect.ownKeys called on non-object");
    var t = __pxTarget(o);
    if (t !== undefined) { var h = __pxH(o); if (h.ownKeys) return h.ownKeys(t); o = t; }
    return Object.getOwnPropertyNames(o).concat(__symkeys(o));
  };
  var ISX = Reflect.isExtensible, PX = Reflect.preventExtensions;
  Reflect.isExtensible = function (o) { var t = __pxTarget(o); if (t === undefined) return ISX(o); var h = __pxH(o); return h.isExtensible ? !!h.isExtensible(t) : Reflect.isExtensible(t); };
  Reflect.preventExtensions = function (o) { var t = __pxTarget(o); if (t === undefined) return PX(o); var h = __pxH(o); return h.preventExtensions ? !!h.preventExtensions(t) : Reflect.preventExtensions(t); };
})();
// ---- btoa/atob, URL, URLSearchParams, crypto, structuredClone -------------------------------------------
(function () {
  var B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  function bad(m) { var e = new Error(m); e.name = "InvalidCharacterError"; return e; }
  globalThis.btoa = function (s) {
    s = String(s);
    var o = [], i, a, b, c;
    for (i = 0; i < s.length; i++) if (s.charCodeAt(i) > 255) throw bad("Invalid character");
    for (i = 0; i < s.length; i += 3) {
      a = s.charCodeAt(i); b = i + 1 < s.length ? s.charCodeAt(i + 1) : -1; c = i + 2 < s.length ? s.charCodeAt(i + 2) : -1;
      o.push(B64.charAt(a >> 2), B64.charAt(((a & 3) << 4) | (b < 0 ? 0 : b >> 4)),
             b < 0 ? "=" : B64.charAt(((b & 15) << 2) | (c < 0 ? 0 : c >> 6)), c < 0 ? "=" : B64.charAt(c & 63));
    }
    return o.join("");
  };
  globalThis.atob = function (s) {
    s = String(s).replace(/[\t\n\f\r ]/g, "");
    if (s.length % 4 === 0) s = s.replace(/==?$/, "");
    if (s.length % 4 === 1 || /[^A-Za-z0-9+\/]/.test(s)) throw bad("The string to be decoded is not correctly encoded.");
    var o = [], bits = 0, n = 0, i;
    for (i = 0; i < s.length; i++) {
      bits = ((bits << 6) | B64.indexOf(s.charAt(i))) & 0xFFFFFF; n += 6;
      if (n >= 8) { n -= 8; o.push(String.fromCharCode((bits >> n) & 255)); }
    }
    return o.join("");
  };

  // URLSearchParams: coppie in ordine; se appartiene a un URL ne aggiorna search
  function enc(s) { return encodeURIComponent(s).replace(/%20/g, "+").replace(/[!'()~]/g, function (c) { return "%" + c.charCodeAt(0).toString(16).toUpperCase(); }); }
  function dec(s) { s = s.replace(/\+/g, " "); try { return decodeURIComponent(s); } catch (e) { return s; } }
  function USP(init) {
    var i, k, p, parts;
    this.__p = []; this.__u = null;
    if (init === undefined || init === null) return;
    if (typeof init === "object") {
      if (init instanceof USP) { this.__p = init.__p.map(function (x) { return [x[0], x[1]]; }); return; }
      if (typeof init.length === "number" || typeof init[Symbol.iterator] === "function") {
        for (p of init) this.__p.push([String(p[0]), String(p[1])]);
      } else for (k in init) this.__p.push([k, String(init[k])]);
      return;
    }
    init = String(init);
    if (init.charAt(0) === "?") init = init.slice(1);
    parts = init.split("&");
    for (i = 0; i < parts.length; i++) {
      if (parts[i] === "") continue;
      k = parts[i].indexOf("=");
      this.__p.push(k < 0 ? [dec(parts[i]), ""] : [dec(parts[i].slice(0, k)), dec(parts[i].slice(k + 1))]);
    }
  }
  USP.prototype = {
    constructor: USP,
    __upd: function () { if (this.__u) { var s = this.toString(); this.__u.__search = s ? "?" + s : ""; } },
    append: function (k, v) { this.__p.push([String(k), String(v)]); this.__upd(); },
    delete: function (k, v) { k = String(k); this.__p = this.__p.filter(function (x) { return x[0] !== k || (v !== undefined && x[1] !== String(v)); }); this.__upd(); },
    get: function (k) { k = String(k); for (var i = 0; i < this.__p.length; i++) if (this.__p[i][0] === k) return this.__p[i][1]; return null; },
    getAll: function (k) { k = String(k); return this.__p.filter(function (x) { return x[0] === k; }).map(function (x) { return x[1]; }); },
    has: function (k, v) { k = String(k); return this.__p.some(function (x) { return x[0] === k && (v === undefined || x[1] === String(v)); }); },
    set: function (k, v) {
      var i, done = false, out = [];
      k = String(k); v = String(v);
      for (i = 0; i < this.__p.length; i++) {
        if (this.__p[i][0] !== k) out.push(this.__p[i]);
        else if (!done) { out.push([k, v]); done = true; }
      }
      if (!done) out.push([k, v]);
      this.__p = out; this.__upd();
    },
    sort: function () {
      var a = this.__p.map(function (x, i) { return [x, i]; });
      a.sort(function (x, y) { return x[0][0] < y[0][0] ? -1 : x[0][0] > y[0][0] ? 1 : x[1] - y[1]; });
      this.__p = a.map(function (x) { return x[0]; }); this.__upd();
    },
    forEach: function (f, t) { for (var i = 0; i < this.__p.length; i++) f.call(t, this.__p[i][1], this.__p[i][0], this); },
    keys: function () { return this.__p.map(function (x) { return x[0]; })[Symbol.iterator](); },
    values: function () { return this.__p.map(function (x) { return x[1]; })[Symbol.iterator](); },
    entries: function () { return this.__p.map(function (x) { return [x[0], x[1]]; })[Symbol.iterator](); },
    toString: function () { return this.__p.map(function (x) { return enc(x[0]) + "=" + enc(x[1]); }).join("&"); }
  };
  USP.prototype[Symbol.iterator] = USP.prototype.entries;
  Object.defineProperty(USP.prototype, "size", { get: function () { return this.__p.length; } });
  globalThis.URLSearchParams = USP;

  // URL: scomposizione WHATWG semplificata (schemi speciali, porte predefinite, punti nel percorso)
  var PORTS = { "http:": "80", "https:": "443", "ws:": "80", "wss:": "443", "ftp:": "21" };
  function dots(p) {
    var parts = p.split("/"), out = [], i;
    for (i = 0; i < parts.length; i++) {
      if (parts[i] === ".") { if (i === parts.length - 1) out.push(""); continue; }
      if (parts[i] === "..") { if (out.length > 1) out.pop(); if (i === parts.length - 1) out.push(""); continue; }
      out.push(parts[i]);
    }
    return out.join("/");
  }
  function parse(s) {
    var m = /^([a-zA-Z][a-zA-Z0-9+.-]*):(.*)$/.exec(s), r, rest, i, auth, at, hp, special;
    if (!m) return null;
    r = { protocol: m[1].toLowerCase() + ":", username: "", password: "", hostname: "", port: "", pathname: "", search: "", hash: "" };
    rest = m[2];
    special = r.protocol in PORTS || r.protocol === "file:";
    if (special) rest = rest.replace(/\\/g, "/");
    i = rest.indexOf("#"); if (i >= 0) { r.hash = rest.slice(i) === "#" ? "" : rest.slice(i); rest = rest.slice(0, i); }
    i = rest.indexOf("?"); if (i >= 0) { r.search = rest.slice(i) === "?" ? "" : rest.slice(i); rest = rest.slice(0, i); }
    if (rest.slice(0, 2) === "//" || (special && r.protocol !== "file:")) {
      rest = r.protocol === "file:" ? rest.slice(2) : rest.replace(/^\/*/, "");   // file:///percorso: host vuoto
      i = rest.indexOf("/"); auth = i < 0 ? rest : rest.slice(0, i); rest = i < 0 ? "" : rest.slice(i);
      at = auth.lastIndexOf("@");
      if (at >= 0) { hp = auth.slice(0, at).split(":"); r.username = hp[0]; r.password = hp.slice(1).join(":"); auth = auth.slice(at + 1); }
      i = auth.lastIndexOf(":");
      if (i >= 0 && auth.indexOf("]", i) < 0) { r.port = auth.slice(i + 1); auth = auth.slice(0, i); }
      if (r.port !== "" && !/^[0-9]+$/.test(r.port)) return null;
      if (r.port !== "") r.port = String(+r.port);
      if (PORTS[r.protocol] === r.port) r.port = "";
      r.hostname = auth.toLowerCase();
      if (special && r.protocol !== "file:" && r.hostname === "") return null;
      r.pathname = special ? dots(rest === "" ? "/" : rest) : rest;
    } else r.pathname = special ? dots(rest) : rest;
    return r;
  }
  function URL(u, base) {
    var r, b, s;
    u = String(u).replace(/^[\x00-\x20]+|[\x00-\x20]+$/g, "").replace(/[\t\n\r]/g, "");
    r = parse(u);
    if (!r && base !== undefined) {
      b = base instanceof URL ? base : new URL(base);
      s = b.protocol + (b.host !== "" || b.protocol === "file:" ? "//" + (b.username ? b.username + (b.password ? ":" + b.password : "") + "@" : "") + b.host : "");
      if (u.slice(0, 2) === "//") r = parse(b.protocol + u);
      else if (u.charAt(0) === "/") r = parse(s + u);
      else if (u.charAt(0) === "?") r = parse(s + b.pathname + u);
      else if (u.charAt(0) === "#") r = parse(s + b.pathname + b.search + u);
      else if (u === "") r = parse(s + b.pathname + b.search);
      else r = parse(s + b.pathname.slice(0, b.pathname.lastIndexOf("/") + 1) + u);
    }
    if (!r) throw new TypeError("Failed to construct 'URL': Invalid URL");
    this.__proto_ = r.protocol; this.username = r.username; this.password = r.password;
    this.hostname = r.hostname; this.port = r.port; this.__path = r.pathname; this.__hash = r.hash;
    this.__search = r.search;
    this.__sp = new USP(r.search); this.__sp.__u = this;
  }
  Object.defineProperties(URL.prototype, {
    host: { get: function () { return this.hostname + (this.port ? ":" + this.port : ""); },
            set: function (v) { var i = String(v).lastIndexOf(":"); if (i >= 0) { this.hostname = v.slice(0, i); this.port = v.slice(i + 1); } else this.hostname = String(v); } },
    origin: { get: function () { return this.protocol in PORTS ? this.protocol + "//" + this.host : "null"; } },
    search: { get: function () { return this.__search; },
              set: function (v) { v = String(v); if (v !== "" && v.charAt(0) !== "?") v = "?" + v; this.__search = v === "?" ? "" : v; this.__sp = new USP(this.__search); this.__sp.__u = this; } },
    searchParams: { get: function () { return this.__sp; } },
    hash: { get: function () { return this.__hash; },
            set: function (v) { v = String(v); if (v !== "" && v.charAt(0) !== "#") v = "#" + v; this.__hash = v === "#" ? "" : v; } },
    pathname: { get: function () { return this.__path; },
                set: function (v) { v = String(v); if ((this.protocol in PORTS || this.protocol === "file:") && v.charAt(0) !== "/") v = "/" + v; this.__path = v; } },
    protocol: { get: function () { return this.__proto_; },
                set: function (v) { v = String(v).toLowerCase(); var i = v.indexOf(":"); if (i >= 0) v = v.slice(0, i); if (/^[a-z][a-z0-9+.-]*$/.test(v)) this.__proto_ = v + ":"; } },
    href: { get: function () {
              var a = this.protocol, sp = this.protocol in PORTS || this.protocol === "file:";
              if (sp || this.hostname !== "") a += "//" + (this.username ? this.username + (this.password ? ":" + this.password : "") + "@" : "") + this.host;
              return a + this.pathname + this.__search + this.hash;
            },
            set: function (v) { var u = new URL(v), k; for (k of ["protocol", "username", "password", "hostname", "port", "pathname", "hash", "__search"]) this[k] = u[k]; this.__sp = new USP(this.__search); this.__sp.__u = this; } }
  });
  URL.prototype.toString = function () { return this.href; };
  URL.prototype.toJSON = function () { return this.href; };
  URL.canParse = function (u, b) { try { new URL(u, b); return true; } catch (e) { return false; } };
  URL.parse = function (u, b) { try { return new URL(u, b); } catch (e) { return null; } };
  URL.createObjectURL = function () { return "blob:null/" + Math.random().toString(36).slice(2); };
  URL.revokeObjectURL = function () {};
  globalThis.URL = URL;

  // crypto: byte casuali dal kernel (getrandom). Senza array tipizzati: si riempie per elementi da 8 bit,
  // oppure con la larghezza dichiarata da un oggetto che abbia BYTES_PER_ELEMENT.
  globalThis.crypto = {
    getRandomValues: function (a) {
      var w = a && a.BYTES_PER_ELEMENT ? a.BYTES_PER_ELEMENT : 1, i, v;
      for (i = 0; i < a.length; i++) { v = __rand32(); a[i] = w >= 4 ? v : w === 2 ? v & 0xFFFF : v & 0xFF; }
      return a;
    },
    randomUUID: function () {
      var h = "", i, b;
      for (i = 0; i < 16; i++) {
        b = __rand32() & 255;
        if (i === 6) b = (b & 15) | 64;
        if (i === 8) b = (b & 63) | 128;
        h += (b < 16 ? "0" : "") + b.toString(16);
        if (i === 3 || i === 5 || i === 7 || i === 9) h += "-";
      }
      return h;
    }
  };

  // structuredClone: oggetti, array, Date, Map, Set, RegExp; cicli compresi
  globalThis.structuredClone = function (v) {
    var seen = new Map();
    function c(x) {
      var r, k;
      if (x === null || typeof x !== "object") {
        if (typeof x === "function" || typeof x === "symbol") { var e = new Error(String(x) + " could not be cloned."); e.name = "DataCloneError"; throw e; }
        return x;
      }
      if (seen.has(x)) return seen.get(x);
      if (x instanceof Date) { r = new Date(x.getTime()); seen.set(x, r); return r; }
      if (x instanceof RegExp) { r = new RegExp(x.source, x.flags); seen.set(x, r); return r; }
      if (x instanceof Map) { r = new Map(); seen.set(x, r); x.forEach(function (val, key) { r.set(c(key), c(val)); }); return r; }
      if (x instanceof Set) { r = new Set(); seen.set(x, r); x.forEach(function (val) { r.add(c(val)); }); return r; }
      r = Array.isArray(x) ? [] : {};
      seen.set(x, r);
      for (k of Object.keys(x)) r[k] = c(x[k]);
      return r;
    }
    return c(v);
  };
})();
// ---- Intl e toLocale*: en-US, en-GB, it, de, fr, es (le altre lingue come en-US); ora locale = UTC ----------
(function () {
  var NB = " ", NNB = " ";
  var LOC = {
    "en-US": { d: ".", g: ",", mg: 1, ord: "mdy", sep: "/", pad: 0, h12: 1, lng: "en", dt: ", ", cur: "pre", pct: "",
               ld: "{M} {d}, {y}", wd: "{W}, ", md: "{m} {d}", my: "{M} {y}" },
    "en-GB": { d: ".", g: ",", mg: 1, ord: "dmy", sep: "/", pad: 1, h12: 0, lng: "en", dt: ", ", cur: "pre", pct: "",
               ld: "{d} {M} {y}", wd: "{W}, ", md: "{d} {m}", my: "{M} {y}" },
    it: { d: ",", g: ".", mg: 2, ord: "dmy", sep: "/", pad: 0, h12: 0, lng: "it", dt: ", ", cur: "post", pct: "",
          ld: "{d} {M} {y}", wd: "{W} ", md: "{d} {m}", my: "{M} {y}" },
    de: { d: ",", g: ".", mg: 1, ord: "dmy", sep: ".", pad: 0, h12: 0, lng: "de", dt: ", ", cur: "post", pct: NB,
          ld: "{d}. {M} {y}", wd: "{W}, ", md: "{d}. {m}", my: "{M} {y}" },
    fr: { d: ",", g: NNB, mg: 1, ord: "dmy", sep: "/", pad: 1, h12: 0, lng: "fr", dt: " ", cur: "post", pct: NB,
          ld: "{d} {M} {y}", wd: "{W} ", md: "{d} {m}", my: "{M} {y}" },
    es: { d: ",", g: ".", mg: 2, ord: "dmy", sep: "/", pad: 0, h12: 0, lng: "es", dt: ", ", cur: "post", pct: NB,
          ld: "{d} de {M} de {y}", wd: "{W}, ", md: "{d} {m}", my: "{M} de {y}" }
  };
  var NAMES = {
    en: { M: "January February March April May June July August September October November December", m: "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec",
          W: "Sunday Monday Tuesday Wednesday Thursday Friday Saturday", w: "Sun Mon Tue Wed Thu Fri Sat" },
    it: { M: "gennaio febbraio marzo aprile maggio giugno luglio agosto settembre ottobre novembre dicembre", m: "gen feb mar apr mag giu lug ago set ott nov dic",
          W: "domenica lunedì martedì mercoledì giovedì venerdì sabato", w: "dom lun mar mer gio ven sab" },
    de: { M: "Januar Februar März April Mai Juni Juli August September Oktober November Dezember", m: "Jan. Feb. März Apr. Mai Juni Juli Aug. Sept. Okt. Nov. Dez.",
          W: "Sonntag Montag Dienstag Mittwoch Donnerstag Freitag Samstag", w: "So. Mo. Di. Mi. Do. Fr. Sa." },
    fr: { M: "janvier février mars avril mai juin juillet août septembre octobre novembre décembre", m: "janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.",
          W: "dimanche lundi mardi mercredi jeudi vendredi samedi", w: "dim. lun. mar. mer. jeu. ven. sam." },
    es: { M: "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre", m: "ene feb mar abr may jun jul ago sept oct nov dic",
          W: "domingo lunes martes miércoles jueves viernes sábado", w: "dom lun mar mié jue vie sáb" }
  };
  var k; for (k in NAMES) { NAMES[k].M = NAMES[k].M.split(" "); NAMES[k].m = NAMES[k].m.split(" "); NAMES[k].W = NAMES[k].W.split(" "); NAMES[k].w = NAMES[k].w.split(" "); }
  function pick(l) {
    if (Array.isArray(l)) l = l[0];
    if (l === undefined) l = typeof navigator !== "undefined" && navigator.language ? navigator.language : "en-US";
    l = String(l);
    if (LOC[l]) return [l, LOC[l]];
    var b = l.split("-")[0].toLowerCase();
    if (b === "en") return [/^en-(GB|IE|AU|NZ|IN|ZA)$/i.test(l) ? "en-GB" : "en-US", /^en-(GB|IE|AU|NZ|IN|ZA)$/i.test(l) ? LOC["en-GB"] : LOC["en-US"]];
    if (LOC[b]) return [l, LOC[b]];
    return ["en-US", LOC["en-US"]];
  }
  // ---- numeri ----
  var SYM = { EUR: "€", USD: "$", GBP: "£", JPY: "¥", CHF: "CHF", INR: "₹", CNY: "CN¥" };
  function group(s, L) {
    if (L.mg === 2 && s.length <= 4) return s;
    var o = "", i;
    for (i = 0; i < s.length; i++) { if (i && (s.length - i) % 3 === 0) o += L.g; o += s[i]; }
    return o;
  }
  function fmtNum(n, l, o) {
    var P = pick(l), L = P[1], st, mn, mx, s, neg, ip, fp, cur, sym, r;
    o = o || {}; n = Number(n);
    st = o.style || "decimal";
    if (st === "percent") n *= 100;
    if (isNaN(n)) return "NaN";
    neg = n < 0 || (n === 0 && 1 / n < 0 && false); if (neg) n = -n;
    cur = st === "currency" ? String(o.currency || "USD").toUpperCase() : null;
    mn = o.minimumFractionDigits !== undefined ? +o.minimumFractionDigits : cur ? (cur === "JPY" ? 0 : 2) : 0;
    mx = o.maximumFractionDigits !== undefined ? +o.maximumFractionDigits : Math.max(mn, cur ? (cur === "JPY" ? 0 : 2) : st === "percent" ? 0 : 3);
    if (mx < mn) mx = mn;
    if (!isFinite(n)) s = "∞";
    else {
      if (o.maximumSignificantDigits !== undefined) { s = Number(n.toPrecision(+o.maximumSignificantDigits)).toFixed(20).replace(/\.?0+$/, ""); }
      else s = (Math.round(n * Math.pow(10, mx)) / Math.pow(10, mx)).toFixed(mx);
      r = s.split("."); ip = r[0]; fp = r[1] || "";
      while (fp.length > mn && fp.charAt(fp.length - 1) === "0") fp = fp.slice(0, -1);
      if (o.minimumIntegerDigits) while (ip.length < o.minimumIntegerDigits) ip = "0" + ip;
      s = (o.useGrouping === false ? ip : group(ip, L)) + (fp ? L.d + fp : "");
    }
    if (neg && s.replace(/[0.,\s]/g, "") !== "") s = "-" + s;
    if (st === "percent") return s + L.pct + "%";
    if (cur) {
      sym = o.currencyDisplay === "code" ? cur : SYM[cur] || cur;
      if (P[0] === "en-US" && cur !== "USD" && !SYM[cur]) sym = cur + NB;
      return L.cur === "pre" ? (s.charAt(0) === "-" ? "-" + sym + s.slice(1) : sym + s) : s + NB + sym;
    }
    return s;
  }
  Number.prototype.toLocaleString = function (l, o) { return fmtNum(this, l, o); };
  // ---- date ----
  function fmtDate(d, l, o, def) {
    var P = pick(l), L = P[1], N = NAMES[L.lng], t = d instanceof Date ? d.getTime() : Number(d), x, y, mo, da, wd, out = [], ds = "", ts = "", h, pm, mi, se, h12, hasD, hasT;
    if (isNaN(t)) return "Invalid Date";
    o = o || {};
    hasD = o.year || o.month || o.day || o.weekday; hasT = o.hour || o.minute || o.second;
    if (o.dateStyle || o.timeStyle) {
      o = { year: o.dateStyle ? "numeric" : undefined, month: o.dateStyle === "long" || o.dateStyle === "full" ? "long" : o.dateStyle === "medium" ? "short" : o.dateStyle ? "numeric" : undefined,
            day: o.dateStyle ? "numeric" : undefined, weekday: o.dateStyle === "full" ? "long" : undefined,
            hour: o.timeStyle ? "numeric" : undefined, minute: o.timeStyle ? "2-digit" : undefined, second: o.timeStyle && o.timeStyle !== "short" ? "2-digit" : undefined };
      hasD = o.year; hasT = o.hour;
    }
    if (!hasD && !hasT) {
      if (def !== "time") { o.year = "numeric"; o.month = "numeric"; o.day = "numeric"; hasD = 1; }
      if (def === "time" || def === "all") { o.hour = "numeric"; o.minute = "2-digit"; o.second = "2-digit"; hasT = 1; }
    }
    x = new Date(t); y = x.getUTCFullYear(); mo = x.getUTCMonth(); da = x.getUTCDate(); wd = x.getUTCDay();
    if (hasD) {
      var Y = o.year === "2-digit" ? __p2(y % 100) : String(y), Dd = o.day === "2-digit" ? __p2(da) : String(da);
      if (o.month === "long" || o.month === "short" || o.month === "narrow") {
        var Mn = o.month === "long" ? N.M[mo] : o.month === "short" ? N.m[mo] : N.M[mo].charAt(0).toUpperCase();
        if (o.day && o.year) ds = L.ld.replace("{y}", Y);
        else if (o.day) ds = L.md;
        else if (o.year) ds = L.my.replace("{y}", Y);
        else ds = "{M}";
        ds = ds.replace("{M}", Mn).replace("{m}", Mn).replace("{d}", Dd);
        if (o.weekday) ds = L.wd.replace("{W}", o.weekday === "long" ? N.W[wd] : N.w[wd]) + ds;
      } else {
        var Mm = o.month === "2-digit" || (L.pad && o.month) ? __p2(mo + 1) : String(mo + 1);
        if (L.pad && o.day) Dd = __p2(da);
        var parts = { d: o.day ? Dd : null, m: o.month ? Mm : null, y: o.year ? Y : null };
        ds = L.ord.split("").map(function (c) { return parts[c]; }).filter(function (v) { return v !== null; }).join(L.sep);
        if (o.weekday) ds = (o.weekday === "long" ? N.W[wd] : N.w[wd]) + (ds ? ", " + ds : "");
      }
    }
    if (hasT) {
      h = x.getUTCHours(); mi = x.getUTCMinutes(); se = x.getUTCSeconds();
      h12 = o.hour12 !== undefined ? o.hour12 : o.hourCycle ? /h1[12]/.test(o.hourCycle) : L.h12;
      var hs;
      if (h12) { pm = h >= 12; hs = String(h % 12 === 0 ? 12 : h % 12); if (o.hour === "2-digit") hs = __p2(+hs); }
      else hs = __p2(h);
      ts = o.hour ? hs : "";
      if (o.minute) ts += (ts ? ":" : "") + __p2(mi);
      if (o.second) ts += (ts ? ":" : "") + __p2(se);
      if (h12 && o.hour) ts += " " + (pm ? "PM" : "AM");
    }
    return ds && ts ? ds + L.dt + ts : ds || ts;
  }
  Date.prototype.toLocaleDateString = function (l, o) { return fmtDate(this, l, Object.assign({}, o), "date"); };
  Date.prototype.toLocaleTimeString = function (l, o) { return fmtDate(this, l, Object.assign({}, o), "time"); };
  Date.prototype.toLocaleString = function (l, o) { return fmtDate(this, l, Object.assign({}, o), "all"); };
  // ---- Intl ----
  function DTF(l, o) { if (!(this instanceof DTF)) return new DTF(l, o); this.__l = pick(l)[0]; this.__o = Object.assign({}, o); }
  DTF.prototype.format = function (d) { return fmtDate(d === undefined ? new Date() : d, this.__l, Object.assign({}, this.__o), "date"); };
  DTF.prototype.formatToParts = function (d) { return [{ type: "literal", value: this.format(d) }]; };
  DTF.prototype.formatRange = function (a, b) { return this.format(a) + " – " + this.format(b); };
  DTF.prototype.resolvedOptions = function () { return Object.assign({ locale: this.__l, calendar: "gregory", numberingSystem: "latn", timeZone: "UTC" }, this.__o); };
  function NF(l, o) { if (!(this instanceof NF)) return new NF(l, o); this.__l = pick(l)[0]; this.__o = Object.assign({}, o); }
  NF.prototype.format = function (n) { return fmtNum(n, this.__l, this.__o); };
  NF.prototype.formatToParts = function (n) { return [{ type: "literal", value: this.format(n) }]; };
  NF.prototype.resolvedOptions = function () { return Object.assign({ locale: this.__l, numberingSystem: "latn", style: "decimal" }, this.__o); };
  function PR(l, o) { if (!(this instanceof PR)) throw new TypeError("Constructor Intl.PluralRules requires 'new'"); this.__l = pick(l)[0]; this.__o = o || {}; }
  PR.prototype.select = function (n) {
    n = Number(n);
    if (this.__o.type === "ordinal") { if (this.__l.slice(0, 2) !== "en") return "other"; var a = n % 10, b = n % 100; return a === 1 && b !== 11 ? "one" : a === 2 && b !== 12 ? "two" : a === 3 && b !== 13 ? "few" : "other"; }
    if (this.__l === "fr") return n >= 0 && n < 2 ? "one" : "other";
    return n === 1 ? "one" : "other";
  };
  PR.prototype.resolvedOptions = function () { return { locale: this.__l, type: this.__o.type || "cardinal" }; };
  var REL = {
    en: { s: ["second", "seconds"], mi: ["minute", "minutes"], h: ["hour", "hours"], d: ["day", "days"], w: ["week", "weeks"], mo: ["month", "months"], q: ["quarter", "quarters"], y: ["year", "years"],
          fut: "in {n} {u}", past: "{n} {u} ago", auto: { d: ["yesterday", "today", "tomorrow"], y: ["last year", "this year", "next year"], mo: ["last month", "this month", "next month"], w: ["last week", "this week", "next week"] } },
    it: { s: ["secondo", "secondi"], mi: ["minuto", "minuti"], h: ["ora", "ore"], d: ["giorno", "giorni"], w: ["settimana", "settimane"], mo: ["mese", "mesi"], q: ["trimestre", "trimestri"], y: ["anno", "anni"],
          fut: "tra {n} {u}", past: "{n} {u} fa", auto: { d: ["ieri", "oggi", "domani"], y: ["anno scorso", "quest’anno", "anno prossimo"], mo: ["mese scorso", "questo mese", "mese prossimo"], w: ["settimana scorsa", "questa settimana", "settimana prossima"] } }
  };
  var UNIT = { second: "s", seconds: "s", minute: "mi", minutes: "mi", hour: "h", hours: "h", day: "d", days: "d", week: "w", weeks: "w", month: "mo", months: "mo", quarter: "q", quarters: "q", year: "y", years: "y" };
  function RTF(l, o) { if (!(this instanceof RTF)) throw new TypeError("Constructor Intl.RelativeTimeFormat requires 'new'"); this.__l = pick(l); this.__o = o || {}; }
  RTF.prototype.format = function (v, u) {
    var R = REL[this.__l[1].lng] || REL.en, k = UNIT[u], n = Number(v), a;
    if (!k) throw new RangeError("Invalid unit argument for format() '" + u + "'");
    if (this.__o.numeric === "auto" && R.auto[k] && (n === -1 || n === 0 || n === 1)) return R.auto[k][n + 1];
    a = Math.abs(n);
    return (n < 0 || (n === 0 && 1 / n < 0) ? R.past : R.fut).replace("{n}", fmtNum(a, this.__l[0])).replace("{u}", R[k][a === 1 ? 0 : 1]);
  };
  function COL(l, o) { if (!(this instanceof COL)) return new COL(l, o); this.__o = o || {}; var t = this; this.compare = function (a, b) {
    a = String(a); b = String(b);
    if (t.__o.sensitivity === "base" || t.__o.sensitivity === "accent") { a = a.toLowerCase(); b = b.toLowerCase(); }
    if (t.__o.numeric) { var x = /^\d+/.exec(a), y = /^\d+/.exec(b); if (x && y && +x[0] !== +y[0]) return +x[0] < +y[0] ? -1 : 1; }
    return a.localeCompare(b);
  }; }
  COL.prototype.resolvedOptions = function () { return { locale: "en-US", sensitivity: this.__o.sensitivity || "variant" }; };
  function LF(l, o) { if (!(this instanceof LF)) throw new TypeError("Constructor Intl.ListFormat requires 'new'"); this.__l = pick(l)[1].lng; this.__o = o || {}; }
  LF.prototype.format = function (a) {
    a = Array.from(a).map(String);
    var w = this.__o.type === "disjunction" ? { en: "or", it: "o", de: "oder", fr: "ou", es: "o" } : { en: "and", it: "e", de: "und", fr: "et", es: "y" }, c = w[this.__l] || "and";
    if (a.length < 2) return a.join("");
    return a.slice(0, -1).join(", ") + (this.__l === "en" && a.length > 2 ? "," : "") + " " + c + " " + a[a.length - 1];
  };
  globalThis.Intl = { DateTimeFormat: DTF, NumberFormat: NF, PluralRules: PR, RelativeTimeFormat: RTF, Collator: COL, ListFormat: LF,
    getCanonicalLocales: function (l) { return l === undefined ? [] : [].concat(l).map(String); },
    supportedValuesOf: function () { return []; } };
  DTF.supportedLocalesOf = NF.supportedLocalesOf = PR.supportedLocalesOf = RTF.supportedLocalesOf = COL.supportedLocalesOf = LF.supportedLocalesOf =
    function (l) { return [].concat(l === undefined ? [] : l).map(String); };
})();
Object.seal = Object.preventExtensions = function (o) { return o; };
Object.isSealed = function (o) { return false; };
Object.isExtensible = function (o) { return (typeof o === "object" && o !== null) || typeof o === "function"; };
// ---- oggetti involucro: new Number(3), new String("a"), new Boolean(false) ----------------------------
// I costruttori nativi restituiscono un primitivo e new teneva solo l'oggetto vuoto: valueOf restituiva
// l'oggetto stesso e Number(new Number(3)) andava in ricorsione infinita. Il primitivo sta in una chiave simbolo.
(function () {
  var PV = Symbol("primitivo");
  function wrap(N, conv, P) {
    var W = function () {
      var v = conv(arguments);
      if (this instanceof W && !(PV in this)) { this[PV] = v; if (typeof v === "string") this.length = v.length; return this; }
      return v;
    };
    var ks = Object.getOwnPropertyNames(N), i;
    for (i = 0; i < ks.length; i++) if (ks[i] !== "prototype" && ks[i] !== "length" && ks[i] !== "name") W[ks[i]] = N[ks[i]];
    W.prototype = P; P.constructor = W;
    return W;
  }
  function prim(t) { return function () { return (typeof this === "object" || typeof this === "function") && this !== null && PV in this ? this[PV] : this; }; }
  var N0 = Number, S0 = String, B0 = Boolean, nts = __NP.toString;
  function n0(x) {                       // anche "0b101" e "0o17"
    if (typeof x === "string") { var t = x.trim(), c = t.charAt(1); if (t.charAt(0) === "0" && (c === "b" || c === "B" || c === "o" || c === "O")) return /^0[bB][01]+$/.test(t) ? parseInt(t.slice(2), 2) : /^0[oO][0-7]+$/.test(t) ? parseInt(t.slice(2), 8) : NaN; }
    return N0(x);
  }
  globalThis.Number = wrap(N0, function (a) { return a.length ? (typeof a[0] === "bigint" ? N0(a[0]) : n0(a[0])) : 0; }, __NP);
  globalThis.String = wrap(S0, function (a) { return a.length ? (typeof a[0] === "symbol" ? "Symbol(" + __symDesc(a[0]) + ")" : S0(a[0])) : ""; }, __SP);
  globalThis.Boolean = wrap(B0, function (a) { return B0(a[0]); }, Boolean.prototype);
  __NP.valueOf = prim();
  __NP.toString = function (r) { return nts.call(__NP.valueOf.call(this), r); };
  __SP.valueOf = __SP.toString = prim();
  Boolean.prototype.valueOf = prim();
  Boolean.prototype.toString = function () { return Boolean.prototype.valueOf.call(this) ? "true" : "false"; };
})();
// ---- ArrayBuffer, array tipizzati, DataView, TextEncoder/TextDecoder -------------------------------------
// Gli elementi sono letti e scritti in modo nativo (jsval.asm: get_index/set_index con conversione nel tipo).
(function () {
  var KINDS = [["Int8", 1], ["Uint8", 1], ["Uint8Clamped", 1], ["Int16", 2], ["Uint16", 2], ["Int32", 4], ["Uint32", 4], ["Float32", 4], ["Float64", 8]];
  function toIndex(v, what) {
    var n = v === undefined ? 0 : Math.trunc(Number(v));
    if (n !== n) n = 0;
    if (n < 0 || n > 1073741824) throw new RangeError("Invalid " + what + ": " + v);
    return n;
  }
  function isAB(x) { return x !== null && typeof x === "object" && __abLen(x) >= 0; }
  function isTA(x) { return x !== null && typeof x === "object" && __taInfo(x, 2) !== undefined; }
  function ArrayBuffer(n) {
    if (!(this instanceof ArrayBuffer)) throw new TypeError("Constructor ArrayBuffer requires 'new'");
    return __abNew(toIndex(n, "array buffer length"), ArrayBuffer.prototype);
  }
  Object.defineProperty(ArrayBuffer.prototype, "byteLength", { get: function () { return __abLen(this); } });
  ArrayBuffer.prototype.slice = function (b, e) {
    var n = __abLen(this), r;
    b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n);
    r = new ArrayBuffer(Math.max(0, e - b));
    __abCopy(r, 0, this, b, Math.max(0, e - b));
    return r;
  };
  ArrayBuffer.isView = function (x) { return isTA(x) || x instanceof DataView; };
  globalThis.ArrayBuffer = ArrayBuffer;
  // il prototipo comune: molti metodi sono quelli generici di Array (funzionano su ogni oggetto con length)
  function TA() { throw new TypeError("Abstract class TypedArray not directly constructable"); }
  var P = TA.prototype, AP = Array.prototype;
  ["forEach", "indexOf", "lastIndexOf", "includes", "join", "reduce", "reduceRight", "every", "some", "find", "findIndex",
   "findLast", "findLastIndex", "at", "keys", "values", "entries", "reverse"].forEach(function (m) { if (AP[m]) P[m] = AP[m]; });
  P[Symbol.iterator] = P.values;
  P.toString = function () { return AP.join.call(this, ","); };
  P.toLocaleString = P.toString;
  function same(t, n) { return new t.constructor(n); }
  P.fill = function (v, b, e) { var n = this.length, i; b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n); for (i = b; i < e; i++) this[i] = v; return this; };
  P.set = function (src, off) {
    var o = off === undefined ? 0 : Math.trunc(Number(off)), n, i, tmp;
    if (o < 0) throw new RangeError("offset is out of bounds");
    if (isTA(src) && __taInfo(src, 2) === __taInfo(this, 2)) {       // stesso tipo: byte per byte (anche sovrapposti)
      if (o + src.length > this.length) throw new RangeError("offset is out of bounds");
      var es = this.BYTES_PER_ELEMENT;
      __abCopy(__taInfo(this, 0), __taInfo(this, 1) + o * es, __taInfo(src, 0), __taInfo(src, 1), src.length * es);
      return;
    }
    n = __len(Object(src));
    if (o + n > this.length) throw new RangeError("offset is out of bounds");
    tmp = isTA(src) ? AP.slice.call(src) : src;
    for (i = 0; i < n; i++) this[o + i] = tmp[i];
  };
  P.subarray = function (b, e) {
    var n = this.length, es = this.BYTES_PER_ELEMENT;
    b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n);
    return new this.constructor(__taInfo(this, 0), __taInfo(this, 1) + b * es, Math.max(0, e - b));
  };
  P.slice = function (b, e) {
    var n = this.length, r, es = this.BYTES_PER_ELEMENT;
    b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n);
    r = same(this, Math.max(0, e - b));
    if (e > b) __abCopy(__taInfo(r, 0), 0, __taInfo(this, 0), __taInfo(this, 1) + b * es, (e - b) * es);
    return r;
  };
  P.map = function (f, t) { var n = this.length, r = same(this, n), i; for (i = 0; i < n; i++) r[i] = f.call(t, this[i], i, this); return r; };
  P.filter = function (f, t) { var a = [], i; for (i = 0; i < this.length; i++) if (f.call(t, this[i], i, this)) a.push(this[i]); var r = same(this, a.length); r.set(a); return r; };
  P.sort = function (cmp) {
    var a = AP.slice.call(this), i;
    a.sort(cmp || function (x, y) { return x < y ? -1 : x > y ? 1 : x === y ? (x === 0 && 1 / x < 0 ? -1 : 0) : x !== x ? 1 : -1; });
    for (i = 0; i < a.length; i++) this[i] = a[i];
    return this;
  };
  P.copyWithin = function (t, b, e) {
    var n = this.length, es = this.BYTES_PER_ELEMENT, cnt;
    t = __clampIdx(t, n, 0); b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n);
    cnt = Math.min(e - b, n - t);
    if (cnt > 0) __abCopy(__taInfo(this, 0), __taInfo(this, 1) + t * es, __taInfo(this, 0), __taInfo(this, 1) + b * es, cnt * es);
    return this;
  };
  P.toReversed = function () { return same(this, 0).constructor.from(AP.slice.call(this).reverse()); };
  Object.defineProperty(P, "buffer", { get: function () { return __taInfo(this, 0); } });
  Object.defineProperty(P, "byteOffset", { get: function () { return __taInfo(this, 1); } });
  Object.defineProperty(P, "byteLength", { get: function () { return this.length * this.BYTES_PER_ELEMENT; } });
  KINDS.forEach(function (k, kind) {
    var name = k[0] + "Array", es = k[1];
    var C = function (a, off, len) {
      var n, buf, o, i, src;
      if (!(this instanceof C)) throw new TypeError("Constructor " + name + " requires 'new'");
      if (isAB(a)) {                                          // una vista su un buffer esistente
        o = off === undefined ? 0 : toIndex(off, "offset");
        if (o % es) throw new RangeError("start offset of " + name + " should be a multiple of " + es);
        if (len === undefined) {
          if ((__abLen(a) - o) % es) throw new RangeError("byte length of " + name + " should be a multiple of " + es);
          n = (__abLen(a) - o) / es;
        } else n = toIndex(len, "typed array length");
        if (n < 0 || o + n * es > __abLen(a)) throw new RangeError("Invalid typed array length: " + n);
        return __taNew(kind, a, o, n, C.prototype);
      }
      if (a === undefined || a === null || typeof a !== "object") {   // una lunghezza
        n = toIndex(a, "typed array length");
        return __taNew(kind, __abNew(n * es, ArrayBuffer.prototype), 0, n, C.prototype);
      }
      src = isTA(a) ? a : (typeof a.length === "number" ? a : Array.from(a));   // da un array, un tipizzato, un iterabile
      n = __len(src);
      buf = __taNew(kind, __abNew(n * es, ArrayBuffer.prototype), 0, n, C.prototype);
      for (i = 0; i < n; i++) buf[i] = src[i];
      return buf;
    };
    C.prototype = Object.create(P);
    C.prototype.constructor = C;
    C.prototype.BYTES_PER_ELEMENT = es;
    C.BYTES_PER_ELEMENT = es;
    Object.defineProperty(C, "name", { value: name });
    C.from = function (x, f, t) { var a = Array.from(x), r = new C(a.length), i; for (i = 0; i < a.length; i++) r[i] = f ? f.call(t, a[i], i) : a[i]; return r; };
    C.of = function () { return C.from(arguments); };
    globalThis[name] = C;
  });
  // DataView
  function DataView(b, off, len) {
    if (!(this instanceof DataView)) throw new TypeError("Constructor DataView requires 'new'");
    if (!isAB(b)) throw new TypeError("First argument to DataView constructor must be an ArrayBuffer");
    var o = toIndex(off, "offset"), n = len === undefined ? __abLen(b) - o : toIndex(len, "length");
    if (o + n > __abLen(b) || n < 0) throw new RangeError("Invalid DataView length " + n);
    this.__b = b; this.__o = o; this.__n = n;
  }
  Object.defineProperty(DataView.prototype, "buffer", { get: function () { return this.__b; } });
  Object.defineProperty(DataView.prototype, "byteOffset", { get: function () { return this.__o; } });
  Object.defineProperty(DataView.prototype, "byteLength", { get: function () { return this.__n; } });
  KINDS.forEach(function (k, kind) {
    if (k[0] === "Uint8Clamped") return;
    var es = k[1];
    function at(dv, i) { i = toIndex(i, "offset"); if (i + es > dv.__n) throw new RangeError("Offset is outside the bounds of the DataView"); return dv.__o + i; }
    DataView.prototype["get" + k[0]] = function (i, le) { return __dv(this.__b, at(this, i), kind, !!le); };
    DataView.prototype["set" + k[0]] = function (i, v, le) { __dv(this.__b, at(this, i), kind, !!le, v); };
  });
  globalThis.DataView = DataView;
  // TextEncoder / TextDecoder (UTF-8)
  function TextEncoder() {}
  TextEncoder.prototype.encoding = "utf-8";
  TextEncoder.prototype.encode = function (s) {
    s = s === undefined ? "" : String(s);
    if (typeof __utf8enc === "function" && !/[\uD800-\uDFFF]/.test(s)) return new Uint8Array(__utf8enc(s, ArrayBuffer.prototype));
    var out = [], i, c, d;
    for (i = 0; i < s.length; i++) {
      c = s.charCodeAt(i);
      if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length && (d = s.charCodeAt(i + 1)) >= 0xDC00 && d < 0xE000) { c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00); i++; }
      else if (c >= 0xD800 && c < 0xE000) c = 0xFFFD;
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xC0 | c >> 6, 0x80 | c & 63);
      else if (c < 0x10000) out.push(0xE0 | c >> 12, 0x80 | c >> 6 & 63, 0x80 | c & 63);
      else out.push(0xF0 | c >> 18, 0x80 | c >> 12 & 63, 0x80 | c >> 6 & 63, 0x80 | c & 63);
    }
    return Uint8Array.from(out);
  };
  function TextDecoder(label) { this.encoding = "utf-8"; }
  TextDecoder.prototype.decode = function (b) {
    if (b === undefined) return "";
    var u = isAB(b) ? new Uint8Array(b) : (isTA(b) ? new Uint8Array(__taInfo(b, 0), __taInfo(b, 1), b.byteLength) : (b instanceof DataView ? new Uint8Array(b.buffer, b.byteOffset, b.byteLength) : b));
    if (typeof __utf8dec === "function" && (u instanceof Uint8Array)) {          // veloce: nativo, se UTF-8 valido
      var off = u.byteOffset, len = u.length;
      if (len >= 3 && u[0] === 0xEF && u[1] === 0xBB && u[2] === 0xBF) { off += 3; len -= 3; }
      var fast = __utf8dec(u.buffer, off, len);
      if (fast !== null) return fast;
    }
    var s = [], i = 0, n = u.length, c, k, cp;
    if (n >= 3 && u[0] === 0xEF && u[1] === 0xBB && u[2] === 0xBF) i = 3;
    while (i < n) {
      c = u[i++];
      if (c < 0x80) { s.push(c); continue; }
      k = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : -1;
      if (k < 0 || i + k > n) { s.push(0xFFFD); continue; }
      cp = c & (0x3F >> k);
      for (var j = 0; j < k; j++) { if ((u[i] & 0xC0) !== 0x80) { cp = -1; break; } cp = cp << 6 | u[i++] & 63; }
      if (cp < 0) { s.push(0xFFFD); continue; }
      if (cp > 0xFFFF) { cp -= 0x10000; s.push(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023)); } else s.push(cp);
    }
    var r = [], q;
    for (q = 0; q < s.length; q += 4096) r.push(String.fromCharCode.apply(null, s.slice(q, q + 4096)));
    return r.join("");
  };
  globalThis.TextEncoder = TextEncoder; globalThis.TextDecoder = TextDecoder;
})();
// Symbol.toStringTag dei costruttori (Object.prototype.toString.call(new Map) = "[object Map]")
(function () {
  var T = Symbol.toStringTag, l = ["Map", "Set", "WeakMap", "WeakSet", "Promise", "ArrayBuffer", "DataView", "WeakRef",
    "FinalizationRegistry", "Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array", "Int32Array",
    "Uint32Array", "Float32Array", "Float64Array", "BigInt64Array", "BigUint64Array", "SharedArrayBuffer"], i, C;
  for (i = 0; i < l.length; i++) { C = globalThis[l[i]]; if (typeof C === "function" && C.prototype) Object.defineProperty(C.prototype, T, { value: l[i], configurable: true }); }
  Math[T] = "Math"; JSON[T] = "JSON";
})();

// ---- ES2022-2025: metodi mancanti (indagine del 4/12) -------------------------------------------------------
(function () {
  var AP = Array.prototype, def = function (o, k, f) { if (!o[k]) Object.defineProperty(o, k, { value: f, writable: true, configurable: true }); };
  def(AP, "findLastIndex", function (f, t) { for (var i = this.length - 1; i >= 0; i--) if (f.call(t, this[i], i, this)) return i; return -1; });
  def(AP, "copyWithin", function (t, b, e) {
    var n = this.length, i, c;
    t = __clampIdx(t, n, 0); b = __clampIdx(b, n, 0); e = __clampIdx(e, n, n); c = Math.min(e - b, n - t);
    if (b < t && t < b + c) for (i = c - 1; i >= 0; i--) this[t + i] = this[b + i]; else for (i = 0; i < c; i++) this[t + i] = this[b + i];
    return this;
  });
  def(Array, "fromAsync", async function (it, f, th) {
    var r = [], i = 0;
    if (it != null && it[Symbol.asyncIterator]) { for await (var v of it) r.push(f ? await f.call(th, v, i++) : v); }
    else for (var w of Array.from(it)) { w = await w; r.push(f ? await f.call(th, w, i++) : w); }
    return r;
  });
  def(AP, "toSorted", function (f) { if (f !== undefined && typeof f !== "function") throw new TypeError("The comparison function must be either a function or undefined"); return AP.slice.call(this).sort(f); });
  def(AP, "toReversed", function () { var n = this.length, r = new Array(n), i; for (i = 0; i < n; i++) r[i] = this[n - 1 - i]; return r; });
  def(AP, "toSpliced", function () { var r = AP.slice.call(this); AP.splice.apply(r, arguments); return r; });
  def(AP, "with", function (i, v) { var n = this.length, k = Math.trunc(Number(i)) || 0; if (k < 0) k += n; if (k < 0 || k >= n) throw new RangeError("Invalid index : " + i); var r = AP.slice.call(this); r[k] = v; return r; });
  if (!Symbol.unscopables) Symbol.unscopables = "\x02Symbol.unscopables\x03w";
  if (!Symbol.match) { Symbol.match = "\x02Symbol.match\x03w"; Symbol.matchAll = "\x02Symbol.matchAll\x03w"; Symbol.replace = "\x02Symbol.replace\x03w"; Symbol.search = "\x02Symbol.search\x03w"; Symbol.split = "\x02Symbol.split\x03w"; Symbol.isConcatSpreadable = "\x02Symbol.isConcatSpreadable\x03w"; }
  def(Object, "hasOwn", function (o, k) { if (o == null) throw new TypeError("Cannot convert undefined or null to object"); return Object.prototype.hasOwnProperty.call(o, k); });
  def(Object, "groupBy", function (it, f) { var r = Object.create(null), i = 0; for (var v of it) { var k = f(v, i++); k = typeof k === "symbol" ? k : String(k); (r[k] || (r[k] = [])).push(v); } return r; });
  def(Map, "groupBy", function (it, f) { var r = new Map(), i = 0; for (var v of it) { var k = f(v, i++); if (!r.has(k)) r.set(k, []); r.get(k).push(v); } return r; });
  def(Promise, "withResolvers", function () { var a, b, p = new this(function (x, y) { a = x; b = y; }); return { promise: p, resolve: a, reject: b }; });
  def(Promise, "try", function (f) { var a = AP.slice.call(arguments, 1); return new Promise(function (r) { r(f.apply(undefined, a)); }); });
  // AggregateError, e Promise.any che la usa
  function AggregateError(errs, msg, opt) {
    var e = new Error(msg === undefined ? "" : msg, opt); Object.setPrototypeOf(e, new.target ? new.target.prototype : AggregateError.prototype);
    e.errors = Array.from(errs); return e;
  }
  AggregateError.prototype = Object.create(Error.prototype);
  AggregateError.prototype.constructor = AggregateError; AggregateError.prototype.name = "AggregateError"; AggregateError.prototype.message = "";
  globalThis.AggregateError = AggregateError;
  Promise.any = function (it) {
    var items = Array.from(it), P = this;
    return new P(function (resolve, reject) {
      var left = items.length, errs = [];
      if (left === 0) { reject(new AggregateError([], "All promises were rejected")); return; }
      items.forEach(function (p, i) { P.resolve(p).then(resolve, function (e) { errs[i] = e; if (--left === 0) reject(new AggregateError(errs, "All promises were rejected")); }); });
    });
  };
  // stringhe
  var SP = String.prototype;
  def(SP, "isWellFormed", function () { var s = String(this), i, c; for (i = 0; i < s.length; i++) { c = s.charCodeAt(i); if (c >= 0xD800 && c <= 0xDBFF) { var d = s.charCodeAt(i + 1); if (d >= 0xDC00 && d <= 0xDFFF) { i++; continue; } return false; } if (c >= 0xDC00 && c <= 0xDFFF) return false; } return true; });
  def(SP, "toWellFormed", function () { var s = String(this), r = "", i, c; for (i = 0; i < s.length; i++) { c = s.charCodeAt(i); if (c >= 0xD800 && c <= 0xDBFF) { var d = s.charCodeAt(i + 1); if (d >= 0xDC00 && d <= 0xDFFF) { r += s[i] + s[i + 1]; i++; continue; } r += "�"; } else if (c >= 0xDC00 && c <= 0xDFFF) r += "�"; else r += s[i]; } return r; });
  // Symbol.prototype.description e toString (i simboli sono stringhe che cominciano col byte 2)
  Object.defineProperty(SP, "description", { configurable: true, get: function () { var s = this; if (typeof s !== "symbol") return undefined; var i = __indexOf(s, "\x03", 0); return i < 0 ? undefined : __slice(s, 1, i); } });
  // confronto secondo la lingua (come ICU per l'alfabeto latino): lettere di base, poi accenti, poi minuscole prima
  var ACC = "àáâãäåāăąçćčďèéêëēėęěìíîïīįñńňòóôõöøōőùúûüūůűųýÿžźżśšşłđ", BAS = "aaaaaaaaacccdeeeeeeeeiiiiiinnnoooooooouuuuuuuuyyzzzsssld";
  function base(s) { var r = "", i, c, k; s = s.toLowerCase(); for (i = 0; i < s.length; i++) { c = s[i]; k = ACC.indexOf(c); r += k >= 0 ? BAS[k] : c === "ß" ? "ss" : c; } return r; }
  function cmp3(a, b) { return a < b ? -1 : a > b ? 1 : 0; }
  SP.localeCompare = function (o, loc, opt) {
    var a = String(this), b = String(o), r, sens = opt && opt.sensitivity;
    if (opt && opt.numeric) { var x = /^\d+/.exec(a), y = /^\d+/.exec(b); if (x && y && +x[0] !== +y[0]) return +x[0] < +y[0] ? -1 : 1; }
    var ba = base(a), bb = base(b);
    var pa = ba.replace(/[^0-9a-z]/g, ""), pb = bb.replace(/[^0-9a-z]/g, "");    // la punteggiatura conta per ultima
    r = cmp3(pa, pb); if (r || sens === "base") return r;
    r = cmp3(ba, bb); if (r) return r;
    r = cmp3(a.toLowerCase(), b.toLowerCase()); if (r || sens === "accent") return r;
    for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return a[i] === a[i].toLowerCase() ? -1 : 1;
    return cmp3(a, b);
  };
  // WeakMap/WeakSet con valori iniziali; WeakRef, FinalizationRegistry (la raccolta non avvisa mai)
  var WM = WeakMap, WS = WeakSet;
  globalThis.WeakMap = class WeakMap extends WM { constructor(it) { super(); if (it != null) for (var e of it) this.set(e[0], e[1]); } };
  globalThis.WeakSet = class WeakSet extends WS { constructor(it) { super(); if (it != null) for (var e of it) this.add(e); } };
  globalThis.WeakRef = class WeakRef { constructor(o) { this._o = o; } deref() { return this._o; } };
  globalThis.FinalizationRegistry = class FinalizationRegistry { constructor(f) { this._f = f; } register() { } unregister() { return false; } };
  // metodi nuovi di Set (ES2025)
  var S = Set.prototype;
  def(S, "union", function (o) { var r = new Set(this); for (var v of o.keys()) r.add(v); return r; });
  def(S, "intersection", function (o) { var r = new Set(); for (var v of this) if (o.has(v)) r.add(v); return r; });
  def(S, "difference", function (o) { var r = new Set(); for (var v of this) if (!o.has(v)) r.add(v); return r; });
  def(S, "symmetricDifference", function (o) { var r = new Set(this); for (var v of o.keys()) { if (this.has(v)) r.delete(v); else r.add(v); } return r; });
  def(S, "isSubsetOf", function (o) { for (var v of this) if (!o.has(v)) return false; return true; });
  def(S, "isSupersetOf", function (o) { for (var v of o.keys()) if (!this.has(v)) return false; return true; });
  def(S, "isDisjointFrom", function (o) { for (var v of this) if (o.has(v)) return false; return true; });
  // helper degli iteratori (ES2025): Iterator.prototype eredita da tutti gli iteratori che il prelude crea
  function Iterator() { }
  var IP = Iterator.prototype;
  IP[Symbol.iterator] = function () { return this; };
  function mk(next) { var it = Object.create(IP); it.next = next; return it; }
  def(IP, "map", function (f) { var s = this, i = 0; return mk(function () { var r = s.next(); return r.done ? r : { value: f(r.value, i++), done: false }; }); });
  def(IP, "filter", function (f) { var s = this, i = 0; return mk(function () { for (;;) { var r = s.next(); if (r.done || f(r.value, i++)) return r; } }); });
  def(IP, "take", function (n) { var s = this; return mk(function () { if (n-- <= 0) { if (s.return) s.return(); return { value: undefined, done: true }; } return s.next(); }); });
  def(IP, "drop", function (n) { var s = this; return mk(function () { while (n > 0) { n--; var q = s.next(); if (q.done) return q; } return s.next(); }); });
  def(IP, "flatMap", function (f) { var s = this, inner = null, i = 0; return mk(function () { for (;;) { if (inner) { var q = inner.next(); if (!q.done) return q; inner = null; } var r = s.next(); if (r.done) return r; inner = f(r.value, i++)[Symbol.iterator](); } }); });
  def(IP, "toArray", function () { var a = [], r; while (!(r = this.next()).done) a.push(r.value); return a; });
  def(IP, "forEach", function (f) { var r, i = 0; while (!(r = this.next()).done) f(r.value, i++); });
  def(IP, "reduce", function (f, acc) { var r, i = 0; if (arguments.length < 2) { r = this.next(); if (r.done) throw new TypeError("Reduce of empty iterator with no initial value"); acc = r.value; i = 1; } while (!(r = this.next()).done) acc = f(acc, r.value, i++); return acc; });
  def(IP, "some", function (f) { var r, i = 0; while (!(r = this.next()).done) if (f(r.value, i++)) { if (this.return) this.return(); return true; } return false; });
  def(IP, "every", function (f) { var r, i = 0; while (!(r = this.next()).done) if (!f(r.value, i++)) { if (this.return) this.return(); return false; } return true; });
  def(IP, "find", function (f) { var r, i = 0; while (!(r = this.next()).done) if (f(r.value, i++)) { if (this.return) this.return(); return r.value; } return undefined; });
  Iterator.from = function (o) { var it = o[Symbol.iterator] ? o[Symbol.iterator]() : o; if (IP.isPrototypeOf(it)) return it; return mk(function () { return it.next(); }); };
  globalThis.Iterator = Iterator;
  [__arrIter, __listIter].forEach(function (mkit) { var o = mkit === __arrIter ? __arrIter([], 0) : null; });
  var AI0 = __arrIter, LI0 = __listIter;
  __arrIter = function (a, k) { var it = AI0(a, k); Object.setPrototypeOf(it, IP); return it; };
  __listIter = function (m, k) { var it = LI0(m, k); Object.setPrototypeOf(it, IP); return it; };
  // gli array: values e [Symbol.iterator] sono la stessa funzione
  AP.values = function () { return __arrIter(this, 0); }; AP[Symbol.iterator] = AP.values;
  Object.setPrototypeOf(Object.getPrototypeOf(function* () { }()), IP);
  // Error.captureStackTrace e stack (testo: nome, messaggio, una riga "at")
  Error.captureStackTrace = function (o) { if (o && typeof o === "object") o.stack = String(o.name === undefined ? "Error" : o.name) + (o.message ? ": " + o.message : "") + "\n    at <anonymous>"; };
  Error.stackTraceLimit = 10;
  Object.defineProperty(Error.prototype, "stack", { configurable: true,
    get: function () { return this.__stack !== undefined ? this.__stack : String(this) + "\n    at <anonymous>"; },
    set: function (v) { Object.defineProperty(this, "__stack", { value: v, writable: true, configurable: true }); } });
  // SharedArrayBuffer e Atomics (un solo thread: operazioni dirette)
  if (typeof SharedArrayBuffer === "undefined") globalThis.SharedArrayBuffer = class SharedArrayBuffer extends ArrayBuffer { get growable() { return false; } };
  if (typeof Atomics === "undefined") globalThis.Atomics = {
    load: function (a, i) { return a[i]; }, store: function (a, i, v) { a[i] = v; return a[i]; },
    add: function (a, i, v) { var o = a[i]; a[i] = o + v; return o; }, sub: function (a, i, v) { var o = a[i]; a[i] = o - v; return o; },
    and: function (a, i, v) { var o = a[i]; a[i] = o & v; return o; }, or: function (a, i, v) { var o = a[i]; a[i] = o | v; return o; },
    xor: function (a, i, v) { var o = a[i]; a[i] = o ^ v; return o; }, exchange: function (a, i, v) { var o = a[i]; a[i] = v; return o; },
    compareExchange: function (a, i, e, v) { var o = a[i]; if (o === e) a[i] = v; return o; },
    isLockFree: function (n) { return n === 1 || n === 2 || n === 4; }, wait: function () { return "timed-out"; }, notify: function () { return 0; },
    pause: function () { }
  };
  // JSON.rawJSON / isRawJSON (ES2025)
  if (!JSON.rawJSON) {
    var RJ = Symbol("rawJSON"), ST = JSON.stringify;
    JSON.rawJSON = function (t) { var o = Object.create(null); o.rawJSON = String(t); o[RJ] = true; return Object.freeze(o); };
    JSON.isRawJSON = function (o) { return !!(o && o[RJ]); };
  }
})();
// ---- freeze/seal/preventExtensions e chiavi non enumerabili (bit in O_FLAGS, vedi js.inc) ----------------
(function () {
  var FR = 256, NX = 512, SE = 1024, NE = 2048, HK = "\x01ne";
  function isObj(o) { return (typeof o === "object" && o !== null) || typeof o === "function"; }
  Object.freeze = function (o) { if (isObj(o) && __pxTarget(o) === undefined) __objFlags(o, FR | NX | SE); return o; };
  Object.seal = function (o) { if (isObj(o) && __pxTarget(o) === undefined) __objFlags(o, NX | SE); return o; };
  Object.preventExtensions = function (o) { if (isObj(o) && __pxTarget(o) === undefined) __objFlags(o, NX); return o; };
  function empty(o) { return Object.getOwnPropertyNames(o).length === 0 && Object.getOwnPropertySymbols(o).length === 0; }
  Object.isFrozen = function (o) { if (!isObj(o)) return true; var f = __objFlags(o); return (f & FR) !== 0 || ((f & NX) !== 0 && empty(o)); };
  Object.isSealed = function (o) { if (!isObj(o)) return true; var f = __objFlags(o); return (f & SE) !== 0 || ((f & NX) !== 0 && empty(o)); };
  Object.isExtensible = function (o) { return isObj(o) && (__objFlags(o) & NX) === 0; };
  Reflect.isExtensible = function (o) { if (!isObj(o)) throw new TypeError("Reflect.isExtensible called on non-object"); var t = __pxTarget(o); return t === undefined ? Object.isExtensible(o) : Reflect.isExtensible(t); };
  Reflect.preventExtensions = function (o) { if (!isObj(o)) throw new TypeError("Reflect.preventExtensions called on non-object"); var t = __pxTarget(o); if (t !== undefined) return Reflect.preventExtensions(t); Object.preventExtensions(o); return true; };
  var DP = Object.defineProperty, GOPD = Object.getOwnPropertyDescriptor;
  function ne(o) { return (__objFlags(o) & NE) && __hasOwn(o, HK) ? o[HK] : undefined; }
  Object.defineProperty = function (o, k, d) {
    if (isObj(o) && isObj(d) && __pxTarget(o) === undefined) {
      var had = __hasOwn(o, k);
      if (!had && (__objFlags(o) & NX)) throw new TypeError("Cannot define property " + String(k) + ", object is not extensible");
      if ((__objFlags(o) & FR) && had) throw new TypeError("Cannot redefine property: " + String(k));
      DP(o, k, d);
      if (typeof k !== "symbol" && !Array.isArray(o)) {
        var h = ne(o);
        if (d.enumerable === false || (!had && d.enumerable === undefined)) {
          if (!h) { h = Object.create(null); __objFlags(o, NE); o[HK] = h; } h[k] = 1;
        } else if (h && d.enumerable && h[k]) delete h[k];
      }
      return o;
    }
    return DP(o, k, d);
  };
  Object.getOwnPropertyDescriptor = function (o, k) {
    var d = GOPD(o, k), h;
    if (d && isObj(o)) {
      if ((h = ne(o)) && h[k]) d.enumerable = false;
      var f = __objFlags(o);
      if (f & SE) d.configurable = false;
      if ((f & FR) && "value" in d) d.writable = false;
    }
    return d;
  };
  Object.propertyIsEnumerable = undefined;
  Object.prototype.propertyIsEnumerable = function (k) { var h; return __hasOwn(this, k) && !((h = ne(this)) && h[k]) && Object.keys(this).indexOf(String(k)) >= 0; };
})();
// i metodi della libreria (assegnati, quindi enumerabili) non compaiono in for-in/Object.keys, come nei browser
(function () {
  var names = ["Object", "Function", "Array", "String", "Number", "Boolean", "Symbol", "Error", "TypeError", "RangeError", "SyntaxError",
    "ReferenceError", "EvalError", "URIError", "AggregateError", "Promise", "Map", "Set", "WeakMap", "WeakSet", "WeakRef", "Date", "RegExp",
    "ArrayBuffer", "SharedArrayBuffer", "DataView", "Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array", "Int32Array",
    "Uint32Array", "Float32Array", "Float64Array", "BigInt", "Iterator", "Proxy", "FinalizationRegistry"], i, c;
  for (i = 0; i < names.length; i++) { c = globalThis[names[i]]; if (c) { __objFlags(c, 4096); if (c.prototype) __objFlags(c.prototype, 4096); } }
  [Math, JSON, Reflect, Atomics, Intl, Object.getPrototypeOf(Int8Array.prototype), Object.getPrototypeOf(function* () { }()),
   Object.getPrototypeOf(Object.getPrototypeOf(function* () { }()))].forEach(function (o) { if (o) __objFlags(o, 4096); });
})();
// o.__proto__ (accessore di Object.prototype, come nei browser)
Object.defineProperty(Object.prototype, "__proto__", { get: function () { return Object.getPrototypeOf(this); },
  set: function (p) { if (p === null || typeof p === "object" || typeof p === "function") Object.setPrototypeOf(this, p); },
  enumerable: false, configurable: true });
// ---- scorciatoie native dei casi comuni (jsfast.inc) ----
__fast(String, 1); __fast(Boolean, 2); __fast(Number, 3);
['charAt', 'charCodeAt', 'indexOf', 'includes', 'startsWith', 'endsWith', 'slice', 'substring', 'toLowerCase', 'toString'].forEach(function (k, i) { __fast(__SP[k], 4 + i); });
delete globalThis.__fast;
