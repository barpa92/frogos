var o = {}; 
for (var i = 0; i < 20000; i++) o["k" + i] = i;
var s = 0; for (var i = 0; i < 20000; i++) s += o["k" + i];
console.log(s, Object.keys(o).length, );
delete o.k5; console.log(o.k5, o.k6, "k7" in o, Object.keys(o).length);
for (var i = 0; i < 30; i++) o["z" + i] = i; console.log(o.z29, o.k19999);
var m = new Map(); for (var i = 0; i < 5000; i++) m.set("a" + i, i); var q = 0; for (var i = 0; i < 5000; i++) q += m.get("a" + i); console.log(q);
