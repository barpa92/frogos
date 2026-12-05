// ciclo a <-> b e binding vivo (let modificata dopo l'import)
import { b, dimmiA } from './b.js';
export let contatore = 0;
export function incrementa() { contatore++; }
export function a() { return "a+" + b(); }
export const nomeA = "A";
export { contatore as alias };
console.log("dom: a.js carica, dimmiA:", typeof dimmiA);
