///|
/// Maximum parser recursion depth. Chosen so worst-case expression/param
/// nesting (~7 Wasm debug frames per +2 depth) stays comfortably within
/// ARM64 (macOS) V8 Wasm call stack limits while keeping ample headroom
/// above real-world deeply nested code (e.g. 185+ nested parens).
let max_nesting_depth : Int32 = 320

///|
fn Parser::enter_depth(self : Parser) -> Unit raise StripError {
  self.depth += 1
  if self.depth > max_nesting_depth {
    self.depth_exceeded = true
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Maximum nesting depth exceeded",
    )
  }
}

///|
fn Parser::leave_depth(self : Parser) -> Unit {
  self.depth -= 1
}

///|
/// Skip balanced tokens inside `{ ... }`, `[ ... ]`, or `( ... )` in type mode.
fn Parser::skip_balanced_type_tokens(
  self : Parser,
  open_kind : TokenKind,
  close_kind : TokenKind,
) -> Unit raise StripError {
  self.enter_depth()
  if self.lex.token_kind != open_kind {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected opening delimiter in type",
    )
  }
  self.lex.next_type_token()
  let mut balance = 1
  while balance > 0 {
    match self.lex.token_kind {
      Eof => {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Unterminated delimiter in type",
        )
      }
      k if k == open_kind => {
        balance += 1
        self.lex.next_type_token()
      }
      k if k == close_kind => {
        balance -= 1
        self.lex.next_type_token()
      }
      _ => self.lex.next_type_token()
    }
  }
  self.leave_depth()
}

///|
/// True if `k` cannot start a nested prefix type after `keyof` / `readonly` / `unique`.
fn is_type_terminator_or_op(k : TokenKind) -> Bool {
  match k {
    Eof
    | Semicolon
    | Comma
    | RParen
    | RBracket
    | RBrace
    | Gt
    | Pipe
    | Amp
    | Eq
    | Question
    | Colon
    | Arrow
    | Dot => true
    _ => false
  }
}

///|
/// Parse and skip a TypeScript type parameter list: `<const in out T extends U = V, ...>`.
/// Expects current token to be `<` (or `<<` which is re-lexed to `<`).
/// Leaves lexer positioned on the token AFTER `>` (in type mode); returns `gt_end` byte offset.
fn Parser::skip_type_parameters(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  if self.lex.token_kind == LtLt ||
    self.lex.token_kind == LtEq ||
    self.lex.token_kind == LtLtEq {
    self.lex.relex_as_type_token()
  }
  if self.lex.token_kind != Lt {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '<' for type parameters",
    )
  }
  self.lex.next_type_token()
  while self.lex.token_kind != Gt && self.lex.token_kind != Eof {
    // Optional variance/const modifiers: `const`, `in`, `out`
    // Only treat as modifier if followed by another ident/keyword that is NOT `extends`, `=`, `,`, `>`
    for ;; {
      match self.lex.token_kind {
        KwConst | KwIn | KwOut => {
          let snap = self.lex.save()
          self.lex.next_type_token()
          if self.lex.token_kind.is_ident_or_keyword() &&
            self.lex.token_kind != KwExtends {
            // Confirm it was a modifier and continue checking for more modifiers (e.g. `const in out T`)
            continue
          } else {
            self.lex.restore(snap)
            break
          }
        }
        _ => break
      }
    }
    if !self.lex.token_kind.is_ident_or_keyword() {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected type parameter name",
      )
    }
    self.lex.next_type_token()
    if self.lex.token_kind == KwExtends {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
    }
    if self.lex.token_kind == Eq {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
    }
    if self.lex.token_kind == Comma {
      self.lex.next_type_token()
    } else {
      break
    }
  }
  if self.lex.token_kind != Gt {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '>' closing type parameters",
    )
  }
  let gt_end = self.lex.token_end
  self.lex.next_type_token()
  self.leave_depth()
  gt_end
}

