///|
/// Lightweight value metadata returned by the AST-free expression scanner (zero heap allocation).
priv struct ExprInfo {
  end : Int32
  /// Index into `parser.edits` of the first edit in a trailing `as`/`satisfies` chain, or `-1`.
  trailing_as_edit_idx : Int32
  /// Minimum binary precedence inside an unparenthesized expression (`100` for primary/unary/paren).
  unwrapped_min_prec : Int32
  unwrapped_has_coalesce : Bool
  unwrapped_has_logical : Bool
  unwrapped_has_exp : Bool
  has_assertion : Bool
  is_optional_chain : Bool
  is_bare_string_lit : Bool
}

///|
fn ExprInfo::primary(
  end : Int32,
  is_bare_string_lit~ : Bool = false,
  is_optional_chain~ : Bool = false,
) -> ExprInfo {
  {
    end,
    trailing_as_edit_idx: -1,
    unwrapped_min_prec: 100,
    unwrapped_has_coalesce: false,
    unwrapped_has_logical: false,
    unwrapped_has_exp: false,
    has_assertion: false,
    is_optional_chain,
    is_bare_string_lit,
  }
}

///|
/// Patch a previously recorded `Blank` edit at `edit_idx` so its first byte becomes `;`.
fn Parser::patch_edit_start_semi(self : Parser, edit_idx : Int32) -> Unit {
  if edit_idx < 0 || edit_idx >= self.edits.length() {
    return
  }
  let e = self.edits[edit_idx]
  if e.start < e.end {
    self.edits[edit_idx] = {
      start: e.start,
      end: e.start + 1,
      kind: ReplaceByte(b';'),
    }
    if e.start + 1 < e.end {
      self.edits.push({ start: e.start + 1, end: e.end, kind: Blank, })
    }
  }
}

///|
/// Return binary operator precedence (4..15), or 0 if not a binary operator.
fn binary_op_prec(k : TokenKind, allow_in : Bool) -> Int32 {
  match k {
    QuestionQuestion => 4
    PipePipe => 5
    AmpAmp => 6
    Pipe => 7
    Caret => 8
    Amp => 9
    EqEq | BangEq | EqEqEq | BangEqEq => 10
    Lt | LtEq | Gt | GtEq | KwInstanceof => 11
    KwIn => if allow_in { 11 } else { 0 }
    LtLt | GtGt | GtGtGt => 12
    Plus | Minus => 13
    Star | Slash | Percent => 14
    StarStar => 15
    _ => 0
  }
}

///|
fn is_assign_op(k : TokenKind) -> Bool {
  match k {
    Eq
    | PlusEq
    | MinusEq
    | StarEq
    | StarStarEq
    | SlashEq
    | PercentEq
    | LtLtEq
    | GtGtEq
    | GtGtGtEq
    | AmpEq
    | CaretEq
    | PipeEq
    | AmpAmpEq
    | PipePipeEq
    | QuestionQuestionEq => true
    _ => false
  }
}

///|
/// Parse a comma-separated sequence expression `a, b, c`.
fn Parser::parse_expr(
  self : Parser,
  allow_in~ : Bool,
) -> ExprInfo raise StripError {
  let mut info = self.parse_assignment_expr(allow_in~)
  while self.lex.token_kind == Comma {
    self.advance(allow_regex=true)
    let rhs = self.parse_assignment_expr(allow_in~)
    info = {
      ..ExprInfo::primary(rhs.end),
      trailing_as_edit_idx: rhs.trailing_as_edit_idx,
    }
  }
  info
}

