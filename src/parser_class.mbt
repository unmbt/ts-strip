///|
/// Parse one or more Stage 3 decorators (`@expr`).
/// Returns the byte start offset of the first `@`.
fn Parser::parse_decorators(self : Parser) -> Int32 raise StripError {
  let first_start = self.lex.token_start
  while self.lex.token_kind == At {
    self.advance(allow_regex=true)
    if self.lex.token_kind == LParen {
      // `@(expr)`
      self.advance(allow_regex=true)
      ignore(self.parse_expr(allow_in=true))
      if self.lex.token_kind == RParen {
        self.advance(allow_regex=false)
      }
    } else {
      // `@ident(.prop)* [<T>] [(args)]`
      if self.lex.token_kind.is_ident_or_keyword() {
        self.advance(allow_regex=false)
      }
      while self.lex.token_kind == Dot {
        self.advance(allow_regex=false)
        if self.lex.token_kind.is_ident_or_keyword() {
          self.advance(allow_regex=false)
        }
      }
      if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
        let lt_start = self.lex.token_start
        let gt_end = self.skip_type_arguments()
        self.lex.relex_normal(allow_regex=false)
        self.blank_span(lt_start, gt_end)
      }
      if self.lex.token_kind == LParen {
        ignore(self.parse_arg_list())
      }
    }
  }
  first_start
}

///|
/// Parse a binding pattern (`ident`, `{ a: b = def }`, `[a, ...b = def]`), stripping any
/// TS syntax inside computed property names and default value expressions.
/// Does NOT consume trailing `?`, `!`, or `: Type` (handled by the caller).
fn Parser::parse_binding_pattern(self : Parser) -> Unit raise StripError {
  self.enter_depth()
  match self.lex.token_kind {
    LBrace => {
      self.advance(allow_regex=true)
      while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
          continue
        }
        if self.lex.token_kind == DotDotDot {
          self.advance(allow_regex=true)
          self.parse_binding_pattern()
          if self.lex.token_kind == Comma {
            self.advance(allow_regex=true)
          }
          continue
        }
        // Property key (ident/keyword, string, number, or computed `[expr]`)
        if self.lex.token_kind == LBracket {
          self.advance(allow_regex=true)
          ignore(self.parse_assignment_expr(allow_in=true))
          if self.lex.token_kind == RBracket {
            self.advance(allow_regex=true)
          }
        } else if self.lex.token_kind == String ||
          self.lex.token_kind == Number ||
          self.lex.token_kind.is_ident_or_keyword() {
          self.advance(allow_regex=true)
        } else {
          break
        }
        // `: nestedPattern` (renaming, NOT a type annotation!)
        if self.lex.token_kind == Colon {
          self.advance(allow_regex=true)
          self.parse_binding_pattern()
        }
        // `= defaultValue`
        if self.lex.token_kind == Eq {
          self.advance(allow_regex=true)
          ignore(self.parse_assignment_expr(allow_in=true))
        }
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
        } else {
          break
        }
      }
      if self.lex.token_kind == RBrace {
        self.advance(allow_regex=true)
      }
    }
    LBracket => {
      self.advance(allow_regex=true)
      while self.lex.token_kind != RBracket && self.lex.token_kind != Eof {
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
          continue
        }
        if self.lex.token_kind == DotDotDot {
          self.advance(allow_regex=true)
        }
        self.parse_binding_pattern()
        if self.lex.token_kind == Eq {
          self.advance(allow_regex=true)
          ignore(self.parse_assignment_expr(allow_in=true))
        }
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
        } else {
          break
        }
      }
      if self.lex.token_kind == RBracket {
        self.advance(allow_regex=true)
      }
    }
    k if k.is_ident_or_keyword() => self.advance(allow_regex=true)
    _ => {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected binding identifier or pattern",
      )
    }
  }
  self.leave_depth()
}