///|
/// Parse and skip a TypeScript type argument list: `<T, U, ...>`.
/// Expects current token to be `<` (or `<<` which is re-lexed to `<`).
/// Leaves lexer positioned on the token AFTER `>` (in type mode); returns `gt_end` byte offset.
fn Parser::skip_type_arguments(self : Parser) -> Int32 raise StripError {
  let lt_start = self.lex.token_start
  if self.has_failed_type_args(lt_start) {
    raise unexpected_token(self.lex.src, lt_start, "Failed type argument list")
  }
  self.enter_depth()
  errdefer (if !self.depth_exceeded { self.mark_failed_type_args(lt_start) })
  if self.lex.token_kind == LtLt ||
    self.lex.token_kind == LtEq ||
    self.lex.token_kind == LtLtEq {
    self.lex.relex_as_type_token()
  }
  if self.lex.token_kind != Lt {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '<' for type arguments",
    )
  }
  self.lex.next_type_token()
  if self.lex.token_kind == Gt {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Empty type argument list",
    )
  }
  for ;; {
    self.skip_type(allow_conditional=true, allow_return_predicate=false)
    if self.lex.token_kind == Comma {
      self.lex.next_type_token()
      if self.lex.token_kind == Gt {
        // Type arguments do not allow trailing comma (distinguishes `<T,>(x) => x`)
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Unexpected trailing comma in type arguments",
        )
      }
    } else {
      break
    }
  }
  if self.lex.token_kind != Gt {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '>' closing type arguments",
    )
  }
  let gt_end = self.lex.token_end
  self.lex.next_type_token()
  self.leave_depth()
  gt_end
}

///|
/// Parse and skip a function-type or method-signature parameter list: `(a: T, ...b: U[])`.
/// Expects current token to be `(`. Leaves lexer on token after `)` (in type mode).
fn Parser::skip_type_param_list(self : Parser) -> Unit raise StripError {
  self.enter_depth()
  if self.lex.token_kind != LParen {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '(' for parameter list in type",
    )
  }
  self.lex.next_type_token()
  while self.lex.token_kind != RParen && self.lex.token_kind != Eof {
    if self.lex.token_kind == DotDotDot {
      self.lex.next_type_token()
    }
    // Optional modifiers inside signature param (rare, e.g. readonly)
    while self.lex.token_kind == KwPublic ||
          self.lex.token_kind == KwPrivate ||
          self.lex.token_kind == KwProtected ||
          self.lex.token_kind == KwReadonly {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == Colon ||
        self.lex.token_kind == Question ||
        self.lex.token_kind == Comma ||
        self.lex.token_kind == RParen {
        self.lex.restore(snap)
        break
      }
    }
    // Binding name: ident/keyword, `{ ... }`, or `[ ... ]`
    match self.lex.token_kind {
      LBrace => self.skip_balanced_type_tokens(LBrace, RBrace)
      LBracket => self.skip_balanced_type_tokens(LBracket, RBracket)
      k if k == KwThis || k.is_contextual_ident() => self.lex.next_type_token()
      _ => {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected parameter name in type",
        )
      }
    }
    if self.lex.token_kind == Question {
      self.lex.next_type_token()
    }
    if self.lex.token_kind == Colon {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
    }
    if self.lex.token_kind == Comma {
      self.lex.next_type_token()
    } else {
      break
    }
  }
  if self.lex.token_kind != RParen {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected ')' closing type parameter list",
    )
  }
  self.lex.next_type_token()
  self.leave_depth()
}

///|
/// Parse and skip `import("pkg" [, { with: ... }]) [.QualifiedName] [<TypeArgs>]`.
fn Parser::skip_import_type(self : Parser) -> Unit raise StripError {
  self.enter_depth()
  // Consume `import`
  self.lex.next_type_token()
  if self.lex.token_kind != LParen {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '(' after import in type",
    )
  }
  self.skip_balanced_type_tokens(LParen, RParen)
  while self.lex.token_kind == Dot {
    self.lex.next_type_token()
    if !self.lex.token_kind.is_ident_or_keyword() {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected identifier after '.' in import type",
      )
    }
    self.lex.next_type_token()
  }
  if self.lex.token_kind == Lt && !self.lex.has_line_terminator_before {
    ignore(self.skip_type_arguments())
  }
  self.leave_depth()
}

