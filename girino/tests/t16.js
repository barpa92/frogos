console.log("" === "".trim(), "  ".trim() === "", "abc".slice(1, 1) === "", "".concat("") === "");
var f = new Function("a", "b", "return a + b"); console.log(f(2, 3), typeof Function, f instanceof Function);
console.log(Function("return 7")());
