// aritmetica e stringhe
console.log(1 + 2 * 3, 10 / 4, 7 % 3, -7 % 3, 2 ** 10, 2 ** -1, 0.1 + 0.2);
console.log("a" + 1, 1 + "a", "3" * "4", "5" - 2, true + 1, null + 1, undefined + 1);
console.log(1 / 3, 100, 1e21, 1e-7, 123456789012, -0, 0 === -0, NaN === NaN);
console.log(5 & 3, 5 | 3, 5 ^ 3, ~5, 1 << 4, -16 >> 2, -16 >>> 28);
console.log(typeof 1, typeof "s", typeof true, typeof undefined, typeof null, typeof {}, typeof [], typeof function () {}, typeof nonesiste);
console.log("abc".length, "abc".toUpperCase(), "ABC".toLowerCase(), "  x ".trim() + "|");
console.log("a,b,c".split(","), "abc".split(""), "hello world".indexOf("o"), "hello".slice(1, 3), "hello".slice(-3));
console.log("x".padStart(3, "-"), "x".padEnd(3, "-"), "ab".repeat(3), "abc".charAt(1), "abc".charCodeAt(1));
console.log("hello".replace("l", "L"), "hello".replaceAll("l", "L"), "hello".includes("ell"), "hello".startsWith("he"), "hello".endsWith("lo"));
console.log(String(123), String(null), String(undefined), String(true), String([1, 2]), String({}));
console.log(Number("42"), Number("3.5"), Number(""), Number("abc"), Number(true), parseInt("42px"), parseFloat("3.14abc"), parseInt("ff", 16));
console.log((255).toString(16), (255).toString(2), (3.14159).toFixed(2), (1.005).toFixed(2), (0).toFixed(1), (-1.5).toFixed(0));
console.log(Math.floor(2.7), Math.ceil(2.1), Math.round(2.5), Math.round(-2.5), Math.abs(-3), Math.max(1, 5, 3), Math.min(1, 5, 3), Math.sqrt(16), Math.pow(2, 8), Math.trunc(-2.7), Math.sign(-3));
console.log(isNaN(NaN), isNaN("a"), isFinite(1 / 0), Number.isInteger(5), Number.isInteger(5.5));
console.log(1 < 2, 2 <= 2, "a" < "b", "10" < "9", 10 < 9, "10" < 9, null == undefined, null === undefined, 0 == "", "1" == 1);
console.log(true && "x", false || "y", null ?? "z", 0 ?? "z", undefined?.x, ({ a: { b: 1 } }).a?.b);
