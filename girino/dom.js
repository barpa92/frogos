// Girino - dom.js: la parte del DOM scritta in JavaScript (selettori, eventi, innerHTML in lettura...)
var __EP = __proto_element;
var __t0 = Date.now();

// ---- utilita' ---------------------------------------------------------------------------
function __words(s) {
  var r = [], cur = '', i, c;
  s = String(s);
  for (i = 0; i < s.length; i++) {
    c = s[i];
    if (c === ' ' || c === '\t' || c === '\n' || c === '\r') { if (cur !== '') { r.push(cur); cur = ''; } }
    else cur += c;
  }
  if (cur !== '') r.push(cur);
  return r;
}
function __isNameCh(c) {
  var k = c.charCodeAt(0);
  return (k >= 97 && k <= 122) || (k >= 65 && k <= 90) || (k >= 48 && k <= 57) || k === 45 || k === 95 || k > 127;
}
function __descendants(root) {
  var out = [], n = root.firstChild;
  while (n) {
    if (n.nodeType === 1) out.push(n);
    if (n.firstChild) n = n.firstChild;
    else {
      while (n !== root && !n.nextSibling) n = n.parentNode;
      if (n === root) break;
      n = n.nextSibling;
    }
  }
  return out;
}

// ---- selettori CSS -----------------------------------------------------------------------------
function __parseSel(s) {
  var res = [], seq = [], i = 0, n = s.length, comb = ' ', c, cmp = null, j, k, name, q, arg, m, op;
  function flush() { if (cmp) { cmp.comb = comb; seq.push(cmp); cmp = null; comb = ' '; } }
  while (i < n) {
    c = s[i];
    if (c === ',') { flush(); res.push(seq); seq = []; comb = ' '; i++; continue; }
    if (c === ' ' || c === '\t' || c === '\n') { flush(); i++; continue; }
    if (c === '>' || c === '+' || c === '~') { flush(); comb = c; i++; continue; }
    if (!cmp) cmp = { tag: null, id: null, cls: [], attrs: [], pseudo: [], comb: ' ' };
    if (c === '*') { i++; continue; }
    if (c === '#' || c === '.') {
      j = i + 1;
      while (j < n && __isNameCh(s[j])) j++;
      name = s.slice(i + 1, j);
      if (c === '#') cmp.id = name; else cmp.cls.push(name);
      i = j; continue;
    }
    if (c === '[') {
      j = s.indexOf(']', i);
      if (j < 0) j = n;
      q = s.slice(i + 1, j); i = j + 1;
      op = ''; m = q;
      k = q.indexOf('=');
      if (k > 0) {
        op = '=';
        if ('^$*~|'.indexOf(q[k - 1]) >= 0) { op = q[k - 1] + '='; m = q.slice(0, k - 1); } else m = q.slice(0, k);
        arg = q.slice(k + 1).trim();
        if (arg[0] === '"' || arg[0] === "'") arg = arg.slice(1, arg.length - 1);
      } else arg = null;
      cmp.attrs.push({ n: m.trim(), op: op, v: arg });
      continue;
    }
    if (c === ':') {
      j = i + 1;
      if (s[j] === ':') j++;
      while (j < n && __isNameCh(s[j])) j++;
      name = s.slice(i + 1, j); arg = null;
      if (s[j] === '(') { k = s.indexOf(')', j); arg = s.slice(j + 1, k); j = k + 1; }
      cmp.pseudo.push({ n: name, a: arg });
      i = j; continue;
    }
    j = i;
    while (j < n && __isNameCh(s[j])) j++;
    if (j === i) { i++; continue; }
    cmp.tag = s.slice(i, j).toLowerCase();
    i = j;
  }
  flush();
  if (seq.length) res.push(seq);
  return res;
}
var __selCache = {};
function __sel(s) { return __selCache[s] || (__selCache[s] = __parseSel(s)); }
function __mc(el, c) {
  var i, v, a, p, k, cnt;
  if (el.nodeType !== 1) return false;
  if (c.tag && el.tagName.toLowerCase() !== c.tag) return false;
  if (c.id !== null && el.id !== c.id) return false;
  if (c.cls.length) {
    v = ' ' + el.className + ' ';
    for (i = 0; i < c.cls.length; i++) if (v.indexOf(' ' + c.cls[i] + ' ') < 0) return false;
  }
  for (i = 0; i < c.attrs.length; i++) {
    a = c.attrs[i]; v = el.getAttribute(a.n);
    if (v === null) return false;
    if (a.op === '=' && v !== a.v) return false;
    if (a.op === '^=' && !v.startsWith(a.v)) return false;
    if (a.op === '$=' && !v.endsWith(a.v)) return false;
    if (a.op === '*=' && v.indexOf(a.v) < 0) return false;
    if (a.op === '~=' && __words(v).indexOf(a.v) < 0) return false;
  }
  for (i = 0; i < c.pseudo.length; i++) {
    p = c.pseudo[i].n; a = c.pseudo[i].a;
    if (p === 'first-child') { if (el.previousElementSibling !== null) return false; }
    else if (p === 'last-child') { if (el.nextElementSibling !== null) return false; }
    else if (p === 'only-child') { if (el.previousElementSibling !== null || el.nextElementSibling !== null) return false; }
    else if (p === 'not') { if (el.matches(a)) return false; }
    else if (p === 'empty') { if (el.firstChild !== null) return false; }
    else if (p === 'checked') { if (!el.checked) return false; }
    else if (p === 'disabled') { if (!el.disabled) return false; }
    else if (p === 'root') { if (el.parentNode !== document) return false; }
    else if (p === 'nth-child' || p === 'nth-of-type') {
      cnt = 1; k = el.previousElementSibling;
      while (k) { if (p === 'nth-child' || k.tagName === el.tagName) cnt++; k = k.previousElementSibling; }
      a = String(a).trim();
      if (a === 'odd') { if (cnt % 2 !== 1) return false; }
      else if (a === 'even') { if (cnt % 2 !== 0) return false; }
      else if (parseInt(a) !== cnt) return false;
    }
  }
  return true;
}
function __ms(el, seq, i) {
  var comb, p;
  if (!__mc(el, seq[i])) return false;
  if (i === 0) return true;
  comb = seq[i].comb;
  if (comb === '>') { p = el.parentNode; return p !== null && __ms(p, seq, i - 1); }
  if (comb === '+') { p = el.previousElementSibling; return p !== null && __ms(p, seq, i - 1); }
  if (comb === '~') { p = el.previousElementSibling; while (p) { if (__ms(p, seq, i - 1)) return true; p = p.previousElementSibling; } return false; }
  p = el.parentNode;
  while (p) { if (__ms(p, seq, i - 1)) return true; p = p.parentNode; }
  return false;
}
function __matchAny(el, alts) {
  var i;
  for (i = 0; i < alts.length; i++) if (__ms(el, alts[i], alts[i].length - 1)) return true;
  return false;
}
__EP.matches = function (s) { return __matchAny(this, __sel(s)); };
__EP.closest = function (s) {
  var alts = __sel(s), n = this;
  while (n && n.nodeType === 1) { if (__matchAny(n, alts)) return n; n = n.parentNode; }
  return null;
};
__EP.querySelectorAll = function (s) {
  var alts = __sel(s), all = __descendants(this), r = [], i;
  for (i = 0; i < all.length; i++) if (__matchAny(all[i], alts)) r.push(all[i]);
  return r;
};
__EP.querySelector = function (s) {
  var alts = __sel(s), all = __descendants(this), i;
  for (i = 0; i < all.length; i++) if (__matchAny(all[i], alts)) return all[i];
  return null;
};
__EP.getElementsByTagName = function (t) {
  var all = __descendants(this), r = [], i;
  t = t.toUpperCase();
  for (i = 0; i < all.length; i++) if (t === '*' || all[i].tagName === t) r.push(all[i]);
  return r;
};
__EP.getElementsByClassName = function (c) {
  var all = __descendants(this), r = [], i, w = __words(c), j, ok, have;
  for (i = 0; i < all.length; i++) {
    have = __words(all[i].className); ok = w.length > 0;
    for (j = 0; j < w.length; j++) if (have.indexOf(w[j]) < 0) ok = false;
    if (ok) r.push(all[i]);
  }
  return r;
};
__EP.contains = function (o) { while (o) { if (o === this) return true; o = o.parentNode; } return false; };
__EP.hasChildNodes = function () { return this.firstChild !== null; };
__EP.hasAttributes = function () { return this.__attrs().length > 0; };
__EP.replaceChild = function (n, o) { this.insertBefore(n, o); this.removeChild(o); return o; };
function __nodes(args, doc) {
  var r = [], i;
  for (i = 0; i < args.length; i++) r.push(typeof args[i] === 'object' ? args[i] : document.createTextNode(String(args[i])));
  return r;
}
__EP.append = function () { var a = __nodes(arguments), i; for (i = 0; i < a.length; i++) this.appendChild(a[i]); };
__EP.prepend = function () { var a = __nodes(arguments), i, f = this.firstChild; for (i = 0; i < a.length; i++) this.insertBefore(a[i], f); };
__EP.before = function () { var a = __nodes(arguments), i, p = this.parentNode; for (i = 0; i < a.length; i++) p.insertBefore(a[i], this); };
__EP.after = function () { var a = __nodes(arguments), i, p = this.parentNode, nx = this.nextSibling; for (i = 0; i < a.length; i++) p.insertBefore(a[i], nx); };
__EP.replaceWith = function () { var a = __nodes(arguments), i, p = this.parentNode; for (i = 0; i < a.length; i++) p.insertBefore(a[i], this); p.removeChild(this); };
__EP.insertAdjacentHTML = function (pos, html) {
  var d = document.createElement('div'), p = this.parentNode, k;
  d.innerHTML = html;
  pos = pos.toLowerCase();
  while ((k = d.firstChild)) {
    if (pos === 'beforebegin') p.insertBefore(k, this);
    else if (pos === 'afterbegin') this.insertBefore(k, this.__first_ins || this.firstChild);
    else if (pos === 'beforeend') this.appendChild(k);
    else p.insertBefore(k, this.nextSibling);
  }
};
__EP.getBoundingClientRect = function () {
  var x = this.offsetLeft, y = this.offsetTop, w = this.offsetWidth, h = this.offsetHeight;
  return { x: x, y: y, left: x, top: y, width: w, height: h, right: x + w, bottom: y + h };
};
__EP.focus = function () {};
__EP.blur = function () {};
__EP.select = function () {};
__EP.scrollIntoView = function () {};
__EP.getAttributeNames = function () { var a = this.__attrs(), r = [], i; for (i = 0; i < a.length; i += 2) r.push(a[i]); return r; };

