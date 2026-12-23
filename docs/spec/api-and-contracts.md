# 公开 API 与数据契约

本文档定义 `unmbt/ts-strip` 的公开接口契约（单一事实源）、内部核心数据结构约定以及编码/行列号语义。任何公开签名变更必须先修改本文档并同步审阅 `pkg.generated.mbti`。

---

## 1. 公开 API 契约（`src/lib.mbt` + `src/error.mbt`）

```moonbit
///|
/// 擦除模式。MVP 仅开放 Ts，后续按需扩展 Tsx。
pub(all) enum StripMode {
  Ts
}

///|
/// 类型擦除错误。
/// - `offset`: 0-based UTF-8 字节偏移量
/// - `line`: 1-based 行号（以 `\n` 或独立 `\r` / `\r\n` 计行）
/// - `col`: 1-based 列号（当前行内距行首的字节/字符列，见第 3 节）
pub(all) suberror StripError {
  UnsupportedSyntax(message~ : String, offset~ : Int, line~ : Int, col~ : Int)
  UnexpectedToken(message~ : String, offset~ : Int, line~ : Int, col~ : Int)
}

///|
/// 面向 V8 等 Native JS 引擎管线的零编码转换接口。
/// 直接接收 UTF-8 Bytes，返回等长（保留全部 `\n`/`\r`）的合法 JS UTF-8 Bytes。
pub fn strip_utf8(source : Bytes, mode? : StripMode = Ts) -> Bytes raise StripError

///|
/// 面向通用 MoonBit 调用方的 String 接口。
/// 内部经 UTF-8 编解码委托给 strip_utf8（或保持完全一致语义）。
pub fn strip(source : String, mode? : StripMode = Ts) -> String raise StripError
```

### API 行为契约

1. **`strip_utf8(source, mode?=Ts)`**：
   - **纯 JS 快速路径**：若扫描完成后 `edits.is_empty()`，直接返回 `source`（零拷贝、零分配，满足红线 #3）。
   - **空输入**：`strip_utf8(b"")` 返回 `b""`。
   - **UTF-8 BOM 处理**：若输入以 UTF-8 BOM（`0xEF 0xBB 0xBF`）开头，保留 BOM 字节不破坏偏移，词法从偏移 `3` 开始扫描。
   - **Hashbang 处理**：若文件首行以 `#!` 开头（如 `#!/usr/bin/env node`），将其视为首行注释跳过，原样保留至行尾。
2. **`strip(source, mode?=Ts)`**：
   - 将 `source` 经 `@utf8.encode(source)` 转为 UTF-8 `Bytes`，调用 `strip_utf8`，再经 `@utf8.decode_lossy` 转回 `String`。
   - 对任意合法纯 JS `String`，`strip(js) == js` 恒成立。
3. **`StripError` 区分契约**：
   - `UnsupportedSyntax`：**仅**用于合法但不可擦除的 TypeScript 语法（见 [syntax-matrix.md](syntax-matrix.md#4-显式拒绝的语法必须-raise-unsupportedsyntax)）。
   - `UnexpectedToken`：用于词法/语法结构破损导致无法继续安全定位擦除区间的情况（如未闭合的字符串/块注释/模板字符串、超过最大嵌套深度等）。

---

## 2. 内部核心数据契约（非公开）

以下数据结构定义在包内，服务于零 AST、单趟线性覆写架构：

```moonbit
///|
enum EditKind {
  /// 将 [start, end) 内所有非 '\n' (0x0A) 且非 '\r' (0x0D) 的字节替换为 0x20
  Blank
  /// 将单个字节位置 start 替换为指定 ASCII 字节（例如 ASI 防护用的 b';'）
  /// 约束：end == start + 1，且原字节不得为 '\n' 或 '\r'
  ReplaceByte(Byte)
}

///|
struct Edit {
  start : Int
  end : Int
  kind : EditKind
}
```

### `Emitter` 契约与不变量

1. **区间合法性**：每个 `Edit` 必须满足 `0 <= start <= end <= source.length()`。
2. **有序性与非重叠**：Parser 按扫描顺序追加 `Edit`；若因嵌套/回溯产生相邻或嵌套覆盖区间，`Emitter` 需在覆写前按 `start` 线性规整（若已天然单调有序则 O(n) 直接覆写，无需排序开销）。
3. **等长与换行守恒**：
   - `output.length() == source.length()`（仅 `Blank` 与 `ReplaceByte` 两种操作天然保证严格等长！）。
   - 对任意下标 `i`：若 `source[i] == b'\n'` 或 `source[i] == b'\r'`，则 `output[i] == source[i]` 必然成立。
4. **多字节 UTF-8 字符擦除**：
   - 若待 `Blank` 区间内包含多字节 UTF-8 字符（例如中文标识符 `type 姓名 = string` 或中文注释/字符串字面量类型 `"你好"`），将其每个 UTF-8 字节逐字节替换为 `0x20`：
     - 保持 `output.length() == source.length()`（零扩容、单次分配）；
     - 不会产生截断的半个 UTF-8 序列（输出必然是 100% 合法 UTF-8）；
     - 全部 `\n`/`\r` 行号 100% 守恒。

---

## 3. 错误位置与行列号计算契约

- **热路径零成本**：正常无错执行期间，Lexer **不逐字符维护 `line` / `col` 计数器**，仅记录字节偏移 `offset : Int`。
- **错误路径精确计算**：仅在触发 `raise StripError` 时调用 `compute_line_col(source : Bytes, offset : Int) -> (Int, Int)`：
  - 扫描 `[0, min(offset, source.length()))`；
  - 遇到 `\r\n` 整体计作 1 次换行（`line += 1`, `col = 1`）；
  - 遇到单独 `\n` 或单独 `\r` 计作 1 次换行（`line += 1`, `col = 1`）；
  - 其余 UTF-8 起始字节（`(b & 0xC0) != 0x80`）计 `col += 1`（1-based Unicode 标量列号，ASCII 下与字节列号完全一致）。
- **一致性保证**：`line >= 1`、`col >= 1`、`0 <= offset <= source.length()`。