///|
/// Parse a function/method/arrow/constructor parameter list `( ... )`.
/// Handles:
/// - Explicit `this: T` (including trailing `,` erasure)
/// - Optional `?` and `: Type` annotations (after binding patterns, before `= default`)
/// - Rejects constructor parameter properties (`public`/`private`/`protected`/`readonly`/`override`)
/// - Rejects legacy parameter decorators (`@dec x`)
/// Expects current token is `(`. Returns byte offset of the closing `)`.
fn Parser::parse_param_list(
  self : Parser,
  is_constructor~ : Bool,
) -> Int32 raise StripError {
  self.enter_depth()
  if self.lex.token_kind != LParen {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '(' for parameter list",
    )
  }
  self.advance(allow_regex=true)
  let mut is_first = true
  while self.lex.token_kind != RParen && self.lex.token_kind != Eof {
    // Reject legacy parameter decorators: `method(@dec x: number)`
    if self.lex.token_kind == At {
      self.leave_depth()
      raise unsupported_syntax(
        self.lex.src,
        self.lex.token_start,
        "Parameter decorators are not supported",
      )
    }
    // Check explicit `this: Type` as first parameter
    if is_first && self.lex.token_kind == KwThis {
      let this_start = self.lex.token_start
      self.advance(allow_regex=true)
      let mut this_end = self.lex.prev_token_end
      if self.lex.token_kind == Colon {
        self.lex.next_type_token()
        self.skip_type(allow_conditional=true, allow_return_predicate=false)
        this_end = self.lex.prev_token_end
        self.lex.relex_normal(allow_regex=true)
      }
      if self.lex.token_kind == Comma {
        this_end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      self.blank_span(this_start, this_end)
      is_first = false
      continue
    }
    is_first = false
    // Check constructor parameter properties (`public`/`private`/`protected`/`readonly`/`override`)
    if is_constructor {
      match self.lex.token_kind {
        KwPublic | KwPrivate | KwProtected | KwReadonly | KwOverride => {
          let mod_offset = self.lex.token_start
          let snap = self.save()
          self.advance(allow_regex=true)
          // Only a parameter property if NOT followed by `,`, `)`, `:`, `?`, `=`
          if self.lex.token_kind != Comma &&
            self.lex.token_kind != RParen &&
            self.lex.token_kind != Colon &&
            self.lex.token_kind != Question &&
            self.lex.token_kind != Eq {
            self.leave_depth()
            raise unsupported_syntax(
              self.lex.src,
              mod_offset,
              "Constructor parameter properties are not supported",
            )
          }
          self.restore(snap)
        }
        _ => ()
      }
    }
    if self.lex.token_kind == DotDotDot {
      self.advance(allow_regex=true)
    }
    self.parse_binding_pattern()
    // Optional `?` and `: Type` (blank separately so comments between `?` and `:` are preserved)
    if self.lex.token_kind == Question {
      let q_start = self.lex.token_start
      let q_end = self.lex.token_end
      self.advance(allow_regex=true)
      self.blank_span(q_start, q_end)
    }
    if self.lex.token_kind == Colon {
      let colon_start = self.lex.token_start
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      let type_end = self.lex.prev_token_end
      self.lex.relex_normal(allow_regex=true)
      self.blank_span(colon_start, type_end)
    }
    // Optional `= defaultExpr`
    if self.lex.token_kind == Eq {
      self.advance(allow_regex=true)
      ignore(self.parse_assignment_expr(allow_in=true))
    }
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    } else {
      break
    }
  }
  if self.lex.token_kind != RParen {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected ')' closing parameter list",
    )
  }
  let close_paren_start = self.lex.token_start
  self.advance(allow_regex=true)
  self.leave_depth()
  close_paren_start
}

///|
/// Parse a function/method/arrow body `{ ... }` resetting `semicolon_needed = false`
/// (preserving `"use strict"` directive prologues inside function bodies!).
fn Parser::parse_function_body(
  self : Parser,
  allow_regex_after~ : Bool = true,
) -> Int32 raise StripError {
  self.enter_depth()
  if self.lex.token_kind != LBrace {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '{' for function body",
    )
  }
  self.advance(allow_regex=true)
  self.parse_statement_list(stop_at_rbrace=true, is_directive_scope=true)
  let end = if self.lex.token_kind == RBrace {
    let e = self.lex.token_end
    self.advance(allow_regex=allow_regex_after)
    e
  } else {
    self.lex.prev_token_end
  }
  self.leave_depth()
  end
}

