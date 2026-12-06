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
