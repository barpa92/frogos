// timer nativi per le parti interne (MessageChannel, rAF, eventi...): i siti possono sostituire
// window.setTimeout con il proprio (Instagram lo fa poggiare su MessageChannel: senza questo, un ciclo)
var __natST = setTimeout, __natCT = clearTimeout, __natSI = setInterval, __natCI = clearInterval;
// prototipo degli oggetti el.style: i metodi di CSSStyleDeclaration (le proprieta' le gestisce l'assembly)
var __styleProto = {
  getPropertyValue: function (n) { n = String(n); var c = n.indexOf('--') === 0 ? n : n.replace(/-([a-z])/g, function (m, l) { return l.toUpperCase(); }); var v = this[c]; return v === undefined || v === null ? '' : String(v); },
  setProperty: function (n, v) { n = String(n); var c = n.replace(/-([a-z])/g, function (m, l) { return l.toUpperCase(); }); this[c] = v === null || v === undefined ? '' : String(v); },
  removeProperty: function (n) { var old = this.getPropertyValue(n); this.setProperty(n, ''); return old; },
  getPropertyPriority: function () { return ''; },
  item: function () { return ''; }
};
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
function __descendants(root) { return root.__qsa('*'); }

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
// il motore dei fogli di stile (domfast.inc) per quasi tutti i selettori; le pseudo-classi che guardano lo
// stato (:checked, :disabled...) e quelle sconosciute restano qui
var __selN = {}, __selJs = /:(?!not\(|is\(|where\(|has\(|first-child|last-child|only-child|nth-child|nth-of-type|first-of-type|last-of-type|empty|root)/;
function __nat(s) { var r = __selN[s]; return r === undefined ? (__selN[s] = s.trim() !== '' && s.length < 4000 && !__selJs.test(s)) : r; }
__EP.matches = function (s) { s = String(s); return __nat(s) ? this.__mt(s) : __matchAny(this, __sel(s)); };
__EP.closest = function (s) {
  s = String(s);
  if (__nat(s)) return this.__cl(s);
  var alts = __sel(s), n = this;
  while (n && n.nodeType === 1) { if (__matchAny(n, alts)) return n; n = n.parentNode; }
  return null;
};
__EP.querySelectorAll = function (s) {
  s = String(s);
  if (__nat(s)) return this.__qsa(s);
  var alts = __sel(s), all = __descendants(this), r = [], i;
  for (i = 0; i < all.length; i++) if (__matchAny(all[i], alts)) r.push(all[i]);
  return r;
};
__EP.querySelector = function (s) {
  s = String(s);
  if (__nat(s)) return this.__qs(s);
  var alts = __sel(s), all = __descendants(this), i;
  for (i = 0; i < all.length; i++) if (__matchAny(all[i], alts)) return all[i];
  return null;
};
var __escC = {};
function __selEsc(s) {             // un nome dentro un selettore: \\ davanti ai caratteri speciali
  var r = __escC[s], i;
  if (r !== undefined) return r;
  for (r = '', i = 0; i < s.length; i++) r += (__isNameCh(s[i]) ? '' : '\\') + s[i];
  return __escC[s] = r;
}
__EP.getElementsByTagName = function (t) { t = String(t); return this.__qsa(t === '*' ? t : __selEsc(t)); };
__EP.getElementsByClassName = function (c) {
  var w = __words(c), s = '', i;
  for (i = 0; i < w.length; i++) s += '.' + __selEsc(w[i]);
  return s ? this.__qsa(s) : [];
};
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
__EP.before = function () { var a = __nodes(arguments), i, p = this.parentNode; if (!p) return; for (i = 0; i < a.length; i++) p.insertBefore(a[i], this); };
__EP.after = function () { var a = __nodes(arguments), i, p = this.parentNode, nx = this.nextSibling; if (!p) return; while (nx && a.indexOf(nx) >= 0) nx = nx.nextSibling; for (i = 0; i < a.length; i++) p.insertBefore(a[i], nx); };
__EP.replaceWith = function () { var a = __nodes(arguments), i, p = this.parentNode; if (!p) return; for (i = 0; i < a.length; i++) p.insertBefore(a[i], this); p.removeChild(this); };
__EP.insertAdjacentHTML = function (pos, html) {
  var d = document.createElement('div'), p = this.parentNode, k;
  d.innerHTML = html;
  pos = pos.toLowerCase();
  var ref = pos === 'afterbegin' ? this.firstChild : this.nextSibling;   // fisso: i nodi restano in ordine
  while ((k = d.firstChild)) {
    if (pos === 'beforebegin') p.insertBefore(k, this);
    else if (pos === 'afterbegin') this.insertBefore(k, ref);
    else if (pos === 'beforeend') this.appendChild(k);
    else p.insertBefore(k, ref);
  }
};
function __mkRect(x, y, w, h) { return { x: x, y: y, left: x, top: y, width: w, height: h, right: x + w, bottom: y + h }; }
__EP.getBoundingClientRect = function () { var r = __rect(this); return r ? __mkRect(r[0], r[1], r[2], r[3]) : __mkRect(0, 0, 0, 0); };
__EP.scrollIntoView = function (o) {
  var r = __rect(this), n;
  if (!r) return;
  for (n = this.parentNode; n && n.nodeType === 1 && n !== document.body && n !== document.documentElement; n = n.parentNode || n.__host)
    if (+__cstyle(n).split(',')[14]) return;         // dentro un riquadro che scorre da se': la pagina sta ferma
  o = o === false ? 'end' : o && typeof o === 'object' && o.block || 'start';
  if (o === 'nearest' && r[1] >= 0 && r[1] + r[3] <= __vw(1)) return;
  scrollTo(0, __vw(0) + r[1] - (o === 'center' ? (__vw(1) - r[3]) / 2 : o === 'end' ? __vw(1) - r[3] : 0));
};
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
  if (t === 8) return '<!--' + el.data + '-->';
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
// classList: un DOMTokenList legato all'elemento (className resta la verita')
function DOMTokenList() { throw new TypeError("Illegal constructor"); }
DOMTokenList.prototype = {
  add: function () {
    var l = __words(this.__el.className), i;
    for (i = 0; i < arguments.length; i++) if (l.indexOf(String(arguments[i])) < 0) l.push(String(arguments[i]));
    this.__el.className = l.join(' ');
  },
  remove: function () {
    var l = __words(this.__el.className), i, k;
    for (i = 0; i < arguments.length; i++) while ((k = l.indexOf(String(arguments[i]))) >= 0) l.splice(k, 1);
    this.__el.className = l.join(' ');
  },
  toggle: function (c, force) {
    var l = __words(this.__el.className), k = l.indexOf(String(c)), on = force === undefined ? k < 0 : !!force;
    if (on && k < 0) l.push(String(c));
    if (!on && k >= 0) l.splice(k, 1);
    this.__el.className = l.join(' ');
    return on;
  },
  replace: function (a, b) {
    var l = __words(this.__el.className), k = l.indexOf(String(a));
    if (k < 0) return false;
    if (l.indexOf(String(b)) >= 0) l.splice(k, 1); else l[k] = String(b);
    this.__el.className = l.join(' ');
    return true;
  },
  contains: function (c) { return __words(this.__el.className).indexOf(String(c)) >= 0; },
  item: function (i) { var l = __words(this.__el.className); return i < l.length ? l[i] : null; },
  supports: function () { return true; },
  forEach: function (f, t) { var l = __words(this.__el.className), i; for (i = 0; i < l.length; i++) f.call(t, l[i], i, this); },
  keys: function () { return __words(this.__el.className).keys(); },
  values: function () { return __words(this.__el.className)[Symbol.iterator](); },
  entries: function () { return __words(this.__el.className).entries(); },
  toString: function () { return this.__el.className; }
};
DOMTokenList.prototype[Symbol.iterator] = DOMTokenList.prototype.values;
Object.defineProperty(DOMTokenList.prototype, 'length', { get: function () { return __words(this.__el.className).length; } });
Object.defineProperty(DOMTokenList.prototype, 'value', { get: function () { return this.__el.className; }, set: function (v) { this.__el.className = String(v); } });
function __classList(el) { var o = Object.create(DOMTokenList.prototype); o.__el = el; return o; }

// dataset: un oggetto per elemento; gli attributi data-* diventano accessori (lettura e scrittura vanno
// sull'attributo). Senza Proxy una chiave nuova (el.dataset.nuova = v) diventa attributo al prossimo accesso.
function __dataset(el) {
  var d = el.__ds, a = el.__attrs(), have = {}, k, i, r;
  function camel(n) { return n.replace(/-([a-z])/g, function (m, c) { return c.toUpperCase(); }); }
  function kebab(n) { return n.replace(/[A-Z]/g, function (c) { return '-' + c.toLowerCase(); }); }
  function acc(name) {
    return { get: function () { return el.getAttribute(name); }, set: function (v) { el.setAttribute(name, String(v)); },
             enumerable: true, configurable: true };
  }
  if (!d) { d = {}; el.__ds = d; }
  for (k of Object.keys(d)) {
    r = __getacc(d, k);
    if (r && r.length === 1) { delete d[k]; el.setAttribute('data-' + kebab(k), String(r[0])); a = el.__attrs(); }
  }
  for (i = 0; i < a.length; i += 2) if (a[i].slice(0, 5) === 'data-') {
    k = camel(a[i].slice(5)); have[k] = 1;
    r = __getacc(d, k);
    if (!r || r.length !== 2) Object.defineProperty(d, k, acc(a[i]));
  }
  for (k of Object.keys(d)) if (!have[k]) delete d[k];
  return d;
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
  this.stopImmediatePropagation = function () { self._stop = true; self._stopNow = true; };
}
Event.NONE = 0; Event.CAPTURING_PHASE = 1; Event.AT_TARGET = 2; Event.BUBBLING_PHASE = 3;
Event.prototype.cancelable = false; Event.prototype.composed = false; Event.prototype.eventPhase = 0;
Event.prototype.isTrusted = false; Event.prototype.composedPath = function () { var p = [], n = this.target; while (n) { p.push(n); n = n.parentNode; } return p; };
// sottoclassi: copiano dal dizionario i campi che conoscono
function __evClass(name, parent, fields) {
  var C = function (type, init) {
    parent.call(this, type, init);
    for (var i = 0; i < fields.length; i += 2) this[fields[i]] = init && init[fields[i]] !== undefined ? init[fields[i]] : fields[i + 1];
    if (init && init.cancelable) this.cancelable = true;
    if (init && init.composed) this.composed = true;
  };
  C.prototype = Object.create(parent.prototype);
  C.prototype.constructor = C;
  Object.defineProperty(C, 'name', { value: name });
  window[name] = C;
  return C;
}
var CustomEvent = __evClass('CustomEvent', Event, ['detail', null]);
var UIEvent = __evClass('UIEvent', Event, ['view', null, 'detail', 0]);
var MouseEvent = __evClass('MouseEvent', UIEvent, ['screenX', 0, 'screenY', 0, 'clientX', 0, 'clientY', 0, 'ctrlKey', false,
  'shiftKey', false, 'altKey', false, 'metaKey', false, 'button', 0, 'buttons', 0, 'relatedTarget', null, 'movementX', 0, 'movementY', 0]);
MouseEvent.prototype.getModifierState = function (k) { return !!this[{ Control: 'ctrlKey', Shift: 'shiftKey', Alt: 'altKey', Meta: 'metaKey' }[k]]; };
var PointerEvent = __evClass('PointerEvent', MouseEvent, ['pointerId', 0, 'width', 1, 'height', 1, 'pressure', 0, 'pointerType', 'mouse', 'isPrimary', false]);
var WheelEvent = __evClass('WheelEvent', MouseEvent, ['deltaX', 0, 'deltaY', 0, 'deltaZ', 0, 'deltaMode', 0]);
var KeyboardEvent = __evClass('KeyboardEvent', UIEvent, ['key', '', 'code', '', 'location', 0, 'ctrlKey', false, 'shiftKey', false,
  'altKey', false, 'metaKey', false, 'repeat', false, 'isComposing', false, 'keyCode', 0, 'charCode', 0, 'which', 0]);
var FocusEvent = __evClass('FocusEvent', UIEvent, ['relatedTarget', null]);
var InputEvent = __evClass('InputEvent', UIEvent, ['data', null, 'inputType', '', 'isComposing', false]);
var TouchEvent = __evClass('TouchEvent', UIEvent, ['touches', [], 'targetTouches', [], 'changedTouches', []]);
var ErrorEvent = __evClass('ErrorEvent', Event, ['message', '', 'filename', '', 'lineno', 0, 'colno', 0, 'error', null]);
var ProgressEvent = __evClass('ProgressEvent', Event, ['lengthComputable', false, 'loaded', 0, 'total', 0]);
var PopStateEvent = __evClass('PopStateEvent', Event, ['state', null]);
var HashChangeEvent = __evClass('HashChangeEvent', Event, ['oldURL', '', 'newURL', '']);
var AnimationEvent = __evClass('AnimationEvent', Event, ['animationName', '', 'elapsedTime', 0, 'pseudoElement', '']);
var TransitionEvent = __evClass('TransitionEvent', Event, ['propertyName', '', 'elapsedTime', 0, 'pseudoElement', '']);
var PageTransitionEvent = __evClass('PageTransitionEvent', Event, ['persisted', false]);
var StorageEvent = __evClass('StorageEvent', Event, ['key', null, 'oldValue', null, 'newValue', null, 'url', '', 'storageArea', null]);
function __mkEvent(type, tgt, x, y) {
  var ev = new Event(type, { bubbles: true });
  ev.target = tgt; ev.currentTarget = tgt; ev.clientX = x; ev.clientY = y; ev.pageX = x; ev.pageY = y; ev.button = 0;
  return ev;
}
// gli ascoltatori di cattura stanno in __ev sotto "\x01tipo"; __capT conta i tipi che ne hanno
var __capT = {};
function __runList(n, ev, l) {
  var i, h;
  l = l.slice();
  for (i = 0; i < l.length && !ev._stopNow; i++) {
    h = l[i];
    if (h.__once) { var k = h.__list.indexOf(h); if (k >= 0) h.__list.splice(k, 1); }
    try {
      if (typeof h === 'function') h.call(n, ev); else if (h && typeof h.handleEvent === 'function') h.handleEvent(ev);
    } catch (e) { __reportErr(e); }              // un gestore che sbaglia non ferma gli altri
  }
}
function __reportErr(e) { console.error('Uncaught ' + e); }
// ph: 1 cattura, 2 bersaglio (tutti), 3 risalita
function __callHandlers(n, ev, ph) {
  var m = n.__ev, h, a, r, t = ev.type;
  ev.currentTarget = n; ev.eventPhase = ph || 2;
  if (ph !== 3 && m && __capT[t] && m['\x01' + t]) __runList(n, ev, m['\x01' + t]);
  if (ph === 1 || ev._stopNow) return;
  try {
    h = n['on' + t];
    if (h == null && n.nodeType === 1) {
      a = n.getAttribute('on' + t);
      if (a !== null) { h = __mkfn(a); n['on' + t] = h; }
    }
    if (typeof h === 'function') { r = h.call(n, ev); if (r === false) ev.preventDefault(); }
  } catch (e) { __reportErr(e); }
  if (m && m[t] && !ev._stopNow) __runList(n, ev, m[t]);
}
// il percorso si fissa prima di cominciare: un gestore puo' spostare o togliere i nodi
function __evPath(target, ev) {
  var p = [], n = target;
  while (n) { p.push(n); n = n.parentNode || (n === document ? (ev.type === 'load' ? null : window) : null); }
  return p;
}
function __dispatch(target, type, x, y) {
  var ev = typeof type === 'object' ? type : __mkEvent(type, target, x, y), p, i, cap = __capT[ev.type];
  ev.target = target;
  if (!cap && !ev.bubbles) __callHandlers(target, ev, 2);
  else {
    p = __evPath(target, ev);
    if (cap) for (i = p.length - 1; i > 0 && !ev._stop; i--) __callHandlers(p[i], ev, 1);
    if (!ev._stop) __callHandlers(target, ev, 2);
    if (ev.bubbles) for (i = 1; i < p.length && !ev._stop; i++) __callHandlers(p[i], ev, 3);
  }
  ev.currentTarget = null; ev.eventPhase = 0;
  if (ev.type === 'click' && !ev.defaultPrevented && target !== window && target !== document) __clickDefault(target);
  return !ev.defaultPrevented;
}
__EP.addEventListener = function (t, f, o) {
  if (f == null) return;
  t = String(t);
  var m = this.__ev || (this.__ev = {}), c = o === true || !!(o && typeof o === 'object' && o.capture), l, i, w;
  if (t === 'scroll' || t === 'resize') __viewWatch();
  if (c) { __capT[t] = 1; t = '\x01' + t; }
  l = m[t] || (m[t] = []);
  for (i = 0; i < l.length; i++) if (l[i] === f || l[i].__orig === f) return;    // lo stesso ascoltatore una volta sola
  if (o && typeof o === 'object') {
    if (o.signal) {
      if (o.signal.aborted) return;
      if (typeof o.signal.addEventListener === 'function') { var me = this, tt = c ? t.slice(1) : t; o.signal.addEventListener('abort', function () { __EP.removeEventListener.call(me, tt, f, c); }); }
    }
    if (o.once) {
      w = typeof f === 'function' ? function (ev) { return f.call(this, ev); } : { handleEvent: function (ev) { return f.handleEvent(ev); } };
      w.__once = true; w.__orig = f; w.__list = l; l.push(w); return;
    }
  }
  l.push(f);
};
__EP.removeEventListener = function (t, f, o) {
  var m = this.__ev, l, i;
  if (!m) return;
  l = m[(o === true || (o && typeof o === 'object' && o.capture) ? '\x01' : '') + t];
  if (l) for (i = 0; i < l.length; i++) if (l[i] === f || l[i].__orig === f) { l.splice(i, 1); return; }
};
// le proprieta' on<evento> esistono (null) sugli elementi: le librerie le cercano con "onclick" in el
['click', 'dblclick', 'input', 'change', 'submit', 'reset', 'keydown', 'keyup', 'keypress', 'focus', 'blur', 'focusin', 'focusout',
 'mousedown', 'mouseup', 'mousemove', 'mouseover', 'mouseout', 'mouseenter', 'mouseleave', 'contextmenu', 'wheel', 'scroll',
 'load', 'error', 'abort', 'resize', 'select', 'touchstart', 'touchend', 'touchmove', 'touchcancel', 'pointerdown', 'pointerup',
 'pointermove', 'pointerover', 'pointerout', 'pointerenter', 'pointerleave', 'pointercancel', 'drag', 'dragstart', 'dragend',
 'dragover', 'dragenter', 'dragleave', 'drop', 'animationstart', 'animationend', 'animationiteration', 'transitionend',
 'transitionstart', 'play', 'pause', 'ended', 'timeupdate', 'volumechange', 'loadeddata', 'loadedmetadata', 'canplay',
 'invalid', 'toggle', 'copy', 'cut', 'paste', 'beforeinput'].forEach(function (t) { __EP['on' + t] = null; });
__EP.dispatchEvent = function (ev) { return __dispatch(this, ev); };
__EP.click = function () {
  var h;
  if (__dispatch(this, new PointerEvent('click', { bubbles: true, cancelable: true, composed: true, view: window, detail: 1 })) && this.tagName === 'A') {
    h = this.getAttribute('href');
    if (h) __navigate(h);
  }
};
window.__ev = {};
var __aEL = __EP.addEventListener, __rEL = __EP.removeEventListener;
function addEventListener(t, f, o) { __aEL.call(window, t, f, o); }
function removeEventListener(t, f, o) { __rEL.call(window, t, f, o); }
function dispatchEvent(ev) { return __dispatch(window, ev); }
function __fireLoad() {
  var ev, b, a, l, i, k;
  // script e fogli dell'HTML: l'evento load di ciascuno (il Bootloader di Facebook/Instagram lo aspetta)
  l = document.querySelectorAll('script[src],link[href]');
  for (i = 0; i < l.length; i++) {
    k = l[i];
    if (k.__loadSent) continue;
    if (k.tagName === 'LINK' && !/stylesheet|preload|modulepreload/i.test(k.getAttribute('rel') || '')) continue;
    k.__loadSent = true;
    k.__loadFired = true;
    try { k.dispatchEvent(new Event('load')); } catch (e) { console.log('Uncaught ' + e); }
  }
  document.readyState = 'interactive';
  __dispatch(document, 'DOMContentLoaded');
  document.readyState = 'complete';
  ev = __mkEvent('load', window, 0, 0); ev.bubbles = false;
  b = document.body;
  if (b) { a = b.getAttribute('onload'); if (a !== null && window.onload === undefined) window.onload = __mkfn(a); }
  __callHandlers(window, ev);
  if (window.onscroll || window.onresize || document.onscroll) __viewWatch();
}

// ---- finestra e dintorni -------------------------------------------------------------------------------------
document.readyState = 'loading';
try { Object.defineProperty(document, 'cookie', { configurable: true, get: function () { return __cookie(); }, set: function (v) { __cookie(String(v)); } }); } catch (e) { document.cookie = ''; }
document.createDocumentFragment = function () { return document.createElement('div'); };
document.createElementNS = function (ns, t) { return document.createElement(t); };
document.write = function (s) { var b = document.body; if (b) b.insertAdjacentHTML('beforeend', s); };
document.hasFocus = function () { return true; };
// document.all: oggetto "falso" come nei browser (typeof undefined, == null), con item/namedItem e length;
// i sanificatori (polymer_resin di YouTube) distinguono `x === document.all` da undefined
(function () {
  var all = function (k) { return all.namedItem(k); };
  all.item = function (i) { return typeof i === 'number' ? document.querySelectorAll('*')[i] || null : all.namedItem(i); };
  all.namedItem = function (k) { return document.getElementById(String(k)) || document.querySelector('[name="' + String(k).replace(/["\\]/g, '') + '"]'); };
  Object.defineProperty(all, 'length', { get: function () { return document.querySelectorAll('*').length; } });
  __dda(all);
  Object.defineProperty(document, 'all', { configurable: true, enumerable: true, get: function () { return all; } });
})();
document.activeElement = null;
document.defaultView = window;
function alert(m) { console.log('[alert] ' + m); }
function confirm(m) { console.log('[confirm] ' + m); return true; }
function prompt(m, d) { console.log('[prompt] ' + m); return d === undefined ? null : d; }
function requestAnimationFrame(f) { return __natST(function () { f(performance.now()); }, 16); }
function cancelAnimationFrame(i) { __natCT(i); }
// getComputedStyle: lo stile calcolato ora dalla cascata (__cstyle, numeri in css.asm); le proprieta'
// che Girino non calcola vengono dallo stile in linea
function __csLen(v) { if (v === 2147483647) return 'auto'; if (v > 0 && (v & 0x40000000)) return (v & 0xFFFF) + '%'; return v + 'px'; }
function __csCol(v) {
  v = v >>> 0; var t = v >>> 24, r = (v >> 16) & 255, g = (v >> 8) & 255, b = v & 255;
  if (t === 255) return 'rgba(0, 0, 0, 0)';
  return t ? 'rgba(' + r + ', ' + g + ', ' + b + ', ' + Math.round((255 - t) / 2.55) / 100 + ')' : 'rgb(' + r + ', ' + g + ', ' + b + ')';
}
var __csDisp = ['none', 'block', 'inline', 'list-item', 'table', 'table-row', 'table-cell', 'inline-block'];
var __csPos = ['static', 'relative', 'absolute', 'fixed', 'sticky'];
function getComputedStyle(el) {
  var o = Object.create(__styleProto), st = el && el.style, k, t = el ? __cstyle(el) : null;
  if (st) for (k in st) if (typeof st[k] === 'string' && st[k] !== '') o[k] = st[k];
  if (t === null) return o;
  var n = t.split(','), i;
  for (i = 0; i < n.length; i++) n[i] = +n[i];
  var f = n[1], d = __csDisp[n[0]] || 'block';
  if (n[0] !== 0) { if (f & 128) d = f & 4096 ? 'inline-flex' : 'flex'; else if (f & 2048) d = f & 4096 ? 'inline-grid' : 'grid'; }
  o.display = d;
  o.position = __csPos[n[2]] || 'static';
  o.top = __csLen(n[3]); o.right = __csLen(n[4]); o.bottom = __csLen(n[5]); o.left = __csLen(n[6]);
  var w = __rect(el, 1), h = w ? w[3] : 0; w = w ? w[2] : 0;      // senza reimpaginare: si chiama spesso per altro
  o.width = w > 0 ? w + 'px' : __csLen(n[7]); o.height = h > 0 ? h + 'px' : __csLen(n[8]);
  o.backgroundColor = __csCol(n[9]); o.color = __csCol(n[10]);
  o.zIndex = n[11] === 2147483647 ? 'auto' : String(n[11]);
  o.opacity = f & 32 ? '0' : String(Math.round((255 - n[12]) / 2.55) / 100);
  o.visibility = f & 8 ? 'hidden' : 'visible';
  o.fontSize = n[13] + 'px';
  o.overflow = o.overflowX = o.overflowY = n[14] ? 'hidden' : 'visible';
  o.boxSizing = n[15] ? 'border-box' : 'content-box';
  o.marginTop = __csLen(n[16]); o.marginRight = __csLen(n[17]); o.marginBottom = __csLen(n[18]); o.marginLeft = __csLen(n[19]);
  o.paddingTop = __csLen(n[20]); o.paddingRight = __csLen(n[21]); o.paddingBottom = __csLen(n[22]); o.paddingLeft = __csLen(n[23]);
  o.fontWeight = n[24] ? '700' : '400';
  o.borderTopWidth = o.borderRightWidth = o.borderBottomWidth = o.borderLeftWidth = n[25] + 'px';
  if (!o.transform) o.transform = 'none';
  if (!o.direction) o.direction = 'ltr';
  if (!o.flexDirection) o.flexDirection = f & 256 ? (f & 1024 ? 'column-reverse' : 'column') : (f & 1024 ? 'row-reverse' : 'row');
  return o;
}
function scrollTo(x, y) {
  if (x && typeof x === 'object') y = x.top;
  if (y === undefined || (y = +y) !== y) return;
  __scrollSet(Math.max(0, Math.min(y, 0x7fffffff))); __viewWatch();
}
function scroll(x, y) { scrollTo(x, y); }
function scrollBy(x, y) { if (x && typeof x === 'object') y = x.top; scrollTo(0, __vw(0) + (+y || 0)); }
['scrollY', 'pageYOffset'].forEach(function (k) { Object.defineProperty(window, k, { configurable: true, enumerable: true, get: function () { return __vw(0); } }); });
window.scrollX = 0; window.pageXOffset = 0;
function open() { return null; }
function close() {}
function focus() {}
function matchMedia(q) {
  var f = function () {};
  q = String(q);
  return { matches: __media(q), media: q, onchange: null, addListener: f, removeListener: f,
           addEventListener: f, removeEventListener: f, dispatchEvent: function () { return true; } };
}
var performance = {
  timeOrigin: __t0, __e: [],
  now: function () { return Date.now() - __t0; },
  mark: function (n, o) {
    var e = { name: String(n), entryType: 'mark', startTime: o && o.startTime !== undefined ? o.startTime : this.now(), duration: 0, detail: o && o.detail !== undefined ? o.detail : null };
    this.__e.push(e); return e;
  },
  measure: function (n, a, b) {
    var t = this, f = function (x, d) { var i; if (typeof x === 'number') return x; if (typeof x === 'string') for (i = t.__e.length - 1; i >= 0; i--) if (t.__e[i].name === x && t.__e[i].entryType === 'mark') return t.__e[i].startTime; return d; },
        s, e;
    if (a && typeof a === 'object') { s = f(a.start, 0); e = a.end !== undefined ? f(a.end, t.now()) : (a.duration !== undefined ? s + a.duration : t.now()); }
    else { s = f(a, 0); e = f(b, t.now()); }
    var m = { name: String(n), entryType: 'measure', startTime: s, duration: e - s, detail: a && a.detail !== undefined ? a.detail : null };
    t.__e.push(m); return m;
  },
  getEntries: function () { return this.__e.slice(); },
  getEntriesByName: function (n, ty) { return this.__e.filter(function (e) { return e.name === n && (ty === undefined || e.entryType === ty); }); },
  getEntriesByType: function (ty) { return this.__e.filter(function (e) { return e.entryType === ty; }); },
  clearMarks: function (n) { this.__e = this.__e.filter(function (e) { return e.entryType !== 'mark' || (n !== undefined && e.name !== n); }); },
  clearMeasures: function (n) { this.__e = this.__e.filter(function (e) { return e.entryType !== 'measure' || (n !== undefined && e.name !== n); }); },
  clearResourceTimings: function () {}, setResourceTimingBufferSize: function () {},
  toJSON: function () { return { timeOrigin: this.timeOrigin }; }
};
var navigator = { userAgent: 'Girino/0.2 (FrogOS; x86_64)', language: 'it-IT', languages: ['it-IT', 'it', 'en-US', 'en'], platform: 'Frog', onLine: true, cookieEnabled: true };
var screen = { width: innerWidth, height: innerHeight, availWidth: innerWidth, availHeight: innerHeight, colorDepth: 24 };
// cronologia: pushState/replaceState cambiano l'indirizzo (e la barra) senza ricaricare; indietro/avanti tra
// voci dello stesso documento mandano popstate (anche dai pulsanti della barra, tramite __histGo)
var __hs = [{ url: location.href, state: null }], __hi = 0;
function __histUrl(u) {
  var a = u === undefined || u === null ? location.href : __absUrl(u), o = location.origin, h = location.href, c;
  if (location.protocol === 'file:') {          // file aperto per percorso: si cambiano solo ? e #
    c = a.charAt(0); h = h.split('#')[0]; if (c !== '#') h = h.split('?')[0];
    if (c === '#' || c === '?') return h + a;
    if (a.split(/[?#]/)[0] === h) return a;
    o = h;
  }
  if (a.slice(0, o.length) !== o || (a.length > o.length && '/?#'.indexOf(a.charAt(o.length)) < 0)) {
    var e = new DOMException("Failed to execute 'pushState' on 'History': A history state object with URL '" + a + "' cannot be created in a document with origin '" + o + "'", 'SecurityError');
    throw e;
  }
  return a;
}
function __histTo(i) {
  var old = location.href, nu, ev;
  __hi = i; nu = __hs[i].url; __locSync();
  __natST(function () {
    ev = new Event('popstate'); ev.state = __hs[__hi] ? __hs[__hi].state : null;
    if (typeof PopStateEvent === 'function') try { var p = new PopStateEvent('popstate', { state: ev.state }); ev = p; } catch (x) {}
    window.dispatchEvent(ev);
    if (old.split('#')[0] === nu.split('#')[0] && old !== nu) {
      var hc = new Event('hashchange'); hc.oldURL = old; hc.newURL = nu; window.dispatchEvent(hc);
    }
  }, 0);
}
function __histGo(d, u) {
  var j = __hi + d;
  if (j < 0 || j >= __hs.length || __hs[j].url !== u) return false;
  __histTo(j);
  return true;
}
var history = {
  get length() { return __hs.length; },
  get state() { return __hs[__hi].state; },
  scrollRestoration: 'auto',
  pushState: function (st, t, u) {
    var a = __histUrl(u);
    __hs.length = __hi + 1; __hs.push({ url: a, state: st === undefined ? null : st }); __hi++;
    __urlSet(a, 1); __locSync();
  },
  replaceState: function (st, t, u) {
    var a = __histUrl(u);
    __hs[__hi] = { url: a, state: st === undefined ? null : st };
    __urlSet(a, 0); __locSync();
  },
  go: function (n) {
    n = n | 0;
    if (!n) { __reload(); return; }
    var j = __hi + n, k;
    if (j < 0 || j >= __hs.length) { if (n < 0) __back(); return; }
    for (k = __hi - 1; k >= j; k--) __urlSet(__hs[k].url, 2);
    for (k = __hi + 1; k <= j; k++) __urlSet(__hs[k].url, 3);
    __histTo(j);
  },
  back: function () { this.go(-1); },
  forward: function () { this.go(1); }
};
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
function __locSync() {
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
}
(function () {
  __locSync();
  location.assign = function (u) { __navigate(u); };
  location.replace = function (u) { __navigate(u); };
  location.reload = function () { __reload(); };
  location.toString = function () { return location.href; };
})();

// ---- fetch / XMLHttpRequest (sincroni sotto: la rete blocca finche' la risposta e' arrivata) ----
if (typeof DOMException === 'undefined') {
  var DOMException = function (message, name) {
    this.message = message === undefined ? '' : String(message); this.name = name === undefined ? 'Error' : String(name);
    var codes = { IndexSizeError: 1, HierarchyRequestError: 3, NotFoundError: 8, NotSupportedError: 9, InvalidStateError: 11,
      SyntaxError: 12, InvalidAccessError: 15, SecurityError: 18, NetworkError: 19, AbortError: 20, TimeoutError: 23, DataCloneError: 25 };
    this.code = codes[this.name] || 0;
  };
  DOMException.prototype = Object.create(Error.prototype);
  DOMException.prototype.constructor = DOMException;
  window.DOMException = DOMException;
}
function Headers(init) {
  this._h = {};
  if (!init) return;
  var i, k;
  if (init instanceof Headers) { for (k in init._h) this._h[k] = init._h[k]; }
  else if (Array.isArray(init)) { for (i = 0; i < init.length; i++) this.append(init[i][0], init[i][1]); }
  else if (typeof init[Symbol.iterator] === 'function' && typeof init !== 'string') { for (var e of init) this.append(e[0], e[1]); }
  else { k = Object.keys(init); for (i = 0; i < k.length; i++) this.append(k[i], init[k[i]]); }
}
Headers.prototype.get = function (k) { var v = this._h[String(k).toLowerCase()]; return v === undefined ? null : v; };
Headers.prototype.has = function (k) { return Object.prototype.hasOwnProperty.call(this._h, String(k).toLowerCase()); };
Headers.prototype.set = function (k, v) { this._h[String(k).toLowerCase()] = String(v); };
Headers.prototype.append = function (k, v) { k = String(k).toLowerCase(); this._h[k] = this._h[k] === undefined ? String(v) : this._h[k] + ', ' + v; };
Headers.prototype['delete'] = function (k) { delete this._h[String(k).toLowerCase()]; };
Headers.prototype.forEach = function (f, t) { var k = Object.keys(this._h).sort(); for (var i = 0; i < k.length; i++) f.call(t, this._h[k[i]], k[i], this); };
Headers.prototype.entries = function () { var self = this; return Object.keys(this._h).sort().map(function (k) { return [k, self._h[k]]; })[Symbol.iterator](); };
Headers.prototype.keys = function () { return Object.keys(this._h).sort()[Symbol.iterator](); };
Headers.prototype.values = function () { var self = this; return Object.keys(this._h).sort().map(function (k) { return self._h[k]; })[Symbol.iterator](); };
Headers.prototype[Symbol.iterator] = Headers.prototype.entries;
Headers.prototype.getSetCookie = function () { var v = this.get('set-cookie'); return v === null ? [] : [v]; };
// intestazioni che decide il browser
var __noHdr = { 'host': 1, 'connection': 1, 'content-length': 1, 'user-agent': 1, 'accept-encoding': 1, 'cookie': 1,
  'transfer-encoding': 1, 'keep-alive': 1, 'te': 1, 'trailer': 1, 'upgrade': 1, 'origin': 1, 'referer': 1 };
function __hdrText(h) {
  var t = '', k;
  for (k in h._h) if (!__noHdr[k] && k.indexOf('proxy-') !== 0 && k.indexOf('sec-') !== 0 && !/[\r\n]/.test(h._h[k])) t += k + ': ' + h._h[k] + '\r\n';
  return t;
}
// testo delle intestazioni della risposta -> Headers, testo dello stato
function __parseResp(txt) {
  var h = new Headers(), lines = txt.split('\r\n'), st = '', i, c;
  if (lines.length) { var m = /^HTTP\/[\d.]+ \d+ ?(.*)$/.exec(lines[0]); if (m) st = m[1]; }
  for (i = 1; i < lines.length; i++) { c = lines[i].indexOf(':'); if (c > 0) h.append(lines[i].slice(0, c).trim(), lines[i].slice(c + 1).trim()); }
  return { headers: h, statusText: st };
}
// corpo di una richiesta: stringa o ArrayBuffer (e intestazione Content-Type se manca)
function __bodyOf(b, h) {
  if (b === undefined || b === null) return null;
  if (typeof b === 'string') { if (!h.has('content-type')) h.set('content-type', 'text/plain;charset=UTF-8'); return b; }
  if (b instanceof ArrayBuffer) return b;
  if (ArrayBuffer.isView(b)) return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength);
  if (typeof URLSearchParams !== 'undefined' && b instanceof URLSearchParams) { if (!h.has('content-type')) h.set('content-type', 'application/x-www-form-urlencoded;charset=UTF-8'); return b.toString(); }
  if (b && b.__parts) { if (b.type && !h.has('content-type')) h.set('content-type', b.type); return b.__bytes(); }   // Blob
  if (typeof FormData !== 'undefined' && b instanceof FormData) { var mp = __multipart(b._e); h.set('content-type', 'multipart/form-data; boundary=' + mp[1]); return mp[0]; }
  return String(b);
}
function __absUrl(u) { u = String(u); try { return new URL(u, location.href).href; } catch (e) { return u; } }
function Request(input, init) {
  init = init || {};
  if (input instanceof Request) {
    this.url = input.url; this.method = input.method; this.headers = new Headers(input.headers); this._body = input._body;
    this.signal = input.signal;
  } else { this.url = __absUrl(input); this.method = 'GET'; this.headers = new Headers(); this._body = null; this.signal = null; }
  if (init.method) this.method = String(init.method).toUpperCase();
  if (init.headers) this.headers = new Headers(init.headers);
  if (init.body !== undefined) this._body = init.body;
  if (init.signal) this.signal = init.signal;
  this.credentials = init.credentials || 'same-origin'; this.mode = init.mode || 'cors'; this.cache = init.cache || 'default';
  this.redirect = init.redirect || 'follow'; this.referrer = 'about:client'; this.keepalive = !!init.keepalive;
  this.bodyUsed = false;
}
Request.prototype.clone = function () { return new Request(this); };
Request.prototype.text = function () { var b = this._body; return Promise.resolve(b == null ? '' : typeof b === 'string' ? b : new TextDecoder().decode(b)); };
Request.prototype.arrayBuffer = function () { var b = this._body; return Promise.resolve(b == null ? new ArrayBuffer(0) : typeof b === 'string' ? new TextEncoder().encode(b).buffer : (ArrayBuffer.isView(b) ? b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) : b)); };
Request.prototype.json = function () { return this.text().then(JSON.parse); };
function Response(body, init) {
  init = init || {};
  this._ab = null; this._b = '';
  if (body instanceof ArrayBuffer) this._ab = body;
  else if (body && ArrayBuffer.isView(body)) this._ab = body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength);
  else if (body && body.__parts) this._ab = body.__bytes();
  else if (body !== undefined && body !== null) this._b = String(body);
  this.status = init.status === undefined ? 200 : init.status;
  this.ok = this.status >= 200 && this.status < 300;
  this.statusText = init.statusText !== undefined ? init.statusText : '';
  this.headers = new Headers(init.headers);
  this.url = init.url || '';
  this.type = 'default'; this.redirected = false;
  this.bodyUsed = false;
}
Response.prototype._text = function () {
  if (this._ab) return new TextDecoder().decode(new Uint8Array(this._ab));
  return this._b;
};
Response.prototype._bytes = function () { return this._ab || new TextEncoder().encode(this._b).buffer; };
Response.prototype._use = function () { if (this.bodyUsed) throw new TypeError('Body has already been consumed.'); this.bodyUsed = true; };
Response.prototype.text = function () { var r = this; return new Promise(function (ok) { r._use(); ok(r._text()); }); };
Response.prototype.json = function () { var r = this; return new Promise(function (ok) { r._use(); ok(JSON.parse(r._text())); }); };
Response.prototype.arrayBuffer = function () { var r = this; return new Promise(function (ok) { r._use(); ok(r._bytes()); }); };
Response.prototype.bytes = function () { var r = this; return new Promise(function (ok) { r._use(); ok(new Uint8Array(r._bytes())); }); };
Response.prototype.blob = function () { var r = this; return this.arrayBuffer().then(function (b) { return new Blob([b], { type: r.headers.get('content-type') || '' }); }); };
Response.prototype.clone = function () {
  var c = new Response(this._ab ? this._ab.slice(0) : this._b, { status: this.status, statusText: this.statusText, headers: this.headers, url: this.url });
  return c;
};
// corpo come flusso: un solo pezzo con tutti i byte
Object.defineProperty(Response.prototype, 'body', { get: function () {
  var r = this, done = false;
  if (this._ab === null && this._b === '') return null;
  return { locked: false, getReader: function () {
    return { read: function () {
      if (done) return Promise.resolve({ value: undefined, done: true });
      done = true; r.bodyUsed = true;
      return Promise.resolve({ value: new Uint8Array(r._bytes()), done: false });
    }, releaseLock: function () {}, cancel: function () { done = true; return Promise.resolve(); }, closed: Promise.resolve() };
  }, cancel: function () { return Promise.resolve(); } };
}, configurable: true });
Response.error = function () { var r = new Response(null, { status: 0 }); r.type = 'error'; return r; };
Response.json = function (d, init) { init = init || {}; var h = new Headers(init.headers); if (!h.has('content-type')) h.set('content-type', 'application/json'); return new Response(JSON.stringify(d), { status: init.status, statusText: init.statusText, headers: h }); };
Response.redirect = function (u, st) { return new Response(null, { status: st || 302, headers: { location: String(u) } }); };
// una richiesta HTTP vera -> { ab, status, statusText, headers, url } o null. Con done la risposta arriva dopo
// (processi di servizio, bg.asm) e la pagina non si ferma; senza, o dove non ci sono, si aspetta qui.
var __bgCb = {};
function __bgDone(id, res) { var f = __bgCb[id]; if (f) { delete __bgCb[id]; f(res); } }
function __http(url, method, headers, body, done) {
  var b = __bodyOf(body, headers), h = __hdrText(headers), id;
  if (method === 'GET' || method === 'HEAD') b = null;
  else if (b === null) b = new ArrayBuffer(0);   // POST senza corpo: Content-Length: 0 (altrimenti 411)
  function end(ab) {
    if (ab === null) { if (__traceOn()) console.log('HTTP ' + method + ' ' + url + ' -> errore'); return null; }
    var m = __fetchMeta(), p = __parseResp(m[1]);
    if (__traceOn()) console.log('HTTP ' + method + ' ' + url.slice(0, 160) + ' -> ' + m[0] + ' ' + ab.byteLength + ' byte' + (b ? ' (corpo ' + (typeof b === 'string' ? b.length : b.byteLength) + ')' : ''));
    return { ab: method === 'HEAD' ? new ArrayBuffer(0) : ab, status: m[0], statusText: p.statusText, headers: p.headers, url: m[2] || url };
  }
  if (done) {
    id = __fetchBg(url, method, h, b);
    if (id >= 0) { __bgCb[id] = function (res) { done(end(res ? __bgTake(ArrayBuffer.prototype) : null)); }; return; }
  }
  var r = end(__fetchX(url, method, h, b, true, ArrayBuffer.prototype));
  if (done) done(r); else return r;
}
function fetch(input, init) {
  return new Promise(function (resolve, reject) {
    var req, sg;
    try { req = new Request(input, init); } catch (e) { reject(e); return; }
    sg = req.signal;
    function aborted() { reject(sg.reason || new DOMException('The operation was aborted.', 'AbortError')); }
    if (sg && sg.aborted) { aborted(); return; }
    if (sg && sg.addEventListener) sg.addEventListener('abort', aborted);
    __natST(function () {
      if (sg && sg.aborted) return;
      __http(req.url, req.method, req.headers, req._body, function (r) {
        if (sg && sg.removeEventListener) sg.removeEventListener('abort', aborted);
        if (sg && sg.aborted) return;
        if (r === null) { reject(new TypeError('Failed to fetch')); return; }
        var res = new Response(r.ab, { status: r.status, statusText: r.statusText, headers: r.headers, url: r.url });
        res.redirected = r.url !== req.url;
        resolve(res);
      });
    }, 0);
  });
}
function XMLHttpRequest() {
  this.readyState = 0; this.status = 0; this.statusText = ''; this.responseText = ''; this.response = '';
  this.responseType = ''; this.responseURL = ''; this.timeout = 0; this.withCredentials = false;
  this._h = new Headers(); this._l = {}; this._rh = null;
  var self = this;
  this.upload = { addEventListener: function () {}, removeEventListener: function () {} };
}
XMLHttpRequest.prototype.onreadystatechange = null; XMLHttpRequest.prototype.onload = null; XMLHttpRequest.prototype.onerror = null;
XMLHttpRequest.prototype.onloadend = null; XMLHttpRequest.prototype.onloadstart = null; XMLHttpRequest.prototype.onprogress = null;
XMLHttpRequest.prototype.onabort = null; XMLHttpRequest.prototype.ontimeout = null;
XMLHttpRequest.UNSENT = 0; XMLHttpRequest.OPENED = 1; XMLHttpRequest.HEADERS_RECEIVED = 2; XMLHttpRequest.LOADING = 3; XMLHttpRequest.DONE = 4;
XMLHttpRequest.prototype.addEventListener = function (t, f) { (this._l[t] = this._l[t] || []).push(f); };
XMLHttpRequest.prototype.removeEventListener = function (t, f) { var a = this._l[t]; if (a) { var i = a.indexOf(f); if (i >= 0) a.splice(i, 1); } };
XMLHttpRequest.prototype._fire = function (t, extra) {
  var ev = { type: t, target: this, currentTarget: this, lengthComputable: false, loaded: 0, total: 0 }, k;
  if (extra) for (k in extra) ev[k] = extra[k];
  var h = this['on' + t];
  if (typeof h === 'function') h.call(this, ev);
  var a = (this._l[t] || []).slice();
  for (var i = 0; i < a.length; i++) a[i].call(this, ev);
};
XMLHttpRequest.prototype.dispatchEvent = function (e) { this._fire(e.type); return true; };
XMLHttpRequest.prototype.open = function (m, u, async) {
  this._m = String(m).toUpperCase(); this._u = __absUrl(u); this._async = async !== false;
  this._seq = (this._seq || 0) + 1;
  this._h = new Headers(); this._abort = false; this.readyState = 1; this.status = 0; this._rh = null;
  this._fire('readystatechange');
};
XMLHttpRequest.prototype.setRequestHeader = function (k, v) { this._h.append(k, v); };
XMLHttpRequest.prototype.getResponseHeader = function (k) { return this._rh ? this._rh.get(k) : null; };
XMLHttpRequest.prototype.getAllResponseHeaders = function () { var t = ''; if (this._rh) this._rh.forEach(function (v, k) { t += k + ': ' + v + '\r\n'; }); return t; };
XMLHttpRequest.prototype.overrideMimeType = function () {};
XMLHttpRequest.prototype.abort = function () { this._abort = true; if (this.readyState > 0 && this.readyState < 4) { this.readyState = 4; this._fire('readystatechange'); this._fire('abort'); this._fire('loadend'); } this.readyState = 0; };
XMLHttpRequest.prototype.send = function (body) {
  var x = this, seq = (this._seq = (this._seq || 0) + 1), tm = 0;
  function run() {
    if (x._abort || x._seq !== seq) return;
    x._fire('loadstart');
    if (!x._async) { end(__http(x._u, x._m, x._h, body)); return; }
    if (x.timeout > 0) tm = __natST(function () {
      if (x._abort || x._seq !== seq || x.readyState === 4) return;
      x._seq++; x.readyState = 4; x.status = 0;
      x._fire('readystatechange'); x._fire('timeout'); x._fire('loadend');
    }, x.timeout);
    __http(x._u, x._m, x._h, body, end);
  }
  function end(r) {
    if (tm) __natCT(tm);
    if (x._abort || x._seq !== seq) return;
    x.readyState = 4;
    if (r === null) { x.status = 0; x._fire('readystatechange'); x._fire('error'); x._fire('loadend'); return; }
    x.status = r.status; x.statusText = r.statusText; x.responseURL = r.url; x._rh = r.headers;
    var t = x.responseType;
    if (t === 'arraybuffer') { x.response = r.ab; }
    else if (t === 'blob') { x.response = new Blob([r.ab], { type: r.headers.get('content-type') || '' }); }
    else {
      x.responseText = new TextDecoder().decode(new Uint8Array(r.ab));
      if (t === 'json') { try { x.response = JSON.parse(x.responseText); } catch (e) { x.response = null; } }
      else if (t === 'document') x.response = null;
      else x.response = x.responseText;
    }
    var n = r.ab.byteLength;
    x._fire('readystatechange');
    x._fire('progress', { loaded: n, total: n, lengthComputable: true });
    x._fire('load', { loaded: n, total: n, lengthComputable: true });
    x._fire('loadend', { loaded: n, total: n, lengthComputable: true });
  }
  if (this._async) __natST(run, 0); else run();
};
// Blob (semplice: i byte stanno in memoria)
if (typeof Blob === 'undefined') {
  var Blob = function (parts, opts) {
    this.__parts = parts || []; this.type = opts && opts.type ? String(opts.type).toLowerCase() : '';
    this.size = this.__bytes().byteLength;
  };
  Blob.prototype.__bytes = function () {
    if (this.__ab) return this.__ab;
    var bufs = [], n = 0, i, p, u;
    for (i = 0; i < this.__parts.length; i++) {
      p = this.__parts[i];
      if (p instanceof ArrayBuffer) u = new Uint8Array(p);
      else if (ArrayBuffer.isView(p)) u = new Uint8Array(p.buffer, p.byteOffset, p.byteLength);
      else if (p && p.__parts) u = new Uint8Array(p.__bytes());
      else u = new TextEncoder().encode(String(p));
      bufs.push(u); n += u.length;
    }
    var out = new Uint8Array(n), o = 0;
    for (i = 0; i < bufs.length; i++) { out.set(bufs[i], o); o += bufs[i].length; }
    return (this.__ab = out.buffer);
  };
  Blob.prototype.arrayBuffer = function () { return Promise.resolve(this.__bytes().slice(0)); };
  Blob.prototype.text = function () { return Promise.resolve(new TextDecoder().decode(new Uint8Array(this.__bytes()))); };
  Blob.prototype.slice = function (a, b, t) { return new Blob([this.__bytes().slice(a || 0, b === undefined ? this.size : b)], { type: t || '' }); };
  Blob.prototype.bytes = function () { return Promise.resolve(new Uint8Array(this.__bytes().slice(0))); };
  var File = function (parts, name, opts) { Blob.call(this, parts, opts); this.name = String(name); this.lastModified = Date.now(); };
  File.prototype = Object.create(Blob.prototype);
  window.Blob = Blob; window.File = File;
}

// ---- tastiera, fuoco e campi di modulo ---------------------------------------------------------------------------
var __focus = null;
var __KN = { 1: 'Escape', 14: 'Backspace', 15: 'Tab', 28: 'Enter', 96: 'Enter', 57: ' ', 103: 'ArrowUp', 108: 'ArrowDown', 105: 'ArrowLeft', 106: 'ArrowRight',
  102: 'Home', 107: 'End', 104: 'PageUp', 109: 'PageDown', 110: 'Insert', 111: 'Delete', 42: 'Shift', 54: 'Shift', 29: 'Control', 97: 'Control', 56: 'Alt', 100: 'AltGraph', 58: 'CapsLock', 87: 'F11', 88: 'F12' };
var __KC = {};
(function () {
  var i, r1 = 'QWERTYUIOP', r2 = 'ASDFGHJKL', r3 = 'ZXCVBNM';
  for (i = 0; i < 10; i++) __KC[16 + i] = 'Key' + r1[i];
  for (i = 0; i < 9; i++) __KC[30 + i] = 'Key' + r2[i];
  for (i = 0; i < 7; i++) __KC[44 + i] = 'Key' + r3[i];
  for (i = 0; i < 9; i++) __KC[2 + i] = 'Digit' + (i + 1);
  __KC[11] = 'Digit0';
  for (i = 0; i < 10; i++) { __KN[59 + i] = 'F' + (i + 1); __KC[59 + i] = 'F' + (i + 1); }
  var nm = { 1: 'Escape', 14: 'Backspace', 15: 'Tab', 28: 'Enter', 57: 'Space', 103: 'ArrowUp', 108: 'ArrowDown', 105: 'ArrowLeft', 106: 'ArrowRight', 111: 'Delete', 102: 'Home', 107: 'End', 104: 'PageUp', 109: 'PageDown', 42: 'ShiftLeft', 29: 'ControlLeft', 56: 'AltLeft' };
  for (i in nm) __KC[i] = nm[i];
})();
var __KCODE = { Enter: 13, Backspace: 8, Tab: 9, Escape: 27, ' ': 32, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40, Delete: 46, Home: 36, End: 35, PageUp: 33, PageDown: 34, Shift: 16, Control: 17, Alt: 18 };
function __legacyCode(key) {
  var c;
  if (__KCODE[key] !== undefined) return __KCODE[key];
  if (key.length === 1) { c = key.toUpperCase().charCodeAt(0); return c; }
  if (key.charAt(0) === 'F' && key.length <= 3) return 111 + parseInt(key.slice(1), 10);
  return 0;
}
function __cpCount(s) {
  var n = 0, i, c;
  for (i = 0; i < s.length; i++) { c = s.charCodeAt(i); if (c >= 0xDC00 && c <= 0xDFFF && i > 0 && s.charCodeAt(i - 1) >= 0xD800 && s.charCodeAt(i - 1) <= 0xDBFF) continue; n++; }
  return n;
}
function __tag(el) { return el && el.tagName ? el.tagName.toUpperCase() : ''; }
function __ftype(el) { return (el.getAttribute('type') || 'text').toLowerCase(); }
function __isTextField(el) {
  var t = __tag(el), ty;
  if (t === 'TEXTAREA') return true;
  if (t !== 'INPUT') return false;
  ty = __ftype(el);
  return ty !== 'checkbox' && ty !== 'radio' && ty !== 'button' && ty !== 'submit' && ty !== 'reset' && ty !== 'image' && ty !== 'file' && ty !== 'hidden' && ty !== 'range' && ty !== 'color';
}
function __focusable(el) {
  var t = __tag(el);
  if (t === 'INPUT' || t === 'TEXTAREA' || t === 'SELECT' || t === 'BUTTON') return !el.hasAttribute('disabled') && (t !== 'INPUT' || __ftype(el) !== 'hidden');
  if ((t === 'A' || t === 'AREA') && el.hasAttribute('href')) return true;
  if (t === 'IFRAME' || t === 'SUMMARY') return true;
  t = el.getAttribute('contenteditable');
  return (t !== null && t !== 'false') || /^\s*[+-]?\d/.test(el.getAttribute('tabindex') || '');
}
function __closest(el, tag) {
  while (el && el.nodeType === 1) { if (__tag(el) === tag) return el; el = el.parentNode; }
  return null;
}
function __fire(el, type, bubbles, props) {
  var ev = new Event(type, { bubbles: bubbles }), k;
  ev.target = el;
  if (props) for (k in props) ev[k] = props[k];
  __dispatch(el, ev);
  return ev;
}
function __caretOf(el) {
  var v = el.value, c = el.__caret;
  if (c === undefined || c > v.length) c = v.length;
  if (c < 0) c = 0;
  return c;
}
function __updateCaret() {
  var el = __focus, v, c, b, line, col, gs, size;
  if (!el || !__isTextField(el)) {              // cornice del fuoco solo sui controlli, non sui riquadri con tabindex
    v = __tag(el); __setfocus(v === 'INPUT' || v === 'SELECT' || v === 'BUTTON' ? el : null, 0, -1); return;
  }
  v = el.value; c = __caretOf(el); b = v.slice(0, c);
  if (__tag(el) === 'TEXTAREA') {
    line = b.split('\n').length - 1;
    col = __cpCount(b.slice(b.lastIndexOf('\n') + 1));
    __setfocus(el, col, line);
    return;
  }
  col = __cpCount(b);
  size = parseInt(el.getAttribute('size') || '20', 10) || 20;
  gs = parseInt(el.getAttribute('data-gs') || '0', 10) || 0;
  if (col < gs) gs = col;
  if (col > gs + size - 1) gs = col - size + 1;
  if (String(gs) !== (el.getAttribute('data-gs') || '0')) el.setAttribute('data-gs', String(gs));
  __setfocus(el, col - gs, -1);
}
function __setFocus(el) {
  var old = __focus, rt = { relatedTarget: el || null, composed: true };
  if (old === el) return;
  if (old) {
    if (old.__fv !== undefined && old.value !== old.__fv) __fire(old, 'change', true);
    __focus = null;
    document.activeElement = document.body;
    __fire(old, 'blur', false, rt); __fire(old, 'focusout', true, rt);
    if (__focus) return;                        // un gestore di blur ha gia' spostato il fuoco altrove
  }
  __focus = el;
  if (el) {
    document.activeElement = el;
    if (__isTextField(el)) { el.__fv = el.value; el.__caret = el.value.length; } else el.__fv = undefined;
    rt = { relatedTarget: old || null, composed: true };
    __fire(el, 'focus', false, rt); if (__focus === el) __fire(el, 'focusin', true, rt);
  }
  __updateCaret();
}
__EP.focus = function () { if (__focusable(this)) __setFocus(this); };
__EP.blur = function () { if (__focus === this) __setFocus(null); };
__EP.select = function () { if (__isTextField(this)) { this.__caret = this.value.length; this.selectionStart = 0; this.selectionEnd = this.value.length; if (__focus === this) __updateCaret(); } };
__EP.setSelectionRange = function (a, b) { this.__caret = b; this.selectionStart = a; this.selectionEnd = b; if (__focus === this) __updateCaret(); };
function __focusables() {
  var all = document.querySelectorAll('input, textarea, select, button, a[href], [tabindex], [contenteditable]'), r = [], i;
  for (i = 0; i < all.length; i++) if (__focusable(all[i]) && !/^\s*-/.test(all[i].getAttribute('tabindex') || '')) r.push(all[i]);
  return r;
}
function __options(sel) { return sel.querySelectorAll('option'); }
function __selIndex(sel) {
  var o = __options(sel), i;
  for (i = 0; i < o.length; i++) if (o[i].hasAttribute('selected')) return i;
  return o.length ? 0 : -1;
}
function __selSet(sel, k) {
  var o = __options(sel), i;
  if (k < 0 || k >= o.length) return;
  for (i = 0; i < o.length; i++) { if (i === k) o[i].setAttribute('selected', ''); else o[i].removeAttribute('selected'); }
}
// voci di un modulo come le invia il browser: [nome, valore] (valore stringa, o File per <input type=file>)
function __formEntries(form, submitter) {
  var els = form.querySelectorAll('input, select, textarea, button'), q = [], i, e, t, n, v, ty, o;
  for (i = 0; i < els.length; i++) {
    e = els[i]; n = e.getAttribute('name');
    if (!n || e.hasAttribute('disabled')) continue;
    t = __tag(e); v = null;
    if (t === 'INPUT') {
      ty = __ftype(e);
      if (ty === 'checkbox' || ty === 'radio') { if (e.hasAttribute('checked')) v = e.getAttribute('value') || 'on'; }
      else if (ty === 'file') v = (e.files && e.files.length) ? e.files[0] : new File([], '', { type: 'application/octet-stream' });
      else if (ty === 'submit' || ty === 'button' || ty === 'reset' || ty === 'image') { if (e === submitter) v = e.getAttribute('value') || ''; }
      else v = e.value;
    } else if (t === 'BUTTON') { if (e === submitter) v = e.getAttribute('value') || ''; }
    else if (t === 'SELECT') { o = __options(e); v = o.length ? e.value : null; }
    else v = e.value;
    if (v !== null) q.push([n, v]);
  }
  return q;
}
function __crlf(s) { return String(s).replace(/\r\n|\r|\n/g, '\r\n'); }
function __urlenc(s) { return encodeURIComponent(s).split('%20').join('+').replace(/[!'()~]/g, function (c) { return '%' + c.charCodeAt(0).toString(16).toUpperCase(); }); }
function __formQuery(form, submitter) {
  return __formEntries(form, submitter).map(function (p) { return __urlenc(__crlf(p[0])) + '=' + __urlenc(typeof p[1] === 'string' ? __crlf(p[1]) : p[1].name); }).join('&');
}
// multipart/form-data (RFC 7578): -> [ArrayBuffer, confine]
function __multipart(entries) {
  var b = '----girino' + Math.random().toString(36).slice(2) + Date.now().toString(36), parts = [], i, k, v;
  function q(s) { return String(s).replace(/\r\n|\r|\n/g, '\r\n').replace(/"/g, '%22').replace(/\r\n/g, '%0D%0A'); }
  for (i = 0; i < entries.length; i++) {
    k = entries[i][0]; v = entries[i][1];
    if (v && v.__parts) {
      parts.push('--' + b + '\r\nContent-Disposition: form-data; name="' + q(k) + '"; filename="' + q(v.name !== undefined ? v.name : 'blob') + '"\r\nContent-Type: ' + (v.type || 'application/octet-stream') + '\r\n\r\n', v, '\r\n');
    } else parts.push('--' + b + '\r\nContent-Disposition: form-data; name="' + q(k) + '"\r\n\r\n' + String(v).replace(/\r\n|\r|\n/g, '\r\n') + '\r\n');
  }
  parts.push('--' + b + '--\r\n');
  return [new Blob(parts).__bytes(), b];
}
// invio di un modulo: GET con la query, POST urlencoded, multipart o text/plain (formaction & c. del pulsante vincono)
function __submitForm(form, submitter, noEvent) {
  var ev, act, k, q, method, enc, sa = function (n) { return submitter && submitter.hasAttribute && submitter.hasAttribute('form' + n) ? submitter.getAttribute('form' + n) : form.getAttribute(n); };
  if (!noEvent) {
    ev = new Event('submit', { bubbles: true, cancelable: true }); ev.target = form; ev.submitter = submitter || null;
    if (!__dispatch(form, ev)) return;
  }
  act = sa('action') || location.href;
  k = act.indexOf('#'); if (k >= 0) act = act.slice(0, k);
  method = (sa('method') || 'get').toLowerCase();
  enc = (sa('enctype') || '').toLowerCase();
  if (method === 'dialog') return;
  if (method !== 'post') {
    k = act.indexOf('?'); if (k >= 0) act = act.slice(0, k);
    q = __formQuery(form, submitter);
    __navigate(act + (q ? '?' + q : ''));
    return;
  }
  var en = __formEntries(form, submitter), body, ct;
  if (enc === 'multipart/form-data') { q = __multipart(en); body = q[0]; ct = 'multipart/form-data; boundary=' + q[1]; }
  else if (enc === 'text/plain') { body = en.map(function (p) { return p[0] + '=' + (typeof p[1] === 'string' ? p[1] : p[1].name); }).join('\r\n') + '\r\n'; ct = 'text/plain'; }
  else { body = __formQuery(form, submitter); ct = 'application/x-www-form-urlencoded'; }
  __navigate(act, 'POST', 'Content-Type: ' + ct + '\r\n', body);
}
__EP.submit = function () { if (this.tagName === 'FORM') __submitForm(this, null, true); };
__EP.requestSubmit = function (s) { if (this.tagName === 'FORM') __submitForm(this, s || null); };
// clic dell'utente: pointerdown, mousedown (se nessuno lo impedisce il fuoco va al primo antenato che lo accetta,
// o a nessuno), pointerup, mouseup, click. Se il bersaglio sparisce durante il mousedown il click non arriva
function __userClick(t, type, x, y) {
  var md, n;
  function mk(C, ty, b) {
    var e = new C(ty, { bubbles: true, cancelable: true, composed: true, view: window, detail: C === PointerEvent && ty !== 'click' ? 0 : 1, clientX: x, clientY: y, screenX: x, screenY: y, button: 0, buttons: b, pointerId: 1, isPrimary: true, pressure: b ? 0.5 : 0 });
    e.pageX = x; e.pageY = y; e.isTrusted = true;
    return e;
  }
  __dispatch(t, mk(PointerEvent, 'pointerdown', 1));
  md = __dispatch(t, mk(MouseEvent, 'mousedown', 1));
  if (md) {
    for (n = t; n; n = n.parentNode || n.__host) if (n.nodeType === 1 && (__focusable(n) || __tag(n) === 'LABEL')) break;
    if (!n) __setFocus(null); else if (__tag(n) !== 'LABEL') __setFocus(n);
  }
  if (!t.isConnected) return false;
  __dispatch(t, mk(PointerEvent, 'pointerup', 0));
  __dispatch(t, mk(MouseEvent, 'mouseup', 0));
  if (!t.isConnected) return false;
  return __dispatch(t, mk(PointerEvent, 'click', 0));
}
function __clickDefault(t) {
  var el = t, tag, ty, form, r, i, name, all;
  for (r = t; r && r.nodeType === 1; r = r.parentNode) {      // <audio controls>, <video>: un clic avvia o mette in pausa
    tag = __tag(r);
    if (tag === 'AUDIO' || tag === 'VIDEO') { if (r.paused) r.play(); else r.pause(); return; }
  }
  while (el && el.nodeType === 1) {
    tag = __tag(el);
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || tag === 'BUTTON' || tag === 'LABEL') break;
    el = el.parentNode;
  }
  if (!el || el.nodeType !== 1) return;
  if (el.hasAttribute('disabled')) return;
  if (tag === 'LABEL') {
    var f = el.getAttribute('for'), target = f ? document.getElementById(f) : el.querySelector('input, textarea, select');
    if (target && target !== t) { if (__isTextField(target)) __setFocus(target); else target.click(); }
    return;
  }
  if (tag === 'TEXTAREA') { __setFocus(el); return; }
  if (tag === 'SELECT') {
    __setFocus(el);
    i = __selIndex(el); r = __options(el).length;
    if (r > 1) { __selSet(el, (i + 1) % r); __fire(el, 'input', true); __fire(el, 'change', true); }
    return;
  }
  ty = tag === 'BUTTON' ? (el.getAttribute('type') || 'submit').toLowerCase() : __ftype(el);
  if (tag === 'INPUT' && __isTextField(el)) { __setFocus(el); return; }
  __setFocus(el);
  if (ty === 'checkbox') {
    el.checked = !el.hasAttribute('checked');
    __fire(el, 'input', true); __fire(el, 'change', true);
  } else if (ty === 'radio') {
    if (!el.hasAttribute('checked')) {
      name = el.getAttribute('name'); form = __closest(el, 'FORM') || document;
      if (name) { all = form.querySelectorAll('input'); for (i = 0; i < all.length; i++) if (all[i] !== el && __ftype(all[i]) === 'radio' && all[i].getAttribute('name') === name) all[i].checked = false; }
      el.checked = true;
      __fire(el, 'input', true); __fire(el, 'change', true);
    }
  } else if (ty === 'submit' || ty === 'image') {
    form = __closest(el, 'FORM'); if (form) __submitForm(form, el);
  } else if (ty === 'reset') {
    form = __closest(el, 'FORM');
    if (form) { all = form.querySelectorAll('input, textarea'); for (i = 0; i < all.length; i++) if (__isTextField(all[i])) all[i].value = all[i].__dv !== undefined ? all[i].__dv : ''; }
  }
}
function __insertText(el, s) {
  var v = el.value, c = __caretOf(el), ml = parseInt(el.getAttribute('maxlength') || '-1', 10), ty = __tag(el) === 'INPUT' ? __ftype(el) : 'text';
  if (ml >= 0 && v.length + s.length > ml) return false;
  if (ty === 'number' && '0123456789.-+eE'.indexOf(s) < 0) return false;
  el.value = v.slice(0, c) + s + v.slice(c);
  el.__caret = c + s.length;
  return true;
}
function __editKey(el, key, ev) {
  var t = __tag(el), v, c, ro, nl, ty, changed = false, k, ls, le, col, target;
  if (t === 'SELECT') {
    if (key === 'ArrowDown' || key === 'ArrowRight') { k = __selIndex(el); if (k < __options(el).length - 1) { __selSet(el, k + 1); __fire(el, 'input', true); __fire(el, 'change', true); } return true; }
    if (key === 'ArrowUp' || key === 'ArrowLeft') { k = __selIndex(el); if (k > 0) { __selSet(el, k - 1); __fire(el, 'input', true); __fire(el, 'change', true); } return true; }
    return false;
  }
  if (!__isTextField(el)) {
    if (t === 'A' || t === 'AREA' ? key === 'Enter' : (key === ' ' || key === 'Enter') && (t === 'INPUT' || t === 'BUTTON' || t === 'SUMMARY')) { el.click(); return true; }
    return false;
  }
  v = el.value; c = __caretOf(el); ro = el.hasAttribute('readonly') || el.hasAttribute('disabled');
  switch (key) {
    case 'Backspace':
      if (ro || c === 0) return true;
      k = c - 1; if (k > 0 && v.charCodeAt(k) >= 0xDC00 && v.charCodeAt(k) <= 0xDFFF && v.charCodeAt(k - 1) >= 0xD800 && v.charCodeAt(k - 1) <= 0xDBFF) k--;
      el.value = v.slice(0, k) + v.slice(c); el.__caret = k; changed = true; break;
    case 'Delete':
      if (ro || c >= v.length) return true;
      k = c + 1; if (v.charCodeAt(c) >= 0xD800 && v.charCodeAt(c) <= 0xDBFF && k < v.length) k++;
      el.value = v.slice(0, c) + v.slice(k); changed = true; break;
    case 'ArrowLeft': if (c > 0) { c--; if (c > 0 && v.charCodeAt(c) >= 0xDC00 && v.charCodeAt(c) <= 0xDFFF) c--; } el.__caret = c; break;
    case 'ArrowRight': if (c < v.length) { c++; if (c < v.length && v.charCodeAt(c) >= 0xDC00 && v.charCodeAt(c) <= 0xDFFF) c++; } el.__caret = c; break;
    case 'Home': el.__caret = t === 'TEXTAREA' ? v.lastIndexOf('\n', c - 1) + 1 : 0; break;
    case 'End': if (t === 'TEXTAREA') { k = v.indexOf('\n', c); el.__caret = k < 0 ? v.length : k; } else el.__caret = v.length; break;
    case 'ArrowUp': case 'ArrowDown':
      if (t !== 'TEXTAREA') { el.__caret = key === 'ArrowUp' ? 0 : v.length; break; }
      ls = v.lastIndexOf('\n', c - 1) + 1; col = c - ls;
      if (key === 'ArrowUp') { if (ls === 0) { el.__caret = 0; break; } le = ls - 1; ls = v.lastIndexOf('\n', le - 1) + 1; el.__caret = Math.min(ls + col, le); }
      else { le = v.indexOf('\n', c); if (le < 0) { el.__caret = v.length; break; } k = v.indexOf('\n', le + 1); if (k < 0) k = v.length; el.__caret = Math.min(le + 1 + col, k); }
      break;
    case 'Enter':
      if (t === 'TEXTAREA') { if (!ro && __insertText(el, '\n')) changed = true; break; }
      if (el.__fv !== undefined && el.value !== el.__fv) { __fire(el, 'change', true); el.__fv = el.value; }
      target = __closest(el, 'FORM');
      if (target) {
        var sb = target.querySelector('input[type=submit], button[type=submit], button:not([type])');
        __submitForm(target, sb);
      }
      return true;
    case 'Escape': __setFocus(null); return true;
    case 'Tab': return false;
    default:
      if (ro || key.length === 0 || (key.length > 2) || (key.length === 2 && !(key.charCodeAt(0) >= 0xD800 && key.charCodeAt(0) <= 0xDBFF))) return key.length > 1;
      if (__insertText(el, key)) changed = true;
  }
  if (changed) { el.selectionStart = el.selectionEnd = el.__caret; __fire(el, 'input', true, { inputType: key === 'Backspace' || key === 'Delete' ? 'deleteContentBackward' : 'insertText', data: key.length <= 2 ? key : null }); }
  __updateCaret();
  return true;
}
function __keyEvent(code, cp, mods, type) {
  var key = cp ? String.fromCodePoint(cp) : (__KN[code] || 'Unidentified'), tgt = __focus || document.body || document.documentElement, ev, ok, l, i, n;
  ev = new Event(type ? 'keyup' : 'keydown', { bubbles: true });
  ev.key = key; ev.code = __KC[code] || ''; ev.keyCode = ev.which = __legacyCode(key);
  ev.shiftKey = (mods & 1) !== 0; ev.ctrlKey = (mods & 4) !== 0; ev.altKey = (mods & 8) !== 0; ev.metaKey = false; ev.repeat = false;
  ev.target = tgt;
  ok = __dispatch(tgt, ev);
  if (type) return false;
  if (!ok) return true;
  if (cp && !ev.ctrlKey && !ev.altKey) { var kp = new Event('keypress', { bubbles: true }); kp.key = key; kp.keyCode = kp.which = cp; kp.charCode = cp; kp.target = tgt; if (!__dispatch(tgt, kp)) return true; }
  if (key === 'Tab' && !ev.ctrlKey && !ev.altKey) {
    l = __focusables(); if (!l.length) return false;
    i = __focus ? l.indexOf(__focus) : -1;
    n = ev.shiftKey ? (i <= 0 ? l.length - 1 : i - 1) : (i + 1) % l.length;
    __setFocus(l[n]); return true;
  }
  if (__focus && !ev.ctrlKey && !ev.altKey) return __editKey(__focus, key, ev);
  return false;
}
// ---- finestra e costruttori del DOM (prima mancavano: "self is not defined", instanceof HTMLElement...) ----
var self = window, top = window, parent = window, frames = window;
function Node() { throw new TypeError("Illegal constructor"); }
Node.prototype = __EP;
Node.ELEMENT_NODE = 1; Node.ATTRIBUTE_NODE = 2; Node.TEXT_NODE = 3; Node.COMMENT_NODE = 8;
Node.DOCUMENT_NODE = 9; Node.DOCUMENT_FRAGMENT_NODE = 11;
var Element = Node, HTMLElement = Node, HTMLDivElement = Node, HTMLAnchorElement = Node, HTMLImageElement = Node,
    HTMLInputElement = Node, HTMLFormElement = Node, HTMLScriptElement = Node, SVGElement = Node, Text = Node,
    DocumentFragment = Node, EventTarget = Node;
function __imgEv(el, ok) { el.dispatchEvent(new Event(ok ? 'load' : 'error')); }
function Image(w, h) {
  var i = document.createElement('img');
  if (w !== undefined) i.setAttribute('width', String(w));
  if (h !== undefined) i.setAttribute('height', String(h));
  return i;
}
// attributi con namespace (SVG, xlink): il namespace si ignora, conta il nome locale (o qualificato)
__EP.setAttributeNS = function (ns, n, v) { this.setAttribute(n, v); };
__EP.getAttributeNS = function (ns, n) { var v = this.getAttribute(n); if (v === null) { var i = n.indexOf(':'); if (i < 0) { var a = this.attributes || [], k; for (k = 0; k < a.length; k++) if (a[k].name.split(':').pop() === n) return a[k].value; } } return v; };
__EP.hasAttributeNS = function (ns, n) { return this.getAttributeNS(ns, n) !== null; };
__EP.removeAttributeNS = function (ns, n) { this.removeAttribute(n); };
__EP.setAttributeNodeNS = __EP.setAttributeNode || function (a) { this.setAttribute(a.name, a.value); };
__EP.toggleAttribute = function (n, force) {
  var has = this.hasAttribute(n);
  if (force === undefined) force = !has;
  if (force && !has) this.setAttribute(n, '');
  else if (!force && has) this.removeAttribute(n);
  return !!force;
};
Event.prototype.initEvent = function (type, bubbles, cancelable) { this.type = type; this.bubbles = !!bubbles; this.cancelable = !!cancelable; };
Event.prototype.initCustomEvent = function (type, bubbles, cancelable, detail) { this.initEvent(type, bubbles, cancelable); this.detail = detail; };
document.createEvent = function () { return new Event(''); };
var customElements = {
  __d: {},
  define: function (n, c) { this.__d[n] = c; },
  get: function (n) { return this.__d[n]; },
  whenDefined: function (n) { return Promise.resolve(this.__d[n]); },
  upgrade: function () {}
};
Object.defineProperty(document, 'currentScript', { get: function () { return globalThis.__curScript || null; } });
// performance.timing e la voce "navigation" (lette dalle statistiche dei siti)
performance.timing = (function () {
  var t = performance.timeOrigin, k, o = {}, n = ['navigationStart', 'fetchStart', 'domainLookupStart', 'domainLookupEnd',
    'connectStart', 'connectEnd', 'requestStart', 'responseStart', 'responseEnd', 'domLoading', 'domInteractive',
    'domContentLoadedEventStart', 'domContentLoadedEventEnd', 'domComplete', 'loadEventStart', 'loadEventEnd'];
  for (k = 0; k < n.length; k++) o[n[k]] = t;
  o.unloadEventStart = o.unloadEventEnd = o.redirectStart = o.redirectEnd = o.secureConnectionStart = 0;
  return o;
})();
performance.navigation = { type: 0, redirectCount: 0 };
performance.__e.push({ name: location.href, entryType: 'navigation', startTime: 0, duration: 0, type: 'navigate',
  fetchStart: 0, responseStart: 0, responseEnd: 0, domInteractive: 0, domContentLoadedEventEnd: 0, loadEventEnd: 0 });
var HTMLVideoElement = Node, HTMLAudioElement = Node, HTMLMediaElement = Node, HTMLCanvasElement = Node,
    HTMLIFrameElement = Node, HTMLButtonElement = Node, HTMLSelectElement = Node, HTMLTextAreaElement = Node,
    HTMLLinkElement = Node, HTMLStyleElement = Node, HTMLTemplateElement = Node, HTMLBodyElement = Node,
    HTMLHeadElement = Node, HTMLHtmlElement = Node, HTMLSpanElement = Node, HTMLParagraphElement = Node,
    HTMLUListElement = Node, HTMLLIElement = Node, HTMLTableElement = Node, Document = Node, HTMLDocument = Node,
    CharacterData = Node, Comment = Node, ShadowRoot = Node;
// ---- osservatori ----
// Scorrimento, misure e osservatori si guardano ogni 50 ms, e solo se l'impaginazione o lo scorrimento sono
// cambiati (__vw): un giro per tutti, non uno per ogni modifica del DOM. Parte al primo osservatore o ascoltatore
var __vwOn = false, __vwS = 0, __vwG = -1, __vwNew = false, __ios = [], __ros = [];
function __viewWatch() { if (!__vwOn) { __vwOn = true; __natST(__viewTick, 0); } }
function __viewTick() {
  var s = __vw(0), g = __vw(4), w = __vw(2), h = __vw(1), i, l;
  __natST(__viewTick, 50);
  if (w !== innerWidth || h !== innerHeight) {
    innerWidth = w; innerHeight = h;
    __dispatch(window, new Event('resize'));
  }
  if (s !== __vwS) { __vwS = s; __dispatch(document, new Event('scroll', { bubbles: true })); }
  else if (g === __vwG && !__vwNew) return;
  __vwG = g; __vwNew = false;
  l = __ros.slice(); for (i = 0; i < l.length; i++) l[i].__check();
  l = __ios.slice(); for (i = 0; i < l.length; i++) l[i].__check();
}
function __obsCall(o, q) { try { o.__cb.call(o, q, o); } catch (e) { __reportErr(e); } }
function __obsOff(list, o) { var k = list.indexOf(o); if (k >= 0) list.splice(k, 1); }
function IntersectionObserverEntry(o) { for (var k in o) this[k] = o[k]; }
['time', 'target', 'rootBounds', 'boundingClientRect', 'intersectionRect', 'isIntersecting', 'intersectionRatio'].forEach(function (k) { IntersectionObserverEntry.prototype[k] = undefined; });
function IntersectionObserver(cb, o) {
  if (!(this instanceof IntersectionObserver)) throw new TypeError("Failed to construct 'IntersectionObserver': Please use the 'new' operator");
  if (typeof cb !== 'function') throw new TypeError("Failed to construct 'IntersectionObserver': parameter 1 is not of type 'Function'.");
  var t = o && o.threshold !== undefined ? [].concat(o.threshold) : [0], m = String(o && o.rootMargin || '0px').trim().split(/\s+/), i;
  if (!t.length) t = [0];
  for (i = 0; i < t.length; i++) { t[i] = +t[i]; if (!(t[i] >= 0 && t[i] <= 1)) throw new RangeError("Failed to construct 'IntersectionObserver': Threshold values must be numbers between 0 and 1"); }
  for (i = 0; i < m.length; i++) if (!/^[+-]?(\d+\.?\d*|\.\d+)(px|%)$/.test(m[i]) && !/^[+-]?0+$/.test(m[i])) throw new DOMException("Failed to construct 'IntersectionObserver': rootMargin must be specified in pixels or percent.", 'SyntaxError');
  if (m.length < 2) m[1] = m[0];
  if (m.length < 3) m[2] = m[0];
  if (m.length < 4) m[3] = m[1];
  this.__cb = cb; this.__t = []; this.__q = []; this.__m = m;
  this.root = o && o.root || null; this.rootMargin = m.join(' ');
  this.thresholds = t.sort(function (a, b) { return a - b; });
}
IntersectionObserver.prototype.observe = function (el) {
  var i;
  if (!el || el.nodeType !== 1) throw new TypeError("Failed to execute 'observe' on 'IntersectionObserver': parameter 1 is not of type 'Element'.");
  for (i = 0; i < this.__t.length; i++) if (this.__t[i].el === el) return;
  this.__t.push({ el: el, k: -1 });             // k: indice della soglia dell'ultima notifica (-1: mai)
  if (__ios.indexOf(this) < 0) __ios.push(this);
  __vwNew = true; __viewWatch();
};
IntersectionObserver.prototype.unobserve = function (el) {
  this.__t = this.__t.filter(function (t) { return t.el !== el; });
  if (!this.__t.length) __obsOff(__ios, this);
};
IntersectionObserver.prototype.disconnect = function () { this.__t = []; __obsOff(__ios, this); };
IntersectionObserver.prototype.takeRecords = function () { var q = this.__q; this.__q = []; return q; };
IntersectionObserver.prototype.__check = function () {
  var b, m = this.__m, i, j, t, r, x0, y0, x1, y1, w, h, on, q, k, l = this.__t, th = this.thresholds, L, T, R, B;
  if (this.root && this.root.nodeType === 1) b = __rect(this.root, 1); else b = [0, 0, innerWidth, innerHeight];
  if (b) {
    w = function (v, d) { return v.charAt(v.length - 1) === '%' ? parseFloat(v) * d / 100 : parseFloat(v); };
    T = b[1] - w(m[0], b[3]); R = b[0] + b[2] + w(m[1], b[2]); B = b[1] + b[3] + w(m[2], b[3]); L = b[0] - w(m[3], b[2]);
  }
  for (i = 0; i < l.length; i++) {
    t = l[i]; r = b ? __rect(t.el, 1) : null; on = false; q = 0;
    if (r) {
      x0 = Math.max(L, r[0]); y0 = Math.max(T, r[1]); x1 = Math.min(R, r[0] + r[2]); y1 = Math.min(B, r[1] + r[3]);
      on = x1 >= x0 && y1 >= y0;
      if (on) q = r[2] * r[3] ? (x1 - x0) * (y1 - y0) / (r[2] * r[3]) : 1;
    }
    k = 0;
    if (on) { for (j = 0; j < th.length && th[j] <= q; j++); k = j; }
    if (k === t.k) continue;
    this.__q.push(new IntersectionObserverEntry({ time: performance.now(), target: t.el, isIntersecting: k > 0, intersectionRatio: q,
      rootBounds: b ? __mkRect(L, T, R - L, B - T) : null, boundingClientRect: r ? __mkRect(r[0], r[1], r[2], r[3]) : __mkRect(0, 0, 0, 0),
      intersectionRect: on ? __mkRect(x0, y0, x1 - x0, y1 - y0) : __mkRect(0, 0, 0, 0) }));
    t.k = k;
  }
  if (this.__q.length) __obsCall(this, this.takeRecords());
};
// MutationObserver: Girino non registra le mutazioni; si osserva senza notifiche
function MutationObserver(cb) {
  if (!(this instanceof MutationObserver)) throw new TypeError("Failed to construct 'MutationObserver': Please use the 'new' operator");
  this.__cb = cb;
}
MutationObserver.prototype.observe = function () {};
MutationObserver.prototype.disconnect = function () {};
MutationObserver.prototype.takeRecords = function () { return []; };
var WebKitMutationObserver = MutationObserver;
// ResizeObserver: una notifica all'inizio e a ogni cambio di dimensioni
function ResizeObserver(cb) {
  if (!(this instanceof ResizeObserver)) throw new TypeError("Failed to construct 'ResizeObserver': Please use the 'new' operator");
  this.__cb = cb; this.__t = [];
}
function ResizeObserverEntry(t, r) {
  var s = [{ inlineSize: r[2], blockSize: r[3] }];
  this.target = t; this.contentRect = __mkRect(0, 0, r[2], r[3]); this.borderBoxSize = s; this.contentBoxSize = s; this.devicePixelContentBoxSize = s;
}
ResizeObserver.prototype.observe = function (el) {
  var i;
  for (i = 0; i < this.__t.length; i++) if (this.__t[i].el === el) return;
  this.__t.push({ el: el, w: -1, h: -1 });
  if (__ros.indexOf(this) < 0) __ros.push(this);
  __vwNew = true; __viewWatch();
};
ResizeObserver.prototype.unobserve = function (el) {
  this.__t = this.__t.filter(function (t) { return t.el !== el; });
  if (!this.__t.length) __obsOff(__ros, this);
};
ResizeObserver.prototype.disconnect = function () { this.__t = []; __obsOff(__ros, this); };
ResizeObserver.prototype.__check = function () {
  var q = [], l = this.__t, i, t, r;
  for (i = 0; i < l.length; i++) {
    t = l[i]; r = __rect(t.el, 1) || [0, 0, 0, 0];
    if (r[2] === t.w && r[3] === t.h) continue;
    t.w = r[2]; t.h = r[3]; q.push(new ResizeObserverEntry(t.el, r));
  }
  if (q.length) __obsCall(this, q);
};
// ---- AbortController / AbortSignal (usati con fetch e con gli ascoltatori) ----
function AbortSignal() { this.aborted = false; this.reason = undefined; this.onabort = null; this.__l = []; }
AbortSignal.prototype.addEventListener = function (t, f) { if (t === 'abort' && this.__l.indexOf(f) < 0) this.__l.push(f); };
AbortSignal.prototype.removeEventListener = function (t, f) { var k = this.__l.indexOf(f); if (k >= 0) this.__l.splice(k, 1); };
AbortSignal.prototype.throwIfAborted = function () { if (this.aborted) throw this.reason; };
AbortSignal.prototype.__fire = function (r) {
  var ev = { type: 'abort', target: this, currentTarget: this }, i, l = this.__l.slice();
  if (this.aborted) return;
  if (r === undefined) { r = new Error('This operation was aborted'); r.name = 'AbortError'; }
  this.aborted = true; this.reason = r;
  if (typeof this.onabort === 'function') this.onabort(ev);
  for (i = 0; i < l.length; i++) l[i].call(this, ev);
};
AbortSignal.abort = function (r) { var s = new AbortSignal(); s.__fire(r); return s; };
AbortSignal.timeout = function (ms) {
  var s = new AbortSignal();
  __natST(function () { var e = new Error('The operation timed out.'); e.name = 'TimeoutError'; s.__fire(e); }, ms);
  return s;
};
AbortSignal.any = function (list) {
  var s = new AbortSignal(), i;
  for (i = 0; i < list.length; i++) { if (list[i].aborted) { s.__fire(list[i].reason); break; } list[i].addEventListener('abort', function () { s.__fire(this.reason); }); }
  return s;
};
function AbortController() { this.signal = new AbortSignal(); }
AbortController.prototype.abort = function (r) { this.signal.__fire(r); };
// document.implementation: un documento staccato minimo (jQuery 3 lo usa per provare il parser)
document.implementation = {
  createHTMLDocument: function (t) {
    var h = document.createElement('html'), hd = document.createElement('head'), b = document.createElement('body');
    h.appendChild(hd); h.appendChild(b);
    return { documentElement: h, head: hd, body: b, title: t === undefined ? '' : String(t), nodeType: 9,
             createElement: function (n) { return document.createElement(n); },
             createTextNode: function (x) { return document.createTextNode(x); },
             createDocumentFragment: function () { return document.createDocumentFragment(); },
             querySelector: function (q) { return h.querySelector(q); }, querySelectorAll: function (q) { return h.querySelectorAll(q); },
             getElementById: function (id) { return h.querySelector('#' + id); } };
  },
  hasFeature: function () { return true; }
};
// ---- <audio> e <video> (HTMLMediaElement): file WAV (PCM), MP3, Ogg (Opus), suonati da un processo figlio su /dev/dsp,
//      e video WebM/VP8 (senza audio per ora), decodificati in media.asm e disegnati nel riquadro ----
(function () {
  var __vorbisOk = true;       // vorbis.asm: decodificatore Vorbis presente
  function isMedia(el) { var t = el.tagName; return t === 'AUDIO' || t === 'VIDEO'; }
  function st(el) {
    if (!el.__m) el.__m = { id: -1, off: 0, t0: 0, playing: false, ended: false, dur: NaN, timer: 0, vol: 1, muted: false, rate: 1, err: null, ready: 0, video: false, vw: 0, vh: 0, lastTu: 0 };
    return el.__m;
  }
  function fire(el, type) { el.dispatchEvent(new Event(type)); }   // (dispatchEvent chiama anche on<tipo>)
  function sources(el) {        // candidati in ordine: src, poi i <source> con un tipo che si sa suonare
    var s = el.getAttribute('src'), c, i, kids, l = [];
    if (s) return [s];
    kids = el.children || [];
    for (i = 0; i < kids.length; i++) {
      c = kids[i];
      if (c.tagName === 'SOURCE' && c.getAttribute('src') && (!c.getAttribute('type') || el.canPlayType(c.getAttribute('type')))) l.push(c.getAttribute('src'));
    }
    return l;
  }
  function source(el) { var m = el.__m; if (m && m.src) return m.src; return sources(el)[0] || null; }
  function now(m) {
    var d = m.ms ? m.ms.duration : m.dur;
    if (!m.playing) return m.off;
    var t = m.off + (Date.now() - m.t0) / 1000;
    return d === d ? Math.min(d, t) : t;
  }
  function msEnd(m) {           // fin dove ci sono dati in tutti i flussi (secondi)
    var i, r, e = Infinity, l = m.ms.sourceBuffers;
    for (i = 0; i < l.length; i++) { r = l[i]._range(); e = Math.min(e, r ? r[1] : 0); }
    return l.length ? e : 0;
  }
  function msFire(o, t) { fire(o, t); }
  function tick(el) {
    var m = st(el), t;
    if (!m.playing) return;
    if (m.ms) {                   // MediaSource: si aspetta se mancano i dati, l'audio lo spinge la pompa
      t = now(m);
      var e = msEnd(m), dd = m.ms.duration;
      if (m.ms.readyState !== 'ended' && t > e) { m.off = e; m.t0 = Date.now(); t = e; if (!m.waiting) { m.waiting = true; fire(el, 'waiting'); } }
      else if (m.waiting) { m.waiting = false; fire(el, 'playing'); }
      if (m.id >= 0) { __videoFrame(m.id, Math.floor(t * 1000)); __mediaPump(m.id); }
      if (!(m.ms.readyState === 'ended' && dd === dd && t >= dd)) {
        if (Date.now() - m.lastTu >= 250) { m.lastTu = Date.now(); fire(el, 'timeupdate'); }
        return;
      }
    } else if (m.video) {         // video: il fotogramma del momento; la fine si decide dal tempo
      t = now(m);
      __videoFrame(m.id, Math.floor(t * 1000));
      if (t < m.dur) { if (Date.now() - m.lastTu >= 250) { m.lastTu = Date.now(); fire(el, 'timeupdate'); } return; }
    }
    if (m.ms || m.video || __mediaDone(m.id)) {
      m.playing = false; __natCI(m.timer); m.timer = 0;
      if (el.hasAttribute('loop')) { m.off = 0; start(el); return; }
      m.off = m.ms ? m.ms.duration : m.dur; m.ended = true;
      fire(el, 'timeupdate'); fire(el, 'pause'); fire(el, 'ended');
    } else fire(el, 'timeupdate');
  }
  var P = __EP;
  P.load = function () {
    if (!isMedia(this)) return;
    var m = st(this), cand = sources(this), src = cand[0] || null, k;
    m.src = null;
    if (m.playing) __mediaStop(m.id);
    m.playing = false; m.ended = false; m.off = 0; m.err = null; m.ready = 0; m.dur = NaN; m.ms = null;
    if (!src) return;
    fire(this, 'loadstart');
    var mso = window.__blobObject && __blobObject(src);
    if (mso instanceof MediaSource) {          // MediaSource: i dati arriveranno con appendBuffer
      var el = this;
      m.ms = mso; m.id = -1; m.video = el.tagName === 'VIDEO'; mso._el = el;
      __natST(function () { mso.readyState = 'open'; fire(mso, 'sourceopen'); }, 0);
      return;
    }
    for (k = 0; k < cand.length; k++) {    // se una sorgente non si apre si prova la seguente
      m.id = __mediaOpen(cand[k], this);
      if (m.id >= 0) { m.src = cand[k]; break; }
    }
    if (m.id < 0) {
      m.err = { code: 4, message: 'Formato non supportato: Girino legge WAV (PCM), MP3, Ogg (Opus' + (__vorbisOk ? ', Vorbis' : '') + ') , AAC (ADTS, MP4/M4A: LC, HE-AAC, HE-AACv2), MP4 (video H.264 8 bit 4:2:0 progressivo) e WebM (video VP8/VP9, audio Opus)' };
      fire(this, 'error'); return;
    }
    m.dur = __mediaInfo(m.id, 3); m.ready = 4;
    m.video = __mediaInfo(m.id, 6) === 1;
    if (m.video) { m.vw = __mediaInfo(m.id, 4); m.vh = __mediaInfo(m.id, 5); fire(this, 'resize'); }
    fire(this, 'durationchange'); fire(this, 'loadedmetadata'); fire(this, 'loadeddata'); fire(this, 'canplay'); fire(this, 'canplaythrough');
  };
  P.play = function () {
    var el = this, m;
    if (!isMedia(el)) return Promise.resolve();
    m = st(el);
    if (m.id < 0 && !m.err && !m.ms) el.load();
    if (m.ms) {
      if (m.playing) return Promise.resolve();
      if (m.ended) { m.off = 0; m.ended = false; }
      start(el); fire(el, 'play'); fire(el, 'playing');
      return Promise.resolve();
    }
    if (m.err || m.id < 0) { var e = new Error(m.err ? m.err.message : 'Nessuna sorgente'); e.name = 'NotSupportedError'; return Promise.reject(e); }
    if (m.playing) return Promise.resolve();
    if (m.ended || m.off >= m.dur) { m.off = 0; m.ended = false; }
    start(el);
    fire(el, 'play'); fire(el, 'playing');
    return Promise.resolve();
  };
  function start(el) {          // suona da m.off (senza eventi: serve anche allo spostamento)
    var m = st(el);
    if (!m.muted && m.vol > 0 && m.id >= 0) __mediaPlay(m.id, Math.floor(m.off * 1000));
    m.playing = true; m.t0 = Date.now(); m.lastTu = m.t0;
    m.timer = __natSI(function () { tick(el); }, m.video || m.ms ? 15 : 250);
  }
  P.pause = function () {
    if (!isMedia(this)) return;
    var m = st(this);
    if (!m.playing) return;
    m.off = now(m); m.playing = false;
    __mediaStop(m.id); __natCI(m.timer); m.timer = 0;
    fire(this, 'timeupdate'); fire(this, 'pause');
  };
  P.__msLinked = function (id) {       // il MediaSource ha (ri)collegato i flussi
    var m = st(this);
    m.id = id;
    if (m.playing && !m.muted && m.vol > 0 && id >= 0) __mediaPlay(id, Math.floor(now(m) * 1000));
  };
  P.__msData = function () {           // dati nuovi: metadati e primo fotogramma
    var m = st(this), l = m.ms ? m.ms.sourceBuffers : [], i, sb, w;
    if (!m.ms) return;
    if (!m.meta) {
      for (i = 0; i < l.length; i++) {
        sb = l[i];
        if (sb._video && __sbInfo(sb._id, 5) > 0) { m.vw = __sbInfo(sb._id, 2); m.vh = __sbInfo(sb._id, 3); }
      }
      if (m.vw || !m.video) {
        m.meta = true; m.ready = 1;
        fire(this, 'loadedmetadata'); fire(this, 'resize');
      }
    }
    if (m.meta && m.ready < 4 && msEnd(m) > now(m)) {
      m.ready = 4;
      if (m.id >= 0) __videoFrame(m.id, Math.floor(now(m) * 1000));
      fire(this, 'loadeddata'); fire(this, 'canplay'); fire(this, 'canplaythrough');
    }
  };
  P.canPlayType = function (t) {
    t = String(t);
    if (/^audio\/(x-)?(wav|wave)\b/i.test(t)) return 'probably';
    var cm = /codecs\s*=\s*"?([^";]*)"?/i.exec(t), cl = cm ? cm[1].toLowerCase().split(',').map(function (x) { return x.trim(); }) : null;
    function only(ok) { for (var i = 0; i < cl.length; i++) if (!ok.test(cl[i])) return ''; return 'probably'; }
    // MP3 (MPEG-1/2/2.5 Layer III)
    if (/^audio\/(mpeg|mp3|x-mp3|x-mpeg|mpeg3|x-mpeg-3|mpa|mpa-robust)\s*(;|$)/i.test(t)) return cl ? only(/^(mp3|mp4a\.(69|6b|40\.34))$/) : 'maybe';
    // Ogg: Opus e Vorbis
    if (/^(audio\/ogg|application\/ogg|audio\/opus)\s*(;|$)/i.test(t)) {
      if (/^audio\/opus/i.test(t) && !cl) return 'probably';
      return cl ? only(__vorbisOk ? /^(opus|vorbis)$/ : /^opus$/) : 'maybe';
    }
    // AAC (LC, HE-AAC, HE-AACv2) in ADTS o in MP4/M4A
    var aac = /^mp4a\.(40\.0?(2|5|29)|67)$/;
    if (/^audio\/(aac|aacp|x-aac|x-hx-aac-adts)\s*(;|$)/i.test(t)) return cl ? only(aac) : 'probably';
    if (/^audio\/(mp4|x-m4a|m4a|3gpp|3gpp2)\s*(;|$)/i.test(t)) return cl ? only(aac) : 'maybe';
    // video MP4: H.264 Constrained Baseline/Baseline (42), Main (4D), High (64), 8 bit, piu' l'AAC
    if (/^video\/(mp4|3gpp|quicktime)\s*(;|$)/i.test(t)) return cl ? only(/^(mp4a\.(40\.0?(2|5|29)|67)|avc[13]\.(42|4d|64)[0-9a-f]{4})$/) : 'maybe';
    if (/^(video|audio)\/webm\b/i.test(t)) {        // WebM: video VP8/VP9 (profilo 0), audio Opus
      var c = /codecs\s*=\s*"?([^";]*)"?/i.exec(t), l, i, v;
      if (!c) return 'maybe';
      l = c[1].split(',');
      for (i = 0; i < l.length; i++) {
        v = l[i].trim().toLowerCase();
        if (v === 'opus') continue;
        if (/^audio/i.test(t) || !/^(vp8(\.0)?|vp9(\.0)?|vp09\.00\.\d\d\.08(\.0[01](\..*)?)?)$/.test(v)) return '';
      }
      return 'probably';
    }
    return '';
  };
  P.fastSeek = function (t) { this.currentTime = t; };
  function acc(name, get, set) { Object.defineProperty(P, name, { get: get, set: set || function () {}, configurable: true }); }
  acc('currentTime', function () { return isMedia(this) ? now(st(this)) : undefined; }, function (v) {
    if (!isMedia(this)) return;
    var m = st(this), was = m.playing;
    v = Math.max(0, Number(v) || 0); if (m.dur === m.dur) v = Math.min(v, m.dur);
    if (was) { __mediaStop(m.id); __natCI(m.timer); m.playing = false; }
    m.off = v; m.ended = false;
    fire(this, 'seeking');
    if (m.video) __videoFrame(m.id, Math.floor(v * 1000));
    fire(this, 'seeked'); fire(this, 'timeupdate');
    if (was) start(this);
  });
  acc('duration', function () { var m = st(this); return isMedia(this) ? (m.ms ? m.ms.duration : m.dur) : undefined; });
  acc('videoWidth', function () { return isMedia(this) ? st(this).vw : undefined; });
  acc('videoHeight', function () { return isMedia(this) ? st(this).vh : undefined; });
  acc('paused', function () { return isMedia(this) ? !st(this).playing : undefined; });
  acc('ended', function () { return isMedia(this) ? st(this).ended : undefined; });
  acc('readyState', function () { return isMedia(this) ? st(this).ready : undefined; });
  acc('networkState', function () { return isMedia(this) ? (st(this).id >= 0 ? 1 : 0) : undefined; });
  acc('error', function () { return isMedia(this) ? st(this).err : undefined; });
  acc('currentSrc', function () { return isMedia(this) ? (source(this) || '') : undefined; });
  acc('volume', function () { return isMedia(this) ? st(this).vol : undefined; }, function (v) { if (isMedia(this)) { st(this).vol = Math.max(0, Math.min(1, Number(v))); fire(this, 'volumechange'); } });
  acc('muted', function () { return isMedia(this) ? st(this).muted : undefined; }, function (v) {
    if (!isMedia(this)) return;
    var m = st(this); m.muted = !!v;
    if (m.playing) { if (m.muted) __mediaStop(m.id); else __mediaPlay(m.id, Math.floor(now(m) * 1000)); }
    fire(this, 'volumechange');
  });
  acc('playbackRate', function () { return isMedia(this) ? 1 : undefined; });
  acc('loop', function () { return isMedia(this) ? this.hasAttribute('loop') : undefined; }, function (v) { if (isMedia(this)) { if (v) this.setAttribute('loop', ''); else this.removeAttribute('loop'); } });
  acc('autoplay', function () { return isMedia(this) ? this.hasAttribute('autoplay') : undefined; });
  acc('controls', function () { return isMedia(this) ? this.hasAttribute('controls') : undefined; }, function (v) { if (isMedia(this)) { if (v) this.setAttribute('controls', ''); else this.removeAttribute('controls'); } });
  acc('buffered', function () {
    var m = st(this), d = this.duration;
    if (m.ms) { var e = msEnd(m); return new TimeRanges(e > 0 ? [[0, e]] : []); }
    return new TimeRanges(d === d ? [[0, d]] : []);
  });
  // quando la pagina e' pronta: i <video> si caricano (si vede il primo fotogramma), poi autoplay
  document.addEventListener('DOMContentLoaded', function () {
    var l = document.querySelectorAll('video'), i, m;
    for (i = 0; i < l.length; i++) {
      m = st(l[i]);
      // (non quelli gia' avviati da uno script, ne' quelli con MediaSource: il loro id arriva con i dati)
      if (m.id < 0 && !m.err && !m.ms && !m.playing && l[i].getAttribute('preload') !== 'none' && !l[i].hasAttribute('autoplay')) l[i].load();
    }
    l = document.querySelectorAll('audio[autoplay], video[autoplay]');
    for (i = 0; i < l.length; i++) l[i].play();
  });
})();
// ---- Media Source Extensions: MediaSource e SourceBuffer (WebM: video VP8, audio Opus) ----
(function () {
  var reg = {}, nreg = 0;
  function ET(o) {             // eventi per oggetti che non sono nodi
    o.addEventListener = function (t, f) { (this.__l || (this.__l = {}))[t] = (this.__l[t] || []).concat([f]); };
    o.removeEventListener = function (t, f) { var l = this.__l && this.__l[t]; if (l) this.__l[t] = l.filter(function (g) { return g !== f; }); };
    o.dispatchEvent = function (e) {
      var l = (this.__l && this.__l[e.type]) || [], i;
      try { Object.defineProperty(e, 'target', { value: this, configurable: true }); } catch (x) {}
      if (typeof this['on' + e.type] === 'function') this['on' + e.type](e);
      for (i = 0; i < l.length; i++) l[i].call(this, e);
      return true;
    };
  }
  function fire(o, t) { o.dispatchEvent(new Event(t)); }
  function TimeRanges(a) { this._a = a; this.length = a.length; }
  TimeRanges.prototype.start = function (i) { if (!(i < this._a.length)) throw new RangeError('IndexSizeError'); return this._a[i][0]; };
  TimeRanges.prototype.end = function (i) { if (!(i < this._a.length)) throw new RangeError('IndexSizeError'); return this._a[i][1]; };
  window.TimeRanges = TimeRanges;
  function supported(t) {
    // "video/webm; codecs=\"vp09.00.21.08\"; width=1280; height=720; framerate=30" e simili
    var parts = String(t).split(';'), m = /^\s*(video|audio)\/webm\s*$/i.exec(parts[0]), i, kv, codecs = null;
    if (!m) return false;
    var video = m[1].toLowerCase() === 'video';
    for (i = 1; i < parts.length; i++) {
      kv = /^\s*([a-z-]+)\s*=\s*"?([^"]*)"?\s*$/i.exec(parts[i]);
      if (!kv) return false;
      var k = kv[1].toLowerCase(), v = kv[2];
      if (k === 'codecs') codecs = v;
      else if (k === 'width' && +v > 1920) return false;
      else if (k === 'height' && +v > 1080) return false;
      else if (k === 'framerate' && +v > 60) return false;
      else if (k === 'bitrate' && +v > 20000000) return false;
      else if (k === 'eotf' && !/^bt709$/i.test(v)) return false;
      else if (k === 'channels' && +v > 2) return false;
      else if (k === 'features' || k === 'experimental' || k === 'decode-to-texture') return false;
    }
    if (codecs === null) return true;
    var l = codecs.split(',');
    for (i = 0; i < l.length; i++) {
      var c = l[i].trim().toLowerCase();
      if (c === 'opus') continue;
      if (video && /^(vp8(\.0)?|vp9(\.0)?|vp09\.00\.\d\d\.08(\.0[01](\..*)?)?)$/.test(c)) continue;
      return false;
    }
    return true;
  }
  // SourceBuffer
  function SourceBuffer(ms, type) {
    this._ms = ms; this._type = type; this._id = __sbNew();
    this._video = /^\s*video/i.test(type);
    this.updating = false; this.mode = 'segments'; this.timestampOffset = 0;
    this.appendWindowStart = 0; this.appendWindowEnd = Infinity;
  }
  ET(SourceBuffer.prototype);
  SourceBuffer.prototype._range = function () {
    var a, b;
    if (this._video) { a = __sbInfo(this._id, 9); b = __sbInfo(this._id, 7); if (b >= 0) b += 40; }
    else { a = __sbInfo(this._id, 10); b = __sbInfo(this._id, 8); if (b >= 0) b += 20; }
    return a < 0 || b < 0 ? null : [a / 1000, b / 1000];
  };
  Object.defineProperty(SourceBuffer.prototype, 'buffered', { get: function () { var r = this._range(); return new TimeRanges(r ? [r] : []); } });
  SourceBuffer.prototype.appendBuffer = function (d) {
    var sb = this, buf, off, len;
    if (this.updating) throw new Error('InvalidStateError: SourceBuffer is updating');
    if (d instanceof ArrayBuffer) { buf = d; off = 0; len = d.byteLength; }
    else if (d && d.buffer instanceof ArrayBuffer) { buf = d.buffer; off = d.byteOffset; len = d.byteLength; }
    else throw new TypeError('appendBuffer: ArrayBuffer o vista attesi');
    this.updating = true; fire(this, 'updatestart');
    __natST(function () {
      var ok = __sbAppend(sb._id, buf, off, len);
      sb.updating = false;
      if (!ok) { fire(sb, 'error'); fire(sb, 'updateend'); return; }
      fire(sb, 'update'); fire(sb, 'updateend');
      sb._ms._appended();
    }, 0);
  };
  SourceBuffer.prototype.remove = function () {
    var sb = this;
    this.updating = true; fire(this, 'updatestart');
    __natST(function () { sb.updating = false; fire(sb, 'update'); fire(sb, 'updateend'); }, 0);
  };
  SourceBuffer.prototype.abort = function () { this.updating = false; };
  SourceBuffer.prototype.changeType = function (t) { this._type = t; };
  window.SourceBuffer = SourceBuffer;
  function SourceBufferList() { this.length = 0; }
  ET(SourceBufferList.prototype);
  window.SourceBufferList = SourceBufferList;
  // MediaSource
  function MediaSource() {
    this.readyState = 'closed'; this._dur = NaN; this._el = null;
    this.sourceBuffers = new SourceBufferList(); this.activeSourceBuffers = this.sourceBuffers;
  }
  ET(MediaSource.prototype);
  MediaSource.isTypeSupported = supported;
  MediaSource.canConstructInDedicatedWorker = false;
  Object.defineProperty(MediaSource.prototype, 'duration', {
    get: function () { return this._dur; },
    set: function (v) { this._dur = Number(v); if (this._el) this._el.dispatchEvent(new Event('durationchange')); }
  });
  MediaSource.prototype.addSourceBuffer = function (type) {
    if (!supported(type)) { var e = new Error('NotSupportedError: ' + type); e.name = 'NotSupportedError'; throw e; }
    if (this.readyState !== 'open') { var f = new Error('InvalidStateError'); f.name = 'InvalidStateError'; throw f; }
    var sb = new SourceBuffer(this, type), l = this.sourceBuffers;
    if (sb._id < 0) { var g = new Error('QuotaExceededError'); g.name = 'QuotaExceededError'; throw g; }
    l[l.length] = sb; l.length++;
    this._link();
    return sb;
  };
  MediaSource.prototype.removeSourceBuffer = function () {};
  MediaSource.prototype.endOfStream = function () {
    var i, r, end = 0;
    this.readyState = 'ended';
    for (i = 0; i < this.sourceBuffers.length; i++) { r = this.sourceBuffers[i]._range(); if (r && r[1] > end) end = r[1]; }
    if (!(this._dur === this._dur) || this._dur > end) this.duration = end;
    fire(this, 'sourceended');
  };
  MediaSource.prototype.setLiveSeekableRange = function () {};
  MediaSource.prototype.clearLiveSeekableRange = function () {};
  MediaSource.prototype._link = function () {        // l'elemento <video> vede i flussi video e audio
    var v = -1, a = -1, i, sb;
    for (i = 0; i < this.sourceBuffers.length; i++) { sb = this.sourceBuffers[i]; if (sb._video) { if (v < 0) v = sb._id; } else if (a < 0) a = sb._id; }
    if (this._el) this._el.__msLinked(__msAttach(this._el, v, a));
  };
  MediaSource.prototype._appended = function () { if (this._el) this._el.__msData(); };
  window.MediaSource = MediaSource;
  window.WebKitMediaSource = MediaSource;
  // URL di oggetti: un MediaSource si riconosce dall'URL
  URL.createObjectURL = function (o) {
    var u = 'blob:' + (location.origin || 'null') + '/' + (++nreg) + '-' + Math.random().toString(36).slice(2);
    reg[u] = o; return u;
  };
  URL.revokeObjectURL = function (u) { delete reg[u]; };
  window.__blobObject = function (u) { return reg[u]; };
})();
function Audio(src) { var a = document.createElement('audio'); if (src !== undefined) { a.setAttribute('src', String(src)); a.load(); } return a; }
var HTMLMediaElement = Node, HTMLAudioElement = Node, HTMLVideoElement = Node, HTMLSourceElement = Node;

// ---- NodeFilter, TreeWalker, NodeIterator (DOM Traversal) ----
(function () {
  var NF = { FILTER_ACCEPT: 1, FILTER_REJECT: 2, FILTER_SKIP: 3, SHOW_ALL: 0xFFFFFFFF, SHOW_ELEMENT: 1,
    SHOW_ATTRIBUTE: 2, SHOW_TEXT: 4, SHOW_CDATA_SECTION: 8, SHOW_PROCESSING_INSTRUCTION: 0x40, SHOW_COMMENT: 0x80,
    SHOW_DOCUMENT: 0x100, SHOW_DOCUMENT_TYPE: 0x200, SHOW_DOCUMENT_FRAGMENT: 0x400 };
  window.NodeFilter = NF;
  function test(w, n) {
    var t = n.nodeType || 1;
    if (!((w.whatToShow >>> 0) & (1 << (t - 1)))) return 3;
    var f = w.filter;
    if (!f) return 1;
    var r = typeof f === 'function' ? f.call(null, n) : f.acceptNode(n);
    return r || 1;
  }
  function TreeWalker(root, what, filter) {
    this.root = root; this.whatToShow = what === undefined ? 0xFFFFFFFF : what; this.filter = filter || null;
    this.currentNode = root;
  }
  var P = TreeWalker.prototype;
  // il nodo seguente in ordine di documento dentro root; skipKids: non scende nei figli
  function after(w, n, skipKids) {
    if (!skipKids && n.firstChild) return n.firstChild;
    while (n && n !== w.root) {
      if (n.nextSibling) return n.nextSibling;
      n = n.parentNode;
    }
    return null;
  }
  P.nextNode = function () {
    var n = this.currentNode, r = 1;
    for (;;) {
      n = after(this, n, r === 2);
      if (!n) return null;
      r = test(this, n);
      if (r === 1) { this.currentNode = n; return n; }
    }
  };
  P.previousNode = function () {
    var n = this.currentNode;
    while (n && n !== this.root) {
      var p = n.previousSibling;
      if (p) { while (p.lastChild) p = p.lastChild; n = p; }
      else n = n.parentNode;
      if (n && test(this, n) === 1) { this.currentNode = n; return n; }
    }
    return null;
  };
  P.parentNode = function () {
    var n = this.currentNode;
    while (n && n !== this.root) {
      n = n.parentNode;
      if (n && test(this, n) === 1) { this.currentNode = n; return n; }
    }
    return null;
  };
  function sib(w, first, next) {
    var n = first;
    while (n) {
      var r = test(w, n);
      if (r === 1) { w.currentNode = n; return n; }
      if (r === 3 && (next ? n.firstChild : n.lastChild)) { n = next ? n.firstChild : n.lastChild; continue; }
      while (n && !(next ? n.nextSibling : n.previousSibling)) {
        n = n.parentNode;
        if (!n || n === w.root || n === w.currentNode) return null;
      }
      n = n && (next ? n.nextSibling : n.previousSibling);
    }
    return null;
  }
  P.firstChild = function () { return sib(this, this.currentNode.firstChild, true); };
  P.lastChild = function () { return sib(this, this.currentNode.lastChild, false); };
  P.nextSibling = function () {
    var n = this.currentNode;
    while (n && n !== this.root) {
      var s = n.nextSibling;
      while (s) { if (test(this, s) === 1) { this.currentNode = s; return s; } s = s.nextSibling; }
      n = n.parentNode;
      if (!n || n === this.root || test(this, n) === 1) return null;
    }
    return null;
  };
  P.previousSibling = function () {
    var s = this.currentNode === this.root ? null : this.currentNode.previousSibling;
    while (s) { if (test(this, s) === 1) { this.currentNode = s; return s; } s = s.previousSibling; }
    return null;
  };
  window.TreeWalker = TreeWalker;
  function NodeIterator(root, what, filter) {
    this.root = root; this.whatToShow = what === undefined ? 0xFFFFFFFF : what; this.filter = filter || null;
    this.referenceNode = root; this._before = true;
  }
  NodeIterator.prototype.nextNode = function () {
    var n = this.referenceNode, first = this._before;
    for (;;) {
      if (first) first = false; else { n = after(this, n, false); if (!n) return null; }
      this.referenceNode = n; this._before = false;
      if (test(this, n) === 1) return n;
    }
  };
  NodeIterator.prototype.previousNode = function () {
    var n = this.referenceNode;
    for (;;) {
      if (!this._before) this._before = true;
      else {
        if (n === this.root) return null;
        var p = n.previousSibling;
        if (p) { while (p.lastChild) p = p.lastChild; n = p; } else n = n.parentNode;
        if (!n) return null;
      }
      this.referenceNode = n;
      if (test(this, n) === 1) return n;
    }
  };
  NodeIterator.prototype.detach = function () {};
  window.NodeIterator = NodeIterator;
  document.createTreeWalker = function (root, what, filter) { return new TreeWalker(root, what, filter); };
  document.createNodeIterator = function (root, what, filter) { return new NodeIterator(root, what, filter); };
})();

// GIRINO_TRACE: dopo il caricamento stampa l'albero del DOM con classi e riquadri (per le prove)
if (__traceOn()) window.addEventListener('load', function () {
  __natST(function () {
    function walk(n, d) {
      if (d > 14 || !n) return;
      for (var c = n.firstChild; c; c = c.nextSibling) {
        if (c.nodeType === 3) { var t = (c.data || '').trim(); if (t) console.log('DOM ' + '  '.repeat(d) + '"' + t.slice(0, 40) + '"'); continue; }
        if (c.nodeType !== 1) continue;
        var tg = c.tagName.toLowerCase();
        if (tg === 'script' || tg === 'style' || tg === 'link' || tg === 'meta') continue;
        var r = c.getBoundingClientRect ? c.getBoundingClientRect() : { x: 0, y: 0, width: 0, height: 0 };
        var cl = c.getAttribute('class'), st = c.getAttribute('style');
        console.log('DOM ' + '  '.repeat(d) + tg + (c.id ? '#' + c.id : '') + (cl ? '.' + cl.trim().split(/\s+/).slice(0, 3).join('.') : '') +
          ' [' + Math.round(r.x) + ',' + Math.round(r.y) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height) + ']' + (st ? ' style="' + st.slice(0, 60) + '"' : ''));
        walk(c, d + 1);
      }
    }
    walk(document.body, 0);
    var ex = __env('GIRINO_EXEC');
    if (ex) { try { console.log('EXEC ' + String(eval(ex))); } catch (e) { console.log('EXEC errore ' + e); } }
  }, 3000);
});

// ---- script inseriti da JavaScript: si eseguono quando entrano nel documento (una volta sola) ----
(function () {
  function isJsType(s) {
    var t = (s.getAttribute('type') || '').trim().toLowerCase();
    return t === '' || t === 'module' || /javascript|ecmascript|^text\/jscript$/.test(t);
  }
  function inDoc(n) { while (n) { if (n === document.documentElement) return true; n = n.parentNode; } return false; }
  var ordq = [];                // async = false: si eseguono nell'ordine in cui sono stati inseriti
  function exec(s) {
    var ok = __runScriptEl(s);
    s.__loadFired = true;
    s.dispatchEvent(new Event(ok ? 'load' : 'error'));
  }
  function run(s) {
    if (__scriptStarted(s) || !isJsType(s)) return;
    if (s.hasAttribute('src')) {
      s.__loadSent = true;
      var job = { s: s, ready: false, ord: s.async === false }, id;
      if (job.ord) ordq.push(job);
      id = __preload(s.getAttribute('src'));
      function got() { job.ready = true; if (!job.ord) exec(s); else while (ordq.length && ordq[0].ready) exec(ordq.shift().s); }
      if (id >= 0) __bgCb[id] = got; else __natST(got, 0);
    } else if ((s.textContent || '').trim()) __runScriptEl(s);
  }
  function linkLoad(k) {
    var rel = (k.getAttribute('rel') || '').toLowerCase();
    if (k.__loadSent || !/stylesheet|preload|modulepreload|prefetch|icon/.test(rel) || !k.getAttribute('href')) return;
    k.__loadSent = true;
    __natST(function () { k.__loadFired = true; k.dispatchEvent(new Event('load')); }, 0);
  }
  function after(n) {
    if (!n || n.nodeType !== 1 && n.nodeType !== 11 || !inDoc(n.nodeType === 11 ? null : n) && n.nodeType !== 11) return;
    if (n.tagName === 'SCRIPT') { run(n); return; }
    // <style> e <link rel=stylesheet> aggiunti dopo il caricamento (CSS iniettato dagli script)
    if (n.tagName === 'STYLE' || n.tagName === 'LINK' || (n.querySelector && n.querySelector('style,link'))) { var rt = n.getRootNode && n.getRootNode(); __addSheet(n, rt && rt.nodeType === 11 && rt.__host !== undefined ? rt : null); }
    // <link> inserito: l'evento load (i caricatori di CSS di Facebook/Instagram lo aspettano)
    var ls = n.tagName === 'LINK' ? [n] : n.querySelectorAll ? n.querySelectorAll('link') : [];
    for (var j = 0; j < ls.length; j++) linkLoad(ls[j]);
    var l = n.getElementsByTagName ? n.getElementsByTagName('script') : [];
    for (var i = 0; i < l.length; i++) if (inDoc(l[i])) run(l[i]);
  }
  ['appendChild', 'insertBefore', 'replaceChild'].forEach(function (m) {
    var f = __EP[m];
    if (!f) return;
    __EP[m] = function (a, b) { var r = f.apply(this, arguments); after(a); return r; };
  });
  ['append', 'prepend', 'before', 'after', 'replaceWith'].forEach(function (m) {
    var f = __EP[m];
    if (!f) return;
    __EP[m] = function () { var a = Array.prototype.slice.call(arguments), r = f.apply(this, a); a.forEach(after); return r; };
  });
  // el.attributes: NamedNodeMap fatto con un array (quindi iterabile) di oggetti Attr vivi
  function Attr(el, n) { this.ownerElement = el; this.name = this.nodeName = this.localName = n; }
  Object.defineProperty(Attr.prototype, 'value', { get: function () { return this.ownerElement.getAttribute(this.name); },
    set: function (v) { this.ownerElement.setAttribute(this.name, v); } });
  Object.defineProperty(Attr.prototype, 'nodeValue', { get: function () { return this.value; }, set: function (v) { this.value = v; } });
  Attr.prototype.nodeType = 2; Attr.prototype.namespaceURI = null; Attr.prototype.prefix = null; Attr.prototype.specified = true;
  window.Attr = Attr;
  Object.defineProperty(__EP, 'attributes', { configurable: true, get: function () {
    var el = this, a = el.__attrs(), r = [], i;
    for (i = 0; i < a.length; i += 2) r.push(new Attr(el, a[i]));
    r.item = function (i) { return r[i] || null; };
    r.getNamedItem = function (n) { n = String(n).toLowerCase(); for (var k = 0; k < r.length; k++) if (r[k].name === n) return r[k]; return null; };
    r.removeNamedItem = function (n) { var x = r.getNamedItem(n); if (x) el.removeAttribute(n); return x; };
    r.setNamedItem = function (x) { el.setAttribute(x.name, x.value); return null; };
    return r; } });
})();

// ---- API di contorno usate spesso dai siti (semplici, ma con la forma giusta) ----
(function () {
  var W = window;
  W.devicePixelRatio = 1;
  W.requestIdleCallback = function (f, o) { var t0 = Date.now(); return __natST(function () { f({ didTimeout: false, timeRemaining: function () { return Math.max(0, 50 - (Date.now() - t0)); } }); }, 1); };
  W.cancelIdleCallback = function (id) { __natCT(id); };
  W.CSS = { supports: function (p, v) { return typeof p === 'string' && (v !== undefined || p.indexOf(':') > 0); },
    escape: function (s) { return String(s).replace(/([^\w-])/g, '\\$1').replace(/^(\d)/, '\\3$1 '); } };
  W.WeakRef = function (o) { this._o = o; }; W.WeakRef.prototype.deref = function () { return this._o; };
  W.FinalizationRegistry = function () {}; W.FinalizationRegistry.prototype.register = function () {}; W.FinalizationRegistry.prototype.unregister = function () { return false; };
  W.DOMRect = function (x, y, w, h) { this.x = this.left = x || 0; this.y = this.top = y || 0; this.width = w || 0; this.height = h || 0; this.right = this.x + this.width; this.bottom = this.y + this.height; };
  W.DOMRect.fromRect = function (r) { r = r || {}; return new DOMRect(r.x, r.y, r.width, r.height); };
  W.DOMRectReadOnly = W.DOMRect;
  W.PromiseRejectionEvent = __evClass('PromiseRejectionEvent', Event, ['promise', null, 'reason', undefined]);
  W.MessageEvent = W.MessageEvent || __evClass('MessageEvent', Event, ['data', null, 'origin', '', 'lastEventId', '', 'source', null, 'ports', []]);
  // postMessage e MessageChannel: consegna asincrona (come un task)
  W.postMessage = function (data, origin) {
    __natST(function () { var e = new MessageEvent('message', { data: data, origin: location.origin, source: W }); W.dispatchEvent ? W.dispatchEvent(e) : (W.onmessage && W.onmessage(e)); }, 0);
  };
  function Port() { this._l = []; this.onmessage = null; this._other = null; }
  Port.prototype.postMessage = function (d) { var o = this._other; __natST(function () { var e = new MessageEvent('message', { data: d }); if (typeof o.onmessage === 'function') o.onmessage(e); o._l.forEach(function (f) { f(e); }); }, 0); };
  Port.prototype.addEventListener = function (t, f) { if (t === 'message') this._l.push(f); };
  Port.prototype.removeEventListener = function (t, f) { var i = this._l.indexOf(f); if (i >= 0) this._l.splice(i, 1); };
  Port.prototype.start = function () {}; Port.prototype.close = function () {};
  W.MessageChannel = function () { this.port1 = new Port(); this.port2 = new Port(); this.port1._other = this.port2; this.port2._other = this.port1; };
  W.MessagePort = Port;
  W.BroadcastChannel = function (n) { this.name = n; this.onmessage = null; };
  W.BroadcastChannel.prototype.postMessage = function () {}; W.BroadcastChannel.prototype.close = function () {};
  W.BroadcastChannel.prototype.addEventListener = function () {}; W.BroadcastChannel.prototype.removeEventListener = function () {};
  W.PerformanceObserver = function (cb) { this._cb = cb; };
  W.PerformanceObserver.prototype.observe = function () {}; W.PerformanceObserver.prototype.disconnect = function () {};
  W.PerformanceObserver.prototype.takeRecords = function () { return []; };
  W.PerformanceObserver.supportedEntryTypes = [];
  // FormData (in memoria)
  W.FormData = function (form) {
    this._e = form && form.querySelectorAll ? __formEntries(form, null) : [];
  };
  var FP = W.FormData.prototype;
  function fv(v, n) { return v && v.__parts ? (n !== undefined ? new File([v], String(n), { type: v.type }) : (v.name !== undefined ? v : new File([v], 'blob', { type: v.type }))) : String(v); }
  FP.append = function (k, v, n) { this._e.push([String(k), fv(v, n)]); };
  FP.set = function (k, v, n) { this['delete'](k); this._e.push([String(k), fv(v, n)]); };
  FP.keys = function () { return this._e.map(function (e) { return e[0]; })[Symbol.iterator](); };
  FP.values = function () { return this._e.map(function (e) { return e[1]; })[Symbol.iterator](); };
  FP.get = function (k) { for (var i = 0; i < this._e.length; i++) if (this._e[i][0] === k) return this._e[i][1]; return null; };
  FP.getAll = function (k) { return this._e.filter(function (e) { return e[0] === k; }).map(function (e) { return e[1]; }); };
  FP.has = function (k) { return this.get(k) !== null; };
  FP['delete'] = function (k) { this._e = this._e.filter(function (e) { return e[0] !== k; }); };
  FP.entries = function () { return this._e.slice()[Symbol.iterator](); };
  FP[Symbol.iterator] = FP.entries;
  FP.forEach = function (f, t) { this._e.forEach(function (e) { f.call(t, e[1], e[0], this); }, this); };
  // DOMParser / XMLSerializer (HTML)
  W.DOMParser = function () {};
  W.DOMParser.prototype.parseFromString = function (s) {
    var d = document.createElement('div'); d.innerHTML = String(s);
    return { documentElement: d, body: d, head: null, querySelector: function (q) { return d.querySelector(q); },
      querySelectorAll: function (q) { return d.querySelectorAll(q); }, getElementsByTagName: function (t) { return d.getElementsByTagName(t); },
      getElementById: function (id) { return d.querySelector('#' + id); } };
  };
  W.XMLSerializer = function () {};
  W.XMLSerializer.prototype.serializeToString = function (n) { return n.outerHTML !== undefined ? n.outerHTML : (n.textContent || ''); };
  // selezione e intervalli (vuoti)
  function Range() { this.collapsed = true; this.startOffset = this.endOffset = 0; this.startContainer = this.endContainer = document.body; }
  ['setStart', 'setEnd', 'setStartBefore', 'setStartAfter', 'setEndBefore', 'setEndAfter', 'selectNode', 'selectNodeContents', 'collapse', 'detach', 'insertNode', 'surroundContents', 'deleteContents'].forEach(function (m) { Range.prototype[m] = function () {}; });
  Range.prototype.getBoundingClientRect = function () { return new DOMRect(); };
  Range.prototype.getClientRects = function () { return []; };
  Range.prototype.cloneRange = function () { return new Range(); };
  Range.prototype.toString = function () { return ''; };
  Range.prototype.createContextualFragment = function (h) { var d = document.createElement('div'); d.innerHTML = h; var f = document.createDocumentFragment(); while (d.firstChild) f.appendChild(d.firstChild); return f; };
  W.Range = Range;
  var sel = { rangeCount: 0, isCollapsed: true, type: 'None', anchorNode: null, focusNode: null,
    removeAllRanges: function () {}, addRange: function () {}, getRangeAt: function () { return new Range(); }, collapse: function () {}, toString: function () { return ''; } };
  W.getSelection = function () { return sel; }; document.getSelection = W.getSelection;
  document.createRange = function () { return new Range(); };
  // documento e finestra
  if (!('visibilityState' in document)) { document.visibilityState = 'visible'; document.hidden = false; }
  try { Object.defineProperty(document, 'referrer', { configurable: true, get: function () { return __referrer(); } }); } catch (e) { document.referrer = ''; }
  document.fullscreenEnabled = false; document.fullscreenElement = null;
  document.exitFullscreen = function () { return Promise.resolve(); };
  document.elementFromPoint = function () { return null; };
  document.elementsFromPoint = function () { return []; };
  document.fonts = { ready: Promise.resolve(), status: 'loaded', check: function () { return true; }, load: function () { return Promise.resolve([]); },
    add: function () {}, addEventListener: function () {}, removeEventListener: function () {}, forEach: function () {} };
  W.visualViewport = { width: W.innerWidth, height: W.innerHeight, scale: 1, offsetLeft: 0, offsetTop: 0, pageLeft: 0, pageTop: 0,
    addEventListener: function () {}, removeEventListener: function () {} };
  // navigator
  var N = navigator;
  N.hardwareConcurrency = 1; N.deviceMemory = 1; N.maxTouchPoints = 0; N.webdriver = false; N.pdfViewerEnabled = false;
  N.connection = { effectiveType: '4g', downlink: 10, rtt: 50, saveData: false, type: 'ethernet', addEventListener: function () {}, removeEventListener: function () {} };
  N.sendBeacon = function (u, d) { try { __natST(function () { fetch(u, { method: 'POST', body: d }).catch(function () {}); }, 0); return true; } catch (e) { return false; } };
  N.permissions = { query: function (p) { return Promise.resolve({ state: 'prompt', name: p && p.name, addEventListener: function () {} }); } };
  N.storage = { estimate: function () { return Promise.resolve({ quota: 1 << 28, usage: 0 }); }, persisted: function () { return Promise.resolve(false); } };
  N.vibrate = function () { return false; };
  // capacita' dei media: quello che girino decodifica davvero
  N.mediaCapabilities = { decodingInfo: function (c) {
    var t = c && (c.video ? c.video.contentType : c.audio ? c.audio.contentType : '');
    var ok = !!t && typeof MediaSource !== 'undefined' && MediaSource.isTypeSupported(t);
    if (ok && c.video && (c.video.width > 1920 || c.video.height > 1080)) ok = false;
    return Promise.resolve({ supported: ok, smooth: ok, powerEfficient: false });
  }, encodingInfo: function () { return Promise.resolve({ supported: false, smooth: false, powerEfficient: false }); } };
  // elementi
  __EP.getClientRects = function () { var r = this.getBoundingClientRect(); return r.width || r.height ? [r] : []; };
  __EP.requestFullscreen = function () { return Promise.reject(new TypeError('Fullscreen non disponibile')); };
  __EP.animate = function (kf, o) {
    var a = { playState: 'finished', currentTime: 0, effect: null, id: '', onfinish: null, oncancel: null,
      play: function () {}, pause: function () {}, cancel: function () {}, finish: function () {}, reverse: function () {},
      addEventListener: function () {}, removeEventListener: function () {}, commitStyles: function () {}, persist: function () {} };
    a.finished = Promise.resolve(a); a.ready = Promise.resolve(a);
    return a;
  };
  __EP.getAnimations = function () { return []; };
  __EP.checkVisibility = function () { var r = this.getBoundingClientRect(); return r.width > 0 || r.height > 0; };
  __EP.setPointerCapture = __EP.releasePointerCapture = function () {};
  __EP.hasPointerCapture = function () { return false; };
})();
// le proprieta' calcolate dal motore (firstChild, textContent...) sul prototipo dei nodi si vedono come accessori:
// Svelte prende Object.getOwnPropertyDescriptor(Node.prototype, 'firstChild').get e lo chiama con call
(function () {
  var G = ["nodeType", "nodeName", "tagName", "id", "className", "textContent", "innerText", "nodeValue", "data", "innerHTML",
    "outerHTML", "parentNode", "parentElement", "firstChild", "lastChild", "nextSibling", "previousSibling", "firstElementChild",
    "lastElementChild", "nextElementSibling", "previousElementSibling", "children", "childNodes", "style", "classList", "dataset",
    "href", "src", "value", "type", "name", "title", "alt", "placeholder", "checked", "disabled", "offsetWidth", "offsetHeight",
    "offsetLeft", "offsetTop", "clientWidth", "clientHeight", "ownerDocument"],
    S = ["id", "className", "textContent", "innerText", "nodeValue", "data", "innerHTML", "style", "href", "src", "value", "type",
    "name", "title", "alt", "placeholder", "checked", "disabled"], cache = {}, GOPD = Object.getOwnPropertyDescriptor;
  function mk(k) {
    // il valore del motore, non quello di un accessore messo da una libreria su un prototipo derivato
    var d = { get: function () { var v = __nodeGet(this, k); return v === undefined ? this[k] : v; }, set: undefined, enumerable: true, configurable: true };
    if (S.indexOf(k) >= 0) d.set = function (v) { this[k] = v; };
    return d;
  }
  Object.getOwnPropertyDescriptor = function (o, k) {
    var d = GOPD(o, k);
    if (d === undefined && (o === __EP || globalThis.__domProtos && __domProtos.indexOf(o) >= 0) && G.indexOf(k) >= 0) d = cache[k] || (cache[k] = mk(k));
    return d;
  };
})();
// DocumentFragment: un elemento "#document-fragment" (nodeType 11) che inserito porta dentro i suoi figli;
// <template>.content; document.importNode/adoptNode
(function () {
  var AC = __EP.appendChild, IB = __EP.insertBefore;
  function isF(n) { return n !== null && typeof n === 'object' && n.nodeType === 11; }
  __EP.appendChild = function (n) {
    if (isF(n)) { var c; while ((c = __nodeGet(n, 'firstChild'))) AC.call(this, c); return n; }   // figli veri (ShadyDOM ha i suoi)
    return AC.call(this, n);
  };
  __EP.insertBefore = function (n, r) {
    if (r === undefined) r = null;
    if (isF(n)) { var c; while ((c = __nodeGet(n, 'firstChild'))) IB.call(this, c, r); return n; }
    return IB.call(this, n, r);
  };
  document.createDocumentFragment = function () { return document.createElement('#document-fragment'); };
  document.importNode = function (n, deep) { return n.cloneNode(!!deep); };
  document.adoptNode = function (n) { if (n.parentNode) n.parentNode.removeChild(n); return n; };
  globalThis.DocumentFragment = function DocumentFragment() { return document.createDocumentFragment(); };
})();
// ---- classi del DOM, custom elements, shadow DOM, MutationObserver (6/12) ----
// Ogni nodo ha il prototipo della sua interfaccia (HTMLDivElement.prototype -> HTMLElement.prototype ->
// Element.prototype -> Node.prototype = __EP -> EventTarget.prototype): __nodeProtos li consegna a wrap_node.
// I metodi restano su __EP. Le proprieta' calcolate (id, title, value...) le da' l'assembly, salvo quando la
// classe di un custom element le ridefinisce (hook_skip, fino a HTMLElement.prototype).
(function () {
  var G = globalThis, EP = __EP, SP = Object.setPrototypeOf, DP = Object.defineProperty;
  var AC = EP.appendChild, IB = EP.insertBefore, RC = EP.removeChild, RM = EP.remove,
      SA = EP.setAttribute, RA = EP.removeAttribute, CE = EP.createElement;
  function illegal() { throw new TypeError('Illegal constructor'); }
  function iface(name, parentProto, ctor) {
    var C = ctor || function () { illegal(); };
    DP(C, 'name', { value: name, configurable: true });
    var p = Object.create(parentProto);
    DP(p, 'constructor', { value: C, writable: true, configurable: true, enumerable: false });
    if (typeof Symbol === 'function' && Symbol.toStringTag) DP(p, Symbol.toStringTag, { value: name, configurable: true });
    C.prototype = p;
    G[name] = C;
    return C;
  }
  // EventTarget: anche oggetti JavaScript qualsiasi (class X extends EventTarget)
  function EventTarget() { if (!new.target) throw new TypeError("Failed to construct 'EventTarget': Please use the 'new' operator"); }
  DP(EventTarget, 'name', { value: 'EventTarget' });
  EventTarget.prototype.addEventListener = EP.addEventListener;
  EventTarget.prototype.removeEventListener = EP.removeEventListener;
  EventTarget.prototype.dispatchEvent = function (ev) {
    if (this.nodeType) return __dispatch(this, ev);
    ev.target = this; __callHandlers(this, ev); return !ev.defaultPrevented;
  };
  G.EventTarget = EventTarget;
  SP(EP, EventTarget.prototype);
  function Node() { illegal(); }
  Node.prototype = EP;
  DP(EP, 'constructor', { value: Node, writable: true, configurable: true, enumerable: false });
  Node.ELEMENT_NODE = 1; Node.ATTRIBUTE_NODE = 2; Node.TEXT_NODE = 3; Node.CDATA_SECTION_NODE = 4; Node.PROCESSING_INSTRUCTION_NODE = 7;
  Node.COMMENT_NODE = 8; Node.DOCUMENT_NODE = 9; Node.DOCUMENT_TYPE_NODE = 10; Node.DOCUMENT_FRAGMENT_NODE = 11;
  Node.DOCUMENT_POSITION_DISCONNECTED = 1; Node.DOCUMENT_POSITION_PRECEDING = 2; Node.DOCUMENT_POSITION_FOLLOWING = 4;
  Node.DOCUMENT_POSITION_CONTAINS = 8; Node.DOCUMENT_POSITION_CONTAINED_BY = 16;
  G.Node = Node;
  var CharacterData = iface('CharacterData', EP), Text = iface('Text', CharacterData.prototype, function Text(d) {
    if (!new.target) illegal(); return document.createTextNode(d === undefined ? '' : String(d)); });
  var Comment = iface('Comment', CharacterData.prototype, function Comment(d) {
    if (!new.target) illegal(); return document.createComment(d === undefined ? '' : String(d)); });
  var Element = iface('Element', EP), Document = iface('Document', EP), HTMLDocument = iface('HTMLDocument', Document.prototype);
  var DocumentFragment = iface('DocumentFragment', EP, function DocumentFragment() { if (!new.target) illegal(); return document.createDocumentFragment(); });
  var ShadowRoot = iface('ShadowRoot', DocumentFragment.prototype);
  var SVGElement = iface('SVGElement', Element.prototype), SVGGraphicsElement = iface('SVGGraphicsElement', SVGElement.prototype);
  iface('SVGSVGElement', SVGGraphicsElement.prototype);
  iface('MathMLElement', Element.prototype);
  // HTMLElement: costruibile solo per un custom element definito (new o aggiornamento)
  var defs = {}, byCtor = new Map(), upgrading = [], pending = {};
  var HTMLElement = iface('HTMLElement', Element.prototype, function HTMLElement() {
    var nt = new.target, d, el;
    if (!nt) throw new TypeError("Failed to construct 'HTMLElement': Please use the 'new' operator");
    d = byCtor.get(nt);
    if (!d) throw new TypeError("Failed to construct 'HTMLElement': Illegal constructor");
    if (upgrading.length) el = upgrading[upgrading.length - 1];
    else { el = CE.call(document, d.ext || d.name); if (d.ext) SA.call(el, 'is', d.name); el.__ce = 2; el.__ced = d; }
    SP(el, nt.prototype);
    return el;
  });
  var tagIf = {
    HTMLAnchorElement: 'a', HTMLAreaElement: 'area', HTMLAudioElement: 'audio', HTMLBRElement: 'br', HTMLBaseElement: 'base',
    HTMLBodyElement: 'body', HTMLButtonElement: 'button', HTMLCanvasElement: 'canvas', HTMLDListElement: 'dl',
    HTMLDataListElement: 'datalist', HTMLDetailsElement: 'details', HTMLDialogElement: 'dialog', HTMLDivElement: 'div',
    HTMLEmbedElement: 'embed', HTMLFieldSetElement: 'fieldset', HTMLFormElement: 'form', HTMLHRElement: 'hr',
    HTMLHeadElement: 'head', HTMLHeadingElement: 'h1 h2 h3 h4 h5 h6', HTMLHtmlElement: 'html', HTMLIFrameElement: 'iframe',
    HTMLImageElement: 'img', HTMLInputElement: 'input', HTMLLIElement: 'li', HTMLLabelElement: 'label', HTMLLegendElement: 'legend',
    HTMLLinkElement: 'link', HTMLMapElement: 'map', HTMLMetaElement: 'meta', HTMLMeterElement: 'meter', HTMLModElement: 'del ins',
    HTMLOListElement: 'ol', HTMLObjectElement: 'object', HTMLOptGroupElement: 'optgroup', HTMLOptionElement: 'option',
    HTMLOutputElement: 'output', HTMLParagraphElement: 'p', HTMLParamElement: 'param', HTMLPictureElement: 'picture',
    HTMLPreElement: 'pre', HTMLProgressElement: 'progress', HTMLQuoteElement: 'blockquote q', HTMLScriptElement: 'script',
    HTMLSelectElement: 'select', HTMLSlotElement: 'slot', HTMLSourceElement: 'source', HTMLSpanElement: 'span',
    HTMLStyleElement: 'style', HTMLTableCaptionElement: 'caption', HTMLTableCellElement: 'td th', HTMLTableColElement: 'col colgroup',
    HTMLTableElement: 'table', HTMLTableRowElement: 'tr', HTMLTableSectionElement: 'tbody thead tfoot',
    HTMLTemplateElement: 'template', HTMLTextAreaElement: 'textarea', HTMLTimeElement: 'time', HTMLTitleElement: 'title',
    HTMLTrackElement: 'track', HTMLUListElement: 'ul', HTMLVideoElement: 'video', HTMLMenuElement: 'menu',
    HTMLFontElement: 'font', HTMLDataElement: 'data', HTMLUnknownElement: ''
  };
  var map = {}, k, i, tl, C;
  var HTMLMediaElement = iface('HTMLMediaElement', HTMLElement.prototype);
  for (k in tagIf) {
    C = iface(k, (k === 'HTMLAudioElement' || k === 'HTMLVideoElement' ? HTMLMediaElement : HTMLElement).prototype, function () {
      var nt = new.target, d = nt && byCtor.get(nt);   // custom element "personalizzato" (extends: 'button')
      if (!d) illegal();
      return Reflect.construct(HTMLElement, [], nt);
    });
    tl = tagIf[k] ? tagIf[k].split(' ') : [];
    for (i = 0; i < tl.length; i++) map[tl[i]] = C.prototype;
  }
  ['svg', 'g', 'path', 'circle', 'rect', 'line', 'polyline', 'polygon', 'ellipse', 'use', 'symbol', 'defs', 'text', 'tspan',
   'lineargradient', 'radialgradient', 'stop', 'clippath', 'mask', 'pattern', 'image', 'foreignobject', 'marker', 'filter']
    .forEach(function (t) { map[t] = t === 'svg' ? G.SVGSVGElement.prototype : SVGGraphicsElement.prototype; });
  // Image e Audio restano fabbriche, ma con il prototipo giusto
  if (G.Image) G.Image.prototype = G.HTMLImageElement.prototype;
  // stato dell'immagine (bg.asm); load ed error li manda __imgEv
  var IP = G.HTMLImageElement.prototype;
  function iget(n, f) { Object.defineProperty(IP, n, { configurable: true, enumerable: true, get: f }); }
  iget('complete', function () { return __imgStat(this) !== -1; });
  iget('naturalWidth', function () { var v = __imgStat(this); return v > 0 ? Math.floor(v / 65536) : 0; });
  iget('naturalHeight', function () { var v = __imgStat(this); return v > 0 ? v % 65536 : 0; });
  iget('currentSrc', function () { return this.getAttribute('src') ? this.src : ''; });
  IP.decode = function () {
    var el = this;
    return new Promise(function (ok, no) {
      function bad() { no(new DOMException('The source image cannot be decoded.', 'EncodingError')); }
      var v = __imgStat(el);
      if (v > 0) ok(); else if (v !== -1) bad();
      else { el.addEventListener('load', function () { ok(); }, { once: true }); el.addEventListener('error', bad, { once: true }); }
    });
  };
  var ATTR = G.Attr || iface('Attr', EP);
  var Window = iface('Window', EventTarget.prototype);
  Window.prototype.addEventListener = G.addEventListener; Window.prototype.removeEventListener = G.removeEventListener;
  Window.prototype.dispatchEvent = G.dispatchEvent;
  try { SP(G, Window.prototype); } catch (e) {}
  iface('CDATASection', Text.prototype); iface('ProcessingInstruction', CharacterData.prototype);
  iface('DocumentType', EP);
  // <canvas>: niente disegno, ma un contesto 2D che accetta le chiamate (i siti lo usano per misurare
  // testo, leggere colori, impronte); webgl non c'e' (null)
  function CanvasRenderingContext2D() { illegal(); }
  G.CanvasRenderingContext2D = CanvasRenderingContext2D;
  var C2 = CanvasRenderingContext2D.prototype, noop = function () {};
  ['fillRect', 'clearRect', 'strokeRect', 'beginPath', 'closePath', 'moveTo', 'lineTo', 'arc', 'arcTo', 'rect', 'ellipse',
   'quadraticCurveTo', 'bezierCurveTo', 'fill', 'stroke', 'clip', 'save', 'restore', 'translate', 'rotate', 'scale',
   'transform', 'setTransform', 'resetTransform', 'drawImage', 'fillText', 'strokeText', 'putImageData', 'setLineDash',
   'roundRect', 'drawFocusIfNeeded'].forEach(function (m) { C2[m] = noop; });
  C2.measureText = function (t) { var w = String(t).length * 8; return { width: w, actualBoundingBoxLeft: 0, actualBoundingBoxRight: w,
    actualBoundingBoxAscent: 12, actualBoundingBoxDescent: 4, fontBoundingBoxAscent: 12, fontBoundingBoxDescent: 4 }; };
  C2.getImageData = C2.createImageData = function (w, h) { if (typeof w === 'object') { h = w.height; w = w.width; } w = Math.max(1, w | 0); h = Math.max(1, h | 0); return { width: w, height: h, data: new Uint8ClampedArray(w * h * 4) }; };
  C2.getLineDash = function () { return []; };
  C2.isPointInPath = C2.isPointInStroke = function () { return false; };
  C2.createLinearGradient = C2.createRadialGradient = C2.createConicGradient = C2.createPattern = function () { return { addColorStop: noop }; };
  C2.getTransform = function () { return { a: 1, b: 0, c: 0, d: 1, e: 0, f: 0 }; };
  EP.getContext = function (t) {
    if (this.tagName !== 'CANVAS' || t !== '2d') return null;
    if (!this.__ctx) { var c = Object.create(C2); c.canvas = this; c.fillStyle = c.strokeStyle = '#000000'; c.font = '10px sans-serif';
      c.lineWidth = 1; c.globalAlpha = 1; c.textAlign = 'start'; c.textBaseline = 'alphabetic'; c.globalCompositeOperation = 'source-over'; this.__ctx = c; }
    return this.__ctx;
  };
  EP.toDataURL = function () { return 'data:,'; };
  EP.toBlob = function (cb) { __natST(function () { cb(null); }, 0); };
  __nodeProtos(map, HTMLElement.prototype, Text.prototype, Comment.prototype, HTMLDocument.prototype, DocumentFragment.prototype, HTMLElement.prototype);
  SP(document, HTMLDocument.prototype);
  // text solo su a, script, option, title (come nei browser: "text" in div e' falso; il sanificatore di Polymer
  // lo guarda per decidere se un legame di proprieta' e' pericoloso)
  ['a', 'script', 'option', 'title'].forEach(function (t) {
    var P = Object.getPrototypeOf(document.createElement(t));
    if (P === EP || P === HTMLElement.prototype) return;
    Object.defineProperty(P, 'text', { configurable: true, get: function () { return this.textContent; },
      set: function (v) { this.textContent = v; } });
  });
  Object.defineProperty(HTMLTemplateElement.prototype, 'content', { configurable: true, get: function () {
    if (this.nodeType !== 1 || this.tagName !== 'TEMPLATE') return undefined;
    var f = this.__content || (this.__content = document.createDocumentFragment());
    f.__inert = true;
    while (this.firstChild) AC.call(f, this.firstChild);
    return f;
  } });
  function DOMStringMap() { illegal(); }
  G.DOMStringMap = DOMStringMap;
  try { var ds = document.createElement('div').dataset; if (ds && typeof ds === 'object') SP(ds, DOMStringMap.prototype); } catch (e) {}
  // i metodi stanno tutti su __EP (Node.prototype); i polyfill (webcomponents, ShadyDOM) cercano le
  // proprieta' "proprie" dell'interfaccia giusta (Element.prototype.matches...): copie con lo stesso valore
  var ELM = ['getAttribute', 'setAttribute', 'removeAttribute', 'hasAttribute', 'hasAttributes', 'toggleAttribute',
    'getAttributeNames', 'getAttributeNS', 'setAttributeNS', 'removeAttributeNS', 'hasAttributeNS', 'matches', 'closest',
    'querySelector', 'querySelectorAll', 'getElementsByTagName', 'getElementsByClassName', 'append', 'prepend', 'before',
    'after', 'replaceWith', 'remove', 'insertAdjacentHTML', 'insertAdjacentElement', 'insertAdjacentText',
    'getBoundingClientRect', 'getClientRects', 'scrollIntoView', 'scrollTo', 'scrollBy', 'animate', 'getAnimations',
    'setPointerCapture', 'releasePointerCapture', 'hasPointerCapture', 'requestFullscreen', 'checkVisibility',
    'webkitMatchesSelector'];
  // copie e importNode: i custom element definiti escono gia' aggiornati, come nei browser (Polymer lega le
  // proprieta' subito dopo document.importNode: su un elemento non aggiornato restavano proprie e coprivano
  // gli accessori della classe). Non nel contenuto inerte di un <template>.
  var CN = EP.cloneNode;
  EP.cloneNode = function (deep) {
    var c = CN.call(this, deep);
    if (G.__ceAfterClone) G.__ceAfterClone(this, c);
    return c;
  };
  var HEM = ['click', 'focus', 'blur'], NDM = ['appendChild', 'insertBefore', 'removeChild', 'replaceChild', 'cloneNode',
    'contains', 'hasChildNodes', 'normalize', 'isEqualNode', 'isSameNode'];
  if (!EP.webkitMatchesSelector) EP.webkitMatchesSelector = EP.matches;
  if (!EP.isSameNode) EP.isSameNode = function (o) { return this === o; };
  if (!EP.normalize) EP.normalize = function () {};
  if (!EP.isEqualNode) EP.isEqualNode = function (o) { return !!o && this.nodeType === o.nodeType && (this.nodeType === 1 ? this.outerHTML === o.outerHTML : this.nodeValue === o.nodeValue); };
  if (!EP.insertAdjacentElement) EP.insertAdjacentElement = function (w, el) {
    w = String(w).toLowerCase();
    if (w === 'beforebegin') { if (!this.parentNode) return null; this.parentNode.insertBefore(el, this); }
    else if (w === 'afterbegin') this.insertBefore(el, this.firstChild);
    else if (w === 'beforeend') this.appendChild(el);
    else if (w === 'afterend') { if (!this.parentNode) return null; this.parentNode.insertBefore(el, this.nextSibling); }
    return el;
  };
  if (!EP.insertAdjacentText) EP.insertAdjacentText = function (w, t) { this.insertAdjacentElement(w, document.createTextNode(t)); };
  // scorrimento di un elemento: quello della pagina per <html> (e <body>), altrove si ricorda il valore
  function pageEl(e) { return e === document.documentElement || (e === document.body && !document.documentElement); }
  DP(EP, 'scrollTop', { configurable: true, enumerable: true, get: function () { return pageEl(this) ? __vw(0) : this.__sTop || 0; },
    set: function (v) { v = +v || 0; if (pageEl(this)) scrollTo(0, v); else this.__sTop = Math.max(0, v); } });
  DP(EP, 'scrollLeft', { configurable: true, enumerable: true, get: function () { return this.__sLeft || 0; }, set: function (v) { if (!pageEl(this)) this.__sLeft = +v || 0; } });
  DP(EP, 'scrollHeight', { configurable: true, enumerable: true, get: function () { return pageEl(this) ? Math.max(__vw(3), __vw(1)) : this.offsetHeight || 0; } });
  DP(EP, 'scrollWidth', { configurable: true, enumerable: true, get: function () { return this.clientWidth || 0; } });
  if (!document.scrollingElement) DP(document, 'scrollingElement', { configurable: true, get: function () { return document.documentElement; } });
  if (!EP.scrollTo) EP.scrollTo = function (x, y) { if (x && typeof x === 'object') y = x.top; if (y !== undefined) this.scrollTop = y; };
  if (!EP.scrollBy) EP.scrollBy = function (x, y) { if (x && typeof x === 'object') y = x.top; this.scrollTop += +y || 0; };
  G.__domProtos = [Element.prototype, HTMLElement.prototype, Document.prototype];
  var copies = [];
  function own(P, names) { names.forEach(function (n) { if (typeof EP[n] === 'function') { P[n] = EP[n]; copies.push([P, n]); } }); }
  own(Element.prototype, ELM); own(HTMLElement.prototype, HEM); own(CharacterData.prototype, ['before', 'after', 'replaceWith', 'remove']);
  // EP stesso resta con tutto; setM aggiorna anche le copie (agganci di MutationObserver)
  function setM(n, f) { EP[n] = f; for (var i = 0; i < copies.length; i++) if (copies[i][1] === n) copies[i][0][n] = f; }
  // document.baseURI: <base href> o l'indirizzo della pagina (un file locale come file://)
  if (!('baseURI' in document)) Object.defineProperty(document, 'baseURI', { configurable: true, get: function () {
    var l = String(location.href), b = document.querySelector('base[href]');
    if (l.charAt(0) === '/') l = 'file://' + l;
    if (b) try { return new URL(b.getAttribute('href'), l).href; } catch (e) {}
    return l;
  } });
  // altre proprieta' del documento che le librerie leggono come stringhe (Instagram: URI.getUri(document.URL))
  (function () {
    function ro(o, k, f) { if (!(k in o)) Object.defineProperty(o, k, { configurable: true, get: f }); }
    function href() { var l = String(location.href); return l.charAt(0) === '/' ? 'file://' + l : l; }
    ro(document, 'URL', href);
    ro(document, 'documentURI', href);
    ro(document, 'characterSet', function () { return 'UTF-8'; });
    ro(document, 'charset', function () { return 'UTF-8'; });
    ro(document, 'inputEncoding', function () { return 'UTF-8'; });
    ro(document, 'contentType', function () { return 'text/html'; });
    ro(document, 'compatMode', function () { return 'CSS1Compat'; });
    ro(document, 'lastModified', function () {
      var d = new Date(), p = function (n) { return (n < 10 ? '0' : '') + n; };
      return p(d.getMonth() + 1) + '/' + p(d.getDate()) + '/' + d.getFullYear() + ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
    });
    if (!('domain' in document)) Object.defineProperty(document, 'domain', { configurable: true,
      get: function () { return location.hostname || ''; }, set: function () {} });
    if (!('dir' in document)) Object.defineProperty(document, 'dir', { configurable: true,
      get: function () { return document.documentElement ? document.documentElement.getAttribute('dir') || '' : ''; },
      set: function (v) { if (document.documentElement) document.documentElement.setAttribute('dir', String(v)); } });
    ro(G, 'origin', function () { return location.origin; });
  })();
  // <a>/<area>: href assoluto e le sue parti (protocol, host, pathname...) come un URL; scriverle cambia href
  [G.HTMLAnchorElement, G.HTMLAreaElement].forEach(function (C) {
    if (!C) return;
    var P = C.prototype;
    function u(el) { var h = el.getAttribute('href'); if (h === null) return null; try { return new URL(h, document.baseURI); } catch (e) { return null; } }
    Object.defineProperty(P, 'href', { configurable: true, enumerable: true,
      get: function () { var h = this.getAttribute('href'); if (h === null) return ''; var x = u(this); return x ? x.href : h; },
      set: function (v) { this.setAttribute('href', String(v)); } });
    ['protocol', 'host', 'hostname', 'port', 'pathname', 'search', 'hash', 'username', 'password'].forEach(function (k) {
      Object.defineProperty(P, k, { configurable: true, enumerable: true,
        get: function () { var x = u(this); return x ? x[k] : ''; },
        set: function (v) { var x = u(this); if (x) { x[k] = v; this.setAttribute('href', x.href); } } });
    });
    Object.defineProperty(P, 'origin', { configurable: true, enumerable: true, get: function () { var x = u(this); return x ? x.origin : ''; } });
    if (!P.hasOwnProperty('toString')) P.toString = function () { return this.href; };
  });
  // ---- utilita' composte (shadow DOM) ----
  function isSR(n) { return n !== null && typeof n === 'object' && n.__host !== undefined && n.nodeType === 11; }
  function connected(n) { return __inDoc(n); }
  var svgTags = { svg: 1, g: 1, path: 1, circle: 1, rect: 1, line: 1, polyline: 1, polygon: 1, ellipse: 1, use: 1, symbol: 1, defs: 1, text: 1, tspan: 1, stop: 1, lineargradient: 1, radialgradient: 1, clippath: 1, mask: 1, pattern: 1 };
  DP(EP, 'localName', { configurable: true, get: function () { return this.nodeType === 1 ? this.tagName.toLowerCase() : null; } });
  DP(EP, 'namespaceURI', { configurable: true, get: function () {
    if (this.nodeType !== 1) return null;
    return svgTags[this.localName] ? 'http://www.w3.org/2000/svg' : 'http://www.w3.org/1999/xhtml'; } });
  EP.prefix = null;
  DP(EP, 'isConnected', { configurable: true, get: function () { return connected(this); } });
  EP.getRootNode = function (o) {
    var n = this;
    while (true) {
      if (n.parentNode) { n = n.parentNode; continue; }
      if (isSR(n) && o && o.composed) { n = n.__host; continue; }
      return n;
    }
  };
  EP.compareDocumentPosition = function (o) {
    if (o === this) return 0;
    if (this.contains(o)) return 20;
    if (o.contains(this)) return 10;
    var a = [], b = [], n, i;
    for (n = this; n; n = n.parentNode) a.unshift(n);
    for (n = o; n; n = n.parentNode) b.unshift(n);
    if (a[0] !== b[0]) return 1 | 32 | 2;
    for (i = 0; a[i] === b[i]; i++);
    for (n = a[i]; n; n = n.nextSibling) if (n === b[i]) return 4;
    return 2;
  };
  // eventi: dalla shadow root si prosegue verso l'host
  __evPath = function (target, ev) {
    var p = [], n = target, c = ev.composed !== false;
    while (n) { p.push(n); n = n.parentNode || (n === document ? (ev.type === 'load' ? null : window) : (c && isSR(n) ? n.__host : null)); }
    return p;
  };
  Event.prototype.composedPath = function () {
    var p = [], n = this.target;
    while (n) { p.push(n); n = n.parentNode || (isSR(n) ? n.__host : (n === document ? window : null)); }
    return p;
  };
  // ---- shadow DOM ----
  EP.attachShadow = function (o) {
    if (this.nodeType !== 1) throw new TypeError('attachShadow: non e\' un elemento');
    if (this.__sr) throw new DOMException("Failed to execute 'attachShadow' on 'Element': Shadow root cannot be created on a host which already hosts a shadow tree.", 'NotSupportedError');
    var sr = CE.call(document, '#document-fragment');
    SP(sr, ShadowRoot.prototype);
    sr.__host = this; sr.mode = o && o.mode === 'closed' ? 'closed' : 'open';
    sr.delegatesFocus = !!(o && o.delegatesFocus); sr.slotAssignment = o && o.slotAssignment || 'named';
    this.__sr = sr;
    __setShadow(this, sr);
    hooks();                    // i <style> scritti nella shadow root (innerHTML) devono arrivare al CSS
    return sr;
  };
  DP(EP, 'shadowRoot', { configurable: true, get: function () { var s = this.__sr; return s && s.mode === 'open' ? s : null; } });
  DP(ShadowRoot.prototype, 'host', { configurable: true, get: function () { return this.__host; } });
  DP(ShadowRoot.prototype, 'activeElement', { configurable: true, get: function () { return null; } });
  ShadowRoot.prototype.getElementById = function (id) { return this.__qs('#' + __selEsc(String(id))); };
  DP(ShadowRoot.prototype, 'adoptedStyleSheets', { configurable: true,
    get: function () { return this.__ass || (this.__ass = []); },
    set: function (l) { this.__ass = Array.from(l); adopt(this); } });
  DP(Document.prototype, 'adoptedStyleSheets', { configurable: true,
    get: function () { return this.__ass || (this.__ass = []); },
    set: function (l) { this.__ass = Array.from(l); adopt(this); } });
  // fogli costruibili (Lit): il testo diventa un <style> staccato le cui regole si aggiungono alla pagina
  function adopt(root) {
    var l = root.__ass, i, s;
    if (root !== document && !connected(root.__host)) { root.__assPending = true; return; }
    for (i = 0; i < l.length; i++) {
      s = l[i];
      if (!s || s.__added) continue;
      s.__added = true;
      var st = CE.call(document, 'style'); st.textContent = s.__text || '';
      __addSheet(st, root === document ? null : root);
    }
  }
  function CSSStyleSheet(o) {
    if (!new.target) throw new TypeError("Failed to construct 'CSSStyleSheet': Please use the 'new' operator");
    this.__text = ''; this.media = o && o.media || ''; this.disabled = !!(o && o.disabled); this.cssRules = []; this.ownerRule = null;
  }
  CSSStyleSheet.prototype.replaceSync = function (t) { this.__text = String(t); this.__added = false; this.cssRules = rules(this.__text); };
  CSSStyleSheet.prototype.replace = function (t) { this.replaceSync(t); return Promise.resolve(this); };
  CSSStyleSheet.prototype.insertRule = function (r, i) { i = i || 0; this.cssRules.splice(i, 0, { cssText: String(r) }); this.__text += '\n' + r; this.__added = false; return i; };
  CSSStyleSheet.prototype.deleteRule = function (i) { this.cssRules.splice(i, 1); };
  function rules(t) { var r = [], d = 0, s = 0, i; for (i = 0; i < t.length; i++) { if (t[i] === '{') d++; else if (t[i] === '}' && --d === 0) { r.push({ cssText: t.slice(s, i + 1).trim() }); s = i + 1; } } return r; }
  if (!G.CSSStyleSheet || !G.CSSStyleSheet.prototype.replaceSync) G.CSSStyleSheet = CSSStyleSheet;
  // link.sheet / style.sheet e document.styleSheets (i caricatori di CSS controllano sheet.cssRules)
  function sheetOf(el) {
    var t = el.tagName;
    if (t !== 'LINK' && t !== 'STYLE') return undefined;
    if (t === 'LINK' && !/(^|\s)stylesheet(\s|$)/i.test(el.getAttribute('rel') || '')) return null;
    if (t === 'LINK' && !el.getAttribute('href')) return null;
    var s = el.__sheet;
    if (!s) {
      s = el.__sheet = Object.create(G.CSSStyleSheet.prototype);
      s.__text = ''; s.__added = true; s.disabled = false; s.ownerRule = null; s.ownerNode = el; s.type = 'text/css';
      s.cssRules = []; s.parentStyleSheet = null; s.title = el.getAttribute('title');
    }
    s.media = el.getAttribute('media') || '';
    s.href = t === 'LINK' ? el.href : null;
    if (t === 'STYLE') { var tx = el.textContent || ''; if (s.__text !== tx) { s.__text = tx; s.cssRules = rules(tx); } }
    s.rules = s.cssRules;
    return s;
  }
  // attributi riflessi come proprieta' (link.rel = 'stylesheet' deve scrivere l'attributo), ognuno solo sui
  // tag che lo hanno davvero: su HTMLElement coprirebbero i metodi dei componenti (Polymer: this.async, target)
  (function () {
    var HP = G.HTMLElement && G.HTMLElement.prototype;
    if (!HP) return;
    var tags = {
      script: 'async defer noModule crossOrigin integrity referrerPolicy charset fetchPriority',
      link: 'rel media as integrity referrerPolicy hreflang sizes crossOrigin fetchPriority charset rev',
      a: 'rel target download hreflang referrerPolicy rev charset', area: 'rel target download referrerPolicy',
      img: 'crossOrigin referrerPolicy sizes fetchPriority', video: 'crossOrigin', audio: 'crossOrigin',
      style: 'media', source: 'media sizes', meta: 'media', form: 'target rel', base: 'target', iframe: 'referrerPolicy'
    };
    var bool = { async: 1, defer: 1, noModule: 1, hidden: 1, inert: 1 };
    function def(P, k) {
      if (k in P) return;
      var a = k.toLowerCase();
      if (bool[k]) DP(P, k, { configurable: true, get: function () { return this.hasAttribute(a); },
        set: function (v) { if (v) this.setAttribute(a, ''); else this.removeAttribute(a); } });
      else if (k === 'crossOrigin') DP(P, k, { configurable: true, get: function () { return this.getAttribute(a); },
        set: function (v) { if (v == null) this.removeAttribute(a); else this.setAttribute(a, String(v)); } });
      else DP(P, k, { configurable: true, get: function () { var v = this.getAttribute(a); return v == null ? '' : v; },
        set: function (v) { this.setAttribute(a, String(v)); } });
    }
    Object.keys(tags).forEach(function (t) {
      var P = Object.getPrototypeOf(CE.call(document, t));
      if (!P || P === HP || P === G.Element.prototype || P === G.Node.prototype) return;
      tags[t].split(' ').forEach(function (k) { def(P, k); });
    });
    def(HP, 'lang'); def(HP, 'accessKey'); def(HP, 'hidden'); def(HP, 'inert');   // hidden: Polymer hidden="[[!x]]"
  })();
  // onload assegnato a uno script o a un foglio gia' caricato: in Girino tutto si carica subito, mentre in un
  // browser il caricamento arriva dopo; il gestore si chiama comunque (una volta). Serve al Bootloader di
  // Facebook/Instagram, che aggancia onload agli script async della pagina solo dopo il caricamento.
  ['script', 'link'].forEach(function (tg) {
    var pr = Object.getPrototypeOf(CE.call(document, tg));
    DP(pr, 'onload', { configurable: true, get: function () { return this.__onload === undefined ? null : this.__onload; },
      set: function (f) {
        var el = this;
        el.__onload = f;
        if (typeof f === 'function' && el.__loadFired && (el.tagName === 'SCRIPT' || el.tagName === 'LINK'))
          __natST(function () { if (el.__onload === f) { var ev = new Event('load'); try { f.call(el, ev); } catch (e) { console.log('Uncaught ' + e); } } }, 0);
      } });
  });
  ['link', 'style'].forEach(function (tg) {
    var pr = Object.getPrototypeOf(CE.call(document, tg));
    if (!Object.getOwnPropertyDescriptor(pr, 'sheet')) DP(pr, 'sheet', { configurable: true, get: function () { return sheetOf(this); } });
  });
  DP(Document.prototype, 'styleSheets', { configurable: true, get: function () {
    var l = this.querySelectorAll('link,style'), r = [], i, s;
    for (i = 0; i < l.length; i++) { s = sheetOf(l[i]); if (s) r.push(s); }
    r.item = function (i) { return this[i] || null; };
    return r;
  } });
  // slot
  function slotName(n) { return n.nodeType === 1 ? (n.getAttribute('slot') || '') : (n.nodeType === 3 ? '' : null); }
  function assigned(slot) {
    var sr = slot.getRootNode(), h, r = [], c, nm;
    if (!isSR(sr)) return r;
    h = sr.__host; nm = slot.getAttribute('name') || '';
    var all = sr.querySelectorAll('slot'), first = null, i;
    for (i = 0; i < all.length; i++) if ((all[i].getAttribute('name') || '') === nm) { first = all[i]; break; }
    if (first !== slot) return r;
    for (c = h.firstChild; c; c = c.nextSibling) if (slotName(c) === nm) r.push(c);
    return r;
  }
  EP.assignedNodes = function (o) {
    if (this.tagName !== 'SLOT') return [];
    var r = assigned(this), out = [], i;
    if (!(o && o.flatten)) return r;
    if (!r.length) r = Array.from(this.childNodes);
    for (i = 0; i < r.length; i++) { if (r[i].tagName === 'SLOT' && isSR(r[i].getRootNode())) out.push.apply(out, r[i].assignedNodes(o)); else out.push(r[i]); }
    return out;
  };
  EP.assignedElements = function (o) { return this.assignedNodes(o).filter(function (n) { return n.nodeType === 1; }); };
  EP.assign = function () {};
  DP(EP, 'assignedSlot', { configurable: true, get: function () {
    var p = this.parentNode, sr, l, i, nm;
    if (!p || !p.__sr || p.__sr.mode !== 'open') return null;
    sr = p.__sr; nm = slotName(this); l = sr.querySelectorAll('slot');
    for (i = 0; i < l.length; i++) if ((l[i].getAttribute('name') || '') === nm) return l[i];
    return null;
  } });
  DP(EP, 'slot', { configurable: true, get: function () { return this.nodeType === 1 ? this.getAttribute('slot') || '' : undefined; },
    set: function (v) { this.setAttribute('slot', v); } });
  // slotchange: dopo le modifiche ai figli di un host, agli slot della sua shadow root
  var scQ = [], scT = false;
  function slotChange(host) {
    var sr = host && host.__sr; if (!sr) return;
    if (scQ.indexOf(sr) < 0) scQ.push(sr);
    if (!scT) { scT = true; queueMicrotask(function () {
      var l = scQ; scQ = []; scT = false;
      l.forEach(function (sr) { var s = sr.querySelectorAll('slot'), i; for (i = 0; i < s.length; i++) s[i].dispatchEvent(new Event('slotchange', { bubbles: true })); });
    }); }
  }
  // ---- custom elements ----
  var nameRe = /^[a-z][.0-9_a-z·À-￿-]*-[.0-9_a-z·À-￿-]*$/, reserved = ['annotation-xml', 'color-profile',
    'font-face', 'font-face-src', 'font-face-uri', 'font-face-format', 'font-face-name', 'missing-glyph'];
  var anyDef = false;
  function defOf(el) {
    if (el.nodeType !== 1) return null;
    var n = el.localName, d = defs[n];
    if (d && !d.ext) return d;
    var is = el.getAttribute('is');
    d = is && defs[is];
    return d && d.ext === n ? d : null;
  }
  function report(e) { if (G.__reportError) __reportError(e); else console.error('Uncaught', e); }
  function call(el, cb, args) { var f = el.__ced && el.__ced[cb]; if (!f) return; try { f.apply(el, args || []); } catch (e) { report(e); } }
  function upgrade(el) {
    var d, i, a, v;
    if (el.__ce) return;
    d = defOf(el); if (!d) return;
    el.__ce = 1; el.__ced = d;
    SP(el, d.ctor.prototype);
    upgrading.push(el);
    try {
      var r = new d.ctor();
      if (r !== el) throw new TypeError('Custom element constructor returned a wrong element');
    } catch (e) { el.__ce = -1; upgrading.pop(); report(e); return; }
    upgrading.pop();
    el.__ce = 2;
    if (d.attributeChangedCallback) for (i = 0; i < d.observed.length; i++) {
      a = d.observed[i]; v = el.getAttribute(a);
      if (v !== null) call(el, 'attributeChangedCallback', [a, null, v, null]);
    }
    if (connected(el)) { el.__conn = true; call(el, 'connectedCallback'); }
  }
  // i possibili custom elements di un albero (__ceList: shadow root comprese, in ordine)
  function each(l, f) { for (var i = 0; i < l.length; i++) f(l[i]); }
  function onConnect(n) {
    each(__ceList(n, null, true), function (el) {
      if (!el.__ce) { if (anyDef) upgrade(el); return; }
      if (el.__ce === 2 && !el.__conn && __inDoc(el)) { el.__conn = true; call(el, 'connectedCallback'); }
      if (el.__sr && el.__sr.__assPending) { el.__sr.__assPending = false; adopt(el.__sr); }
    });
  }
  function onDisconnect(n) {
    each(__ceList(n, null, true), function (el) { if (el.__ce === 2 && el.__conn && !__inDoc(el)) { el.__conn = false; call(el, 'disconnectedCallback'); } });
  }
  var customElements = {
    define: function (name, ctor, o) {
      name = String(name);
      if (typeof ctor !== 'function') throw new TypeError("Failed to execute 'define' on 'CustomElementRegistry': The provided value is not of type 'Function'.");
      if (!nameRe.test(name) || reserved.indexOf(name) >= 0) throw new DOMException("Failed to execute 'define' on 'CustomElementRegistry': \"" + name + "\" is not a valid custom element name", 'SyntaxError');
      if (defs[name]) throw new DOMException("Failed to execute 'define' on 'CustomElementRegistry': the name \"" + name + "\" has already been used with this registry", 'NotSupportedError');
      if (byCtor.has(ctor)) throw new DOMException("Failed to execute 'define' on 'CustomElementRegistry': this constructor has already been used with this registry", 'NotSupportedError');
      var P = ctor.prototype, d = { name: name, ctor: ctor, ext: o && o.extends ? String(o.extends).toLowerCase() : null, observed: [] };
      ['connectedCallback', 'disconnectedCallback', 'adoptedCallback', 'attributeChangedCallback', 'formAssociatedCallback',
       'formResetCallback', 'formDisabledCallback'].forEach(function (c) { if (typeof P[c] === 'function') d[c] = P[c]; });
      if (d.attributeChangedCallback) { var oa = ctor.observedAttributes; if (oa) d.observed = Array.from(oa, String); }
      defs[name] = d; byCtor.set(ctor, d); anyDef = true; hooks();
      each(__ceList(document, name, false), function (el) { if (!el.__ce && defOf(el) === d) upgrade(el); });
      if (pending[name]) { pending[name].res(ctor); delete pending[name]; }
    },
    get: function (n) { var d = defs[n]; return d ? d.ctor : undefined; },
    getName: function (c) { var d = byCtor.get(c); return d ? d.name : null; },
    whenDefined: function (n) {
      n = String(n);
      if (!nameRe.test(n)) return Promise.reject(new DOMException('"' + n + '" is not a valid custom element name', 'SyntaxError'));
      if (defs[n]) return Promise.resolve(defs[n].ctor);
      if (!pending[n]) { var r, p = new Promise(function (res) { r = res; }); pending[n] = { p: p, res: r }; }
      return pending[n].p;
    },
    upgrade: function (root) { if (anyDef) each(__ceList(root, null, true), upgrade); }
  };
  G.__ceAfterClone = function (src, c) {
    if (!anyDef) return;
    for (var r = src; r.parentNode; r = r.parentNode);
    if (!r.__inert) each(__ceList(c, null, true), upgrade);
  };
  var IN = document.importNode;
  document.importNode = function (n, deep) { var c = IN.call(this, n, deep); if (anyDef) each(__ceList(c, null, true), upgrade); return c; };
  function CustomElementRegistry() { illegal(); }
  CustomElementRegistry.prototype = Object.getPrototypeOf(customElements);
  SP(customElements, CustomElementRegistry.prototype = { constructor: CustomElementRegistry });
  for (k in customElements) if (Object.prototype.hasOwnProperty.call(customElements, k)) CustomElementRegistry.prototype[k] = customElements[k];
  G.CustomElementRegistry = CustomElementRegistry;
  G.customElements = customElements;
  // elementi creati da script: subito aggiornati se il nome e' definito
  EP.createElement = function (n, o) {
    var el = CE.call(this, n), is = o && (typeof o === 'string' ? o : o.is);
    if (is) SA.call(el, 'is', is);
    if (anyDef && n.indexOf('-') > 0 || is) upgrade(el);
    return el;
  };
  document.createElementNS = function (ns, t) { var i = t.indexOf(':'); return document.createElement(i >= 0 ? t.slice(i + 1) : t); };
  // ---- MutationObserver ----
  var CO = __EP.contains, observers = [], mq = [], mqT = false;
  function MutationObserver(cb) {
    if (!new.target) throw new TypeError("Failed to construct 'MutationObserver': Please use the 'new' operator");
    if (typeof cb !== 'function') throw new TypeError("Failed to construct 'MutationObserver': parameter 1 is not of type 'Function'.");
    this.__cb = cb; this.__t = []; this.__q = [];
  }
  MutationObserver.prototype.observe = function (target, o) {
    o = o || {};
    var opt = { childList: !!o.childList, attributes: !!(o.attributes || o.attributeFilter || o.attributeOldValue),
      characterData: !!(o.characterData || o.characterDataOldValue), subtree: !!o.subtree, attributeOldValue: !!o.attributeOldValue,
      characterDataOldValue: !!o.characterDataOldValue, attributeFilter: o.attributeFilter ? Array.from(o.attributeFilter) : null };
    if (!opt.childList && !opt.attributes && !opt.characterData) throw new TypeError("Failed to execute 'observe' on 'MutationObserver': The options object must set at least one of 'attributes', 'characterData', or 'childList' to true.");
    for (var i = 0; i < this.__t.length; i++) if (this.__t[i].n === target) { this.__t[i].o = opt; return; }
    this.__t.push({ n: target, o: opt });
    if (observers.indexOf(this) < 0) observers.push(this);
    hooks();
  };
  MutationObserver.prototype.disconnect = function () { this.__t = []; this.__q = []; var k = observers.indexOf(this); if (k >= 0) observers.splice(k, 1); };
  MutationObserver.prototype.takeRecords = function () { var q = this.__q; this.__q = []; return q; };
  G.MutationObserver = G.WebKitMutationObserver = MutationObserver;
  function MutationRecord() { illegal(); }
  G.MutationRecord = MutationRecord;
  function record(type, target, extra) {
    if (!observers.length) return;
    var i, j, ob, t, o, n, rec = null, an = extra && extra.attributeName;
    for (i = 0; i < observers.length; i++) {
      ob = observers[i];
      for (j = 0; j < ob.__t.length; j++) {
        t = ob.__t[j]; o = t.o;
        if (type === 'childList' && !o.childList || type === 'attributes' && !o.attributes || type === 'characterData' && !o.characterData) continue;
        if (t.n !== target) {
          if (!o.subtree) continue;
          if (!CO.call(t.n, target)) continue;
        }
        if (type === 'attributes' && o.attributeFilter && o.attributeFilter.indexOf(an) < 0) continue;
        rec = { type: type, target: target, addedNodes: extra && extra.added || [], removedNodes: extra && extra.removed || [],
          previousSibling: extra && extra.prev || null, nextSibling: extra && extra.next || null, attributeName: an || null,
          attributeNamespace: null, oldValue: null };
        if (type === 'attributes' && o.attributeOldValue || type === 'characterData' && o.characterDataOldValue) rec.oldValue = extra ? extra.old : null;
        SP(rec, MutationRecord.prototype);
        ob.__q.push(rec);
        if (mq.indexOf(ob) < 0) mq.push(ob);
        break;
      }
    }
    if (mq.length && !mqT) { mqT = true; queueMicrotask(deliver); }
  }
  function deliver() {
    var l = mq, i, q; mq = []; mqT = false;
    for (i = 0; i < l.length; i++) {
      q = l[i].takeRecords();
      if (q.length) try { l[i].__cb.call(l[i], q, l[i]); } catch (e) { report(e); }
    }
  }
  // ---- agganci alle modifiche (attivi solo con osservatori o custom elements) ----
  var hooked = false;
  function kids(n) { var r = [], c; for (c = n.firstChild; c; c = c.nextSibling) r.push(c); return r; }
  function inserted(parent, nodes, prev, next) {
    if (!nodes.length) return;
    record('childList', parent, { added: nodes, prev: prev, next: next });
    if (parent.__sr) slotChange(parent);
    if (connected(parent)) {
      var root = __rootOf(parent);
      for (var i = 0; i < nodes.length; i++) {
        if (nodes[i].nodeType !== 1) continue;
        if (isSR(root) && (nodes[i].tagName === 'STYLE' || nodes[i].tagName === 'LINK' || nodes[i].querySelector('style,link'))) __addSheet(nodes[i], root);
        onConnect(nodes[i]);
      }
    }
  }
  function removed(parent, n, wasConn, prev, next) {
    record('childList', parent, { removed: [n], prev: prev, next: next });
    if (parent.__sr) slotChange(parent);
    if (wasConn && n.nodeType === 1) onDisconnect(n);
  }
  function hooks() {
    if (hooked) return;
    hooked = true;
    __mutOn(true);
    var ac = EP.appendChild, ib = EP.insertBefore, rc = EP.removeChild, rm = EP.remove, sa = EP.setAttribute, ra = EP.removeAttribute;
    function detach(n) {      // un nodo spostato lascia il vecchio genitore
      var p = n.parentNode;
      if (p && n.nodeType !== 11) { var pv = n.previousSibling, nx = n.nextSibling, c = connected(p); rc.call(p, n); removed(p, n, c, pv, nx); }
    }
    EP.appendChild = function (n) {
      if (n === null || typeof n !== 'object') return ac.call(this, n);
      var list = n.nodeType === 11 ? kids(n) : [n], prev = this.lastChild;
      if (n.nodeType === 11 && list.length) record('childList', n, { removed: list });
      if (n.nodeType !== 11) detach(n);
      var r = ac.call(this, n);
      inserted(this, list, prev, null);
      return r;
    };
    EP.insertBefore = function (n, ref) {
      if (ref === undefined) ref = null;
      if (n === null || typeof n !== 'object') return ib.call(this, n, ref);
      if (n === ref) return n;
      var list = n.nodeType === 11 ? kids(n) : [n];
      if (n.nodeType === 11 && list.length) record('childList', n, { removed: list });
      if (n.nodeType !== 11) detach(n);
      var prev = ref ? ref.previousSibling : this.lastChild;
      var r = ib.call(this, n, ref);
      inserted(this, list, prev, ref);
      return r;
    };
    EP.removeChild = function (n) {
      var c = connected(this), pv = n && n.previousSibling, nx = n && n.nextSibling, r = rc.call(this, n);
      removed(this, n, c, pv, nx);
      return r;
    };
    setM('remove', function () { var p = this.parentNode; if (p) p.removeChild(this); });
    // ultimo valore visto degli attributi dei custom element: le proprieta' scritte dall'assembly (title, id...)
    // non dicono il valore vecchio, e con null Polymer riscriveva la proprieta' all'infinito (old !== new)
    var lastA = new WeakMap();
    function attrChanged(el, name, old, val) {
      if (el.__ce) { var m = lastA.get(el); if (!m) lastA.set(el, m = {}); m[name] = val; }
      record('attributes', el, { attributeName: name, old: old });
      var d = el.__ced;
      if (el.__ce === 2 && d && d.attributeChangedCallback && d.observed.indexOf(name) >= 0) call(el, 'attributeChangedCallback', [name, old, val, null]);
      if (name === 'slot' && el.parentNode && el.parentNode.__sr) slotChange(el.parentNode);
    }
    setM('setAttribute', function (n, v) {
      n = String(n).toLowerCase();
      var old = this.getAttribute(n);
      sa.call(this, n, v);
      attrChanged(this, n, old, this.getAttribute(n));
    });
    setM('removeAttribute', function (n) {
      n = String(n).toLowerCase();
      var old = this.getAttribute(n);
      if (old === null) return;
      ra.call(this, n);
      attrChanged(this, n, old, null);
    });
    // proprieta' scritte dall'assembly (innerHTML, textContent, id, className...)
    var attrKeys = { id: 'id', className: 'class', href: 'href', src: 'src', type: 'type', name: 'name', title: 'title', alt: 'alt',
      placeholder: 'placeholder', checked: 'checked', disabled: 'disabled', value: 'value', style: 'style' };
    __mutSet = function (el, k) {
      if (k === 'innerHTML' || k === 'textContent' || k === 'innerText') {
        if (el.nodeType === 3 || el.nodeType === 8) { record('characterData', el, {}); return; }
        var l = kids(el);
        inserted(el, l, null, null);
        if (!l.length) record('childList', el, {});
      } else if (k === 'data' || k === 'nodeValue') record('characterData', el, {});
      else if (attrKeys[k]) {
        var a = attrKeys[k], m = el.__ce && lastA.get(el);
        attrChanged(el, a, m && a in m ? m[a] : null, el.getAttribute(a));
      }
    };
  }
  G.__mutSet = function () {};
  // gli elementi gia' nella pagina con un nome definito piu' tardi si aggiornano in define()
})();
