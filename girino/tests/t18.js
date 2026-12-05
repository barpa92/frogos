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