///|
/// Parse and skip an object type literal or mapped type `{ ... }`.
fn Parser::skip_object_type(self : Parser) -> Unit raise StripError {
  self.enter_depth()
  // Consume `{`
  self.lex.next_type_token()
  while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == Semicolon || self.lex.token_kind == Comma {
      self.lex.next_type_token()
      continue
    }
    // Check mapped type with explicit +/- before `readonly`
    if self.lex.token_kind == Plus || self.lex.token_kind == Minus {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == KwReadonly {
        self.lex.next_type_token()
        if self.lex.token_kind == LBracket {
          self.skip_mapped_type_tail()
          continue
        }
      }
      self.lex.restore(snap)
    }
    // Check construct signature: `[abstract] new [<T>](...) : Ret`
    if self.lex.token_kind == KwAbstract {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == KwNew {
        self.lex.next_type_token()
        if self.lex.token_kind == Lt || self.lex.token_kind == LParen {
          if self.lex.token_kind == Lt {
            ignore(self.skip_type_parameters())
          }
          self.skip_type_param_list()
          if self.lex.token_kind == Colon {
            self.lex.next_type_token()
            self.skip_type(allow_conditional=true, allow_return_predicate=true)
          }
          continue
        }
      }
      self.lex.restore(snap)
    }
    if self.lex.token_kind == KwNew {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == Lt || self.lex.token_kind == LParen {
        if self.lex.token_kind == Lt {
          ignore(self.skip_type_parameters())
        }
        self.skip_type_param_list()
        if self.lex.token_kind == Colon {
          self.lex.next_type_token()
          self.skip_type(allow_conditional=true, allow_return_predicate=true)
        }
        continue
      }
      self.lex.restore(snap)
    }
    // Check call signature: `<T>(...) : Ret` or `(...) : Ret`
    if self.lex.token_kind == Lt || self.lex.token_kind == LParen {
      if self.lex.token_kind == Lt {
        ignore(self.skip_type_parameters())
      }
      self.skip_type_param_list()
      if self.lex.token_kind == Colon {
        self.lex.next_type_token()
        self.skip_type(allow_conditional=true, allow_return_predicate=true)
      }
      continue
    }
    // Optional `readonly` modifier (not a property named `readonly`)
    if self.lex.token_kind == KwReadonly {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == Colon ||
        self.lex.token_kind == Question ||
        self.lex.token_kind == LParen ||
        self.lex.token_kind == Lt ||
        self.lex.token_kind == Semicolon ||
        self.lex.token_kind == Comma ||
        self.lex.token_kind == RBrace {
        self.lex.restore(snap)
      }
    }
    // Bracketed member: mapped type `[K in T]`, index signature `[k: string]`, or computed prop `[expr]`
    if self.lex.token_kind == LBracket {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind.is_ident_or_keyword() {
        self.lex.next_type_token()
        if self.lex.token_kind == KwIn {
          // Mapped type! Restore to `[` and run mapped type parser
          self.lex.restore(snap)
          self.skip_mapped_type_tail()
          continue
        }
        if self.lex.token_kind == Colon {
          // Index signature: `[key: KeyType]: ValType`
          self.lex.next_type_token()
          self.skip_type(allow_conditional=true, allow_return_predicate=false)
          if self.lex.token_kind != RBracket {
            self.leave_depth()
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Expected ']' in index signature",
            )
          }
          self.lex.next_type_token()
          if self.lex.token_kind == Colon {
            self.lex.next_type_token()
            self.skip_type(allow_conditional=true, allow_return_predicate=false)
          }
          continue
        }
      }
      // Computed property name `[expr]`
      self.lex.restore(snap)
      self.skip_balanced_type_tokens(LBracket, RBracket)
      self.skip_object_type_member_tail()
      continue
    }
    // Optional `get` / `set` accessor prefix in object type
    if self.lex.token_kind == KwGet || self.lex.token_kind == KwSet {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == Colon ||
        self.lex.token_kind == Question ||
        self.lex.token_kind == LParen ||
        self.lex.token_kind == Lt ||
        self.lex.token_kind == Semicolon ||
        self.lex.token_kind == Comma ||
        self.lex.token_kind == RBrace {
        self.lex.restore(snap)
      }
    }
    // Property or method name
    match self.lex.token_kind {
      String | Number => self.lex.next_type_token()
      LBracket => self.skip_balanced_type_tokens(LBracket, RBracket)
      k if k.is_ident_or_keyword() => self.lex.next_type_token()
      _ => {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected member name in object type",
        )
      }
    }
    self.skip_object_type_member_tail()
  }
  if self.lex.token_kind != RBrace {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '}' closing object type",
    )
  }
  self.lex.next_type_token()
  self.leave_depth()
}

