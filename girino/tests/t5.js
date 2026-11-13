outer: for (var i = 0; i < 3; i++) {
  for (var j = 0; j < 3; j++) {
    if (j === 1) continue outer;
    if (i === 2) break outer;
    console.log(i, j);
  }
}
blk: { console.log("a"); if (true) break blk; console.log("mai"); }
var n = 0;
w: while (true) { do { n++; if (n > 3) break w; } while (true); }
console.log(n);
sw: switch (1) { case 1: for (;;) { break sw; } }
console.log("fine");