///|
/// Parse an assignment, yield, arrow, or conditional expression.
fn Parser::parse_assignment_expr(
  self : Parser,
  allow_in~ : Bool,
) -> ExprInfo raise StripError {
  self.enter_depth()
  // `yield [*] [expr]`
  if self.lex.token_kind == KwYield {
    let yield_end = self.lex.token_end
    self.advance(allow_regex=true)
    if self.lex.has_line_terminator_before ||
      self.lex.token_kind == Semicolon ||
      self.lex.token_kind == RParen ||
      self.lex.token_kind == RBracket ||
      self.lex.token_kind == RBrace ||
      self.lex.token_kind == Comma ||
      self.lex.token_kind == Colon ||
      self.lex.token_kind == Eof {
      self.leave_depth()
      return ExprInfo::primary(yield_end)
    }
    if self.lex.token_kind == Star {
      self.advance(allow_regex=true)
    }
    let rhs = self.parse_assignment_expr(allow_in~)
    self.leave_depth()
    return {
      ..ExprInfo::primary(rhs.end),
      trailing_as_edit_idx: rhs.trailing_as_edit_idx,
    }
  }
  // Single-parameter unparenthesized arrow: `ident => body` or `async ident => body`
  if self.lex.token_kind == KwAsync {
    let snap = self.save()
    self.advance(allow_regex=true)
    if !self.lex.has_line_terminator_before {
      if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
        // `async <T>(...)[: Ret] => body`
        match self.try_parse_generic_arrow(allow_in~) {
          Some(info) => {
            self.leave_depth()
            return info
          }
          None => self.restore(snap)
        }
      } else if self.lex.token_kind == LParen {
        // `async (params)[: Ret] => body`
        match self.try_parse_paren_arrow(allow_in~) {
          Some(info) => {
            self.leave_depth()
            return info
          }
          None => self.restore(snap)
        }
      } else if self.lex.token_kind.is_contextual_ident() {
        self.advance(allow_regex=false)
        if self.lex.token_kind == Arrow && !self.lex.has_line_terminator_before {
          self.advance(allow_regex=true)
          let info = self.parse_arrow_body(allow_in~)
          self.leave_depth()
          return info
        }
        self.restore(snap)
      } else {
        self.restore(snap)
      }
    } else {
      self.restore(snap)
    }
  }
  if self.lex.token_kind.is_contextual_ident() {
    let snap = self.save()
    self.advance(allow_regex=false)
    if self.lex.token_kind == Arrow && !self.lex.has_line_terminator_before {
      self.advance(allow_regex=true)
      let info = self.parse_arrow_body(allow_in~)
      self.leave_depth()
      return info
    }
    self.restore(snap)
  }
  // Parse conditional / binary expression
  let left = self.parse_binary_expr(4, allow_in~)
  // Assignment operators
  if is_assign_op(self.lex.token_kind) {
    self.advance(allow_regex=true)
    let rhs = self.parse_assignment_expr(allow_in~)
    self.leave_depth()
    return {
      ..ExprInfo::primary(rhs.end),
      trailing_as_edit_idx: rhs.trailing_as_edit_idx,
    }
  }
  // Ternary conditional `? consequent : alternate`
  if self.lex.token_kind == Question {
    self.advance(allow_regex=true)
    ignore(self.parse_assignment_expr(allow_in=true))
    if self.lex.token_kind == Colon {
      self.advance(allow_regex=true)
      let alt = self.parse_assignment_expr(allow_in~)
      self.leave_depth()
      return {
        ..ExprInfo::primary(alt.end),
        trailing_as_edit_idx: alt.trailing_as_edit_idx,
      }
    }
  }
  self.leave_depth()
  left
}

///|
/// Pratt binary expression scanner handling `as`/`satisfies`, precedence safety (§5.6),
/// and `??` + `&&`/`||` mixing safety (§5.6).
fn Parser::parse_binary_expr(
  self : Parser,
  min_prec : Int32,
  allow_in~ : Bool,
) -> ExprInfo raise StripError {
  let mut left = self.parse_unary_expr()
  for ;; {
    // Handle `as Type` and `satisfies Type` at relational precedence (11), no LineTerminator before
    if !self.lex.has_line_terminator_before &&
      (self.lex.token_kind == KwAs || self.lex.token_kind == KwSatisfies) &&
      11 >= min_prec {
      let is_as = self.lex.token_kind == KwAs
      let as_start = left.end
      let kw_offset = self.lex.token_start
      self.lex.next_type_token()
      if is_as && self.lex.token_kind == KwConst {
        // `expr as const`
        let end = self.lex.token_end
        self.lex.next_type_token()
        self.lex.relex_normal(allow_regex=false)
        let edit_idx = self.edits.length()
        self.blank_span(as_start, end)
        let trail = if left.trailing_as_edit_idx >= 0 {
          left.trailing_as_edit_idx
        } else {
          edit_idx
        }
        left = {
          end,
          trailing_as_edit_idx: trail,
          unwrapped_min_prec: left.unwrapped_min_prec,
          unwrapped_has_coalesce: left.unwrapped_has_coalesce,
          unwrapped_has_logical: left.unwrapped_has_logical,
          unwrapped_has_exp: left.unwrapped_has_exp,
          has_assertion: true,
          is_optional_chain: false,
          is_bare_string_lit: left.is_bare_string_lit,
        }
        ignore(kw_offset)
        continue
      }
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      let as_end = self.lex.prev_token_end
      self.lex.relex_normal(allow_regex=false)
      let edit_idx = self.edits.length()
      self.blank_span(as_start, as_end)
      let trail = if left.trailing_as_edit_idx >= 0 {
        left.trailing_as_edit_idx
      } else {
        edit_idx
      }
      left = {
        end: as_end,
        trailing_as_edit_idx: trail,
        unwrapped_min_prec: left.unwrapped_min_prec,
        unwrapped_has_coalesce: left.unwrapped_has_coalesce,
        unwrapped_has_logical: left.unwrapped_has_logical,
        unwrapped_has_exp: left.unwrapped_has_exp,
        has_assertion: true,
        is_optional_chain: false,
        is_bare_string_lit: left.is_bare_string_lit,
      }
      continue
    }
    let op = self.lex.token_kind
    let prec = binary_op_prec(op, allow_in)
    if prec == 0 || prec < min_prec {
      break
    }
    let op_offset = self.lex.token_start
    // Safety Rule A (§5.6): Precedence-changing binary operator after unparenthesized `as`/`satisfies`
    if left.has_assertion && left.unwrapped_min_prec < 100 {
      if prec > left.unwrapped_min_prec ||
        (
          prec == left.unwrapped_min_prec &&
          (op == StarStar || left.unwrapped_has_exp)
        ) {
        raise unsupported_syntax(
          self.lex.src,
          op_offset,
          "Type assertion changes binary operator precedence; add parentheses",
        )
      }
    }
    // Safety Rule B (§5.6): Mixing `??` with `&&`/`||` across `as`/`satisfies`
    if left.has_assertion {
      if op == QuestionQuestion && left.unwrapped_has_logical {
        raise unsupported_syntax(
          self.lex.src,
          op_offset,
          "Cannot mix '??' with '&&' or '||' across type assertion without parentheses",
        )
      }
      if (op == AmpAmp || op == PipePipe) && left.unwrapped_has_coalesce {
        raise unsupported_syntax(
          self.lex.src,
          op_offset,
          "Cannot mix '??' with '&&' or '||' across type assertion without parentheses",
        )
      }
    }
    self.advance(allow_regex=true)
    let next_min = if op == StarStar { prec } else { prec + 1 }
    let right = self.parse_binary_expr(next_min, allow_in~)
    // Check Rule B on combined left + op + right when assertion occurred on either side
    let any_assert = left.has_assertion || right.has_assertion
    if any_assert {
      if op == QuestionQuestion &&
        (left.unwrapped_has_logical || right.unwrapped_has_logical) {
        raise unsupported_syntax(
          self.lex.src,
          op_offset,
          "Cannot mix '??' with '&&' or '||' across type assertion without parentheses",
        )
      }
      if (op == AmpAmp || op == PipePipe) &&
        (left.unwrapped_has_coalesce || right.unwrapped_has_coalesce) {
        raise unsupported_syntax(
          self.lex.src,
          op_offset,
          "Cannot mix '??' with '&&' or '||' across type assertion without parentheses",
        )
      }
    }
    let min_p = if prec < left.unwrapped_min_prec {
      prec
    } else {
      left.unwrapped_min_prec
    }
    let min_p2 = if right.unwrapped_min_prec < min_p {
      right.unwrapped_min_prec
    } else {
      min_p
    }
    left = {
      end: right.end,
      trailing_as_edit_idx: right.trailing_as_edit_idx,
      unwrapped_min_prec: min_p2,
      unwrapped_has_coalesce: left.unwrapped_has_coalesce ||
      right.unwrapped_has_coalesce ||
      op == QuestionQuestion,
      unwrapped_has_logical: left.unwrapped_has_logical ||
      right.unwrapped_has_logical ||
      op == AmpAmp ||
      op == PipePipe,
      unwrapped_has_exp: left.unwrapped_has_exp ||
      right.unwrapped_has_exp ||
      op == StarStar,
      has_assertion: any_assert,
      is_optional_chain: false,
      is_bare_string_lit: false,
    }
  }
  left
}