// ---- serializzazione --------------------------------------------------------------------------------
var __VOID = { br: 1, hr: 1, img: 1, input: 1, meta: 1, link: 1 };
function __esc(s) { return s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;'); }
function __outerHTML(el) {
  var t = el.nodeType, tag, a, s, i, p;
  if (t === 3) {
    p = el.parentNode;
    if (p && (p.tagName === 'SCRIPT' || p.tagName === 'STYLE')) return el.data;
    return __esc(el.data);
  }
  if (t === 9) return __innerHTML(el);
  tag = el.tagName.toLowerCase(); a = el.__attrs(); s = '<' + tag;
  for (i = 0; i < a.length; i += 2) s += ' ' + a[i] + '="' + a[i + 1].replaceAll('"', '&quot;') + '"';
  s += '>';
  if (__VOID[tag]) return s;
  return s + __innerHTML(el) + '</' + tag + '>';
}
function __innerHTML(el) {
  var s = '', n = el.firstChild;
  while (n) { s += __outerHTML(n); n = n.nextSibling; }
  return s;
}
function __classList(el) {
  return {
    add: function () {
      var l = __words(el.className), i;
      for (i = 0; i < arguments.length; i++) if (l.indexOf(arguments[i]) < 0) l.push(arguments[i]);
      el.className = l.join(' ');
    },
    remove: function () {
      var l = __words(el.className), i, k;
      for (i = 0; i < arguments.length; i++) { k = l.indexOf(arguments[i]); if (k >= 0) l.splice(k, 1); }
      el.className = l.join(' ');
    },
    toggle: function (c, force) {
      var l = __words(el.className), k = l.indexOf(c), on = force === undefined ? k < 0 : !!force;
      if (on && k < 0) l.push(c);
      if (!on && k >= 0) l.splice(k, 1);
      el.className = l.join(' ');
      return on;
    },
    contains: function (c) { return __words(el.className).indexOf(c) >= 0; },
    item: function (i) { return __words(el.className)[i]; },
    toString: function () { return el.className; }
  };
}

// ---- eventi ------------------------------------------------------------------------------------------------
function Event(type, init) {
  this.type = type;
  this.bubbles = !!(init && init.bubbles);
  this.defaultPrevented = false;
  this._stop = false;
  this.detail = init ? init.detail : undefined;
  this.timeStamp = Date.now();
  var self = this;
  this.preventDefault = function () { self.defaultPrevented = true; };
  this.stopPropagation = function () { self._stop = true; };
  this.stopImmediatePropagation = this.stopPropagation;
}
var CustomEvent = Event;
function __mkEvent(type, tgt, x, y) {
  var ev = new Event(type, { bubbles: true });
  ev.target = tgt; ev.currentTarget = tgt; ev.clientX = x; ev.clientY = y; ev.pageX = x; ev.pageY = y; ev.button = 0;
  return ev;
}
function __callHandlers(n, ev) {
  var m = n.__ev, l, i, h, a, r;
  ev.currentTarget = n;
  try {
    h = n['on' + ev.type];
    if (h === undefined && n.nodeType === 1) {
      a = n.getAttribute('on' + ev.type);
      if (a !== null) { h = __mkfn(a); n['on' + ev.type] = h; }
    }
    if (typeof h === 'function') { r = h.call(n, ev); if (r === false) ev.preventDefault(); }
    if (m && m[ev.type]) {
      l = m[ev.type].slice();
      for (i = 0; i < l.length; i++) l[i].call(n, ev);
    }
  } catch (e) {
    console.error('Uncaught ' + e);
  }
}
function __dispatch(target, type, x, y) {
  var ev = typeof type === 'object' ? type : __mkEvent(type, target, x, y), n = target;
  ev.target = target;
  while (n) {
    __callHandlers(n, ev);
    if (ev._stop || !ev.bubbles) break;
    n = n.parentNode || (n === document ? window : null);
  }
  return !ev.defaultPrevented;
}
__EP.addEventListener = function (t, f) {
  var m = this.__ev || (this.__ev = {});
  (m[t] || (m[t] = [])).push(f);
};
__EP.removeEventListener = function (t, f) {
  var m = this.__ev, l, k;
  if (!m || !m[t]) return;
  k = m[t].indexOf(f);
  if (k >= 0) m[t].splice(k, 1);
};
__EP.dispatchEvent = function (ev) { return __dispatch(this, ev); };
__EP.click = function () {
  var h;
  if (__dispatch(this, 'click', 0, 0) && this.tagName === 'A') {
    h = this.getAttribute('href');
    if (h) __navigate(h);
  }
};
window.__ev = {};
function addEventListener(t, f) { var m = window.__ev; (m[t] || (m[t] = [])).push(f); }
function removeEventListener(t, f) { var m = window.__ev, k; if (m[t]) { k = m[t].indexOf(f); if (k >= 0) m[t].splice(k, 1); } }
function dispatchEvent(ev) { return __dispatch(window, ev); }
function __fireLoad() {
  var ev, b, a;
  document.readyState = 'interactive';
  __dispatch(document, 'DOMContentLoaded');
  document.readyState = 'complete';
  ev = __mkEvent('load', window, 0, 0); ev.bubbles = false;
  b = document.body;
  if (b) { a = b.getAttribute('onload'); if (a !== null && window.onload === undefined) window.onload = __mkfn(a); }
  __callHandlers(window, ev);
}

// ---- finestra e dintorni -------------------------------------------------------------------------------------
document.readyState = 'loading';
document.cookie = '';
document.createDocumentFragment = function () { return document.createElement('div'); };
document.createElementNS = function (ns, t) { return document.createElement(t); };
document.write = function (s) { var b = document.body; if (b) b.insertAdjacentHTML('beforeend', s); };
document.hasFocus = function () { return true; };
document.activeElement = null;
document.defaultView = window;
function alert(m) { console.log('[alert] ' + m); }
function confirm(m) { console.log('[confirm] ' + m); return true; }
function prompt(m, d) { console.log('[prompt] ' + m); return d === undefined ? null : d; }
function requestAnimationFrame(f) { return setTimeout(function () { f(performance.now()); }, 16); }
function cancelAnimationFrame(i) { clearTimeout(i); }
function getComputedStyle(el) { return el.style; }
function scrollTo() {}
function scroll() {}
function open() { return null; }
function close() {}
function focus() {}
function matchMedia() { return { matches: false, addListener: function () {}, addEventListener: function () {} }; }
var performance = { now: function () { return Date.now() - __t0; } };
var navigator = { userAgent: 'Mozilla/5.0 (Frog OS; x86_64) Girino/0.1', language: 'it', languages: ['it'], platform: 'Frog', onLine: true, cookieEnabled: false };
var screen = { width: innerWidth, height: innerHeight, availWidth: innerWidth, availHeight: innerHeight, colorDepth: 24 };
var history = { length: 1, back: function () { __back(); }, forward: function () {}, go: function () {}, pushState: function () {}, replaceState: function () {} };
function __makeStorage() {
  var d = {}, s = {};
  s.getItem = function (k) { return __hasOwn(d, k) ? d[k] : null; };
  s.setItem = function (k, v) { d[k] = String(v); s.length = __keys(d).length; };
  s.removeItem = function (k) { delete d[k]; s.length = __keys(d).length; };
  s.clear = function () { d = {}; s.length = 0; };
  s.key = function (i) { var k = __keys(d); return i < k.length ? k[i] : null; };
  s.length = 0;
  return s;
}
var localStorage = __makeStorage();
var sessionStorage = __makeStorage();
(function () {
  var h = location.href, i = h.indexOf('://'), rest, j, hp;
  location.protocol = i >= 0 ? h.slice(0, i + 1) : 'file:';
  rest = i >= 0 ? h.slice(i + 3) : h;
  j = rest.indexOf('/');
  hp = i >= 0 ? (j >= 0 ? rest.slice(0, j) : rest) : '';
  location.host = hp;
  location.hostname = hp.indexOf(':') >= 0 ? hp.slice(0, hp.indexOf(':')) : hp;
  location.port = hp.indexOf(':') >= 0 ? hp.slice(hp.indexOf(':') + 1) : '';
  rest = j >= 0 ? rest.slice(j) : (i >= 0 ? '/' : rest);
  i = rest.indexOf('#');
  location.hash = i >= 0 ? rest.slice(i) : '';
  if (i >= 0) rest = rest.slice(0, i);
  i = rest.indexOf('?');
  location.search = i >= 0 ? rest.slice(i) : '';
  location.pathname = i >= 0 ? rest.slice(0, i) : rest;
  location.origin = location.protocol + '//' + hp;
  location.assign = function (u) { __navigate(u); };
  location.replace = function (u) { __navigate(u); };
  location.reload = function () { __reload(); };
  location.toString = function () { return location.href; };
})();

// ---- fetch / XMLHttpRequest (sincroni sotto: la rete blocca finche' la risposta e' arrivata) ----
function Headers(init) { this._h = {}; if (init) { var k = Object.keys(init); for (var i = 0; i < k.length; i++) this._h[k[i].toLowerCase()] = String(init[k[i]]); } }
Headers.prototype.get = function (k) { var v = this._h[String(k).toLowerCase()]; return v === undefined ? null : v; };
Headers.prototype.has = function (k) { return String(k).toLowerCase() in this._h; };
Headers.prototype.set = function (k, v) { this._h[String(k).toLowerCase()] = String(v); };
Headers.prototype.forEach = function (f) { for (var k in this._h) f(this._h[k], k, this); };
function Response(body, init) {
  init = init || {};
  this._b = body === undefined || body === null ? "" : String(body);
  this.status = init.status === undefined ? 200 : init.status;
  this.ok = this.status >= 200 && this.status < 300;
  this.statusText = init.statusText || (this.ok ? "OK" : "");
  this.headers = new Headers(init.headers);
  this.url = init.url || "";
  this.bodyUsed = false;
}
Response.prototype.text = function () { this.bodyUsed = true; return Promise.resolve(this._b); };
Response.prototype.json = function () { var b = this._b; return new Promise(function (r) { r(JSON.parse(b)); }); };
Response.prototype.clone = function () { return new Response(this._b, { status: this.status, url: this.url }); };
function fetch(url, opts) {
  return new Promise(function (resolve, reject) {
    var u = typeof url === "string" ? url : (url && url.url) || String(url);
    var body = __fetch(u);
    if (body === null) reject(new TypeError("Failed to fetch " + u));
    else resolve(new Response(body, { status: 200, url: u }));
  });
}
function XMLHttpRequest() { this.readyState = 0; this.status = 0; this.responseText = ""; this.response = ""; this._h = {}; }
XMLHttpRequest.prototype.open = function (m, u) { this._m = m; this._u = u; this.readyState = 1; };
XMLHttpRequest.prototype.setRequestHeader = function (k, v) { this._h[k] = v; };
XMLHttpRequest.prototype.getResponseHeader = function () { return null; };
XMLHttpRequest.prototype.abort = function () { this._abort = true; };
XMLHttpRequest.prototype.send = function () {
  var x = this;
  setTimeout(function () {
    if (x._abort) return;
    var body = __fetch(x._u);
    x.readyState = 4;
    if (body === null) { x.status = 0; if (x.onerror) x.onerror({ type: "error" }); }
    else {
      x.status = 200; x.statusText = "OK"; x.responseText = body; x.response = x.responseType === "json" ? JSON.parse(body) : body;
      if (x.onreadystatechange) x.onreadystatechange({ type: "readystatechange" });
      if (x.onload) x.onload({ type: "load" });
    }
    if (x.onloadend) x.onloadend({ type: "loadend" });
  }, 0);
};
