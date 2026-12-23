///|
test "expr: variables, destructuring, using, for, catch" {
  inspect(
    @ts_strip.strip("const x: number = 1; let y!: string;"),
    content="const x         = 1; let y         ;",
  )
  inspect(
    @ts_strip.strip(
      "const { a: alias, b = 1 as number }: { a: number; b?: number } = obj;",
    ),
    content="const { a: alias, b = 1           }                            = obj;",
  )
  inspect(
    @ts_strip.strip("using r: Resource = new Resource<string>();"),
    content="using r           = new Resource        ();",
  )
  inspect(
    @ts_strip.strip(
      "for (const x: number of arr) {}\nfor (let k: string in obj) {}",
    ),
    content="for (const x         of arr) {}\nfor (let k         in obj) {}",
  )
  inspect(
    @ts_strip.strip("try {} catch (e: unknown) {}"),
    content="try {} catch (e         ) {}",
  )
}

///|
test "expr: as, satisfies, non-null !, and regex_allowed = false after erasure" {
  inspect(
    @ts_strip.strip("const a = (x as number) / 2;"),
    content="const a = (x          ) / 2;",
  )
  inspect(@ts_strip.strip("const b = x! / 2;"), content="const b = x  / 2;")
  inspect(
    @ts_strip.strip("const c = obj.val satisfies number / 2;"),
    content="const c = obj.val                  / 2;",
  )
  inspect(
    @ts_strip.strip("const d = [1, 2] as const;"),
    content="const d = [1, 2]         ;",
  )
  inspect(
    @ts_strip.strip("if (x) /foo/g.test(y);"),
    content="if (x) /foo/g.test(y);",
  )
  // `a\n!b` must NOT erase `!`
  let nl_bang = "a\n!b;"
  inspect(@ts_strip.strip(nl_bang) == nl_bang, content="true")
}

///|
test "expr: angle bracket backtracking (< vs generic call vs instantiation vs <<)" {
  let cmp1 = "const ok = a < b && c > d;"
  inspect(@ts_strip.strip(cmp1) == cmp1, content="true")
  let cmp2 = "const ok = a < b > c;"
  inspect(@ts_strip.strip(cmp2) == cmp2, content="true")
  let cmp3 = "const ok = a < b >= c;"
  inspect(@ts_strip.strip(cmp3) == cmp3, content="true")
  inspect(
    @ts_strip.strip("const r = fn<string, number>(x);"),
    content="const r = fn                (x);",
  )
  inspect(
    @ts_strip.strip("const t = tag<number>`hello ${x as string}`;"),
    content="const t = tag        `hello ${x          }`;",
  )
  inspect(
    @ts_strip.strip("const f = id<number>;"),
    content="const f = id        ;",
  )
  inspect(
    @ts_strip.strip("const m = new Map<string, Array<number>>();"),
    content="const m = new Map                       ();",
  )
  inspect(
    @ts_strip.strip("foo<<T>(x: T) => number>(fn);"),
    content="foo                     (fn);",
  )
  inspect(@ts_strip.strip("fn?.<string>(1);"), content="fn?.        (1);")
}

///|
test "expr: arrow functions and multi-line paren shifting (§5.4)" {
  inspect(
    @ts_strip.strip("const f = <T,>(x: T): T => x;"),
    content="const f =     (x   )    => x;",
  )
  inspect(
    @ts_strip.strip("const g = async <\n  T\n>(x: T) => x;"),
    content="const g = async (\n   \n  x   ) => x;",
  )
  inspect(
    @ts_strip.strip("function h() {\n  return <T>\n    (v: T) => v;\n}"),
    content="function h() {\n  return (  \n     v   ) => v;\n}",
  )
  inspect(
    @ts_strip.strip("const p = (a: string): Array<\n  string\n> => [a];"),
    content="const p = (a                 \n        \n) => [a];",
  )
  inspect(@ts_strip.strip("()\n: any => 1"), content="( \n    ) => 1")
  inspect(
    @ts_strip.strip("(a, b, c: D = [] as any/*c1*/)/*c2*/:\nany => 1"),
    content="(a, b, c    = []       /*c1*/        \n  ) => 1",
  )
  // Ternary must NOT be mistaken for arrow return type
  let tern = "const x = cond ? (a) : b;"
  inspect(@ts_strip.strip(tern) == tern, content="true")
}

///|
test "expr: trailing as/satisfies ASI semicolon protection (§5.2)" {
  inspect(
    @ts_strip.strip("foo as string/*trailing*/\n(1);"),
    content="foo;         /*trailing*/\n(1);",
  )
  inspect(
    @ts_strip.strip("foo satisfies string/*trailing*/\n[0];"),
    content="foo;                /*trailing*/\n[0];",
  )
  inspect(
    @ts_strip.strip("let car = 1 as number/*trailing*/\n(1);"),
    content="let car = 1;         /*trailing*/\n(1);",
  )
  // Binary continuation MUST NOT insert semicolon
  inspect(
    @ts_strip.strip("foo satisfies string/*trailing*/\n+ \"\";"),
    content="foo                 /*trailing*/\n+ \"\";",
  )
}