///|
/// Parse prefix unary operators (`!`, `~`, `+`, `-`, `++`, `--`, `typeof`, `void`, `delete`, `await`)
/// and `new` / postfix expressions.
fn Parser::parse_unary_expr(self : Parser) -> ExprInfo raise StripError {
  match self.lex.token_kind {
    Bang
    | Tilde
    | Plus
    | Minus
    | PlusPlus
    | MinusMinus
    | KwTypeof
    | KwVoid
    | KwDelete => {
      self.enter_depth()
      self.advance(allow_regex=true)
      let inner = self.parse_unary_expr()
      self.leave_depth()
      return {
        ..ExprInfo::primary(inner.end),
        trailing_as_edit_idx: inner.trailing_as_edit_idx,
      }
    }
    KwAwait => {
      // `await` can be a unary operator OR an identifier in non-async contexts
      let snap = self.save()
      let kw_end = self.lex.token_end
      self.advance(allow_regex=true)
      // If followed by binary/statement terminator/`.`/`(`/`[`/etc., `await` is an identifier!
      match self.lex.token_kind {
        Semicolon
        | Comma
        | RParen
        | RBracket
        | RBrace
        | Colon
        | Question
        | Dot
        | QuestionDot
        | Eq
        | EqEq
        | EqEqEq
        | BangEq
        | BangEqEq
        | AmpAmp
        | PipePipe
        | QuestionQuestion
        | KwAs
        | KwSatisfies
        | Eof => {
          self.restore(snap)
          return self.parse_postfix_expr()
        }
        _ => {
          self.enter_depth()
          let inner = self.parse_unary_expr()
          self.leave_depth()
          ignore(kw_end)
          return {
            ..ExprInfo::primary(inner.end),
            trailing_as_edit_idx: inner.trailing_as_edit_idx,
          }
        }
      }
    }
    _ => self.parse_postfix_expr()
  }
}

///|
/// Parse `new Target<T>(args)` or primary + postfix operators (`.`, `?.`, `[...]`, `(...)`,
/// `` `...` ``, `<T>`, `!`, `++`, `--`).
fn Parser::parse_postfix_expr(self : Parser) -> ExprInfo raise StripError {
  let mut info = if self.lex.token_kind == KwNew {
    self.parse_new_expr()
  } else {
    self.parse_primary_expr()
  }
  info = self.parse_postfix_tail(info)
  info
}

