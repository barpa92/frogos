function tag(s, ...v){ return s.length + ":" + s.raw.join("|") + ":" + v.join(","); }
console.log(tag`a${1}b${2}c`);
console.log(tag`${1}${2}`);
console.log(tag`solo testo`);
var o = { k: 5, f(s, x) { return s[0] + x * 2 + s[1]; } };
console.log(o.f`<${o.k}>`);
const html = (s, ...v) => s.reduce((a, c, i) => a + c + (v[i] === undefined ? "" : String(v[i]).toUpperCase()), "");
console.log(html`ciao ${"mondo"} e ${`nid${1 + 1}`}!`);
console.log(String.raw ? "raw" : "noraw");
