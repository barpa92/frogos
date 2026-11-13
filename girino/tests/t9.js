console.log("1 inizio");
setTimeout(function () { console.log("7 timeout"); }, 0);
Promise.resolve(1).then(function (v) { console.log("4 then", v); return v + 1; }).then(function (v) { console.log("5 then2", v); });
queueMicrotask(function () { console.log("3 microtask"); });
async function f(x) { console.log("2 dentro f"); var a = await x; console.log("6 dopo await", a); return a * 2; }
f(21).then(function (v) { console.log("8 risultato", v); });
async function g() { try { await Promise.reject(new Error("no")); } catch (e) { return "preso " + e.message; } }
g().then(console.log);
var h = async (a, b) => (await a) + (await b);
h(1, Promise.resolve(2)).then(function (v) { console.log("arrow", v); });
class K { async m() { return await 5; } static async s() { return 6; } }
new K().m().then(function (v) { console.log("metodo", v); });
K.s().then(function (v) { console.log("static", v); });
var o = { async q() { return "q"; } };
o.q().then(console.log);
Promise.all([1, Promise.resolve(2), new Promise(function (r) { setTimeout(function () { r(3); }, 5); })]).then(function (v) { console.log("all", v.join()); });
Promise.race([new Promise(function (r) { setTimeout(function () { r("lento"); }, 20); }), Promise.resolve("veloce")]).then(console.log);
Promise.allSettled([Promise.resolve(1), Promise.reject("x")]).then(function (v) { console.log(JSON.stringify(v)); });
function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
(async function () { await sleep(10); console.log("dopo sleep"); for (var i = 0; i < 3; i++) { await sleep(1); } console.log("ciclo ok"); })();
Promise.reject(new Error("e")).finally(function () { console.log("finally"); }).catch(function (e) { console.log("catch", e.message); });
console.log("1b fine sincrono");