///|
/// Parse `new` expression (including `new.target` and `new Foo<T>(args)`).
fn Parser::parse_new_expr(self : Parser) -> ExprInfo raise StripError {
  self.enter_depth()
  // Consume `new`
  self.advance(allow_regex=true)
  if self.lex.token_kind == Dot {
    // `new.target`
    self.advance(allow_regex=false)
    let end = if self.lex.token_kind.is_ident_or_keyword() {
      let e = self.lex.token_end
      self.advance(allow_regex=false)
      e
    } else {
      self.lex.prev_token_end
    }
    self.leave_depth()
    return ExprInfo::primary(end)
  }
  let mut target = if self.lex.token_kind == KwNew {
    self.parse_new_expr()
  } else {
    self.parse_primary_expr()
  }
  // Consume member access, `!`, `<TypeArgs>`, tagged templates on constructor target
  for ;; {
    match self.lex.token_kind {
      Dot => {
        self.advance(allow_regex=false)
        if self.lex.token_kind.is_ident_or_keyword() ||
          self.lex.token_kind == PrivateIdent {
          target = ExprInfo::primary(self.lex.token_end)
          self.advance(allow_regex=false)
        }
      }
      LBracket => {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        if self.lex.token_kind == RBracket {
          target = ExprInfo::primary(self.lex.token_end)
          self.advance(allow_regex=false)
        }
      }
      Bang if !self.lex.has_line_terminator_before => {
        let bang_start = self.lex.token_start
        let bang_end = self.lex.token_end
        self.blank_span(bang_start, bang_end)
        self.advance(allow_regex=false)
        target = ExprInfo::primary(bang_end)
      }
      Lt | LtLt =>
        match self.try_parse_expr_type_args(is_new_target=true) {
          Some(gt_end) => {
            target = ExprInfo::primary(gt_end)
            if self.lex.token_kind == LParen {
              let call_end = self.parse_arg_list()
              self.leave_depth()
              return ExprInfo::primary(call_end)
            }
          }
          None => break
        }
      LParen => {
        let call_end = self.parse_arg_list()
        self.leave_depth()
        return ExprInfo::primary(call_end)
      }
      TemplateNoSub => {
        target = ExprInfo::primary(self.lex.token_end)
        self.advance(allow_regex=false)
      }
      TemplateHead => {
        let end = self.parse_template_literal()
        target = ExprInfo::primary(end)
      }
      _ => break
    }
  }
  self.leave_depth()
  target
}

///|
/// True if `next` after `>` in `expr<T>` is a valid successor for a non-call instantiation expression.
fn is_valid_instantiation_successor(lex : Lexer, gt_end : Int32) -> Bool {
  // Never match if `=` or `>` immediately touched `>` (i.e. `>=`, `>>`, `>>>`!)
  if lex.token_start == gt_end &&
    (
      lex.token_kind == Eq ||
      lex.token_kind == Gt ||
      lex.token_kind == GtEq ||
      lex.token_kind == GtGt ||
      lex.token_kind == GtGtGt
    ) {
    return false
  }
  match lex.token_kind {
    LParen
    | TemplateNoSub
    | TemplateHead
    | Dot
    | QuestionDot
    | LBracket
    | Semicolon
    | Comma
    | RParen
    | RBracket
    | RBrace
    | Colon
    | Question
    | EqEq
    | EqEqEq
    | BangEq
    | BangEqEq
    | AmpAmp
    | PipePipe
    | QuestionQuestion
    | Eof => true
    KwAs | KwSatisfies => !lex.has_line_terminator_before
    _ =>
      if lex.has_line_terminator_before {
        // ASI line break: valid if next token starts a new statement / keyword that can't be RHS of `>`
        match lex.token_kind {
          KwConst
          | KwLet
          | KwVar
          | KwUsing
          | KwFunction
          | KwClass
          | KwInterface
          | KwType
          | KwDeclare
          | KwNamespace
          | KwEnum
          | KwImport
          | KwExport
          | KwReturn
          | KwIf
          | KwElse
          | KwFor
          | KwWhile
          | KwDo
          | KwSwitch
          | KwTry
          | KwCatch
          | KwFinally
          | KwThrow
          | KwBreak
          | KwContinue
          | KwDebugger
          | KwWith
          | At => true
          _ => false
        }
      } else {
        false
      }
  }
}

///|
/// Non-recursive O(n) pre-check confirming that `<` at `lt_start` has a matching
/// top-level `>` before `;`, `Eof`, or an unmatched closing delimiter.
/// Marks all unmatched top-level `<` offsets encountered in `failed_type_args` so
/// long flat comparison chains like `a < v0 < v1 < ... < v500;` never recurse
/// into `skip_type_arguments` or trigger `max_nesting_depth`.
fn Parser::has_matching_gt_for_type_args(self : Parser) -> Bool {
  let snap = self.lex.save()
  let lt_stack : Array[Int32] = []
  let ok = try {
    if self.lex.token_kind == LtLt ||
      self.lex.token_kind == LtEq ||
      self.lex.token_kind == LtLtEq {
      self.lex.relex_as_type_token()
    }
    if self.lex.token_kind != Lt {
      self.lex.restore(snap)
      return false
    }
    lt_stack.push(self.lex.token_start)
    let mut paren_bal = 0
    let mut brace_bal = 0
    let mut bracket_bal = 0
    let mut matched = false
    for ;; {
      self.lex.next_type_token()
      match self.lex.token_kind {
        Eof => break
        LParen => paren_bal += 1
        RParen => if paren_bal > 0 { paren_bal -= 1 } else { break }
        LBrace => brace_bal += 1
        RBrace => if brace_bal > 0 { brace_bal -= 1 } else { break }
        LBracket => bracket_bal += 1
        RBracket => if bracket_bal > 0 { bracket_bal -= 1 } else { break }
        Semicolon =>
          if paren_bal == 0 && brace_bal == 0 && bracket_bal == 0 {
            break
          }
        Lt =>
          if paren_bal == 0 && brace_bal == 0 && bracket_bal == 0 {
            lt_stack.push(self.lex.token_start)
          }
        Gt =>
          if paren_bal == 0 && brace_bal == 0 && bracket_bal == 0 {
            ignore(lt_stack.pop())
            if lt_stack.is_empty() {
              matched = true
              break
            }
          }
        _ => ()
      }
    }
    matched
  } catch {
    // Let the real parser surface any lexer error (e.g. unterminated string) at the right site.
    _ => true
  }
  self.lex.restore(snap)
  if !ok {
    for pos in lt_stack {
      self.mark_failed_type_args(pos)
    }
  }
  ok
}

