var cases = ['{"a":1,"b":[true,false,null,"x"],"c":{"d":-1.5e2}}', '[1,2,[3,[4,[]]],{}]', '"h\\u00e9llo \\ud83d\\ude00 \\n\\t\\"q\\" \\\\ \\/"', ' 42 ', '{"a":{"b":{"c":[1,2,3]}}}', '[1,2', '{"a":}', 'nul', '{"a":1,}', '[1 2]', '""', '-0', '1e3'];
cases.forEach(function (c) { try { var v = JSON.parse(c); console.log(JSON.stringify(v), typeof v); } catch (e) { console.log("ERR", e.name); } });
console.log(JSON.stringify(JSON.parse('{"x":[1,{"y":2}],"z":"é"}', function (k, v) { return typeof v === "number" ? v * 10 : v; })));
var big = JSON.parse(JSON.stringify({ list: Array.from({ length: 500 }, function (_, i) { return { i: i, s: "t\n" + i, u: "ab" }; }) }));
console.log(big.list.length, big.list[499].s.length, big.list[3].u.length, JSON.stringify(big).length);
console.log(JSON.stringify({ a: 'q"\\\n\u0001é' }), JSON.stringify("tab\t"), JSON.stringify([undefined, function () {}, 1]));
console.log(JSON.stringify({ a: [1, 2], b: { c: 1 } }, null, 2));
