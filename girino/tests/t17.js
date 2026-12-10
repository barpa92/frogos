// regressioni trovate con il fuzzing e il confronto con node (novembre 2026)
console.log(String.raw`a\n${1}\t`, `\x41B\u{43}\${x}\``, `riga1
riga2`);
function tag(s, ...v) { return JSON.stringify([s, s.raw, v]) }
console.log(tag`x${1}\n${2}`, tag``);
const { a, ...r } = { a: 1, b: 2, c: 3 }; console.log(a, r);
const k = "c"; const { [k]: cc, b, ...r2 } = { a: 1, b: 2, c: 3, d: 4 }; console.log(cc, b, r2);
function f1({ x, y = 5 }, [p, , q] = [1, 2, 3], ...rest) { return [x, y, p, q, rest] }
console.log(f1({ x: 1 }), f1({ x: 2, y: 3 }, [4, 5, 6], 7, 8));
const f2 = ({ u: { v } }, [w, ...z]) => v + w + z.length; console.log(f2({ u: { v: 1 } }, [2, 3, 4]));
class C { m({ x }) { return x } } console.log(new C().m({ x: 9 }), ({ n({ x = 7 }) { return x } }).n({}));
try { throw new Error("m") } catch ({ message, name }) { console.log(name, message) }
try { throw [1, 2] } catch ([e1, e2]) { console.log(e1 + e2) }
let da, db; ({ a: da = 1, db } = { db: 2 }); console.log(da, db);
var o = { valueOf() { return 5 }, toString() { return "x" } };
console.log(o + 1, o * 2, o > 4, `${o}`, String(o), o == 5, new Date(0) - 0, typeof (new Date(5) + 1));
console.log("é" > "0", [] <= "ß", "-0" <= [1, 2], [10] < [9], [1] == 1, [] + {}, 1 + [2]);
console.log(-1e21 | 0, 1e21 | 0, (2 ** 64 + 2 ** 33) >>> 0, -(2 ** 70) | 0, NaN | 0);
console.log((1.005).toFixed(2), (1.45).toFixed(1), (1e20).toFixed(2), (0.1).toFixed(20), (-1.5e-10).toFixed(3), (999.995).toFixed(2));
console.log((1e-7).toPrecision(6), (0).toPrecision(3), (255).toPrecision(2), (123.456).toPrecision(4), Math.PI.toPrecision(20));
console.log((0.1).toExponential(1), (0).toExponential(4), (123456).toExponential(), (5e-324).toExponential(), 0.000001234, 1e-7);
console.log((1e-7).toString(2), (0.1).toString(3), (255.5).toString(16), Math.PI.toString(36), (2 ** 60 + 1).toString(7));
console.log(Math.imul(0xffffffff, 5), Math.clz32(1), Math.fround(5.05), Math.round(-0.5), Math.round(2.5), Object.is(NaN, NaN), Object.is(0, -0));
console.log(3 ** Infinity, 0.5 ** Infinity, 2 ** -Infinity, Math.pow("2", "10"), Math.atan2(1, 1));
console.log("ab".padStart(5, []), "ab".padEnd(4, 0), "ab".padStart(-3), "ßtraße".toUpperCase());
for (const t of ['Object.keys(undefined)', 'Object.defineProperty(1, "x", {})', 'Object.create(5)', 'Object.setPrototypeOf(null, {})',
  'new Array(-1)', 'new Array(3.5)', '[].length = -1', 'let {q};', '(1).toFixed(101)'])
  try { new Function(t)(); console.log("nessun errore:", t) } catch (e) { console.log(t, "->", e.name) }
