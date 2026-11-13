var m = new Map([["a", 1], ["b", 2]]);
m.set(NaN, "nan").set({}, 1);
console.log(m.size, m.get("a"), m.get(NaN), m.has("zz"));
m.delete("a");
for (var [k, v] of m) console.log(typeof k, v);
console.log([...m.keys()].length, Array.from(m.values()).join());
var s = new Set([1, 2, 2, 3, "3"]);
console.log(s.size, s.has(2), [...s].join("|"));
var it = { from: 1, to: 4, [Symbol.iterator]() { var c = this.from, t = this.to; return { next: () => c <= t ? { value: c++, done: false } : { value: undefined, done: true } }; } };
console.log([...it].join(), Array.from(it).length);
var [a, b, ...rest] = it;
console.log(a, b, rest.join());
for (var x of it) { if (x > 2) break; console.log("x", x); }
var sy = Symbol("desc"), o = {};
o[sy] = 5;
console.log(typeof sy, o[sy], Object.keys(o).length, Symbol("a") === Symbol("a"));
for (var ch of "aè") console.log(ch);
for (var [i, e] of ["p", "q"].entries()) console.log(i, e);
