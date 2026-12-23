# ADR-001：单趟无 AST 架构与等长空格覆写

- 状态：Accepted
- 日期：2026-12-23
- 关联：`REQ-TS-INV-01`、`REQ-TS-INV-02`、`REQ-TS-INV-03`

## 背景

在 MoonBit 中为 V8 Native 运行时（`mbt-v8`）及通用工具链提供 TypeScript 类型擦除能力时，传统编译器路线（完整词法 Token 数组 → 全量递归 AST 树 → AST Transform → Codegen + SourceMap 生成）存在三重高昂代价：

1. **工程复杂度与维护面过大**：构建与维护完整 JS/TS AST 与打印器极易引入代码生成偏差，增加 AI 编码迭代中的幻觉风险；
2. **分配与延迟开销高**：高频执行小段脚本或加载数百个 `.ts` 模块时，AST 节点分配和 SourceMap VLQ 编码会显著拖慢冷启动；
3. **堆栈行号映射繁琐**：若擦除阶段改变行号，宿主（如 `mbt-v8`）还必须额外挂载 SourceMap 消费器才能在异常堆栈中还原原始 `.ts` 行号。

## 决策

借鉴 **Sucrase** 与 **Bloomberg `ts-blank-space`** 的成功实践：

1. **单趟无 AST 扫描**：Parser 直接在不可变 `Bytes` 字节视图上以索引游标推进，只向线性缓冲 `Array[Edit]` 追加待擦除区间 `(start, end, EditKind)`，严禁构造全量 AST 树或全量 Token 数组。
2. **等长空格替换（保留 `\n` / `\r`）**：Emitter 在一次线性遍历中将 `EditKind::Blank` 区间内的非换行字节全部覆写为 `0x20`，严格保留全部 `\n`（`0x0A`）与 `\r`（`0x0D`）；极少数 ASI 场景以等长 `EditKind::ReplaceByte(Byte)` 修补。
3. **纯 JS 零开销直返**：当 `edits` 为空时直接返回原 `Bytes`，保证合法纯 JS 输入 100% 逐字节守恒。

## 后果

- **正面**：
  - V8 报错堆栈行号与原 `.ts` 文件 1:1 精确对齐，彻底省去 SourceMap 生成与解析成本；
  - 内存分配极少、代码体积紧凑、吞吐量极高，非常适合嵌入 `mbt-v8` 热路径；
  - 任意纯 JS 片段天然零误伤。
- **权衡与约束**：
  - 不能也不应支持需要生成额外运行时代码的 TS 语法（详见 [ADR-002](002-erasable-syntax-only-strict-rejection.md)）；
  - 必须妥善处理极少数等长空白可能破坏语法的结构（内联 `import`/`export` 逗号、`this: T,` 逗号、ASI 防粘连），已通过 `EditKind::ReplaceByte` 与区间扩展规则锁定。