///|
/// Parse `[<T>](params)[: ReturnType] { body }` for functions and methods.
/// Applies Rule §5.4.1 (multi-line `<T>\n(` -> `(\n `).
fn Parser::parse_method_signature_and_body(
  self : Parser,
  is_constructor~ : Bool,
  allow_regex_after~ : Bool = true,
) -> Int32 raise StripError {
  let mut has_tp = false
  let mut lt_start = 0
  let mut gt_end = 0
  if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
    has_tp = true
    lt_start = self.lex.token_start
    gt_end = self.skip_type_parameters()
    self.lex.relex_normal(allow_regex=true)
  }
  let open_paren_start = self.lex.token_start
  if has_tp {
    if has_cr_or_lf(self.lex.src, lt_start, open_paren_start) {
      push_blank_start_with(self.edits, lt_start, gt_end, b'(')
      push_blank(self.edits, open_paren_start, open_paren_start + 1)
    } else {
      push_blank(self.edits, lt_start, gt_end)
    }
  }
  ignore(self.parse_param_list(is_constructor~))
  if self.lex.token_kind == Colon {
    let colon_start = self.lex.token_start
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=true)
    let ret_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
    self.blank_span(colon_start, ret_end)
  }
  self.parse_function_body(allow_regex_after~)
}

///|
/// Parse a function declaration or function expression (starting at `KwFunction`).
fn Parser::parse_function_expr_or_decl(
  self : Parser,
  is_decl~ : Bool,
) -> Int32 raise StripError {
  // Consume `function`
  self.advance(allow_regex=true)
  if self.lex.token_kind == Star {
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind.is_ident_or_keyword() {
    self.advance(allow_regex=true)
  }
  self.parse_method_signature_and_body(
    is_constructor=false,
    allow_regex_after=is_decl,
  )
}

///|
/// Parse a `class` declaration or expression (starting at `KwClass`).
/// Note: leading `abstract` / `@decorators` are handled by the caller.
fn Parser::parse_class(
  self : Parser,
  is_decl~ : Bool,
) -> Int32 raise StripError {
  self.enter_depth()
  // Consume `class`
  self.advance(allow_regex=true)
  // Optional class name (not `extends` or `implements`)
  if self.lex.token_kind != KwExtends &&
    self.lex.token_kind != KwImplements &&
    self.lex.token_kind != Lt &&
    self.lex.token_kind != LBrace &&
    self.lex.token_kind.is_ident_or_keyword() {
    self.advance(allow_regex=true)
  }
  // Optional class type parameters `<T>`
  if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
    let lt_start = self.lex.token_start
    let gt_end = self.skip_type_parameters()
    self.lex.relex_normal(allow_regex=true)
    self.blank_span(lt_start, gt_end)
  }
  // Optional `extends BaseExpr<T>`
  if self.lex.token_kind == KwExtends {
    self.advance(allow_regex=true)
    // Parse heritage expression (primary + member/call/new/typeArgs without consuming `{` or `implements`)
    ignore(self.parse_class_extends_expr())
  }
  // Optional `implements I<T>, J<U>`
  if self.lex.token_kind == KwImplements {
    let impl_start = self.lex.token_start
    self.lex.next_type_token()
    for ;; {
      if !self.lex.token_kind.is_ident_or_keyword() {
        break
      }
      self.lex.next_type_token()
      while self.lex.token_kind == Dot {
        self.lex.next_type_token()
        if self.lex.token_kind.is_ident_or_keyword() {
          self.lex.next_type_token()
        }
      }
      if self.lex.token_kind == Lt && !self.lex.has_line_terminator_before {
        ignore(self.skip_type_arguments())
      }
      if self.lex.token_kind == Comma {
        self.lex.next_type_token()
      } else {
        break
      }
    }
    let impl_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
    self.blank_span(impl_start, impl_end)
  }
  if self.lex.token_kind != LBrace {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '{' for class body",
    )
  }
  let end = self.parse_class_body(allow_regex_after=is_decl)
  self.leave_depth()
  end
}

