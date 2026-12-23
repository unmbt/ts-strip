# ADR-002：严格对齐 `erasableSyntaxOnly` 并显式拒绝非擦除语法

- 状态：Accepted
- 日期：2026-12-23
- 关联：`REQ-TS-DECL-01`、`REQ-TS-DECL-02`、`REQ-TS-REJ-01`

## 背景

TypeScript 包含两类语法特性：
1. **可擦除类型语法**（Type Annotations、`interface`、`type`、`declare`、`import type`、泛型、`as`/`satisfies`、`!`、类修饰符等）：移除后剩余部分即是语义完全等价的标准 JavaScript。
2. **非擦除转译语法**（`enum`、`const enum`、带运行时体的 `namespace`/`module`、`constructor(public x: number)`、`import x = require(...)`、`export =`、旧版实验性装饰器）：需要生成额外的 JS 运行时代码才能执行。

TypeScript 5.8 官方引入 `--erasableSyntaxOnly` 编译选项，Node.js 内置的 `amaro`（`--experimental-strip-types`）也严格以此作为零转译运行 `.ts` 的行业标准。

## 决策

1. **规格严格对齐 `amaro` / `erasableSyntaxOnly`**：`ts-strip` 只做纯类型擦除，绝不实现任何非擦除语法的运行时降级转译。
2. **显式报错、禁止静默兜底**：一旦扫描到任意非擦除语法，必须立即 `raise StripError::UnsupportedSyntax(message~, offset~, line~, col~)`，给出清晰诊断与精确位置，严禁跳过或产出损坏的 JS。
3. **精准区分环境声明与运行时语法**：
   - `declare enum`、`declare namespace`、`declare module`、`declare global` 属于纯类型环境声明，**允许整句擦除**；
   - 非 `declare` 的 `enum`、`const enum`、`namespace`/`module` 块必须**显式拒绝**；
   - 纯 JS 的 `module.exports = ...`、`const namespace = 1` 属于普通标识符用法，必须**逐字节保留**。
4. **MVP 边界锁定**：JSX / TSX 不在 MVP 实现范围内，`StripMode` 仅开放 `Ts`（为未来 `Tsx` 预留枚举扩展点）。

## 后果

- 与现代 TypeScript / Node.js 生态标准保持 100% 语义一致，可直接复用 `ts-blank-space` 与 `amaro` 黄金测试集；
- 消除“默默生成坏 JS 直到 V8 运行才抛晦涩 `SyntaxError`”的排查噩梦；
- 若用户确实需要 `enum` 等转译语法，可明确引导其使用 `tsc`/构建器预处理，而非污染 `ts-strip` 的轻量化边界。
