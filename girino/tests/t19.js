// Girino: regressioni trovate sui social e su YouTube (6/12); confrontate con node
// ---- super(): un genitore che restituisce un altro oggetto lo fa diventare this (custom elements) ----
(function () {
var store = { tag: 'x' };
function B() { var o = store; Object.setPrototypeOf(o, new.target.prototype); return o; }
B.prototype = { base: 1 };
class C extends B { constructor() { super(); this.k = 5; } get v() { return 'g'; } m() { return 'm' + this.k; } }
var c = new C(); console.log(c === store, c.k, c.v, c.m(), c instanceof C, c instanceof B, c.base);
class D extends C { constructor() { super(); this.d = 1; } } var d = new D(); console.log(d === store, d.d, d instanceof D);
class F { constructor() { this.a = 1; } } class G extends F { x = 2; constructor() { super(); this.y = this.x + this.a; } }
console.log(JSON.stringify(new G()));
function H() { this.h = 1; return 7; } console.log(JSON.stringify(new H()));
})();
// ---- sottoclassi dei costruttori nativi ----
(function () {
class A2 extends Array { sum() { return this.reduce((a, b) => a + b, 0); } }
var a = new A2(); a.push(1, 2, 3); console.log(Array.isArray(a), a.length, a.sum(), a instanceof A2, a instanceof Array);
class E2 extends Error { constructor(m) { super(m); this.name = 'E2'; } f() { return 'f'; } }
var e = new E2('x'); console.log(String(e), e.message, e.f(), e instanceof E2, e instanceof Error);
class M2 extends Map { g(k) { return this.get(k) * 2; } } var m = new M2([[1, 5]]); console.log(m.g(1), m.size, m instanceof M2);
class S2 extends Set { constructor(x) { super(x); this.k = 1; } } var s = new S2([1, 2]); console.log(s.size, s.k, s.has(2));
})();
// ---- super nei metodi degli oggetti letterali, __proto__ ----
(function () {
var o = { __proto__: { hi() { return 'p'; } }, hi() { return super.hi() + 'c'; } }; console.log(o.hi());
var base = { greet(x) { return 'ciao ' + x; }, get v() { return 1; } };
var der = { greet(x) { return super.greet(x) + '!'; }, get v() { return super.v + 1; }, arrow() { return [1].map(() => super.greet('a')); } };
Object.setPrototypeOf(der, base); console.log(der.greet('b'), der.v, der.arrow());
class K { m() { return 'K'; } }
class L extends K { m() { var o = { __proto__: { m() { return 'lit'; } }, m() { return super.m(); } }; return super.m() + o.m(); } }
console.log(new L().m());
var q = {}; q.__proto__ = { z: 3 }; console.log(q.z, ({}).__proto__ === Object.prototype, Object.keys(q), JSON.stringify(JSON.parse('{"__proto__":1}')));
console.log(Object.getPrototypeOf({ __proto__: null }), "__proto__" in {}, Object.keys({ __proto__: { a: 1 }, b: 2 }));
})();
// ---- defineProperty con value sostituisce un accessore senza chiamarne il setter (YouTube: ricorsione infinita) ----
(function () {
var o = {}; var n = 0;
Object.defineProperty(o, 'x', { get: function () { return 1; }, set: function (v) { n++; Object.defineProperty(this, 'x', { value: v, writable: true, configurable: true, enumerable: true }); }, configurable: true });
o.x = 5; console.log(o.x, n, JSON.stringify(Object.getOwnPropertyDescriptor(o, 'x')));
var P = { set y(v) { throw new Error('setter!'); } }, q = Object.create(P);
Object.defineProperty(q, 'y', { value: 3, enumerable: true }); console.log(q.y, Object.keys(q));
function F() {} Object.defineProperty(F, 'name', { value: 'G' }); Object.defineProperty(F, 'k', { value: 2 }); console.log(F.k);
var a = []; Object.defineProperty(a, 0, { value: 9, writable: true, enumerable: true, configurable: true }); console.log(a.length, a[0]);
})();
(function () {
var n = 0;
Object.defineProperty(globalThis, 'zz', { configurable: true, get: function () { return 1; }, set: function (v) { n++; Object.defineProperty(globalThis, 'zz', { value: v, writable: true, configurable: true, enumerable: true }); } });
globalThis.zz = 7; console.log(zz, n, globalThis.zz);
})();
// ---- buchi negli array ([1,,3], Array(n)): map/forEach li saltano (d3 di YouTube) ----
(function () {
var a = new Array(3).concat("ab", "cd");
console.log(a.length, 0 in a, 3 in a, a.map(function (x) { return x + '!'; }));
var b = [1, , 3]; console.log(1 in b, b.map(function (x) { return x * 2; }), Object.keys(b));
var n = 0; [, , 5].forEach(function () { n++; }); console.log(n);
console.log([, 1].filter(function () { return true; }).length, [, 2].reduce(function (s, x) { return s + x; }), [, 3].some(function (x) { return x === undefined; }));
console.log(JSON.stringify(Array(2)), Array(3).join('-'), [, 4].indexOf(undefined), [, 4].includes(undefined));
})();
(function () {
var a = [1, , 3];
console.log(a[1], typeof a[1], a.length, String(a), JSON.stringify(a), [...a], Array.from(a));
for (var k in a) console.log('k', k);
for (var v of a) console.log('v', v);
var b = []; b[3] = 'x'; console.log(b, 2 in b, b.length, Object.keys(b));
var c = [1, 2]; c.length = 4; console.log(c, c.indexOf(undefined), c.slice(1));
console.log(Array(3).fill(0), Array.apply(null, Array(2)), Math.max.apply(null, [1, , 3]));
var d = [undefined, , null]; console.log(0 in d, 1 in d, d.hasOwnProperty(1), d.hasOwnProperty(0));
console.log([, 'a'].concat([, 'b']), new Array(2).join('x'), [, 1].pop(), [1, ,].length);
var [p, , q] = [1, 2, 3]; console.log(p, q);
console.log(Object.entries([7, , 8]));
function f() { return arguments.length + ':' + arguments[1]; } console.log(f.apply(null, [1, , 3]), f(...[1, , 3]));
console.log([, , 5].map(function (x) { return x; }), [1, , 2].flat(), [ , 2].find(function (x) { return x === undefined; }));
})();
// ---- Reflect.construct con new.target ----
(function () {
function A() { this.nt = new.target && new.target.name; this.p = Object.getPrototypeOf(this) === B.prototype; }
function B() {}
var r = Reflect.construct(A, [], B); console.log(r.nt, r.p, r instanceof B);
class C { constructor(x) { this.x = x; this.t = new.target.name; } }
class D extends C {}
var s = Reflect.construct(C, [5], D); console.log(s.x, s.t, s instanceof D);
var e = Reflect.construct(Error, ['m'], B); console.log(e instanceof B, e.message);
var dd = Reflect.construct(Date, [0], B); console.log(dd instanceof B);
function E() { return { own: 1 }; } console.log(Reflect.construct(E, [], B).own);
})();
// ---- URL: setter di hash/pathname/protocol, file:/// ----
(function () {
var u = new URL('https://x.org:8080/p/q?z=1#h'); u.hash = 'k'; console.log(u.href); u.search = 'a=2'; console.log(u.href); u.pathname = 'zz'; console.log(u.href);
try { console.log(new URL('/rel?x', 'file:///tmp/a.html').href); } catch (e) { console.log('err', e.message); }
var v = new URL('http://a.b/c'); v.protocol = 'https'; console.log(v.href, JSON.stringify(v), Object.keys(v).length >= 0, String(v));
console.log(new URL('https://a.b/x/y?q#f').pathname, new URL('#z', 'https://a.b/x?q').href);
})();
