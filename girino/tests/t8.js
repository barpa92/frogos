function* count(n) { for (var i = 1; i <= n; i++) { var got = yield i; if (got) console.log("got", got); } return "fine"; }
var g = count(3);
console.log(JSON.stringify(g.next()), JSON.stringify(g.next("ciao")), JSON.stringify(g.next()), JSON.stringify(g.next()), JSON.stringify(g.next()));
function* nat() { var n = 0; while (true) yield n++; }
var out = [];
for (var x of nat()) { if (x > 4) break; out.push(x); }
console.log(out.join());
function* inner() { yield "a"; yield "b"; }
function* outer() { yield 1; yield* inner(); yield* [8, 9]; yield 2; }
console.log([...outer()].join());
function* boom() { try { yield 1; yield 2; } catch (e) { yield "preso " + e; } finally { console.log("finally"); } }
var b = boom(); b.next(); console.log(b.throw("X").value, b.next().done);
function* thrower() { yield 1; throw new Error("dentro"); }
try { for (var v of thrower()) console.log(v); } catch (e) { console.log("fuori", e.message); }
class Tree { constructor() { this.items = [3, 1, 2]; } *[Symbol.iterator]() { for (var i of this.items) yield i * 10; } *gen() { yield "m"; } }
console.log([...new Tree()].join(), [...new Tree().gen()].join());
var o = { *g() { yield 7; } };
console.log(o.g().next().value);
var [p, q] = count(10); console.log(p, q);
function* fibs() { var a = 0, b = 1; for (;;) { yield a; var t = a + b; a = b; b = t; } }
var f = fibs(), r = []; for (var i = 0; i < 10; i++) r.push(f.next().value); console.log(r.join());
var gens = []; for (var i = 0; i < 300; i++) { var gg = count(2); gg.next(); gens.push(gg); } console.log(gens.length);