///|
fn Parser::skip_mapped_type_tail(self : Parser) -> Unit raise StripError {
  // Current token is `[`
  self.lex.next_type_token()
  if !self.lex.token_kind.is_ident_or_keyword() {
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected key parameter in mapped type",
    )
  }
  self.lex.next_type_token()
  if self.lex.token_kind != KwIn {
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected 'in' in mapped type",
    )
  }
  self.lex.next_type_token()
  self.skip_type(allow_conditional=true, allow_return_predicate=false)
  if self.lex.token_kind == KwAs {
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=false)
  }
  if self.lex.token_kind != RBracket {
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected ']' in mapped type",
    )
  }
  self.lex.next_type_token()
  if self.lex.token_kind == Plus || self.lex.token_kind == Minus {
    self.lex.next_type_token()
  }
  if self.lex.token_kind == Question {
    self.lex.next_type_token()
  }
  if self.lex.token_kind == Colon {
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=false)
  }
}

///|
fn Parser::skip_object_type_member_tail(self : Parser) -> Unit raise StripError {
  if self.lex.token_kind == Question {
    self.lex.next_type_token()
  }
  if self.lex.token_kind == Lt {
    ignore(self.skip_type_parameters())
    self.skip_type_param_list()
    if self.lex.token_kind == Colon {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=true)
    }
  } else if self.lex.token_kind == LParen {
    self.skip_type_param_list()
    if self.lex.token_kind == Colon {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=true)
    }
  } else if self.lex.token_kind == Colon {
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=false)
  }
}

///|
/// Parse and skip a tuple type `[A, label?: B, ...rest: C[]]`.
fn Parser::skip_tuple_type(self : Parser) -> Unit raise StripError {
  self.enter_depth()
  // Consume `[`
  self.lex.next_type_token()
  while self.lex.token_kind != RBracket && self.lex.token_kind != Eof {
    if self.lex.token_kind == DotDotDot {
      self.lex.next_type_token()
    }
    // Check labeled tuple element: `ident [?] :`
    if self.lex.token_kind.is_ident_or_keyword() {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind == Question {
        self.lex.next_type_token()
      }
      if self.lex.token_kind == Colon {
        self.lex.next_type_token()
      } else {
        self.lex.restore(snap)
      }
    }
    self.skip_type(allow_conditional=true, allow_return_predicate=false)
    if self.lex.token_kind == Question {
      self.lex.next_type_token()
    }
    if self.lex.token_kind == Comma {
      self.lex.next_type_token()
    } else {
      break
    }
  }
  if self.lex.token_kind != RBracket {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected ']' closing tuple type",
    )
  }
  self.lex.next_type_token()
  self.leave_depth()
}

///|
/// Parse and skip a primary type expression.
/// Depth is bounded by the enclosing `skip_type` and every recursive child (`skip_type`,
/// `skip_tuple_type`, `skip_object_type`, `skip_import_type`, `skip_type_arguments`).
fn Parser::skip_primary_type(self : Parser) -> Unit raise StripError {
  match self.lex.token_kind {
    KwAny
    | KwUnknown
    | KwNever
    | KwVoid
    | KwUndefined
    | KwNull
    | KwBoolean
    | KwNumber
    | KwString
    | KwSymbol
    | KwBigint
    | KwObject
    | KwThis
    | KwIntrinsic
    | KwTrue
    | KwFalse
    | String
    | Number
    | TemplateNoSub => self.lex.next_type_token()
    Minus | Plus => {
      self.lex.next_type_token()
      if self.lex.token_kind != Number {
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected numeric literal after sign in type",
        )
      }
      self.lex.next_type_token()
    }
    TemplateHead => {
      self.lex.next_type_token()
      for ;; {
        self.skip_type(allow_conditional=true, allow_return_predicate=false)
        if self.lex.token_kind == TemplateMiddle {
          self.lex.next_type_token()
        } else if self.lex.token_kind == TemplateTail {
          self.lex.next_type_token()
          break
        } else {
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected template literal continuation in type",
          )
        }
      }
    }
    KwImport => self.skip_import_type()
    LParen => {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      if self.lex.token_kind != RParen {
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected ')' closing parenthesized type",
        )
      }
      self.lex.next_type_token()
    }
    LBracket => self.skip_tuple_type()
    LBrace => self.skip_object_type()
    k if k.is_contextual_ident() => {
      self.lex.next_type_token()
      while self.lex.token_kind == Dot {
        self.lex.next_type_token()
        if !self.lex.token_kind.is_ident_or_keyword() {
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected identifier after '.' in type name",
          )
        }
        self.lex.next_type_token()
      }
      if self.lex.token_kind == Lt && !self.lex.has_line_terminator_before {
        ignore(self.skip_type_arguments())
      }
    }
    _ =>
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected token in type expression",
      )
  }
}

