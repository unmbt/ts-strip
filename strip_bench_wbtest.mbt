///|
fn make_sample_ts(repeat : Int32) -> Bytes {
  let chunk =
    #|export interface User<T extends Record<string, unknown>> {
    #|  readonly id: number;
    #|  name: string;
    #|  meta?: T;
    #|}
    #|export type Result<T, E = Error> = { ok: true; value: T } | { ok: false; error: E };
    #|export class Service<T extends Record<string, unknown>> {
    #|  private readonly items: Array<User<T>> = [];
    #|  public add(user: User<T>): Result<number> {
    #|    this.items.push(user as User<T>);
    #|    return { ok: true, value: this.items.length } satisfies Result<number>;
    #|  }
    #|  public find(id: number): User<T> | undefined {
    #|    return this.items.find((u: User<T>): boolean => u.id === id);
    #|  }
    #|}
    #|
  let sb = StringBuilder()
  for _ in 0..<repeat {
    sb.write_string(chunk)
  }
  @utf8.encode(sb.to_string())
}

///|
fn make_sample_pure_js(repeat : Int32) -> Bytes {
  let chunk =
    #|export class Service {
    #|  items = [];
    #|  add(user) {
    #|    this.items.push(user);
    #|    return { ok: true, value: this.items.length };
    #|  }
    #|  find(id) {
    #|    return this.items.find((u) => u.id === id);
    #|  }
    #|}
    #|
  let sb = StringBuilder()
  for _ in 0..<repeat {
    sb.write_string(chunk)
  }
  @utf8.encode(sb.to_string())
}

///|
test "bench: strip_utf8 small (~1 KB TS)" (b : @bench.T) {
  let src = make_sample_ts(2)
  b.bench(() => b.keep(try! strip_utf8(src)))
}

///|
test "bench: strip_utf8 medium (~50 KB TS)" (b : @bench.T) {
  let src = make_sample_ts(100)
  b.bench(() => b.keep(try! strip_utf8(src)))
}

///|
test "bench: strip_utf8 large (~500 KB TS)" (b : @bench.T) {
  let src = make_sample_ts(1000)
  b.bench(() => b.keep(try! strip_utf8(src)))
}

///|
test "bench: strip_utf8 pure JS fast path (~50 KB JS)" (b : @bench.T) {
  let src = make_sample_pure_js(220)
  b.bench(() => b.keep(try! strip_utf8(src)))
}
