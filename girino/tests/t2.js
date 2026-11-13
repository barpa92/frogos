// funzioni, chiusure, oggetti, array
function fib(n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
console.log(fib(20));
const add = (a, b = 10, ...rest) => a + b + rest.length;
console.log(add(1), add(1, 2), add(1, 2, 3, 4));
function counter() { let c = 0; return { inc: () => ++c, get: () => c }; }
const c1 = counter(), c2 = counter();
c1.inc(); c1.inc(); c2.inc();
console.log(c1.get(), c2.get());
var fs = [];
for (let i = 0; i < 3; i++) fs.push(() => i);
console.log(fs.map(f => f()));
var gs = [];
for (var j = 0; j < 3; j++) gs.push(() => j);
console.log(gs.map(f => f()));
const o = { a: 1, b: { c: [1, 2, { d: 3 }] }, f() { return this.a; } };
console.log(o, o.f(), Object.keys(o), Object.values({ x: 1, y: 2 }), Object.entries({ x: 1 }));
const { a, b: { c: [first, , third] } } = o;
console.log(a, first, third);
const [x, y = 5, ...zs] = [1, undefined, 3, 4];
console.log(x, y, zs);
let [p, q] = [1, 2]; [p, q] = [q, p]; console.log(p, q);
console.log([3, 1, 2].sort(), [3, 1, 2].sort((a, b) => b - a), [1, 2, 3].reverse(), [1, 2, 3, 4].slice(1, 3), [1, 2, 3].concat([4], 5));
console.log([1, 2, 3].map(n => n * 2), [1, 2, 3, 4].filter(n => n % 2), [1, 2, 3].reduce((s, n) => s + n, 0), [1, 2, 3].indexOf(2), [1, 2, 3].includes(4));
console.log([1, 2, 3].join("-"), [[1, 2], [3]].flat(), [1, 2, 3].find(n => n > 1), [1, 2, 3].findIndex(n => n > 5), [1, 2, 3].some(n => n > 2), [1, 2, 3].every(n => n > 2));
const arr = [1, 2, 3, 4, 5]; arr.splice(1, 2, "a", "b", "c"); console.log(arr, arr.length);
console.log([..."abc"], [...[1, 2], ...[3]], { ...{ a: 1 }, b: 2 }, Math.max(...[1, 9, 3]));
console.log(Array(3).fill(0), Array.from({ length: 0 }), Array.isArray([]), Array.of(1, 2));
function Animal(name) { this.name = name; }
Animal.prototype.speak = function () { return this.name + " fa un verso"; };
const an = new Animal("Rex");
console.log(an.speak(), an instanceof Animal, an.constructor === Animal, "name" in an, an.hasOwnProperty("name"), an.hasOwnProperty("speak"));
console.log(function () { return arguments.length; }(1, 2, 3), (function f(n) { return n ? n * f(n - 1) : 1; })(5));
const bound = function () { return this.v; }.bind({ v: 42 }); console.log(bound(), Math.max.apply(null, [1, 5, 2]), (function () { return this.k; }).call({ k: 7 }));
