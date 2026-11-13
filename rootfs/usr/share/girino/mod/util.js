export const PI = 3.14;
export let counter = 0;
export function inc() { counter++; return counter; }
export class Box { constructor(v) { this.v = v; } get() { return this.v; } }
export default function greet(n) { return "ciao " + n; }
const hidden = 1, other = 2;
export { hidden as shown };
