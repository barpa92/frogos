class Animal {
  constructor(name) { this.name = name; }
  speak() { return this.name + " fa un verso"; }
  get upper() { return this.name.toUpperCase(); }
  set upper(v) { this.name = v.toLowerCase(); }
  static create(n) { return new this(n); }
  static count = 7;
}
class Dog extends Animal {
  tricks = [];
  #secret = 42;
  constructor(name) { super(name); this.tricks.push("siediti"); }
  speak() { return super.speak() + ": bau"; }
  get secret() { return this.#secret; }
}
class Puppy extends Dog {}
var d = new Dog("Rex");
console.log(d.speak());
console.log(d.upper);
d.upper = "MAX";
console.log(d.name, d.tricks.length, d.secret);
console.log(d instanceof Dog, d instanceof Animal, d instanceof Puppy);
var p = new Puppy("Cucciolo");
console.log(p.speak(), p.tricks.join(","));
console.log(Animal.count, Dog.count, Animal.create("Gatto").speak());
var o = { _x: 1, get x() { return this._x * 2; }, set x(v) { this._x = v; } };
o.x = 21;
console.log(o.x);
const E = class Named { who() { return typeof Named; } };
console.log(new E().who());
class MyErr extends Error { constructor(m) { super(m); this.name = "MyErr"; } }
try { throw new MyErr("boom"); } catch (e) { console.log(e.name, e.message, e instanceof MyErr, e instanceof Error); }
console.log(typeof Animal, Object.keys(d).join());
