# ADR-003：零外部依赖全四目标支持与 `strip_utf8(Bytes)` 快速路径

- 状态：Accepted
- 日期：2026-12-23
- 关联：`REQ-TS-INV-04`、`REQ-TS-GOLD-01`

## 背景

`ts-strip` 既会被 `mbt-v8`（MoonBit Native 后端，通过 C++ FFI 将 UTF-8 源码喂给 V8）作为底层前置管线调用，也可能被 Web / 边缘 / CLI 工具在 `js`、`wasm`、`wasm-gc` 后端使用。

MoonBit 的 `String` 底层为 UTF-16LE，而磁盘文件、网络载荷与 `mbt-v8` MVP 阶段的 FFI 入口均为 UTF-8 `Bytes`。如果库内部只暴露 `String -> String`：
- Native 管线每次加载 `.ts` 文件都需要执行 `UTF-8 Bytes -> UTF-16 String -> strip -> UTF-8 Bytes` 两次无谓转码；
- 同时，任何针对 C/OS 的绑定都会破坏 `js` / `wasm` / `wasm-gc` 的跨后端能力。

## 决策

1. **纯 MoonBit 零第三方依赖**：模块名统一为 `unmbt/ts-strip`（`moon.mod` 设置 `source = "src"`），仅依赖标准库 `moonbitlang/core`（如 `moonbitlang/core/encoding/utf8`），支持 `native`、`js`、`wasm`、`wasm-gc` 全部四个编译目标。
2. **以 UTF-8 `Bytes` 为一等核心管线**：
   - 核心算法全部直接面向 UTF-8 `Bytes` 字节索引实现；
   - 公开 `pub fn strip_utf8(source : Bytes, mode? : StripMode = Ts) -> Bytes raise StripError` 供 `mbt-v8` 及文件/网络管线零转码调用；
   - 公开 `pub fn strip(source : String, mode? : StripMode = Ts) -> String raise StripError` 作为通用便捷门面，内部经 `@utf8.encode` / `@utf8.decode_lossy` 委托给 `strip_utf8`。
3. **测试分层保证四目标可运行**：核心测试与内嵌黄金用例不依赖宿主机文件系统，确保四目标均可直接跑通 `moon test`；大体积外部 fixture 与 Node.js/V8 外部进程验证可作为 Native / 集成验收门禁脚本执行。

## 后果

- `ts-strip` 拥有极快的 `moon test` 秒级反馈闭环，可先于 `mbt-v8` 独立开发、验收与发布；
- `mbt-v8` 集成 `ts-strip` 读取 `.ts` 文件或 ESM 模块时可直接走 `Bytes -> strip_utf8 -> v8::String::NewFromUtf8` 零额外转码链路；
- 若未来 `mbt-v8` Phase 4 启用 UTF-16 直通优化，可按需评估是否为 `ts-strip` 增加 UTF-16 快速路径，而不破坏现有契约。
