import { nomeA, a } from './a.js';
import * as tutto from './c.js';
export function b() { return "b"; }
export function dimmiA() { return nomeA + typeof a; }
export * from './c.js';
export { valore as rinominato } from './c.js';
console.log("dom: b.js carica", tutto.valore);