///|
/// Speculatively parse `<TypeArgs>` in expression postfix position (e.g. `fn<T>(x)`,
/// `tag<T>\`...\``, `const f = id<T>;`, `new C<T>()`).
/// If valid, blanks `[lt_start, gt_end)` and leaves lexer on next token (normal mode, `regex_allowed = false`),
/// returning `Some(gt_end)`. Otherwise restores snapshot cleanly and returns `None`.
fn Parser::try_parse_expr_type_args(
  self : Parser,
  is_new_target~ : Bool,
) -> Int32? raise StripError {
  let lt_start = self.lex.token_start
  if self.has_failed_type_args(lt_start) {
    return None
  }
  if !self.has_matching_gt_for_type_args() {
    return None
  }
  let snap = self.save()
  let gt_end = self.skip_type_arguments() catch {
    err => {
      self.restore(snap)
      if self.depth_exceeded {
        raise err
      }
      self.mark_failed_type_args(lt_start)
      return None
    }
  }
  // Check immediately before relexing: did `=` or `>` touch `gt_end` (`>=`, `>>`)?
  if self.lex.token_start == gt_end &&
    (self.lex.token_kind == Eq || self.lex.token_kind == Gt) {
    self.restore(snap)
    self.mark_failed_type_args(lt_start)
    return None
  }
  self.lex.relex_normal(allow_regex=false)
  let valid = if is_new_target {
    self.lex.token_kind == LParen ||
    is_valid_instantiation_successor(self.lex, gt_end)
  } else {
    is_valid_instantiation_successor(self.lex, gt_end)
  }
  if !valid {
    self.restore(snap)
    self.mark_failed_type_args(lt_start)
    return None
  }
  self.blank_span(lt_start, gt_end)
  Some(gt_end)
}

///|
/// Continue scanning postfix operators on `base`.
fn Parser::parse_postfix_tail(
  self : Parser,
  base : ExprInfo,
) -> ExprInfo raise StripError {
  let mut info = base
  for ;; {
    match self.lex.token_kind {
      Dot => {
        self.advance(allow_regex=false)
        if self.lex.token_kind.is_ident_or_keyword() ||
          self.lex.token_kind == PrivateIdent {
          info = {
            ..ExprInfo::primary(
              self.lex.token_end,
              is_optional_chain=info.is_optional_chain,
            ),
          }
          self.advance(allow_regex=false)
        }
      }
      QuestionDot => {
        self.advance(allow_regex=true)
        match self.lex.token_kind {
          LParen => {
            let end = self.parse_arg_list()
            info = ExprInfo::primary(end, is_optional_chain=true)
          }
          LBracket => {
            self.advance(allow_regex=true)
            ignore(self.parse_expr(allow_in=true))
            let end = if self.lex.token_kind == RBracket {
              let e = self.lex.token_end
              self.advance(allow_regex=false)
              e
            } else {
              self.lex.prev_token_end
            }
            info = ExprInfo::primary(end, is_optional_chain=true)
          }
          Lt | LtLt => {
            // Optional call with type args: `fn?.<T>(args)`
            let lt_start = self.lex.token_start
            let gt_end = self.skip_type_arguments()
            self.lex.relex_normal(allow_regex=false)
            self.blank_span(lt_start, gt_end)
            if self.lex.token_kind == LParen {
              let end = self.parse_arg_list()
              info = ExprInfo::primary(end, is_optional_chain=true)
            } else {
              info = ExprInfo::primary(gt_end, is_optional_chain=true)
            }
          }
          k if k.is_ident_or_keyword() || k == PrivateIdent => {
            let end = self.lex.token_end
            self.advance(allow_regex=false)
            info = ExprInfo::primary(end, is_optional_chain=true)
          }
          _ => ()
        }
      }
      LBracket => {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        let end = if self.lex.token_kind == RBracket {
          let e = self.lex.token_end
          self.advance(allow_regex=false)
          e
        } else {
          self.lex.prev_token_end
        }
        info = ExprInfo::primary(end, is_optional_chain=info.is_optional_chain)
      }
      LParen => {
        let end = self.parse_arg_list()
        info = ExprInfo::primary(end, is_optional_chain=info.is_optional_chain)
      }
      TemplateNoSub => {
        info = ExprInfo::primary(
          self.lex.token_end,
          is_optional_chain=info.is_optional_chain,
        )
        self.advance(allow_regex=false)
      }
      TemplateHead => {
        let end = self.parse_template_literal()
        info = ExprInfo::primary(end, is_optional_chain=info.is_optional_chain)
      }
      Bang if !self.lex.has_line_terminator_before => {
        // Postfix non-null assertion `expr!` — preserve `is_optional_chain` (for `a?.b!<T>.c`)!
        let bang_start = self.lex.token_start
        let bang_end = self.lex.token_end
        self.blank_span(bang_start, bang_end)
        self.advance(allow_regex=false)
        info = ExprInfo::primary(
          bang_end,
          is_optional_chain=info.is_optional_chain,
        )
      }
      PlusPlus | MinusMinus if !self.lex.has_line_terminator_before => {
        let end = self.lex.token_end
        self.advance(allow_regex=false)
        info = ExprInfo::primary(end)
      }
      Lt | LtLt => {
        let lt_offset = self.lex.token_start
        match self.try_parse_expr_type_args(is_new_target=false) {
          Some(gt_end) =>
            match self.lex.token_kind {
              LParen => {
                // `fn<T>(args)` — call with type args (valid even on optional chain `a?.b<T>()`)
                let end = self.parse_arg_list()
                info = ExprInfo::primary(
                  end,
                  is_optional_chain=info.is_optional_chain,
                )
              }
              TemplateNoSub => {
                info = ExprInfo::primary(
                  self.lex.token_end,
                  is_optional_chain=info.is_optional_chain,
                )
                self.advance(allow_regex=false)
              }
              TemplateHead => {
                let end = self.parse_template_literal()
                info = ExprInfo::primary(
                  end,
                  is_optional_chain=info.is_optional_chain,
                )
              }
              Dot | LBracket => {
                // Safety Rule §5.7: Instantiation expression ending optional chain (`a?.b<T>.c`, `a?.b<T>[c]`)
                if info.is_optional_chain {
                  raise unsupported_syntax(
                    self.lex.src,
                    lt_offset,
                    "Instantiation expression cannot end an optional chain without parentheses",
                  )
                }
                info = ExprInfo::primary(gt_end)
              }
              _ => info = ExprInfo::primary(gt_end)
            }
          None => break
        }
      }
      _ => break
    }
  }
  info
}