///|
/// Parse the `extends` expression of a class (e.g., `extends Base<T>`, `extends (fn() as any)`).
fn Parser::parse_class_extends_expr(self : Parser) -> ExprInfo raise StripError {
  let mut info = if self.lex.token_kind == KwNew {
    self.parse_new_expr()
  } else {
    self.parse_primary_expr()
  }
  for ;; {
    match self.lex.token_kind {
      LBrace | KwImplements => break
      Dot => {
        self.advance(allow_regex=false)
        if self.lex.token_kind.is_ident_or_keyword() ||
          self.lex.token_kind == PrivateIdent {
          info = ExprInfo::primary(
            self.lex.token_end,
            is_optional_chain=info.is_optional_chain,
          )
          self.advance(allow_regex=false)
        }
      }
      QuestionDot => {
        self.advance(allow_regex=true)
        match self.lex.token_kind {
          LParen =>
            info = ExprInfo::primary(
              self.parse_arg_list(),
              is_optional_chain=true,
            )
          LBracket => {
            self.advance(allow_regex=true)
            ignore(self.parse_expr(allow_in=true))
            if self.lex.token_kind == RBracket {
              info = ExprInfo::primary(
                self.lex.token_end,
                is_optional_chain=true,
              )
              self.advance(allow_regex=false)
            }
          }
          k if k.is_ident_or_keyword() || k == PrivateIdent => {
            info = ExprInfo::primary(self.lex.token_end, is_optional_chain=true)
            self.advance(allow_regex=false)
          }
          _ => ()
        }
      }
      LBracket => {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        if self.lex.token_kind == RBracket {
          info = ExprInfo::primary(
            self.lex.token_end,
            is_optional_chain=info.is_optional_chain,
          )
          self.advance(allow_regex=false)
        }
      }
      LParen =>
        info = ExprInfo::primary(
          self.parse_arg_list(),
          is_optional_chain=info.is_optional_chain,
        )
      Bang if !self.lex.has_line_terminator_before => {
        let s = self.lex.token_start
        let e = self.lex.token_end
        self.blank_span(s, e)
        self.advance(allow_regex=false)
        info = ExprInfo::primary(e, is_optional_chain=info.is_optional_chain)
      }
      Lt | LtLt => {
        let lt_start = self.lex.token_start
        let gt_end = self.skip_type_arguments()
        self.lex.relex_normal(allow_regex=false)
        self.blank_span(lt_start, gt_end)
        info = ExprInfo::primary(gt_end)
      }
      _ => break
    }
  }
  info
}

///|
fn is_ts_class_member_modifier(k : TokenKind) -> Bool {
  match k {
    KwAbstract
    | KwDeclare
    | KwOverride
    | KwPrivate
    | KwProtected
    | KwPublic
    | KwReadonly => true
    _ => false
  }
}

///|
fn is_class_member_name_follower(k : TokenKind) -> Bool {
  match k {
    Eq
    | Semicolon
    | LParen
    | Colon
    | Question
    | Bang
    | Lt
    | LtLt
    | RBrace
    | Eof => true
    _ => false
  }
}

