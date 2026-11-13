var o = {};
Object.defineProperty(o, "v", { get: function () { return 5; }, set: function (x) { this._v = x; } });
o.v = 9;
console.log(o.v, o._v);