///|
/// Parse and skip postfix array/indexed-access operators: `T[]`, `T[K]`.
fn Parser::skip_postfix_type(self : Parser) -> Unit raise StripError {
  self.skip_primary_type()
  while self.lex.token_kind == LBracket && !self.lex.has_line_terminator_before {
    self.lex.next_type_token()
    if self.lex.token_kind == RBracket {
      self.lex.next_type_token()
    } else {
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      if self.lex.token_kind != RBracket {
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected ']' closing indexed access type",
        )
      }
      self.lex.next_type_token()
    }
  }
}

///|
/// Parse and skip prefix type operators: `keyof`, `readonly`, `unique`, `infer`, `typeof`.
fn Parser::skip_prefix_type(self : Parser) -> Unit raise StripError {
  // Consume chained `keyof` / `readonly` / `unique` iteratively (no recursion depth burn).
  for ;; {
    match self.lex.token_kind {
      KwKeyof | KwReadonly | KwUnique => {
        let snap = self.lex.save()
        self.lex.next_type_token()
        if is_type_terminator_or_op(self.lex.token_kind) {
          self.lex.restore(snap)
          break
        }
      }
      _ => break
    }
  }
  match self.lex.token_kind {
    KwInfer => {
      let snap = self.lex.save()
      self.lex.next_type_token()
      if self.lex.token_kind.is_ident_or_keyword() &&
        !is_type_terminator_or_op(self.lex.token_kind) {
        self.lex.next_type_token()
        if self.lex.token_kind == KwExtends {
          let ext_snap = self.save()
          self.lex.next_type_token()
          try
            self.skip_type(
              allow_conditional=false,
              allow_return_predicate=false,
            )
          catch {
            err => {
              self.restore(ext_snap)
              if self.depth_exceeded {
                raise err
              }
            }
          } noraise {
            _ => ()
          }
        }
      } else {
        self.lex.restore(snap)
        self.skip_postfix_type()
      }
    }
    KwTypeof => {
      self.lex.next_type_token()
      if self.lex.token_kind == KwImport {
        self.skip_import_type()
      } else {
        if !self.lex.token_kind.is_ident_or_keyword() {
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected identifier after 'typeof' in type",
          )
        }
        self.lex.next_type_token()
        while self.lex.token_kind == Dot {
          self.lex.next_type_token()
          if !self.lex.token_kind.is_ident_or_keyword() {
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Expected identifier after '.' in typeof type",
            )
          }
          self.lex.next_type_token()
        }
        if self.lex.token_kind == Lt && !self.lex.has_line_terminator_before {
          ignore(self.skip_type_arguments())
        }
      }
      // Allow indexed access on `typeof x[K]`
      while self.lex.token_kind == LBracket &&
            !self.lex.has_line_terminator_before {
        self.lex.next_type_token()
        if self.lex.token_kind == RBracket {
          self.lex.next_type_token()
        } else {
          self.skip_type(allow_conditional=true, allow_return_predicate=false)
          if self.lex.token_kind != RBracket {
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Expected ']' after typeof indexed access",
            )
          }
          self.lex.next_type_token()
        }
      }
    }
    _ => self.skip_postfix_type()
  }
}

///|
fn Parser::skip_intersection_type(self : Parser) -> Unit raise StripError {
  if self.lex.token_kind == Amp {
    self.lex.next_type_token()
  }
  self.skip_prefix_type()
  while self.lex.token_kind == Amp {
    self.lex.next_type_token()
    self.skip_prefix_type()
  }
}

///|
fn Parser::skip_union_type(self : Parser) -> Unit raise StripError {
  if self.lex.token_kind == Pipe {
    self.lex.next_type_token()
  }
  self.skip_intersection_type()
  while self.lex.token_kind == Pipe {
    self.lex.next_type_token()
    self.skip_intersection_type()
  }
}