///|
/// Parse a class body `{ ... }` handling all TS modifiers, ASI hazards (§5.3),
/// abstract/declare/overload/index members, constructors, static blocks, and Stage 3 `accessor` / `@dec`.
fn Parser::parse_class_body(
  self : Parser,
  allow_regex_after~ : Bool = true,
) -> Int32 raise StripError {
  self.enter_depth()
  // Consume `{`
  self.advance(allow_regex=true)
  let mut semicolon_needed = true
  while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == Semicolon {
      self.advance(allow_regex=true)
      semicolon_needed = false
      continue
    }
    let member_start = self.lex.token_start
    // 1. Optional leading Stage 3 decorators
    let mut had_js_prefix = false
    if self.lex.token_kind == At {
      had_js_prefix = true
      ignore(self.parse_decorators())
    }
    // 2. Scan modifiers (both TS erased modifiers and JS kept modifiers)
    let mut is_ambient_or_abstract = false
    let mut first_erased_mod_edit_idx = -1
    let mut has_any_erased_mod = false
    let mut first_mod_was_ts = false
    let mut seen_any_mod = had_js_prefix
    let mut is_static_block = false
    for ;; {
      let k = self.lex.token_kind
      if is_ts_class_member_modifier(k) {
        let mod_start = self.lex.token_start
        let mod_end = self.lex.token_end
        let snap = self.save()
        self.advance(allow_regex=true)
        if is_class_member_name_follower(self.lex.token_kind) {
          self.restore(snap)
          break
        }
        if k == KwAbstract || k == KwDeclare {
          is_ambient_or_abstract = true
        }
        if !seen_any_mod {
          first_mod_was_ts = true
          seen_any_mod = true
        }
        if !has_any_erased_mod {
          first_erased_mod_edit_idx = self.edits.length()
          has_any_erased_mod = true
        }
        self.blank_span(mod_start, mod_end)
        continue
      }
      if k == KwStatic {
        let snap = self.save()
        self.advance(allow_regex=true)
        if self.lex.token_kind == LBrace {
          // Static initialization block: `static { ... }`
          is_static_block = true
          break
        }
        if is_class_member_name_follower(self.lex.token_kind) {
          self.restore(snap)
          break
        }
        seen_any_mod = true
        had_js_prefix = true
        continue
      }
      if k == KwAsync {
        let snap = self.save()
        self.advance(allow_regex=true)
        if self.lex.has_line_terminator_before ||
          is_class_member_name_follower(self.lex.token_kind) {
          self.restore(snap)
          break
        }
        seen_any_mod = true
        had_js_prefix = true
        continue
      }
      if k == KwAccessor {
        let snap = self.save()
        self.advance(allow_regex=true)
        if self.lex.has_line_terminator_before ||
          is_class_member_name_follower(self.lex.token_kind) {
          self.restore(snap)
          break
        }
        seen_any_mod = true
        had_js_prefix = true
        continue
      }
      if k == KwGet || k == KwSet {
        let snap = self.save()
        self.advance(allow_regex=true)
        if is_class_member_name_follower(self.lex.token_kind) {
          self.restore(snap)
          break
        }
        seen_any_mod = true
        had_js_prefix = true
        continue
      }
      break
    }
    if is_static_block {
      ignore(self.parse_function_body())
      semicolon_needed = false
      continue
    }
    // 3. Index signature: `[key: string]: T;`
    if self.lex.token_kind == LBracket {
      let snap = self.save()
      self.lex.next_type_token()
      if self.lex.token_kind.is_ident_or_keyword() {
        self.lex.next_type_token()
        if self.lex.token_kind == Colon {
          // Definitely an index signature!
          self.lex.next_type_token()
          self.skip_type(allow_conditional=true, allow_return_predicate=false)
          if self.lex.token_kind == RBracket {
            self.lex.next_type_token()
          }
          if self.lex.token_kind == Colon {
            self.lex.next_type_token()
            self.skip_type(allow_conditional=true, allow_return_predicate=false)
          }
          let mut end = self.lex.prev_token_end
          self.lex.relex_normal(allow_regex=true)
          if self.lex.token_kind == Semicolon {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          self.blank_stmt(member_start, end, semicolon_needed)
          semicolon_needed = false
          continue
        }
      }
      self.restore(snap)
    }
    // 4. Check generator `*`
    let mut is_generator = false
    if self.lex.token_kind == Star {
      is_generator = true
      self.advance(allow_regex=true)
    }
    // 5. Member name (save info for ASI guards §5.3.1 and §5.3.2!)
    let mut is_computed = false
    let mut is_in_or_instanceof = false
    let mut is_unquoted_get_set_static = false
    let mut is_constructor = false
    match self.lex.token_kind {
      LBracket => {
        is_computed = true
        if !is_ambient_or_abstract {
          self.advance(allow_regex=true)
          ignore(self.parse_assignment_expr(allow_in=true))
          if self.lex.token_kind == RBracket {
            self.advance(allow_regex=true)
          }
        } else {
          // Ambient computed key: skip balanced `[...]`
          self.advance(allow_regex=true)
          let mut bal = 1
          while bal > 0 && self.lex.token_kind != Eof {
            if self.lex.token_kind == LBracket {
              bal += 1
            } else if self.lex.token_kind == RBracket {
              bal -= 1
            }
            self.advance(allow_regex=true)
          }
        }
      }
      String | Number | PrivateIdent => self.advance(allow_regex=true)
      KwIn | KwInstanceof => {
        is_in_or_instanceof = true
        self.advance(allow_regex=true)
      }
      KwGet | KwSet | KwStatic => {
        is_unquoted_get_set_static = true
        self.advance(allow_regex=true)
      }
      KwConstructor => {
        is_constructor = !had_js_prefix
        self.advance(allow_regex=true)
      }
      k if k.is_ident_or_keyword() => self.advance(allow_regex=true)
      _ => {
        // Safety advance to avoid infinite loop
        self.advance(allow_regex=true)
        continue
      }
    }
    // Apply §5.3.1 ASI guard on erased leading TS modifier before `[`, `*`, `in`, `instanceof`
    if !is_ambient_or_abstract &&
      semicolon_needed &&
      first_mod_was_ts &&
      first_erased_mod_edit_idx >= 0 &&
      (is_computed || is_generator || is_in_or_instanceof) {
      self.patch_edit_start_semi(first_erased_mod_edit_idx)
    }
    // Optional `?` or `!` after member name
    let mut has_q_or_bang = false
    let mut q_or_bang_start = -1
    let mut q_or_bang_end = -1
    if self.lex.token_kind == Question || self.lex.token_kind == Bang {
      has_q_or_bang = true
      q_or_bang_start = self.lex.token_start
      q_or_bang_end = self.lex.token_end
      self.advance(allow_regex=true)
    }
    // 6. Distinguish Method / Constructor vs Field
    if self.lex.token_kind == Lt ||
      self.lex.token_kind == LtLt ||
      self.lex.token_kind == LParen {
      // Method or constructor (could be abstract, ambient, overload, or real implementation!)
      if is_ambient_or_abstract {
        if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
          ignore(self.skip_type_parameters())
          self.lex.relex_normal(allow_regex=true)
        }
        let mut end = self.skip_balanced_parens_raw()
        if self.lex.token_kind == Colon {
          self.lex.next_type_token()
          self.skip_type(allow_conditional=true, allow_return_predicate=true)
          end = self.lex.prev_token_end
          self.lex.relex_normal(allow_regex=true)
        }
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        self.blank_stmt(member_start, end, semicolon_needed)
        semicolon_needed = false
        continue
      }
      // Check for method/constructor overload signature (no `{` body)
      let sig_snap = self.save()
      let is_overload = try {
        if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
          ignore(self.skip_type_parameters())
          self.lex.relex_normal(allow_regex=true)
        }
        ignore(self.skip_balanced_parens_raw())
        if self.lex.token_kind == Colon {
          self.lex.next_type_token()
          self.skip_type(allow_conditional=true, allow_return_predicate=true)
          self.lex.relex_normal(allow_regex=true)
        }
        self.lex.token_kind != LBrace
      } catch {
        _ => false
      }
      if is_overload {
        let mut end = self.lex.prev_token_end
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        self.blank_stmt(member_start, end, semicolon_needed)
        semicolon_needed = false
        continue
      }
      // Real method / constructor implementation!
      self.restore(sig_snap)
      if has_q_or_bang {
        self.blank_span(q_or_bang_start, q_or_bang_end)
      }
      ignore(self.parse_method_signature_and_body(is_constructor~))
      semicolon_needed = true
      continue
    }
    // 7. Class Field / Property (`[? | !] [: Type] [= init] [;]`)
    let mut colon_start = -1
    let mut type_end = -1
    if self.lex.token_kind == Colon {
      colon_start = self.lex.token_start
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      type_end = self.lex.prev_token_end
      self.lex.relex_normal(allow_regex=true)
    }
    if is_ambient_or_abstract {
      let mut end = if type_end >= 0 {
        type_end
      } else if has_q_or_bang {
        q_or_bang_end
      } else {
        self.lex.prev_token_end
      }
      if self.lex.token_kind == Eq {
        self.advance(allow_regex=true)
        let init_info = self.parse_assignment_expr(allow_in=true)
        end = init_info.end
      }
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      self.blank_stmt(member_start, end, semicolon_needed)
      semicolon_needed = false
      continue
    }
    let has_init = self.lex.token_kind == Eq
    // Apply §5.3.2 ASI guard: uninitialized field named `get`, `set`, or `static` with `?`/`!`/`: T`
    let need_field_semi = !has_init &&
      is_unquoted_get_set_static &&
      (has_q_or_bang || colon_start >= 0)
    if has_q_or_bang {
      if need_field_semi {
        push_blank_start_with(self.edits, q_or_bang_start, q_or_bang_end, b';')
      } else {
        self.blank_span(q_or_bang_start, q_or_bang_end)
      }
    }
    if colon_start >= 0 {
      if need_field_semi && !has_q_or_bang {
        push_blank_start_with(self.edits, colon_start, type_end, b';')
      } else {
        self.blank_span(colon_start, type_end)
      }
    }
    let mut field_end = if type_end >= 0 {
      type_end
    } else if has_q_or_bang {
      q_or_bang_end
    } else {
      self.lex.prev_token_end
    }
    let mut init_trailing_as = -1
    if has_init {
      self.advance(allow_regex=true)
      let init_info = self.parse_assignment_expr(allow_in=true)
      field_end = init_info.end
      init_trailing_as = init_info.trailing_as_edit_idx
    }
    if self.lex.token_kind == Semicolon {
      field_end = self.lex.token_end
      self.advance(allow_regex=true)
      semicolon_needed = false
    } else if init_trailing_as >= 0 {
      self.patch_edit_start_semi(init_trailing_as)
      semicolon_needed = false
    } else {
      semicolon_needed = !need_field_semi &&
        field_end > 0 &&
        self.lex.src[field_end - 1] != b';'
    }
  }
  let end = if self.lex.token_kind == RBrace {
    let e = self.lex.token_end
    self.advance(allow_regex=allow_regex_after)
    e
  } else {
    self.lex.prev_token_end
  }
  self.leave_depth()
  end
}
