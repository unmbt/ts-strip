# Third-Party Notices

`unmbt/ts-strip` (`ts-strip`) is licensed under the [MIT License](LICENSE).
It is a pure MoonBit implementation and does **not** vendor or copy any
third-party source code. The components and reference projects below are
either supplied by the MoonBit toolchain or used only as behavioral
specifications / optional test harnesses.

| Component | How it is used | License |
| :-- | :-- | :-- |
| [`moonbitlang/core`](https://github.com/moonbitlang/core) | MoonBit standard library and runtime (`moonbitlang/core/encoding/utf8`, `moonbitlang/core/debug`, `moonbitlang/core/bench`); compiled/linked into builds and tests, shipped with the MoonBit toolchain (not vendored here) | Apache-2.0 |
| [`bloomberg/ts-blank-space`](https://github.com/bloomberg/ts-blank-space) (`85accf4b25c6e583b44b1118bd701bb9ba173323`) | Behavioral reference only for fixed-width blanking, ASI protection, arrow parenthesis shifting, and precedence/optional-chain safety rules. Optional differential tests clone it into `.refs/` at test time (git-ignored; excluded from the published package) | Apache-2.0 |
| [`nodejs/amaro`](https://github.com/nodejs/amaro) (`4b2dd464b7b9094bf5ab9c8bbc1155db54c05e48`) | Behavioral reference only for Node.js `--experimental-strip-types` and TypeScript `erasableSyntaxOnly` alignment. Optional differential tests clone it into `.refs/` at test time (git-ignored; excluded from the published package) | MIT (package) / Apache-2.0 (Rust core: `swc_next_type_strip = 0.10.0`) |

## Notes

- No source code from `ts-blank-space`, `amaro`, or other reference projects
  is copied into or distributed with `unmbt/ts-strip`; `.refs/` and `tools/`
  are excluded from the package via `.moonignore`.
- `moonbitlang/core` is licensed under Apache-2.0
  (<https://www.apache.org/licenses/LICENSE-2.0>); its license text ships with
  the MoonBit toolchain / package cache. Keep the Apache-2.0 notice when
  redistributing binaries that statically link the MoonBit runtime.
- Node.js and the reference repositories are only invoked by optional
  development-time differential test tooling (`tools/diff_test.mjs`) and are
  not required to use or redistribute this library.
