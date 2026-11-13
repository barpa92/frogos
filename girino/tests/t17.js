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
