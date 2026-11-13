// controllo di flusso, errori, template, JSON
let s = "";
for (let i = 0; i < 5; i++) { if (i === 1) continue; if (i === 4) break; s += i; }
console.log(s);
let n = 0; while (n < 3) n++; do { n += 10; } while (n < 5); console.log(n);
for (const k in { a: 1, b: 2 }) s += k; for (const v of [7, 8]) s += v; console.log(s);
switch (3) { case 1: console.log("uno"); case 3: console.log("tre"); case 4: console.log("quattro"); break; default: console.log("def"); }
switch ("z") { default: console.log("default"); }
try { null.x; } catch (e) { console.log(e instanceof TypeError, e.name, e.message); }
try { undefinedVar; } catch (e) { console.log(e.name + ": " + e.message); }
try { throw new Error("boom"); } catch (e) { console.log(e.message, e instanceof Error, String(e)); } finally { console.log("fin"); }
function f() { try { return "t"; } finally { console.log("cleanup"); } }
console.log(f());
function g() { for (const i of [1, 2, 3]) { try { if (i === 2) return i; } finally { console.log("f" + i); } } }
console.log(g());
try { try { throw 1; } finally { console.log("in"); } } catch (e) { console.log("out", e); }
const name = "mondo", num = 3;
console.log(`ciao ${name}! ${num * 2} ${[1, 2]} ${`nested ${num}`}`);
console.log(JSON.stringify({ a: 1, b: [1, 2, { c: null }], d: "x\ny", e: undefined, f: () => 1 }));
console.log(JSON.stringify([1, "a", true, null]), JSON.stringify("q\"uote"), JSON.stringify({ a: [] , b: {} }));
console.log(JSON.stringify({ a: 1, b: [1, 2] }, null, 2));
console.log(JSON.parse('{"a":[1,2,{"b":"c"}],"d":true,"e":null,"f":1.5e2}'));
try { JSON.parse("{bad"); } catch (e) { console.log(e.name); }
var depth = 0; function rec() { depth++; rec(); } try { rec(); } catch (e) { console.log(e instanceof RangeError, depth > 1000); }
console.log([1, [2, [3, [4, [5]]]]], { a: { b: { c: { d: 1 } } } });
console.log("%s is %d years", "Bob", 42, "extra");
console.log(new Error("x").message, Object.create(null) !== null, [] + [], [] + {}, [1] == 1);
var o2 = { toString() { return "OBJ"; } }; console.log(`${o2}`, o2 + "", String(o2));
console.log(0.1 * 3, 1e300 * 1e10, -1e300 * 1e10, 5 / 0, 2 ** 53, 2 ** 53 + 1, 123456789.123456789, 1.5e-10, 100 / 3);
