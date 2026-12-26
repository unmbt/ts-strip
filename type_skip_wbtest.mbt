///|
fn parse_single_type(src : String) -> TokenKind raise StripError {
  let p = Parser::new(@utf8.encode(src))
  p.lex.next_type_token()
  p.skip_type(allow_conditional=true, allow_return_predicate=true)
  p.lex.token_kind
}

///|
test "type_skip: primitives, literals, unions, intersections, leading |/&" {
  assert_true(parse_single_type("string | number & boolean") == Eof)
  assert_true(
    parse_single_type(
      "| 'a' | \"b\" | -1 | 10n | true | false | null | undefined",
    ) ==
    Eof,
  )
  assert_true(parse_single_type("& Foo & Bar<number>") == Eof)
  assert_true(parse_single_type("`prefix_${string | number}_suffix`") == Eof)
}

///|
test "type_skip: deep nested generics with >> and >>>" {
  assert_true(parse_single_type("Map<string, Array<Record<K, Set<V>>>>") == Eof)
  assert_true(parse_single_type("Foo<Bar<Baz>>=") == Eq)
}

///|
test "type_skip: conditional, infer extends, mapped types with as and +/-" {
  let complex =
    #|T extends Array<infer U extends Record<string, Map<K, V>>>
    #|  ? { -readonly [P in keyof U as `get_${P & string}`]-?: U[P] }
    #|  : never
  assert_true(parse_single_type(complex) == Eof)
}

///|
test "type_skip: tuples, labeled tuples, function and construct types" {
  assert_true(
    parse_single_type("[first: string, opt?: number, ...rest: boolean[]]") ==
    Eof,
  )
  assert_true(
    parse_single_type(
      "<const in out T extends Foo = Bar>(a: T, ...b: T[]) => Promise<T>",
    ) ==
    Eof,
  )
  assert_true(parse_single_type("abstract new <T>(x: T) => Instance<T>") == Eof)
  assert_true(parse_single_type("((a: number) => void) | string") == Eof)
}

///|
test "type_skip: typeof, keyof, readonly, unique, import type, predicates" {
  assert_true(
    parse_single_type(
      "keyof typeof import(\"./mod\", { with: { type: \"json\" } }).Foo<number>",
    ) ==
    Eof,
  )
  assert_true(parse_single_type("readonly unique symbol") == Eof)
  assert_true(parse_single_type("asserts x is Foo<Bar>") == Eof)
  assert_true(parse_single_type("this is Special") == Eof)
  assert_true(parse_single_type("x is string") == Eof)
}

///|
test "type_skip: object types with call, construct, index, computed, get/set" {
  let obj =
    #|{
    #|  readonly a?: number;
    #|  [key: string]: unknown;
    #|  [Symbol.iterator](): Iterator<number>;
    #|  <T>(x: T): T;
    #|  new (x: string): Foo;
    #|  get prop(): string;
    #|  set prop(v: string);
    #|}
  assert_true(parse_single_type(obj) == Eof)
}

///|
test "type_skip: indexed access does not cross newline" {
  assert_true(parse_single_type("string\n[0]") == LBracket)
}