///|
/// Parse and skip any TypeScript type expression (through TS 5.8).
/// Expects lexer to already be positioned on the first token of the type (in type mode).
/// Leaves lexer on the first token AFTER the type (in type mode), with `prev_token_end`
/// equal to the exact byte offset at the end of the type.
fn Parser::skip_type(
  self : Parser,
  allow_conditional~ : Bool,
  allow_return_predicate~ : Bool,
  allow_function_type~ : Bool = true,
) -> Unit raise StripError {
  self.enter_depth()
  // 1. Constructor type: `[abstract] new [<T>](...) => Ret`
  if allow_function_type && self.lex.token_kind == KwAbstract {
    let snap = self.lex.save()
    self.lex.next_type_token()
    if allow_function_type && self.lex.token_kind == KwNew {
      self.lex.next_type_token()
      if self.lex.token_kind == Lt {
        ignore(self.skip_type_parameters())
      }
      self.skip_type_param_list()
      if self.lex.token_kind != Arrow {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected '=>' in constructor type",
        )
      }
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=true)
      self.leave_depth()
      return
    }
    self.lex.restore(snap)
  }
  if allow_function_type && self.lex.token_kind == KwNew {
    self.lex.next_type_token()
    if self.lex.token_kind == Lt {
      ignore(self.skip_type_parameters())
    }
    self.skip_type_param_list()
    if self.lex.token_kind != Arrow {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected '=>' in constructor type",
      )
    }
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=true)
    self.leave_depth()
    return
  }
  // 2. Generic function type: `<T>(...) => Ret`
  if allow_function_type && self.lex.token_kind == Lt {
    ignore(self.skip_type_parameters())
    self.skip_type_param_list()
    if self.lex.token_kind != Arrow {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected '=>' in generic function type",
      )
    }
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=true)
    self.leave_depth()
    return
  }
  // 3. Non-generic function type: `(Params) => Ret` (disambiguated from `(Type)`)
  if allow_function_type && self.lex.token_kind == LParen {
    let start_pos = self.lex.token_start
    if !self.has_failed_fn_type(start_pos) {
      let snap = self.save()
      let is_fn_type = try {
        self.skip_type_param_list()
        self.lex.token_kind == Arrow
      } catch {
        err => {
          if self.depth_exceeded {
            self.restore(snap)
            raise err
          }
          false
        }
      }
      if is_fn_type {
        self.lex.next_type_token()
        self.skip_type(allow_conditional=true, allow_return_predicate=true)
        self.leave_depth()
        return
      }
      self.restore(snap)
      self.mark_failed_fn_type(start_pos)
    }
  }
  // 4. `asserts x [is Type]` return type predicate
  if allow_return_predicate && self.lex.token_kind == KwAsserts {
    let snap = self.lex.save()
    self.lex.next_type_token()
    if !self.lex.has_line_terminator_before &&
      (
        self.lex.token_kind == KwThis ||
        self.lex.token_kind.is_contextual_ident()
      ) &&
      !is_type_terminator_or_op(self.lex.token_kind) {
      self.lex.next_type_token()
      if self.lex.token_kind == KwIs && !self.lex.has_line_terminator_before {
        self.lex.next_type_token()
        self.skip_type(allow_conditional=true, allow_return_predicate=false)
      }
      self.leave_depth()
      return
    }
    self.lex.restore(snap)
  }
  // 5. `x is Type` return type predicate (check simple `this`/`ident` followed by `is`)
  if allow_return_predicate &&
    (self.lex.token_kind == KwThis || self.lex.token_kind.is_contextual_ident()) {
    let snap = self.lex.save()
    self.lex.next_type_token()
    if self.lex.token_kind == KwIs && !self.lex.has_line_terminator_before {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      self.leave_depth()
      return
    }
    self.lex.restore(snap)
  }
  // 6. Union / Intersection / Prefix / Postfix / Primary
  self.skip_union_type()
  // 7. Conditional type: `T extends U ? X : Y`
  if allow_conditional && self.lex.token_kind == KwExtends {
    let snap = self.save()
    self.lex.next_type_token()
    let ok = try {
      self.skip_type(allow_conditional=false, allow_return_predicate=false)
      self.lex.token_kind == Question
    } catch {
      err => {
        if self.depth_exceeded {
          self.restore(snap)
          raise err
        }
        false
      }
    }
    if ok {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      if self.lex.token_kind != Colon {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected ':' in conditional type",
        )
      }
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
    } else {
      self.restore(snap)
    }
  }
  self.leave_depth()
}