const big = {}; for (let i = 0; i < 70000; i++) big["k" + i] = i; console.log(Object.keys(big).length, big.k69999);
console.log(Reflect.ownKeys({ a: 1, b: 2 }), Reflect.has({ c: 1 }, "c"));
// for-in con un'espressione con la virgola a destra (github.com)
for (var fk in 0, { x: 1, y: 2 }) console.log("for-in virgola", fk);
(async function () { const o = { s: { a: 1 } }; for (let t in await 0, o.s) console.log("for-in await", t); })();
// <<= >>= >>>= **= (jQuery, librerie minificate)
(function () {
var a=-17,b=5,c=3,d=2;a>>>=1;b<<=2;c>>=1;d**=10;console.log(a,b,c,d);
var e=8;for(;e>0;)e>>=1;console.log(e);
var o={x:-1,y:[1]};o.x>>>=28;o.y[0]<<=31;o["x"]**=2;console.log(o.x,o.y[0]);
let s="ab";s+="c";var t=1;t>>=0;console.log(s,t, 1>>>0, 8>>1, 2**3);
var r=1,q;q=(r<<=3);console.log(q,r);
})();
// Object.getOwnPropertyDescriptor(s) (12 errori su siti veri)
(function () {
  const o = { a: 1, get b() { return 2; }, set c(v) {} };
  const d = Object.getOwnPropertyDescriptor(o, "a"), g = Object.getOwnPropertyDescriptor(o, "b");
  console.log(d.value, d.writable, typeof g.get, g.set, typeof Object.getOwnPropertyDescriptor(o, "c").set);
  console.log(Object.getOwnPropertyDescriptor(o, "zz"), Object.getOwnPropertyDescriptor([7, 8], 1).value,
    Object.getOwnPropertyDescriptor("abc", "length").value, Object.keys(Object.getOwnPropertyDescriptors(o)).join(),
    Reflect.getOwnPropertyDescriptor(o, "a").value, Object.getOwnPropertyDescriptor(Object.create(o), "a"));
})();
// btoa/atob, URL, URLSearchParams, structuredClone, crypto (mancavano: btoa/URL/crypto is not defined)
(function () {
  console.log(btoa(""), btoa("f"), btoa("fo"), btoa("foo"), btoa("Ciao, rana!"), atob("Q2lhbywgcmFuYSE="), atob(" Zm9v\n"), atob("Zg"));
  try { btoa("€"); } catch (e) { console.log("btoa €:", e.name); }
  try { atob("a"); } catch (e) { console.log("atob a:", e.name); }
  const u = new URL("HTTPS://User:Pw@Example.COM:443/a/./b/../c?x=1&y=a+b#frag");
  console.log(u.href, u.protocol, u.host, u.hostname, u.port, u.pathname, u.search, u.hash, u.origin, u.username, u.password);
  console.log(u.searchParams.get("y"), u.searchParams.has("x"), [...u.searchParams.keys()].join());
  u.searchParams.append("z", "è & ok"); u.searchParams.delete("x"); console.log(u.search, u.href);
  console.log(new URL("../d/e?q#h", "http://h.it:8080/a/b/c").href, new URL("//cdn.x/y", "https://a.b/c").href,
    new URL("?k=v", "https://a.b/p/q").href, new URL("#n", "https://a.b/p?s").href, new URL("/abs", "https://a.b/p/q").href);
  console.log(new URL("mailto:rana@stagno.it").pathname, new URL("http://x.y:80/").href, String(new URL("https://x.y")), JSON.stringify({ u: new URL("https://x.y/z") }));
  try { new URL("senza-schema"); } catch (e) { console.log(e.name); }
  console.log(URL.canParse("a", "https://b.c"), URL.canParse("::"));
  const p = new URLSearchParams("?a=1&b=2&a=3&c=%20x+y");
  console.log(p.getAll("a").join(), p.get("c"), p.toString(), p.size);
  p.set("a", "9"); p.sort(); console.log(p.toString(), new URLSearchParams({ q: "rana verde", n: 2 }).toString(), new URLSearchParams([["x", "1"]]).toString());
  const s = { a: [1, { b: 2 }], d: new Date(0), m: new Map([[1, "u"]]), st: new Set([3]) }; s.self = s;
  const c = structuredClone(s);
  console.log(c !== s, c.a[1].b, c.a !== s.a, c.d.getTime(), c.m.get(1), c.st.has(3), c.self === c);
  const id = crypto.randomUUID();
  console.log(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(id));
})();
// modelli annidati dentro ${ } (styled-components)
(function () {
const t = { css: (s, ...v) => s.raw.join("|") + "#" + v.length };
const th = { c: "rosso" };
const a = `esterno ${ `interno ${ th.c } fine` } e ${ "}" + '`' } e ${ { x: 1 }.x } ${ /* } */ 2 } ${ [1,2].map(x => `<${x}>`).join("") }`;
console.log(a);
console.log(t.css`
  color: ${({ theme: e }) => e.c};
  margin: ${p => p.big ? `${4}px` : "0"};
`);
const n = `riga1
riga2 ${ `
annidata` }`;
console.log(n.split("\n").length);
})();
// F.prototype non oggetto (mozilla.org: crash); scrittura su undefined/null: TypeError
(function () {
function F(){}; F.prototype = undefined; console.log(F.prototype); try { F.prototype.x = 1 } catch (e) { console.log(e.message) }; var o = new F(); console.log(Object.getPrototypeOf(o) === Object.prototype, o instanceof Object); F.prototype = 5; console.log(F.prototype); try { console.log({} instanceof F) } catch (e) { console.log(e.name) }
var u; try { u.x = 1 } catch (e) { console.log(e.message) }
try { null["k"] = 1 } catch (e) { console.log(e.message) }
var n = 5; n.x = 1; "s".y = 2; console.log("ok")
})();
// defineProperty senza value non cancella il valore (Babel _inherits: mozilla.org)
(function () {
  function F() {} F.prototype = { m: 1 };
  Object.defineProperty(F, "prototype", { writable: false });
  const o = { a: 1 }; Object.defineProperty(o, "a", { enumerable: true }); Object.defineProperty(o, "b", {});
  console.log(F.prototype.m, o.a, "b" in o, o.b);
})();
// prototype, constructor e metodi di classe non enumerabili (Object.assign tra classi)
(function () {
function F() {} F.s = 1; F.prototype.m = function () {};
class C { static t = 2; meth() {} get g() { return 1; } }
function G() {} Object.assign(G, F);
console.log(Object.keys(F).join(), Object.keys(F.prototype).join(), Object.keys(C).join(), Object.keys(C.prototype).join(), G.prototype === F.prototype);
console.log(Object.getOwnPropertyNames(C.prototype).sort().join(), Object.getOwnPropertyNames(F.prototype).sort().join(), JSON.stringify(new C()), Object.entries(F).join());
var o = { constructor: 5, prototype: 6 }; console.log(Object.keys(o).join());
})();
// regex dopo } (fine di un blocco o di una funzione)
(function () {
function oL(e) { return 1 }/[1-9]/.test("5") && console.log("regex dopo }");
{ let y = 2 } /re/.test("re") && console.log("regex dopo blocco");
var t = `${1}/${2}`; var q = (function () { return 8 })() / 2; console.log(t, q);
if (true) { } /x/g.exec("x") && console.log("dopo if");
})();
// escape unicode negli identificatori (Angular: \u0275prov)
(function () {
var o = { \u0061b: 1, \uFB01: 2, \u{62}c: 3 }; console.log(o.ab, o["\uFB01"], o.\u0061b, o.bc);
var \u0275prov = 5; console.log(\u0275prov);
})();
// regex, divisioni e commenti dentro ${ } (github)
(function () {
var v = { pathname: "/a/b" }, k = 6, w = 3;
console.log(`p=${v.pathname.replace(/^\//,"")} d=${k / 2 / 1} r=${"x".replace(/[/]/g, "")} c=${/* } */ 1} s=${"//"}`);
})();
// Date completo (UTC) e Intl/toLocale* (prima: new Date(stringa) = NaN, Date.UTC e Intl assenti)
(function () {
const D = [new Date(Date.UTC(2026, 10, 13, 15, 4, 5, 7)), new Date("2026-11-13T12:00:00Z"), new Date("2026-11-13T12:00:00+02:00"),
  new Date("2026-11-13"), new Date(2026, 0, 31), new Date(-1), new Date("Fri, 13 Nov 2026 15:04:05 GMT"), new Date("Nov 13, 2026 10:00:00 GMT"),
  new Date(0), new Date(1960, 1, 29, 23, 59), new Date("2026-02-30"), new Date("rana"), new Date(99, 0), new Date(8.64e15 + 1)];
for (const d of D) console.log(d.getTime(), isNaN(d) ? "-" : d.toISOString(), d.toUTCString(), d.getDay(), d.getHours(), d.getMinutes(), JSON.stringify(d));
const x = new Date(Date.UTC(2026, 0, 31)); x.setMonth(1); console.log(x.toISOString());
x.setDate(0); console.log(x.toISOString()); x.setHours(25, 61, 61, 1001); console.log(x.toISOString());
x.setFullYear(2000, 1, 29); console.log(x.toISOString(), x.getYear()); x.setTime(5); console.log(x.getTime(), x.getMilliseconds());
console.log(Date.UTC(2026), Date.UTC(2026, 13), Date.parse("2026-11-13T12:00:00.123Z"), Date.parse("2026/11/13"), Date.parse("13 Nov 2026 10:00 +0100"));
console.log(new Date(Date.UTC(2026, 10, 13)) - new Date(Date.UTC(2026, 10, 12)), new Date(5) < new Date(6), +new Date(42), new Date(new Date(7)).getTime());
const y = new Date(0); y.setFullYear(50); console.log(y.toISOString(), new Date("0050-06-01T00:00:00Z").getUTCFullYear(), new Date(Date.UTC(50, 0)).getUTCFullYear(), new Date(50, 0).getFullYear());
const d = new Date(Date.UTC(2026, 10, 13, 15, 4, 5));
const L = ["en-US", "it-IT", "de-DE", "en-GB", "fr-FR", "es-ES"];
for (const l of L) console.log(l, "|", d.toLocaleDateString(l), "|", d.toLocaleTimeString(l), "|", d.toLocaleString(l), "|",
  d.toLocaleDateString(l, { year: "numeric", month: "long", day: "numeric" }), "|", d.toLocaleDateString(l, { weekday: "long", year: "numeric", month: "long", day: "numeric" }), "|",
  d.toLocaleDateString(l, { month: "short", day: "numeric" }), "|", d.toLocaleTimeString(l, { hour: "2-digit", minute: "2-digit" }), "|",
  (1234567.891).toLocaleString(l), "|", (1234.5).toLocaleString(l), "|", new Intl.NumberFormat(l, { style: "currency", currency: "EUR" }).format(1234.5), "|",
  new Intl.NumberFormat(l, { style: "percent" }).format(0.256), "|", (0.5).toLocaleString(l, { minimumFractionDigits: 2 }));
console.log(new Intl.PluralRules("en-US").select(1), new Intl.PluralRules("it").select(2), new Intl.RelativeTimeFormat("en", { numeric: "auto" }).format(-1, "day"), new Intl.RelativeTimeFormat("it").format(3, "hour"), new Intl.DateTimeFormat().resolvedOptions().timeZone);
})();
(function () {
// non strict: this delle chiamate semplici = oggetto globale (Modernizr, librerie UMD); strict: undefined
var G = (function () { return this; })();
function sloppy() { return this === G; }
function strict() { "use strict"; return this; }
class K { m() { return this; } static s() { return (function () { return this; })(); } }
var lib = (function (root) { return typeof root; })(this === undefined ? G : this);
console.log(typeof G, sloppy(), strict(), K.s(), (0, new K().m)(), sloppy.call(null), lib);
var S = (function () { "use strict"; return function () { return this; }; })();
console.log(S(), [1].map(function () { return typeof this; })[0]);
})();
// lastIndexOf con fromIndex (prima ignorato) e in tempo lineare
(function () {
  const s = "abcabcabc", big = "x".repeat(300000) + "\n" + "y".repeat(300000);
  console.log(s.lastIndexOf("abc"), s.lastIndexOf("abc", 5), s.lastIndexOf("abc", 2), s.lastIndexOf("abc", -3), s.lastIndexOf("c", NaN),
    s.lastIndexOf("", 4), s.lastIndexOf("", 99), s.lastIndexOf("z"), "".lastIndexOf(""), s.lastIndexOf("abc", 6), "àèì".lastIndexOf("è"));
  let n = 0; for (let k = 0; k < 50; k++) n += big.lastIndexOf("\n", 400000) + big.lastIndexOf("z");
  console.log(n);
})();
console.log("ab".repeat(0), "ab".repeat(1), "ab".repeat(5), "ab".repeat(2.7), "x".repeat(NaN), "".repeat(9), "5".padStart(3, "0"), "abc".padEnd(8, "xy"), "a".padStart(6, "123"), "x".repeat(1000000).length); try { "a".repeat(-1) } catch (e) { console.log(e.name) } try { "a".repeat(Infinity) } catch (e) { console.log(e.name) }
// oggetti involucro new Number/String/Boolean (prima: ricorsione infinita)
(function () {
const n = new Number(3), s = new String("ab"), b = new Boolean(false);
console.log(typeof n, n + 1, Number(n), n.valueOf(), n.toString(2), n.toFixed(1), n instanceof Number, Number("12"), Number(), Number.isInteger(5), Number.MAX_SAFE_INTEGER);
console.log(typeof s, s + "c", String(s), s.length, s.toUpperCase(), s.valueOf(), s instanceof String, String(12), String(), String(null));
console.log(typeof b, b ? "vero" : "falso", b.valueOf(), String(b), Boolean(0), Boolean("x"), JSON.stringify([n, s, b]), Object.keys(n).length);
console.log((5).toString(), "x".toString(), true.toString(), (255).toString(16), 3 === Number(3), [1, 2].map(Number), ["a", 1].map(String));
})();
// riferimenti ciclici (join, JSON) e JSON.stringify con replacer
(function () {
var a = [1]; a.push(a); console.log(String(a).length, a.join("-"), JSON.stringify([1,[2]])); var o = {}; o.o = o; try { JSON.stringify(o) } catch (e) { console.log(e.name) } console.log("fine")
console.log(JSON.stringify({ a: 1, b: [1, 2], c: { d: 3 } }, ["a", "c"]), JSON.stringify({ a: 1, b: "x" }, (k, v) => typeof v === "number" ? v * 10 : v),
  JSON.stringify([new Number(3), new String("s"), new Boolean(false)]), JSON.stringify({ a: [1] }, null, 20).length, JSON.stringify({ a: 1 }, null, "--"),
  JSON.stringify(undefined), JSON.stringify(function () {}), JSON.stringify({ u: undefined, f() {}, n: null }), JSON.stringify({ d: new Date(0) }));
var sh = { x: 1 }; console.log(JSON.stringify([sh, sh, { y: sh }]));
})();
(function () {
// metodi di Array su oggetti "simili ad array" (jQuery: push.apply(this, elementi))
var o = { length: 0 };
Array.prototype.push.call(o, "a", "b"); Array.prototype.push.apply(o, ["c"]);
console.log(o.length, o[0], o[2], JSON.stringify(o));
var p = { 0: "x", 1: "y", length: 2 };
console.log(Array.prototype.slice.call(p).join(), Array.prototype.indexOf.call(p, "y"), Array.prototype.map.call(p, function (v) { return v + v; }).join(),
  Array.prototype.join.call(p, "-"), Array.prototype.pop.call(p), p.length, Array.prototype.filter.call(p, function () { return true; }).length,
  Array.from(p).length, [].concat.call([1], [2]).length, Array.prototype.every.call(p, function (v) { return typeof v === "string"; }));
var q = { 0: 3, 1: 1, 2: 2, length: 3 }; Array.prototype.sort.call(q); console.log(q[0], q[1], q[2]);
var r = { length: 2, 0: "a", 1: "b" }; Array.prototype.splice.call(r, 0, 1); console.log(r.length, r[0]);
var s = { length: 1, 0: "u" }; Array.prototype.unshift.call(s, "t"); console.log(s.length, s[0], s[1], Array.prototype.reverse.call({ 0: 1, 1: 2, length: 2 })[0]);
var o = { b: 1, 10: 2, 2: 3, a: 4, "01": 5 }; console.log(Object.keys(o).join(), JSON.stringify(o), Object.entries({ z: 1, 1: 2 }).join("|"))
})();
// array tipizzati: conversioni, viste, metodi, DataView, TextEncoder/Decoder
(function () {
  const u8 = new Uint8Array(4); u8[0] = 300; u8[1] = -1; u8[2] = 3.7; u8[3] = "7";
  const i8 = new Int8Array([127, 128, -129, 255]), c = new Uint8ClampedArray([300, -5, 1.5, 2.5, NaN]);
  const i16 = new Int16Array([40000, -40000]), u32 = new Uint32Array([-1, 2 ** 32 + 5, 1e20]), f32 = new Float32Array([0.1, 1e40, NaN]);
  console.log([...u8].join(), [...i8].join(), [...c].join(), [...i16].join(), [...u32].join(), [...f32].join());
  console.log(u8.length, u8.byteLength, u8.BYTES_PER_ELEMENT, Float64Array.BYTES_PER_ELEMENT, u8[9], u8["2"], Object.keys(new Int8Array(3)).join());
  const buf = new ArrayBuffer(8), v8 = new Uint8Array(buf), v16 = new Uint16Array(buf, 2, 2), v32 = new Uint32Array(buf);
  v8.set([1, 2, 3, 4, 5, 6, 7, 8]);
  console.log(buf.byteLength, v16[0], v16[1], v16.byteOffset, v32[0], v32[1], v16.buffer === buf, ArrayBuffer.isView(v16), ArrayBuffer.isView(buf));
  const sub = v8.subarray(2, 5); sub[0] = 99; console.log(v8[2], sub.length, sub.byteOffset, v8.slice(1, 3).join(), buf.slice(6).byteLength);
  const a = new Float64Array([3, 1, 2, -0, 10]);
  console.log(a.map(x => x * 2).join(), a.filter(x => x > 1).join(), [...a.sort()].join(), a.indexOf(2), a.includes(10), a.reduce((s, x) => s + x, 0), a instanceof Float64Array, Array.isArray(a));
  const f = new Uint8Array([1, 2, 3, 4, 5]); f.copyWithin(0, 3); console.log(f.join(), f.fill(9, 3).join(), Uint8Array.from([1, 2], x => x * 3).join(), Int16Array.of(7, 8).join());
  const dv = new DataView(new ArrayBuffer(16));
  dv.setUint16(0, 0x1234); dv.setUint16(2, 0x1234, true); dv.setInt32(4, -2); dv.setFloat32(8, 1.5); dv.setFloat64(8, Math.PI, true);
  console.log(dv.getUint8(0), dv.getUint8(1), dv.getUint8(2), dv.getUint16(0), dv.getUint16(0, true), dv.getInt32(4), dv.getUint32(4), dv.getFloat64(8, true), dv.byteLength);
  try { dv.getUint32(14); } catch (e) { console.log(e.name); }
  const e = new TextEncoder().encode("rana è 🐸"), d = new TextDecoder().decode(e);
  console.log(e.length, [...e.slice(5, 7)].join(), d, new TextDecoder().decode(new Uint8Array([0xE2, 0x82, 0xAC]).buffer));
  console.log(JSON.stringify(Array.from(new Int8Array([1, -1]))), String(new Uint8Array([1, 2])), Object.prototype.toString.call(u8).length > 0);
})();
// async con parametro predefinito a freccia, for await, new.target, Function.name
(async function (a, d = () => 1) { var x = await 2; console.log('async def', x, d()); })(1);
(async function () {
  for await (const u of [Promise.resolve(5), 6]) console.log('fa', u);
  var it = { [Symbol.asyncIterator]() { var i = 0; return { next() { return Promise.resolve({ done: i >= 2, value: i++ }); } }; } };
  for await (const v of it) { if (v > 5) break; console.log('fa2', v); }
})();
function NT() { console.log('nt', new.target === NT); } new NT(); NT();
class NA { constructor() { console.log('nt class', new.target.name); } } class NB extends NA {} new NA(); new NB();
class NE extends Error { constructor(m) { super(m); Object.setPrototypeOf(this, new.target.prototype); } }
console.log('nt err', new NE('x') instanceof NE, NA.name, (function nome() {}).name, Object.keys(NA).length);
(function () { // catene ?. interrotte per intero
  var o = { parent: null, a: { b: { c: function () { return 7; } } }, f: null };
  console.log(o.parent?.children.add(1), o.a?.b.c(), o.f?.(), o.f?.().x.y, o.a?.["b"].c(), o.x?.y.z[1]);
  console.log(typeof o.parent?.x.y, o.a?.b?.c?.(), (o.parent?.x) === undefined, o.a.b?.d?.e);
  var n = null; console.log(n?.a.b.c, n?.[0].x, o.a?.b.c.call(null));
})();
(function () { // BigInt (128 bit)
  var a = BigInt(4294967295), b = 123n, c = 0xffn;
  console.log(typeof a, String(a), b + 1n, c, b * b, -b, ~b, 10n / 3n, -10n / 3n, 10n % 3n, -10n % 3n, 2n ** 64n, 2n ** 100n);
  console.log(BigInt.asUintN(64, -1n), BigInt.asIntN(64, 2n ** 63n), BigInt.asIntN(32, 4294967295n), BigInt.asUintN(32, -1n));
  console.log((BigInt.asUintN(32, BigInt(7)) << BigInt(32)) + BigInt.asUintN(32, BigInt(-1)), 1n << 70n, -1n >> 3n, 255n & 15n, 5n | 2n, 6n ^ 3n);
  console.log(Number(a & BigInt(4294967295)) >>> 0, Number(2n ** 53n), Number(-5n), parseInt("42"), BigInt("  -77 "), BigInt("0x10"), BigInt(true));
  console.log(1n === 1n, 1n == 1, 2n > 1, 1n < 2n, 0n ? 'v' : 'f', [3n, 1n].indexOf(1n), (2n ** 64n).toString(16), (-255n).toString(2), `${b}`, b + "x");
  try { 1n + 1 } catch (e) { console.log(e.constructor.name, e.message.slice(0, 15)) }
  try { BigInt(1.5) } catch (e) { console.log(e.constructor.name) }
  console.log(BigInt(Number.MAX_SAFE_INTEGER), BigInt(-Number.MAX_SAFE_INTEGER), BigInt(1e20), JSON.stringify({ n: Number(3n) }), b.toLocaleString === undefined);
})();
(function () { // eval globale
  console.log(eval("1"), eval("1+2; 'x' + 3"), (0, eval)(function (a) { return a * 2; })(4), eval(5), typeof eval);
  var e1 = eval("var ev1 = 7; function ev2() { return ev1 * 2 } ev2()"); console.log(e1, ev1, ev2());
  try { eval("1 +"); } catch (e) { console.log("err", e instanceof SyntaxError); }
  try { eval("throw new RangeError('r')"); } catch (e) { console.log("err2", e.name, e.message); }
  var f = function (K) { return eval(K); }; console.log(f("[1,2].map(function (x) { return x + 1 }).join()"));
  console.log(eval("({a: 1}).a"), eval(""), eval("if (true) { 3 }"));
})();
(function () { // yield* con valore di ritorno e next(v)
  function* inner() { var a = yield 1; console.log('inner riceve', a); var b = yield 2; console.log('inner riceve', b); return 'fine-' + a + b; }
  function* outer() { var r = yield* inner(); console.log('yield* vale', r); yield* [7, 8]; return r; }
  var g = outer(); console.log(JSON.stringify(g.next('x'))); console.log(JSON.stringify(g.next('A'))); console.log(JSON.stringify(g.next('B'))); console.log(JSON.stringify(g.next())); console.log(JSON.stringify(g.next()));
})();
// var con destrutturazione: le variabili sono locali alla funzione (anche in chiamate rientranti)
(function(){
  function f(n){var {x:d,y:[e,...r]}={x:n,y:[n*2,1,2]}; if(n<2) f(n+1); return d+","+e+","+r.length;}
  function g(n){for(var [a,b] of [[n,n+1]]){} if(n<1) g(n+1); return a+b;}
  console.log("vardestr", f(0), g(0), typeof d, typeof a);
})();
// i metodi di classe sono non enumerabili solo nella classe: copiati in un oggetto si elencano
(function(){
  class A{ m(){} n(){} get g(){return 1} static s(){} mk(){ return {x:this.m, y:this.n, z:1}; } }
  var o=new A().mk(), o2={}; o2.k=A.prototype.m;
  console.log("metodi", Object.keys(o).join(","), Object.keys(o2).join(","), Object.keys(A).length, Object.keys(A.prototype).length, Object.entries({p:A.s}).length);
})();
// chiavi Symbol: Object.assign le copia, getOwnPropertySymbols e Reflect.ownKeys le elencano
(function(){
  var s=Symbol("nu"), o={[s]:1, type:"t"}, q=Object.assign({}, o);
  console.log("simboli", q[s], Object.getOwnPropertySymbols(o).length, Object.getOwnPropertySymbols(o)[0]===s, Reflect.ownKeys(o).length, Object.keys(o).join());
})();
// Error senza messaggio: message vuoto ereditato, String(e) = "Error" (React lo usa per le pile dei componenti)
(function(){
  var e = Error(), t = new TypeError();
  console.log("errore vuoto", String(e), JSON.stringify(e.message), String(t), Object.prototype.hasOwnProperty.call(e, "message"), Error.prototype.message === "");
})();
// defineProperty con get: undefined toglie il getter (decoratore @computed di Polymer su YouTube: isSearchPage)
(function(){
  var o = {}; Object.defineProperty(o, "a", { configurable: true, enumerable: true, get: function () { return 1; } });
  var d = Object.getOwnPropertyDescriptor(o, "a"); d.get = undefined; Object.defineProperty(o, "a", d);
  var p = {}; Object.defineProperty(p, "b", { configurable: true, get: function () { return 2; }, set: function () {} });
  Object.defineProperty(p, "b", { get: undefined });
  console.log("get tolto", o.a, typeof Object.getOwnPropertyDescriptor(o, "a").get, p.b, typeof Object.getOwnPropertyDescriptor(p, "b").set);
})();
// new su una funzione legata costruisce la funzione vera (iniettore di YouTube)
(function(){
  function A(x, y) { this.x = x; this.y = y; }
  A.prototype.s = function () { return this.x + this.y; };
  var B = Function.prototype.bind.apply(A, [null, 1]), o = new B(2);
  var q = new (A.bind({ z: 1 }, 5))(6);
  class K { constructor(a) { this.a = a; } }
  function R() { return { r: 1 }; }
  console.log("new legata", o.x, o.y, o.s(), o instanceof A, o instanceof B, q.z, new (K.bind(null, 7))().a, new (R.bind(null))().r, typeof globalThis.y);
})();
// valori del GC citati dall'albero sintattico (template, BigInt), che sta in un'arena non letta dal GC
(function () {
  function tplf(x) { return `a${x}bA` + String.raw`c\n${x}` + 12345678901234567890n; }
  var junk = [];
  for (var gi = 0; gi < 400000; gi++) { junk.push({ a: gi, b: 'x' + gi }); if (junk.length > 50000) junk = []; }
  console.log("albero e GC", tplf(1), tplf('z'), typeof 9n, 0x1fn + 1n);
})();
// Error.prototype.toString su oggetti che ereditano da Error; length di una funzione ridefinita con un getter
(function () {
  function D(m, n) { this.message = m; this.name = n; }
  D.prototype = Object.create(Error.prototype); D.prototype.constructor = D;
  var e = new D("ciao", "Sec"), g = function (a, b) {};
  Object.defineProperty(g, "length", { get: function () { return 7; } });
  console.log("errori derivati", String(e), e + "", Error.prototype.toString.call({ name: "A", message: "b" }), String(new D("", undefined)), String(new D("x", "")), g.length, (function (a, b) {}).length);
  try { Error.prototype.toString.call(1); } catch (x) { console.log(x instanceof TypeError); }
})();
// accessori dell'oggetto globale letti e scritti senza "window."
(function () {
  var v = 5;
  Object.defineProperty(globalThis, "accGlob", { configurable: true, get: function () { return v + (this === globalThis ? 1 : 100); }, set: function (x) { v = x * 2; } });
  var a = accGlob; accGlob = 10; console.log("accessore globale", a, accGlob, typeof accGlob, globalThis.accGlob);
})();
// proprieta' del numero 0 (tutti i bit a zero: non e' un puntatore)
(function () {
  var z = 0, k = "", i = 3; z[k] = 1; z.a = 2; z[i] = 4; z["b" + i] = 5; z[{}] = 6; z[k] += 1; z.c++; delete z[k];
  console.log("zero", z[k], z.a, z[i], z["b3"], z[null], typeof z["toFixed"], z["toFixed"](2), Object.keys(z).length, (0)["constructor"] === Number);
  try { console.log("in", "a" in z); } catch (e) { console.log(e.name); }
})();
// scorciatoie native dei metodi delle stringhe: casi comuni e casi ai margini
(function () {
  var a = ['', 'a', 'Abc def', 'perché sì', 'aaaaab'], n = [undefined, 0, 1, 2.7, -1, -2, 99, NaN, Infinity, -Infinity, '1', null, true], r = [];
  a.forEach(function (s) {
    n.forEach(function (i) {
      r.push(s.charAt(i), s.charCodeAt(i), s.slice(i), s.substring(i), s.indexOf('a', i), s.includes('b', i), s.startsWith('b', i), s.endsWith('c', i));
      n.forEach(function (j) { r.push(s.slice(i, j), s.substring(i, j)); });
    });
    a.forEach(function (t) { r.push(s.indexOf(t), s.includes(t), s.startsWith(t), s.endsWith(t)); });
    r.push(s.toLowerCase(), s.toString(), s.charAt(), s.charCodeAt(), s.slice(), s.substring(), s.indexOf(), s.includes('undefined'));
  });
  console.log(JSON.stringify(r));
  console.log(String(), String(1.5), String(null), String(undefined), String(true), String([1, 2]), String({}), String(Symbol('x')), typeof new String('a'), new String('ab').length, String(new String('q')));
  console.log(Boolean(), Boolean(''), Boolean('a'), Boolean(0), Boolean(NaN), Boolean([]), typeof new Boolean(false), Number(), Number('12'), Number(' 0x1f '), Number(7), Number(null), typeof new Number(3), Number(new Number(4)));
  console.log(new String('abc').charAt(1), String.prototype.slice.call(12345, 1, 3), String.prototype.indexOf.call([1, 2], 2), ['a', 'B'].map(String.prototype.toLowerCase.call, String.prototype.toLowerCase), [0, 1, '', 'x'].filter(Boolean), [1, 2].map(String));
})();