///|
test "stmt: control-flow single-statement body blanked starts with ';'" {
  inspect(
    @ts_strip.strip("if (true)\n  type foo = [];\nconsole.log(1);"),
    content="if (true)\n  ;             \nconsole.log(1);",
  )
}

///|
test "fn: this: T parameter and comma cleanup" {
  inspect(
    @ts_strip.strip("function f(this: Ctx) {}"),
    content="function f(         ) {}",
  )
  inspect(
    @ts_strip.strip(
      "function f(this: Ctx, a?: number, b: string = \"\") : boolean { return true; }",
    ),
    content="function f(           a         , b         = \"\")           { return true; }",
  )
}

///|
test "class: modifiers, contextual names, accessor, decorators, ASI (§5.3 & §6.1)" {
  inspect(
    @ts_strip.strip(
      "abstract class C<T> extends Base<T> implements I, J<T> {\n  public readonly x?: number = 1;\n  accessor y: string = \"a\";\n  override protected async m(): Promise<void> {}\n  abstract abs(): void;\n  declare prop: string;\n  [k: string]: unknown;\n}",
    ),
    content=(
      #|         class C    extends Base                       {
      #|                  x          = 1;
      #|  accessor y         = "a";
      #|                     async m()                {}
      #|  ;                    
      #|                       
      #|                       
      #|}
    ),
  )
  // Contextual member names preserved
  let ctx_cls = "class C { public = 1; readonly() {} override = 2; }"
  inspect(@ts_strip.strip(ctx_cls) == ctx_cls, content="true")
  // ASI §5.3.1: erased leading modifier before `[`, `*`, `in`, `instanceof`
  inspect(
    @ts_strip.strip(
      "class C {\n  g = 2\n  public [\"x\"] = 1\n  i = 4\n  private *gen() {}\n  k = 6\n  private in = 1\n}",
    ),
    content="class C {\n  g = 2\n  ;      [\"x\"] = 1\n  i = 4\n  ;       *gen() {}\n  k = 6\n  ;       in = 1\n}",
  )
  // ASI §5.3.2: uninitialized fields named `get`, `set`, `static`
  inspect(
    @ts_strip.strip(
      "class C {\n  get?\n  a() {}\n  set!: number\n  b(v) {}\n  static: number\n  c() {}\n}",
    ),
    content="class C {\n  get;\n  a() {}\n  set;        \n  b(v) {}\n  static;       \n  c() {}\n}",
  )
  // Stage 3 class decorator preserved, decorator on `declare class` blanked
  inspect(
    @ts_strip.strip("@(Object.freeze as any) class A {}"),
    content="@(Object.freeze       ) class A {}",
  )
  inspect(
    @ts_strip.strip("@(fn as any) declare class D {}"),
    content="                               ",
  )
}

///|
test "reject: parameter properties, parameter decorators, legacy <T>expr, precedence, ?? mixing, optional-chain instantiation" {
  let rejected = [
    "class C { constructor(public x: number) {} }", "class C { constructor(private readonly y: string) {} }",
    "class C { constructor(override z: number) {} }", "class C { method(@dec x: number) {} }",
    "const x = <string>\"test\";", "const x = 1 + 1 as number / 2;", "const x = 1 + 1 as any as number * 2;",
    "const x = 1 ** 1 as unknown ** 2;", "const x = a ?? b as any && c;", "const x = a || b satisfies any ?? c;",
    "a?.b<T>.c;", "a?.b!<T>.c;", "a?.b<T>[c];",
  ]
  for bad in rejected {
    try ignore(@ts_strip.strip(bad)) catch {
      UnsupportedSyntax(..) => ()
      err => fail("unexpected error for \{bad}: \{err}")
    } noraise {
      _ => fail("expected UnsupportedSyntax for \{bad}")
    }
  }
  // Safe counter-examples MUST succeed
  let allowed = [
    "const x = (1 + 1 as number) * 2;", "const x = 1 * 1 as number + 2;", "const x = 1 + 1 as number + 2;",
    "const x = (a ?? b as any) && c;", "const x = a ?? b as any ?? c;", "a?.b<T>;",
    "a?.b<T>?.c;", "a?.b<T>();", "(a?.b<T>).c;", "a.b<T>.c;",
  ]
  for ok in allowed {
    let out = @ts_strip.strip(ok)
    inspect(out.length() == ok.length(), content="true")
  }
}
