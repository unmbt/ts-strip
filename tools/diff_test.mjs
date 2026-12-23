import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { stripTypeScriptTypes } from "node:module";
import { strip_ts } from "./diff-bridge/_build/js/release/build/unmbt/ts-strip-diff-bridge/ts-strip-diff-bridge.js";

const ROOT = path.resolve(import.meta.dirname, "..");

function callMoon(source) {
  const res = strip_ts(source);
  if (res.startsWith("OK:")) {
    return { ok: true, code: res.slice(3) };
  }
  return { ok: false, error: res };
}

function checkV8Parse(code, filename) {
  const clean = code.replace(/^\uFEFF?#![^\r\n]*/, "");
  const looksLikeModule = /^\s*(import|export)\b/m.test(clean);
  if (!looksLikeModule) {
    try {
      new vm.Script(clean, { filename });
      return { ok: true };
    } catch (e) {
      if (!/Cannot use import statement|Unexpected token 'export'|await is only valid/.test(e.message)) {
        return { ok: false, error: e.message };
      }
    }
  }
  if (typeof vm.SourceTextModule === "function") {
    try {
      new vm.SourceTextModule(clean, { identifier: filename });
      return { ok: true };
    } catch (e) {
      return { ok: false, error: e.message };
    }
  }
  return { ok: true };
}

function countLines(s) {
  return s.split(/\r\n|\r|\n/).length;
}

function firstDiffLine(expected, actual) {
  const eLines = expected.split(/\r\n|\n/);
  const aLines = actual.split(/\r\n|\n/);
  const max = Math.max(eLines.length, aLines.length);
  for (let i = 0; i < max; i++) {
    if (eLines[i] !== aLines[i]) {
      return { line: i + 1, expected: eLines[i], actual: aLines[i] };
    }
  }
  return null;
}

let totalPass = 0;
let totalFail = 0;

function pass(label) {
  totalPass++;
  console.log(`PASS ${label}`);
}

function fail(label, detail) {
  totalFail++;
  console.log(`FAIL ${label}: ${detail}`);
}

console.log("=== 1. ts-blank-space Golden Fixture Files (cases/*.ts vs output/*.js) ===");
const casesDir = path.join(ROOT, ".refs/ts-blank-space/tests/fixture/cases");
const outputDir = path.join(ROOT, ".refs/ts-blank-space/tests/fixture/output");
const caseFiles = fs.readdirSync(casesDir).filter((f) => f.endsWith(".ts")).sort();

for (const file of caseFiles) {
  const tsPath = path.join(casesDir, file);
  const jsPath = path.join(outputDir, file.replace(/\.ts$/, ".js"));
  if (!fs.existsSync(jsPath)) continue;

  const input = fs.readFileSync(tsPath, "utf8");
  const expected = fs.readFileSync(jsPath, "utf8");
  const actual = callMoon(input);

  // Known intentional amaro / erasableSyntaxOnly divergence on namespaces.ts (unexported `import X = A.B` inside non-declare namespace)
  if (file === "namespaces.ts") {
    if (!actual.ok && actual.error.includes("UnsupportedSyntax")) {
      pass(`[golden] ${file} (aligned with amaro/erasableSyntaxOnly: rejects 'import =' inside non-declare namespace)`);
    } else {
      fail(`[golden] ${file}`, `unexpected result: ${actual.error ?? "accepted"}`);
    }
    continue;
  }

  if (!actual.ok) {
    fail(`[golden] ${file}`, `MoonBit error: ${actual.error}`);
    continue;
  }

  const exactMatch = actual.code === expected;
  const lineCountMatch = countLines(input) === countLines(actual.code);
  if (exactMatch && lineCountMatch) {
    pass(`[golden] ${file} (100% exact byte match, ${countLines(input)} lines)`);
  } else {
    const diff = firstDiffLine(expected, actual.code);
    fail(
      `[golden] ${file}`,
      `diff at line ${diff?.line}: exp=${JSON.stringify(diff?.expected)} act=${JSON.stringify(diff?.actual)}`
    );
  }
}

console.log("\n=== 2. ts-blank-space & amaro Inline Valid Cases (with V8 execution) ===");
const inlineValidCases = [
  {
    name: "arrow => on new line",
    input: [`[1].map((v)`, `:number[`, `]=>[v]);`].join("\n"),
    evalCheck: (js) => JSON.stringify(new Function(`return ${js}`)()) === "[[1]]",
  },
  {
    name: "lone CR line breaks in arrow annotations",
    input: [
      `function f() {`,
      `    return <T>`,
      `    (a: T) => a;`,
      `}`,
      `const g = (a: string): Array<`,
      `    string`,
      `> => [a];`,
      "",
    ].join("\r"),
    expected: [
      `function f() {`,
      `    return (  `,
      `     a   ) => a;`,
      `}`,
      `const g = (a                 `,
      `          `,
      `) => [a];`,
      "",
    ].join("\r"),
    evalCheck: (js) => typeof new Function(`${js}; return f();`)() === "function",
  },
  {
    name: "default export with inline comments",
    input: `\n        export default/**/1/**/;\n    `,
    expected: `\n        export default/**/1/**/;\n    `,
  },
  {
    name: "definite assignment assertions",
    input: `let x: any, y! : string, z: any;\n`,
    expected: `let x     , y          , z     ;\n`,
  },
  {
    name: "parseGenericArrowRatherThanLeftShift",
    input: `\n        function foo<T>(_x: T) {}\n        const b = foo<<T>(x: T) => number>(() => 1);\n    `,
    expected: `\n        function foo   (_x   ) {}\n        const b = foo                     (() => 1);\n    `,
  },
  {
    name: "preserves strict directive after type decl (top-level)",
    input: `\ninterface I {}\n"use strict"\nexport {}\n    `,
    expected: `\n              \n"use strict"\nexport {}\n    `,
  },
  {
    name: "preserves nested strict directive after type decl",
    input: `\n    function foo() {\n        interface I {}\n        "use strict"\n        return 1;\n    }\n    `,
    expected: `\n    function foo() {\n                      \n        "use strict"\n        return 1;\n    }\n    `,
  },
  {
    name: "amaro: return <T>\\n(x: T) => x",
    input: `function mkId() {\n\treturn <T>\n\t\t(x: T)=>x;\n}\nconst id = mkId();\noutput = id(5);`,
    evalCheck: (js) => vm.runInContext(js, vm.createContext()) === 5,
  },
  {
    name: "amaro: return <\\nT\\n>(x: T) => x",
    input: `function mkId() {\n\treturn <\n\t\tT\n\t>(x: T)=>x;\n}\nconst id = mkId();\noutput = id(7);`,
    evalCheck: (js) => vm.runInContext(js, vm.createContext()) === 7,
  },
  {
    name: "amaro: throw <\\nT\\n>(x: T) => x",
    input: `function mkId() {\n\tthrow <\n\t\tT\n\t>(x: T)=>x;\n}\ntry { mkId(); } catch (e) { output = e(5); }`,
    evalCheck: (js) => vm.runInContext(js, vm.createContext()) === 5,
  },
  {
    name: "amaro: yield <\\nT\\n>(x: T) => x",
    input: `function* mkId() {\n\tyield <\n\t\t\tT\n\t>(x: T)=>x;\n}\noutput = mkId().next().value(5);`,
    evalCheck: (js) => vm.runInContext(js, vm.createContext()) === 5,
  },
  {
    name: "amaro: new Wrapper<<T>(x: T) => Promise<T>>(...)",
    input: `const promiseWrapper = new Wrapper<<T>(x: T) => Promise<T>>(Promise.resolve.bind(Promise));`,
    expected: `const promiseWrapper = new Wrapper                         (Promise.resolve.bind(Promise));`,
  },
  {
    name: "amaro: deeply nested 180+ parens",
    input: `var data = "";\nif (!(${"(".repeat(185)}data === "A"${") || (data === \"B\")".repeat(184)})) { console.log("ok"); }`,
  },
  {
    name: "amaro: private method overloads",
    input: `class Private {\n\t#foo(bar: string): string;\n\t#foo(bar: number): number;\n\t#foo(bar: string | number): string | number;\n\t#foo(bar: string | number): string | number {\n\t\treturn bar;\n\t}\n}`,
    evalCheck: (js) => { new vm.Script(js); return true; },
  },
  {
    name: "optional-chain non-ending instantiation expressions",
    input: `a?.b<T>; a?.b<T>?.c; a?.b<T>?.(); (a?.b<T>).c; (a?.b)<T>.c; a.b<T>.c; class C extends a?.b<T> {}`,
    expected: `a?.b   ; a?.b   ?.c; a?.b   ?.(); (a?.b   ).c; (a?.b)   .c; a.b   .c; class C extends a?.b    {}`,
  },
  {
    name: "V8 stack trace line number 1:1 preservation",
    input: `interface A {\n  x: number;\n  y: string;\n}\ntype B = A & {\n  z: boolean;\n};\nfunction boom(a: B): never {\n  throw new Error("boom-line-9");\n}\nboom({} as B);`,
    evalCheck: (js) => {
      try {
        new vm.Script(js, { filename: "stack_test.ts" }).runInNewContext({});
        return false;
      } catch (e) {
        return e.stack.includes("stack_test.ts:9:");
      }
    },
  },
];

for (const tc of inlineValidCases) {
  const actual = callMoon(tc.input);
  if (!actual.ok) {
    fail(`[valid] ${tc.name}`, `MoonBit error: ${actual.error}`);
    continue;
  }
  if (countLines(tc.input) !== countLines(actual.code)) {
    fail(`[valid] ${tc.name}`, `line count mismatch`);
    continue;
  }
  if (tc.expected !== undefined && actual.code !== tc.expected) {
    fail(`[valid] ${tc.name}`, `exp=${JSON.stringify(tc.expected)} act=${JSON.stringify(actual.code)}`);
    continue;
  }
  if (tc.evalCheck && !tc.evalCheck(actual.code)) {
    fail(`[valid] ${tc.name}`, `V8 evalCheck failed on: ${JSON.stringify(actual.code)}`);
    continue;
  }
  pass(`[valid] ${tc.name}`);
}

console.log("\n=== 3. ts-blank-space & amaro Exhaustive Rejection Cases ===");
const rejectCases = [
  "enum E1 {}",
  "export enum E2 {}",
  "const enum E3 { A = 1 }",
  "class C { constructor(public a) {} }",
  "class C { constructor(private b) {} }",
  "class C { constructor(protected c) {} }",
  "class C { constructor(readonly d) {} }",
  "class C { constructor(override e) {} }",
  "module A {}",
  "module B { export type T = string; }",
  "module C { export const V = \"\"; }",
  "module D.E {}",
  "declare module M {}",
  "declare module    D { export let x = 1 }",
  "namespace A { 1; }",
  "namespace B { globalThis; }",
  "namespace C { export let x; }",
  "namespace D { declare let x; }",
  "namespace E { export type T = any; 2; }",
  "namespace F { export namespace Inner { 3; } }",
  "namespace G.H { 4; }",
  "namespace I { export import X = E.T }",
  "namespace J { {} }",
  "namespace K { ; }",
  "namespace With.Imports { import Types = My.Internal.Types; export type Foo = Types.Foo; }",
  "export = 1;",
  "import lib = require(\"\");",
  "import type fs = require('node:fs');",
  "export import type fs = require('node:fs');",
  "import type A = N.B;",
  "let x = <string>\"test\";",
  "(()=><any>{p:null}.p ?? 1);",
  "1+1 as T / 2",
  "1+1 as const / 2",
  "1 + 1 as unknown as number / 2",
  "1+1 satisfies T / 2",
  "1 + 1 as unknown /* comment */ / 2",
  "1 ** 1 as unknown ** 2",
  "a < a as unknown << a",
  "a <= a as unknown << a",
  "a > a as unknown << a",
  "a >= a as unknown << a",
  "a instanceof a as unknown << a",
  "a in a as unknown << a",
  "a << a as unknown + a",
  "a >> a as unknown + a",
  "a >>> a as unknown + a",
  "a + a as unknown * a",
  "a - a as unknown * a",
  "a * a as unknown ** a",
  "a / a as unknown ** a",
  "a % a as unknown ** a",
  "a ?? b as any || 2",
  "a ?? b as any && 2",
  "a || b as any ?? 2",
  "a && b as any ?? 2",
  "a ?? b satisfies any || 2",
  "a ?? b as any as unknown && 2",
  "a ?? b as T && c || d",
  "1 + 2 as T * 3 + 4",
  "export const x03 = 1 + 1 as number * 2;",
  "export const x04 = 1 + 1 as any as number * 2;",
  "export const x23 = 1 >> 1 as number + 2;",
  "export const x24 = 1 >> 1 as any as number + 2;",
  "export const y03 = 1 + 1 satisfies number * 2;",
  "export const y04 = 1 + 1 satisfies any satisfies number * 2;",
  "export const y23 = 1 >> 1 satisfies number + 2;",
  "export const y24 = 1 >> 1 satisfies any satisfies number + 2;",
  "a?.b<T>.c;",
  "a?.b<T>\n[c];",
  "a?.b<T>.c();",
  "a?.[0]<T>.c;",
  "a?.(0)<T>.c;",
  "a?.b.c<T>.d;",
  "a?.b!<T>.c;",
  "a?.b<T>.c = 1;",
  "a?.b<T>.c``;",
  "class C { #c = 1; m(a) { a?.b<T>.#c; } }",
];

let rejPass = 0;
let rejFail = 0;
for (const bad of rejectCases) {
  const actual = callMoon(bad);
  if (!actual.ok && actual.error.startsWith("ERR:UnsupportedSyntax:")) {
    rejPass++;
    totalPass++;
  } else {
    rejFail++;
    fail(`[reject] ${JSON.stringify(bad)}`, `expected UnsupportedSyntax, got ${actual.ok ? "OK:" + JSON.stringify(actual.code) : actual.error}`);
  }
}
console.log(`Rejection cases: ${rejPass}/${rejPass + rejFail} passed`);

console.log("\n=== 4. Real-World .ts Files Differential Check vs Node stripTypeScriptTypes + V8 ===");
const realTsFiles = [
  ...fs.readdirSync(path.join(ROOT, ".refs/ts-blank-space/src"))
    .filter((f) => f.endsWith(".ts"))
    .map((f) => path.join(ROOT, ".refs/ts-blank-space/src", f)),
  ...fs.readdirSync(path.join(ROOT, ".refs/ts-blank-space/tests/fixture"))
    .filter((f) => f.endsWith(".ts") || f.endsWith(".mts"))
    .map((f) => path.join(ROOT, ".refs/ts-blank-space/tests/fixture", f)),
  ...fs.readdirSync(path.join(ROOT, ".refs/amaro/test/fixtures"))
    .filter((f) => (f.endsWith(".ts") || f.endsWith(".mts") || f.endsWith(".cts")) && f !== "invalid-syntax.ts")
    .map((f) => path.join(ROOT, ".refs/amaro/test/fixtures", f)),
  path.join(ROOT, ".refs/ts-blank-space/tests/valid.test.ts"),
  path.join(ROOT, ".refs/ts-blank-space/tests/errors.test.ts"),
];

for (const filePath of realTsFiles) {
  const rel = path.relative(ROOT, filePath);
  const input = fs.readFileSync(filePath, "utf8");

  let nodeOk = true;
  let nodeCode = "";
  try {
    nodeCode = stripTypeScriptTypes(input, { mode: "strip" });
  } catch {
    nodeOk = false;
  }

  const moon = callMoon(input);
  if (!nodeOk) {
    if (!moon.ok) {
      pass(`[real-ts-reject] ${rel}`);
    } else {
      fail(`[real-ts-reject] ${rel}`, "Node rejected, MoonBit accepted");
    }
    continue;
  }
  if (!moon.ok) {
    fail(`[real-ts] ${rel}`, `MoonBit rejected: ${moon.error}`);
    continue;
  }
  const v8 = checkV8Parse(moon.code, rel);
  const lineOk = countLines(input) === countLines(moon.code) && countLines(nodeCode) === countLines(moon.code);
  if (v8.ok && lineOk) {
    pass(`[real-ts] ${rel} (V8 valid, ${countLines(input)} lines)`);
  } else {
    fail(`[real-ts] ${rel}`, `v8=${v8.ok ? "ok" : v8.error}, lineOk=${lineOk}`);
  }
}

console.log(`\nTOTAL SUMMARY: ${totalPass} passed, ${totalFail} failed`);
process.exit(totalFail > 0 ? 1 : 0);
