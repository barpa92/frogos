var t = [
  [/a+b/, "xaaab"], [/^\d{3}-\d{4}$/, "555-1234"], [/(\w+)@(\w+)\.com/, "mail bob@site.com ok"],
  [/colou?r/i, "COLOR"], [/(a|ab)(c|bcd)(d*)/, "abcd"], [/a.*?b/, "aXbXb"], [/(?:x)+y/, "xxxy"],
  [/\bfoo\b/, "a foo b"], [/(\d+)\s\1/, "12 12"], [/(?<y>\d{4})-(?<m>\d\d)/, "on 2024-05-17"],
  [/[^abc]+/, "abcxyzabc"], [/[a-f0-9]{2,}/g, "zz ab12 ff"], [/x*/, "abc"], [/(?=b)/, "abc"], [/a(?!b)/, "abac"],
  [/(?<=\$)\d+/, "cost $42"], [/è+/, "caffèè"], [/./su, "\n"], [/^b/m, "a\nb"], [/[\d.]+/, "v1.25x"],
  [/(a*)*/, "aaa"], [/(z)((a+)?(b+)?(c))*/, "zaacbbbcac"]
];
t.forEach(function (c) { var m = c[0].exec(c[1]); console.log(String(c[0]), JSON.stringify(m), m && m.index); });
console.log("a1b22c333".replace(/\d+/g, "#"), "John Smith".replace(/(\w+)\s(\w+)/, "$2, $1"), "aaa".replace(/a/g, function (m, i) { return i; }));
console.log("2024-05-17".replace(/(?<y>\d+)-(?<m>\d+)-(?<d>\d+)/, "$<d>/$<m>/$<y>"), "x".replace("x", "$&$&"));
console.log("a, b ,c".split(/\s*,\s*/), "abc".split(/(b)/), "abc".split(/(?:)/), "".split(/x/), "a1b2".split(/\d/));
console.log("The Quick".match(/[A-Z]/g), "none".match(/\d/), "abc".match(/(?<l>b)/).groups.l, "a-b".search(/-/));
console.log([..."a1b2c3".matchAll(/[a-z](\d)/g)].map(function (m) { return m[1] + "@" + m.index; }).join());
var re = /o/g, r = []; var m; while ((m = re.exec("foo boo")) !== null) r.push(m.index + ":" + re.lastIndex); console.log(r.join());
console.log(/a/.test("cat"), /^$/.test(""), new RegExp("a+", "g").flags, String(new RegExp("/x/")), "a/b".split(/\//).length);
console.log("x".repeat(3000).replace(/x*/, "y").length, /(a|b)*c/.test("ab".repeat(400) + "c"));
console.log(10 / 2 / 5, "a/b".replace(/\//g, "|"), [1, 2].map(function (x) { return x / 2; }).join());
