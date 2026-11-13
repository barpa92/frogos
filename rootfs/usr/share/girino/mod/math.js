import { PI, inc, Box as B } from "./util.js";
import greet, * as U from "./util.js";
export * from "./util.js";
export const area = (r) => PI * r * r;
export default class Calc { static twice(x) { return 2 * x; } }
console.log("math loaded", U.PI, typeof greet, new B(5).get(), import.meta.url.slice(-7));
export { inc as bump } from "./util.js";