///|
/// Parse argument list `(a, ...b, c)`. Expects current token is `(`.
fn Parser::parse_arg_list(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  // Consume `(`
  self.advance(allow_regex=true)
  while self.lex.token_kind != RParen && self.lex.token_kind != Eof {
    if self.lex.token_kind == DotDotDot {
      self.advance(allow_regex=true)
    }
    ignore(self.parse_assignment_expr(allow_in=true))
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    } else {
      break
    }
  }
  let end = if self.lex.token_kind == RParen {
    let e = self.lex.token_end
    self.advance(allow_regex=false)
    e
  } else {
    self.lex.prev_token_end
  }
  self.leave_depth()
  end
}

///|
/// Parse a template literal starting at `TemplateHead`.
fn Parser::parse_template_literal(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  // Consume `TemplateHead`
  self.advance(allow_regex=true)
  let mut end = self.lex.prev_token_end
  for ;; {
    ignore(self.parse_expr(allow_in=true))
    if self.lex.token_kind == TemplateMiddle {
      self.advance(allow_regex=true)
    } else if self.lex.token_kind == TemplateTail {
      end = self.lex.token_end
      self.advance(allow_regex=false)
      break
    } else {
      self.leave_depth()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Expected template literal continuation",
      )
    }
  }
  self.leave_depth()
  end
}

///|
/// Parse an arrow function body (`{ ... }` block or assignment expression).
fn Parser::parse_arrow_body(
  self : Parser,
  allow_in~ : Bool,
) -> ExprInfo raise StripError {
  if self.lex.token_kind == LBrace {
    let end = self.parse_function_body(allow_regex_after=false)
    ExprInfo::primary(end)
  } else {
    let rhs = self.parse_assignment_expr(allow_in~)
    {
      ..ExprInfo::primary(rhs.end),
      trailing_as_edit_idx: rhs.trailing_as_edit_idx,
    }
  }
}

