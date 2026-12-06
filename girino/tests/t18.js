// t18: motore JS, aggiunte del 4/12 (Proxy, with, Object.prototype.toString...) confrontate con node
(function () { // Proxy
var log = [];
var p = new Proxy({ a: 1 }, { get: (t, k, r) => (log.push("get " + String(k)), k in t ? t[k] : "P" + String(k)), has: (t, k) => k === "z" || k in t, set(t, k, v) { log.push("set " + k); t[k] = v * 2; return true }, deleteProperty(t, k) { log.push("del " + k); return delete t[k] } });
p.x = 2;
console.log(p.foo, p.a, p.x, "z" in p, "q" in p, delete p.a, p.a, typeof p);
console.log(log.join(";"));
var f = new Proxy(function (a) { return a }, { apply: (t, th, a) => t(...a) * 10, construct: (t, a) => ({ c: a[0] }) });
console.log(f(2), new f(3).c, typeof f);
var q = new Proxy({ a: 1, b: 2 }, { ownKeys: () => ["b"], getOwnPropertyDescriptor: (t, k) => ({ value: t[k], enumerable: true, configurable: true }) });
console.log(Object.keys(q).join(), JSON.stringify(q));
for (var k in q) console.log("forin", k);
var arr = new Proxy([1, 2, 3], {});
console.log(Array.isArray(arr), arr.length, arr[1], arr.map(x => x * 2).join(), [...arr].join());
var empty = new Proxy({ x: 5 }, {}); empty.y = 6; console.log(empty.x, empty.y, Object.keys(empty).join(), "x" in empty);
var r = Proxy.revocable({}, {}); r.revoke(); try { r.proxy.x } catch (e) { console.log(e.constructor.name, e.message) }
class A { constructor() { this.v = 1 } get g() { return this.v + 1 } }
var pa = new Proxy(new A(), { get(t, k, r) { return Reflect.get(t, k, r) } });
console.log(pa.g, pa instanceof A, Object.getPrototypeOf(pa) === A.prototype);
var base = new Proxy({}, { get: (t, k) => "da proto " + String(k) });
var child = Object.create(base); child.own = 1; console.log(child.own, child.nope);
// reattivita' alla Vue
function reactive(o) { return new Proxy(o, { get(t, k, r) { var v = Reflect.get(t, k, r); track(k); return typeof v === "object" && v !== null ? reactive(v) : v; }, set(t, k, v, r) { var ok = Reflect.set(t, k, v, r); trigger(k); return ok } }); }
var deps = []; function track(k) { deps.push("t:" + String(k)) } function trigger(k) { deps.push("T:" + String(k)) }
var st = reactive({ n: 1, list: [1, 2] }); st.n++; st.list.push(3); console.log(st.n, st.list.length, deps.join(","));
})();
(function () { // with (codice non strict)
var o = { a: 1, b: 2 }, a = "fuori", c = 3;
with (o) { console.log(a, b, c); a = 10; c = 30; b++; var d = a + b; }
console.log(o.a, o.b, a, c, d);
function f(x) { with (x) { return function () { return a + y } } }
console.log(f({ a: 1, y: 2 })());
var p = new Proxy({}, { has: (t, k) => k === "z", get: (t, k) => "Z" });
with (p) { console.log(z, typeof c); }
var code = "with (_ctx) { const { toUpperCase: up } = String.prototype; return up.call(msg) + n }";
console.log(new Function("_ctx", code)({ msg: "ciao", n: 1 }));
for (var i = 0; i < 3; i++) with ({ i: i * 10 }) console.log(i);
})();
(function () { // Object.prototype.toString
var ts = Object.prototype.toString;
console.log([ts.call([]), ts.call({}), ts.call(null), ts.call(undefined), ts.call(1), ts.call("s"), ts.call(function(){}), ts.call(new Date(0)), ts.call(/x/), ts.call(new Map), ts.call(new Set), ts.call(Promise.resolve()), ts.call(new Error("x")), ts.call(new Uint8Array(1)), ts.call(Math), ts.call(JSON), ts.call(true), ts.call({[Symbol.toStringTag]: "Q"})].join());
console.log(String([1,[2,3]]), String({}), ({}).toString(), [1,2].toString(), String(new Error("e")), String(new TypeError("t")), new Error("q").toString(), `${{a:1}}`);
})();
var o = { m: new Map([[1, 2]]) };
var a = (o.m.get(1)); console.log(a);
var b = /** c */ (o.m.get(1)); console.log(b);
class C { #m = new Map([[1, 3]]); f() { var k = (this.#m.get(1)); return k; } g() { var k = this.#m.get(1); return k; } }
console.log(new C().g()); console.log(new C().f());
// ---- API ES2022-2025 e freeze/enumerable (4/12) ----
(function () {
  class E extends Error { constructor(m) { super(m); this.name = "E"; } }
  var e = new E("q"); console.log(String(e), e instanceof E, Object.prototype.toString.call(e));
  console.log(new Error("m", { cause: 5 }).cause, "cause" in new Error("x"));
  console.log([1, 2, 3, 2].findLastIndex(x => x === 2), [1, 2, 3, 4, 5].copyWithin(0, 3).join());
  console.log(Object.hasOwn({ a: 1 }, "a"), JSON.stringify(Object.groupBy([1, 2, 3], x => x % 2 ? "d" : "p")));
  console.log([...Map.groupBy([1, 2, 3], x => x > 1)].map(x => x[0] + ":" + x[1]).join(";"));
  var w = Promise.withResolvers(); w.promise.then(v => console.log("withResolvers", v)); w.resolve(7);
  Promise.any([Promise.reject(1), Promise.reject(2)]).catch(e => console.log(e.constructor.name, e.errors.join()));
  console.log(Symbol("q").description, String(Symbol("z")), Symbol().description);
  console.log(Number("0b101"), Number("0o17"), Number("0x1f"), Number("0b2"));
  console.log("ab\uD800".isWellFormed(), "ab".isWellFormed());
  var s = new Set([1, 2, 3]), t = new Set([2, 3, 4]);
  console.log([...s.union(t)].join(), [...s.intersection(t)].join(), [...s.difference(t)].join(), [...s.symmetricDifference(t)].join(), s.isSubsetOf(t));
  console.log([1, 2, 3, 4].values().map(x => x * 2).filter(x => x > 2).take(2).toArray().join());
  console.log(new WeakMap([[{}, 1]]) instanceof WeakMap, new WeakRef(s).deref() === s);
  var o = Object.freeze({ a: 1 }); o.a = 2; o.b = 3; delete o.a; console.log(JSON.stringify(o), Object.isFrozen(o), Object.isFrozen({}));
  var a = Object.freeze([1, 2]); try { a.push(3); } catch (x) { console.log(x.constructor.name); } a[0] = 9; console.log(a[0]);
  var p = {}; Object.defineProperty(p, "x", { value: 7 }); Object.defineProperty(p, "y", { value: 8, enumerable: true });
  console.log(Object.keys(p).join(), JSON.stringify(p), p.x, Object.getOwnPropertyDescriptor(p, "x").enumerable, JSON.stringify({ ...p }));
  var sl = Object.seal({ q: 1 }); sl.q = 5; sl.z = 1; delete sl.q; console.log(sl.q, sl.z, Object.isSealed(sl), Object.isExtensible(sl));
})();
// ---- nomi e length delle funzioni, toPrimitive, hasInstance, for-in ereditato, toSorted (4/12) ----
(function () {
  function f(a, b) { return 1 } var g = f.bind(null, 2);
  console.log(g.name, g.length, f.length, ({ m() { } }).m.name, ({ k: function () { } }).k.name, ((a, b = 1, ...c) => 1).length, (function ([a], { b }) { }).length);
  var o = { [Symbol.toPrimitive](h) { return h == "number" ? 42 : "s" } };
  console.log(+o, `${o}`, o + "", o * 2, String(o));
  try { String({ [Symbol.toPrimitive]() { return {} } }) } catch (e) { console.log(e.constructor.name) }
  class E { static [Symbol.hasInstance](x) { return x === 1 } } class F extends E { }
  console.log(1 instanceof E, [] instanceof Object, 2 instanceof E, 1 instanceof F);
  var p = Object.create({ p: 1, a: 3 }); p.a = 2; var r = []; for (var k in p) r.push(k); console.log(r.join());
  class A { m() { } } var x = new A(); x.z = 1; r = []; for (k in x) r.push(k); console.log(r.join(), Object.keys(Array.prototype).length, Object.keys(Math).length);
  var a = [3, 1, 2]; console.log(a.toSorted().join(), a.toReversed().join(), a.with(0, 9).join(), a.toSpliced(0, 1).join(), a.join());
  console.log(typeof Symbol.unscopables, typeof Symbol.split);
})();
// ---- return() dei generatori con finally, chiusura degli iteratori, async function* (4/12) ----
(function () {
  function* g() { try { yield 1 } catch (e) { console.log("no catch") } finally { console.log("fin") } }
  var it = g(); it.next(); console.log(JSON.stringify(it.return(9)), JSON.stringify(it.next()));
  function* h() { try { yield 1 } finally { yield 2; console.log("dopo") } }
  var j = h(); j.next(); console.log(JSON.stringify(j.return(7)), JSON.stringify(j.next()));
  for (var v of (function* () { try { yield 1; yield 2 } finally { console.log("chiuso") } })()) break;
  var o = { i: 0, [Symbol.iterator]() { return this }, next() { return { value: this.i++, done: this.i > 5 } }, return() { console.log("ret"); return { done: true } } };
  function f() { for (var y of o) return y; } console.log(f());
  async function* ag() { try { var x = yield 1; console.log("got", x); yield await Promise.resolve(2); } finally { console.log("fin ag") } }
  (async () => { var i = ag(); console.log(JSON.stringify(await i.next()), JSON.stringify(await i.next("X")), JSON.stringify(await i.return(5)));
    var r = []; for await (var z of ag()) r.push(z); console.log(r.join(), Object.prototype.toString.call(ag())); })();
})();
// ---- eval diretto nell'ambiente di chi chiama (4/12) ----
(function () {
  function f() { var x = 5; return eval("x + 1"); }
  function g() { var y = 1; eval("var z = y + 10; y = 3"); return y + z; }
  var ie = eval; globalThis.gx = "glob"; function h() { var gx = "loc"; return [eval("gx"), ie("gx"), (0, eval)("gx")].join(); }
  function k() { let a = 2; { let b = 3; return eval("a * b"); } }
  function m() { eval("function inner() { return 9 }"); return inner(); }
  console.log(f(), g(), h(), k(), m(), eval("1+1"));
})();
// ---- s += x accumulato sul posto: nessun alias deve vedere la crescita (4/12) ----
(function () {
var s = ""; for (var i = 0; i < 10; i++) s += i; console.log(s);
var a = "x"; var keep = []; for (i = 0; i < 5; i++) { a += i; keep.push(a); } console.log(keep.join("|"));
var b = "q"; var t; for (i = 0; i < 4; i++) { b += "-"; if (i == 1) t = b; } console.log(b, t);
function f() { var h = ""; for (var k = 0; k < 3; k++) { h += "<li>" + k + "</li>"; } return h; } console.log(f());
var c = ""; var fs = []; for (i = 0; i < 3; i++) { c += i; fs.push(() => c); } console.log(fs.map(g => g()).join());
var d = "ab"; d += { valueOf() { return 7 } }; d += null; d += 1.5; d += [1, 2]; console.log(d);
var e = "\uD83D"; e += "\uDE00"; console.log(e.length, e === "😀");
let L = ""; for (let j = 0; j < 3; j++) { L += j; } console.log(L);
var m = "m"; m += (m += "1", "2"); console.log(m);
var big = ""; for (i = 0; i < 300; i++) big += "abcdefghij"; var snap = big; big += "Z"; console.log(snap.length, big.length, snap.slice(-3), big.slice(-3));
})();
// ---- regex: split, flag d/u/v, \p{}, Symbol.replace/split (4/12) ----
(function () {
console.log(JSON.stringify(["a1b2c".split(/(\d)/), "abc".split(/(?:)/), "".split(/x/), "".split(/(?:)/), "a,b,,c".split(/,/, 2), "test".split(/(t)/), "  a  b ".split(/\s+/), "abc".split(/$/), "a\nb".split(/^/m)]));
var m = /(?<x>a)(b)?/d.exec("zab"); console.log(JSON.stringify(m.indices), JSON.stringify(m.indices.groups));
console.log("aaa".replace(/a*?/g, "-"), "abc".replace(/(?:)/g, "."), "x😀y".replace(/./gu, "[$&]"), "x😀y".match(/./g).length);
console.log(/^\p{Lu}\p{Ll}+$/u.test("Ἀθῆναι"), /\P{L}/u.test("abc"), "Città 123".match(/\p{L}+/gu).join("|"), /[\p{Script=Han}]/u.test("中"), /\p{Emoji_Presentation}/u.test("😀"));
console.log(/[[a-z]&&[^aeiou]]/v.test("b"), /[[a-z]&&[^aeiou]]/v.test("a"), /[\w--\d]/v.test("5"));
console.log("aBc".replace(/b/i, "X"), /(\d+)-\1/.test("12-12"), "2024-05-06".replace(/(?<y>\d+)-(?<m>\d+)-(?<d>\d+)/, "$<d>/$<m>/$<y>"), "$10 $20".replace(/(?<=\$)\d+/g, "N"));
console.log("ab".replace({ [Symbol.replace](s, r) { return s + r } }, "!"), "a-b".split({ [Symbol.split](s) { return [s, s] } }).join());
var r = /a/y; r.lastIndex = 1; console.log(r.test("ba"), r.lastIndex, /a.b/s.test("a\nb"));
})();
