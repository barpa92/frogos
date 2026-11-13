var keep = [];
for (var i = 0; i < 200; i++) keep.push({id: i, name: "item" + i, tags: ["a" + i, "b" + i]});
function* gen() { var local = {x: 1}; for (var i = 0; i < 100000; i++) { yield {v: i, s: "s" + i}; } }
var g = gen(); var sum = 0;
var cl = (function(){ var priv = []; return function(n){ priv.push("p" + n); return priv.length; }; })();
for (var r = 0; r < 60; r++) {
  var s = ""; for (var j = 0; j < 3000; j++) s += "abc" + j;
  var tmp = []; for (var j = 0; j < 20000; j++) tmp.push({a: j, b: [j, j + 1], c: "x" + j});
  sum += tmp.length + s.length + g.next().value.v; cl(r);
}
var ok = true;
for (var i = 0; i < 200; i++) if (keep[i].name !== "item" + i || keep[i].tags[1] !== "b" + i) ok = false;
console.log(sum, ok, cl(99), g.next().value.s);