///|
/// Try to parse a generic arrow function: `<T>(params)[: Ret] => body`.
/// Current token MUST be `<` (or `<<`).
/// Applies Rule §5.4.1 (multi-line `<T>\n(` -> `(\n `) and Rule §5.4.2 (`):\nT =>` -> ` \n) =>`).
fn Parser::try_parse_generic_arrow(
  self : Parser,
  allow_in~ : Bool,
) -> ExprInfo? raise StripError {
  let snap = self.save()
  let lt_start = self.lex.token_start
  let gt_end = self.skip_type_parameters() catch {
    err => {
      self.restore(snap)
      if self.depth_exceeded {
        raise err
      }
      return None
    }
  }
  self.lex.relex_normal(allow_regex=true)
  if self.lex.token_kind != LParen {
    self.restore(snap)
    return None
  }
  let open_paren_start = self.lex.token_start
  let close_paren_start = self.parse_param_list(is_constructor=false) catch {
    err => {
      self.restore(snap)
      if self.depth_exceeded {
        raise err
      }
      return None
    }
  }
  let mut has_ret = false
  let mut colon_start = 0
  let mut ret_end = 0
  if self.lex.token_kind == Colon {
    has_ret = true
    colon_start = self.lex.token_start
    self.lex.next_type_token()
    let ok = try {
      self.skip_type(
        allow_conditional=true,
        allow_return_predicate=true,
        allow_function_type=false,
      )
      true
    } catch {
      err => {
        if self.depth_exceeded {
          self.restore(snap)
          raise err
        }
        false
      }
    }
    if !ok {
      self.restore(snap)
      return None
    }
    ret_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
  }
  if self.lex.token_kind != Arrow || self.lex.has_line_terminator_before {
    self.restore(snap)
    return None
  }
  let arrow_start = self.lex.token_start
  // Apply §5.4.1: multi-line `<...>\n(` shifts `(` to `<`
  if has_cr_or_lf(self.lex.src, lt_start, open_paren_start) {
    push_blank_start_with(self.edits, lt_start, gt_end, b'(')
    push_blank(self.edits, open_paren_start, open_paren_start + 1)
  } else {
    push_blank(self.edits, lt_start, gt_end)
  }
  // Apply §5.4.2: multi-line `):\nRet =>` shifts `)` to `ret_end - 1`
  if has_ret {
    if has_cr_or_lf(self.lex.src, close_paren_start, arrow_start) {
      push_blank_end_with(self.edits, close_paren_start, ret_end, b')')
    } else {
      push_blank(self.edits, colon_start, ret_end)
    }
  }
  self.advance(allow_regex=true) // consume `=>`
  Some(self.parse_arrow_body(allow_in~))
}

///|
/// Try to parse a non-generic parenthesized arrow function: `(params)[: Ret] => body`.
/// Current token MUST be `(`.
fn Parser::try_parse_paren_arrow(
  self : Parser,
  allow_in~ : Bool,
) -> ExprInfo? raise StripError {
  let start_pos = self.lex.token_start
  if self.has_failed_paren_arrow(start_pos) {
    return None
  }
  let snap = self.save()
  let close_paren_start = self.parse_param_list(is_constructor=false) catch {
    err => {
      self.restore(snap)
      if self.depth_exceeded {
        raise err
      }
      self.mark_failed_paren_arrow(start_pos)
      return None
    }
  }
  let mut has_ret = false
  let mut colon_start = 0
  let mut ret_end = 0
  if self.lex.token_kind == Colon {
    has_ret = true
    colon_start = self.lex.token_start
    self.lex.next_type_token()
    let ok = try {
      self.skip_type(
        allow_conditional=true,
        allow_return_predicate=true,
        allow_function_type=false,
      )
      true
    } catch {
      err => {
        if self.depth_exceeded {
          self.restore(snap)
          raise err
        }
        false
      }
    }
    if !ok {
      self.restore(snap)
      self.mark_failed_paren_arrow(start_pos)
      return None
    }
    ret_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
  }
  if self.lex.token_kind != Arrow || self.lex.has_line_terminator_before {
    self.restore(snap)
    self.mark_failed_paren_arrow(start_pos)
    return None
  }
  let arrow_start = self.lex.token_start
  if has_ret {
    if has_cr_or_lf(self.lex.src, close_paren_start, arrow_start) {
      push_blank_end_with(self.edits, close_paren_start, ret_end, b')')
    } else {
      push_blank(self.edits, colon_start, ret_end)
    }
  }
  self.advance(allow_regex=true) // consume `=>`
  Some(self.parse_arrow_body(allow_in~))
}

///|
/// Parse a primary expression (literals, identifiers, `(...)`, `[...]`, `{...}`,
/// function/class expressions, generic arrows, and reject legacy `<T>expr` assertions).
fn Parser::parse_primary_expr(self : Parser) -> ExprInfo raise StripError {
  let res = match self.lex.token_kind {
    String => {
      let end = self.lex.token_end
      self.advance(allow_regex=false)
      ExprInfo::primary(end, is_bare_string_lit=true)
    }
    Number
    | Regex
    | TemplateNoSub
    | KwTrue
    | KwFalse
    | KwNull
    | KwThis
    | KwSuper
    | PrivateIdent => {
      let end = self.lex.token_end
      self.advance(allow_regex=false)
      ExprInfo::primary(end)
    }
    TemplateHead => {
      let end = self.parse_template_literal()
      ExprInfo::primary(end)
    }
    KwImport => {
      // `import(...)` or `import.meta`
      let end = self.lex.token_end
      self.advance(allow_regex=false)
      ExprInfo::primary(end)
    }
    KwFunction => {
      let end = self.parse_function_expr_or_decl(is_decl=false)
      ExprInfo::primary(end)
    }
    KwAsync => {
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind == KwFunction {
        let end = self.parse_function_expr_or_decl(is_decl=false)
        ExprInfo::primary(end)
      } else {
        self.restore(snap)
        let end = self.lex.token_end
        self.advance(allow_regex=false)
        ExprInfo::primary(end)
      }
    }
    KwClass => {
      let end = self.parse_class(is_decl=false)
      ExprInfo::primary(end)
    }
    At => {
      // Decorated class expression: `@dec class { ... }`
      ignore(self.parse_decorators())
      if self.lex.token_kind == KwClass {
        let end = self.parse_class(is_decl=false)
        ExprInfo::primary(end)
      } else {
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected class after decorator",
        )
      }
    }
    Lt | LtLt => {
      let lt_offset = self.lex.token_start
      match self.try_parse_generic_arrow(allow_in=true) {
        Some(info) => info
        None =>
          raise unsupported_syntax(
            self.lex.src,
            lt_offset,
            "Angle-bracket type assertions (<T>expr) are not supported; use 'expr as T' instead",
          )
      }
    }
    LParen =>
      match self.try_parse_paren_arrow(allow_in=true) {
        Some(info) => info
        None => {
          // Regular parenthesized expression `(expr)`
          self.advance(allow_regex=true)
          if self.lex.token_kind != RParen {
            ignore(self.parse_expr(allow_in=true))
          }
          let end = if self.lex.token_kind == RParen {
            let e = self.lex.token_end
            self.advance(allow_regex=false)
            e
          } else {
            self.lex.prev_token_end
          }
          ExprInfo::primary(end)
        }
      }
    LBracket => {
      // Array literal `[a, , ...b]`
      self.advance(allow_regex=true)
      while self.lex.token_kind != RBracket && self.lex.token_kind != Eof {
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
          continue
        }
        if self.lex.token_kind == DotDotDot {
          self.advance(allow_regex=true)
        }
        ignore(self.parse_assignment_expr(allow_in=true))
        if self.lex.token_kind == Comma {
          self.advance(allow_regex=true)
        } else {
          break
        }
      }
      let end = if self.lex.token_kind == RBracket {
        let e = self.lex.token_end
        self.advance(allow_regex=false)
        e
      } else {
        self.lex.prev_token_end
      }
      ExprInfo::primary(end)
    }
    LBrace => {
      let end = self.parse_object_literal()
      ExprInfo::primary(end)
    }
    k if k.is_ident_or_keyword() => {
      let end = self.lex.token_end
      self.advance(allow_regex=false)
      ExprInfo::primary(end)
    }
    _ => {
      // Recover gracefully without infinite loop on unexpected token inside expression
      let end = self.lex.token_end
      if self.lex.token_kind != Eof &&
        self.lex.token_kind != RParen &&
        self.lex.token_kind != RBracket &&
        self.lex.token_kind != RBrace &&
        self.lex.token_kind != Semicolon &&
        self.lex.token_kind != Comma {
        self.advance(allow_regex=true)
      }
      ExprInfo::primary(end)
    }
  }
  res
}

///|
/// Parse an object literal `{ a: 1, get x(): T {}, async *m<T>(a: T): R {}, [k as T]: v, ...rest }`.
fn Parser::parse_object_literal(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  // Consume `{`
  self.advance(allow_regex=true)
  while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
      continue
    }
    if self.lex.token_kind == DotDotDot {
      self.advance(allow_regex=true)
      ignore(self.parse_assignment_expr(allow_in=true))
      if self.lex.token_kind == Comma {
        self.advance(allow_regex=true)
      }
      continue
    }
    // Optional `async`, `get`, `set`, `*` method modifiers
    let mut is_method_prefix = false
    if self.lex.token_kind == KwAsync {
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind != Colon &&
        self.lex.token_kind != Comma &&
        self.lex.token_kind != RBrace &&
        self.lex.token_kind != LParen &&
        self.lex.token_kind != Eq &&
        self.lex.token_kind != Lt {
        is_method_prefix = true
      } else {
        self.restore(snap)
      }
    }
    if self.lex.token_kind == Star {
      is_method_prefix = true
      self.advance(allow_regex=true)
    } else if !is_method_prefix &&
      (self.lex.token_kind == KwGet || self.lex.token_kind == KwSet) {
      let snap = self.save()
      self.advance(allow_regex=true)
      if self.lex.token_kind != Colon &&
        self.lex.token_kind != Comma &&
        self.lex.token_kind != RBrace &&
        self.lex.token_kind != LParen &&
        self.lex.token_kind != Eq &&
        self.lex.token_kind != Lt {
        is_method_prefix = true
      } else {
        self.restore(snap)
      }
    }
    // Property/method key
    match self.lex.token_kind {
      LBracket => {
        self.advance(allow_regex=true)
        ignore(self.parse_assignment_expr(allow_in=true))
        if self.lex.token_kind == RBracket {
          self.advance(allow_regex=true)
        }
      }
      String | Number => self.advance(allow_regex=true)
      k if k.is_ident_or_keyword() => self.advance(allow_regex=true)
      _ => {
        self.advance(allow_regex=true)
        continue
      }
    }
    // Method: `[<T>](params)[: Ret] { ... }`
    if self.lex.token_kind == Lt ||
      self.lex.token_kind == LtLt ||
      self.lex.token_kind == LParen {
      ignore(self.parse_method_signature_and_body(is_constructor=false))
    } else if self.lex.token_kind == Colon {
      // Property: `key: value`
      self.advance(allow_regex=true)
      ignore(self.parse_assignment_expr(allow_in=true))
    } else if self.lex.token_kind == Eq {
      // CoverInitializedName `{ a = defaultVal }` (e.g. inside destructuring assignment)
      self.advance(allow_regex=true)
      ignore(self.parse_assignment_expr(allow_in=true))
    }
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    }
  }
  let end = if self.lex.token_kind == RBrace {
    let e = self.lex.token_end
    self.advance(allow_regex=false)
    e
  } else {
    self.lex.prev_token_end
  }
  self.leave_depth()
  end
}
