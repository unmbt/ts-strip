///|
priv struct Parser {
  lex : Lexer
  edits : Array[Edit]
  mut depth : Int32
  mut depth_exceeded : Bool
  mut failed_paren_arrow : Set[Int32]?
  mut failed_fn_type : Set[Int32]?
  mut failed_type_args : Set[Int32]?
}

///|
priv struct ParserSnapshot {
  lex : LexerSnapshot
  edits_len : Int32
  depth : Int32
}

///|
fn Parser::new(source : Bytes) -> Parser {
  {
    lex: Lexer::new(source),
    edits: [],
    depth: 0,
    depth_exceeded: false,
    failed_paren_arrow: None,
    failed_fn_type: None,
    failed_type_args: None,
  }
}

///|
fn Parser::has_failed_paren_arrow(self : Parser, pos : Int32) -> Bool {
  match self.failed_paren_arrow {
    Some(s) => s.contains(pos)
    None => false
  }
}

///|
fn Parser::mark_failed_paren_arrow(self : Parser, pos : Int32) -> Unit {
  match self.failed_paren_arrow {
    Some(s) => s.insert(pos)
    None => self.failed_paren_arrow = Some(Set([pos]))
  }
}

///|
fn Parser::has_failed_fn_type(self : Parser, pos : Int32) -> Bool {
  match self.failed_fn_type {
    Some(s) => s.contains(pos)
    None => false
  }
}

///|
fn Parser::mark_failed_fn_type(self : Parser, pos : Int32) -> Unit {
  match self.failed_fn_type {
    Some(s) => s.insert(pos)
    None => self.failed_fn_type = Some(Set([pos]))
  }
}

///|
fn Parser::has_failed_type_args(self : Parser, pos : Int32) -> Bool {
  match self.failed_type_args {
    Some(s) => s.contains(pos)
    None => false
  }
}

///|
fn Parser::mark_failed_type_args(self : Parser, pos : Int32) -> Unit {
  match self.failed_type_args {
    Some(s) => s.insert(pos)
    None => self.failed_type_args = Some(Set([pos]))
  }
}

///|
/// Heuristic for whether `/` after token `k` can start a regex literal (vs division).
fn allow_regex_after_token(k : TokenKind) -> Bool {
  match k {
    KwAwait | KwYield => true
    Ident
    | PrivateIdent
    | Number
    | String
    | Regex
    | TemplateNoSub
    | TemplateTail
    | RParen
    | RBracket
    | PlusPlus
    | MinusMinus
    | KwThis
    | KwSuper
    | KwTrue
    | KwFalse
    | KwNull => false
    _ if k.is_contextual_ident() => false
    _ => true
  }
}

///|
fn Parser::save(self : Parser) -> ParserSnapshot {
  { lex: self.lex.save(), edits_len: self.edits.length(), depth: self.depth, }
}

///|
fn Parser::restore(self : Parser, snap : ParserSnapshot) -> Unit {
  self.lex.restore(snap.lex)
  self.edits.truncate(snap.edits_len)
  self.depth = snap.depth
}

///|
fn Parser::blank_span(self : Parser, start : Int32, end : Int32) -> Unit {
  push_blank(self.edits, start, end)
}

///|
fn Parser::blank_stmt(
  self : Parser,
  start : Int32,
  end : Int32,
  semicolon_needed : Bool,
) -> Unit {
  if semicolon_needed {
    push_blank_start_with(self.edits, start, end, b';')
  } else {
    push_blank(self.edits, start, end)
  }
}

///|
fn Parser::advance(
  self : Parser,
  allow_regex~ : Bool = true,
) -> Unit raise StripError {
  self.lex.regex_allowed = allow_regex
  self.lex.next_token()
}

///|
fn Parser::consume_optional_semi_end(self : Parser) -> Int32 raise StripError {
  if self.lex.token_kind == Semicolon {
    let end = self.lex.token_end
    self.advance(allow_regex=true)
    end
  } else {
    self.lex.prev_token_end
  }
}

///|
/// Skip balanced `{ ... }` in normal lexing mode (used for ambient blocks like `declare namespace/module/class/enum`).
fn Parser::skip_balanced_braces_raw(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  if self.lex.token_kind != LBrace {
    self.leave_depth()
    raise unexpected_token(self.lex.src, self.lex.token_start, "Expected '{'")
  }
  self.advance(allow_regex=true)
  let mut balance = 1
  let mut last_end = self.lex.prev_token_end
  while balance > 0 {
    match self.lex.token_kind {
      Eof => {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Unterminated '{' block",
        )
      }
      LBrace => {
        balance += 1
        self.advance(allow_regex=true)
      }
      RBrace => {
        balance -= 1
        last_end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      TemplateHead | TemplateMiddle => self.advance(allow_regex=true)
      k => self.advance(allow_regex=allow_regex_after_token(k))
    }
  }
  self.leave_depth()
  last_end
}

///|
/// Skip balanced `( ... )` in normal lexing mode.
fn Parser::skip_balanced_parens_raw(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  if self.lex.token_kind != LParen {
    self.leave_depth()
    raise unexpected_token(self.lex.src, self.lex.token_start, "Expected '('")
  }
  self.advance(allow_regex=true)
  let mut balance = 1
  let mut last_end = self.lex.prev_token_end
  while balance > 0 {
    match self.lex.token_kind {
      Eof => {
        self.leave_depth()
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Unterminated '('",
        )
      }
      LParen => {
        balance += 1
        self.advance(allow_regex=true)
      }
      RParen => {
        balance -= 1
        last_end = self.lex.token_end
        self.advance(allow_regex=false)
      }
      TemplateHead | TemplateMiddle => self.advance(allow_regex=true)
      k => self.advance(allow_regex=allow_regex_after_token(k))
    }
  }
  self.leave_depth()
  last_end
}

///|
/// Parse and blank an `interface` declaration starting at `decl_start`.
fn Parser::try_parse_interface_decl(
  self : Parser,
  decl_start : Int32,
  semicolon_needed : Bool,
) -> Bool raise StripError {
  let snap = self.save()
  self.lex.next_type_token()
  if self.lex.has_line_terminator_before ||
    !self.lex.token_kind.is_contextual_ident() {
    self.restore(snap)
    return false
  }
  self.lex.next_type_token()
  if self.lex.token_kind != Lt &&
    self.lex.token_kind != KwExtends &&
    self.lex.token_kind != LBrace {
    self.restore(snap)
    return false
  }
  if self.lex.token_kind == Lt {
    ignore(self.skip_type_parameters())
  }
  if self.lex.token_kind == KwExtends {
    self.lex.next_type_token()
    for ;; {
      if !self.lex.token_kind.is_ident_or_keyword() {
        raise unexpected_token(
          self.lex.src,
          self.lex.token_start,
          "Expected interface base type",
        )
      }
      self.lex.next_type_token()
      while self.lex.token_kind == Dot {
        self.lex.next_type_token()
        if !self.lex.token_kind.is_ident_or_keyword() {
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected identifier after '.' in interface extends",
          )
        }
        self.lex.next_type_token()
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
  }
  if self.lex.token_kind != LBrace {
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '{' in interface declaration",
    )
  }
  self.skip_object_type()
  let end = self.lex.prev_token_end
  self.lex.relex_normal(allow_regex=true)
  self.blank_stmt(decl_start, end, semicolon_needed)
  true
}

///|
/// Parse and blank a `type` alias declaration starting at `decl_start`.
fn Parser::try_parse_type_alias_decl(
  self : Parser,
  decl_start : Int32,
  semicolon_needed : Bool,
) -> Bool raise StripError {
  let snap = self.save()
  self.lex.next_type_token()
  if self.lex.has_line_terminator_before ||
    !self.lex.token_kind.is_contextual_ident() {
    self.restore(snap)
    return false
  }
  self.lex.next_type_token()
  if self.lex.token_kind != Lt && self.lex.token_kind != Eq {
    self.restore(snap)
    return false
  }
  if self.lex.token_kind == Lt {
    let ok = try {
      ignore(self.skip_type_parameters())
      self.lex.token_kind == Eq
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
      return false
    }
  }
  self.lex.next_type_token()
  self.skip_type(allow_conditional=true, allow_return_predicate=false)
  let mut end = self.lex.prev_token_end
  self.lex.relex_normal(allow_regex=true)
  if self.lex.token_kind == Semicolon {
    end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  self.blank_stmt(decl_start, end, semicolon_needed)
  true
}

///|
/// Parse and blank an ambient `declare ...` declaration starting at `decl_start`.
fn Parser::try_parse_declare_decl(
  self : Parser,
  decl_start : Int32,
  semicolon_needed : Bool,
) -> Bool raise StripError {
  let snap = self.save()
  self.advance(allow_regex=true)
  if self.lex.has_line_terminator_before {
    self.restore(snap)
    return false
  }
  match self.lex.token_kind {
    KwInterface =>
      if self.try_parse_interface_decl(decl_start, semicolon_needed) {
        return true
      } else {
        self.restore(snap)
        return false
      }
    KwType =>
      if self.try_parse_type_alias_decl(decl_start, semicolon_needed) {
        return true
      } else {
        self.restore(snap)
        return false
      }
    KwGlobal => {
      self.advance(allow_regex=true)
      let end = self.skip_balanced_braces_raw()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwModule => {
      let mod_offset = self.lex.token_start
      self.advance(allow_regex=true)
      if self.lex.token_kind == String {
        let str_end = self.lex.token_end
        self.advance(allow_regex=true)
        let end = if self.lex.token_kind == LBrace {
          self.skip_balanced_braces_raw()
        } else if self.lex.token_kind == Semicolon {
          let e = self.lex.token_end
          self.advance(allow_regex=true)
          e
        } else {
          str_end
        }
        self.blank_stmt(decl_start, end, semicolon_needed)
        return true
      } else if self.lex.token_kind.is_contextual_ident() {
        raise unsupported_syntax(
          self.lex.src,
          mod_offset,
          "Module declaration with identifier name is not supported; use 'declare namespace' instead",
        )
      } else {
        self.restore(snap)
        return false
      }
    }
    KwNamespace => {
      self.advance(allow_regex=true)
      while self.lex.token_kind != LBrace && self.lex.token_kind != Eof {
        self.advance(allow_regex=true)
      }
      let end = self.skip_balanced_braces_raw()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwEnum => {
      self.advance(allow_regex=true)
      while self.lex.token_kind != LBrace && self.lex.token_kind != Eof {
        self.advance(allow_regex=true)
      }
      let end = self.skip_balanced_braces_raw()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwConst => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwEnum {
        self.advance(allow_regex=true)
        while self.lex.token_kind != LBrace && self.lex.token_kind != Eof {
          self.advance(allow_regex=true)
        }
        let end = self.skip_balanced_braces_raw()
        self.blank_stmt(decl_start, end, semicolon_needed)
        return true
      }
      let end = self.skip_ambient_var_decl_tail()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwVar | KwLet | KwUsing => {
      self.advance(allow_regex=true)
      let end = self.skip_ambient_var_decl_tail()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwAwait => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwUsing {
        self.advance(allow_regex=true)
        let end = self.skip_ambient_var_decl_tail()
        self.blank_stmt(decl_start, end, semicolon_needed)
        return true
      }
      self.restore(snap)
      return false
    }
    KwAsync => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwFunction {
        let end = self.skip_ambient_function_tail()
        self.blank_stmt(decl_start, end, semicolon_needed)
        return true
      }
      self.restore(snap)
      return false
    }
    KwFunction => {
      let end = self.skip_ambient_function_tail()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    KwAbstract => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwClass {
        let end = self.skip_ambient_class_tail()
        self.blank_stmt(decl_start, end, semicolon_needed)
        return true
      }
      self.restore(snap)
      return false
    }
    KwClass => {
      let end = self.skip_ambient_class_tail()
      self.blank_stmt(decl_start, end, semicolon_needed)
      return true
    }
    _ => {
      self.restore(snap)
      return false
    }
  }
}

///|
fn Parser::skip_ambient_var_decl_tail(self : Parser) -> Int32 raise StripError {
  let mut last_end = self.lex.prev_token_end
  for ;; {
    match self.lex.token_kind {
      LBrace => last_end = self.skip_balanced_braces_raw()
      LBracket => {
        self.advance(allow_regex=true)
        let mut bal = 1
        while bal > 0 && self.lex.token_kind != Eof {
          if self.lex.token_kind == LBracket {
            bal += 1
          } else if self.lex.token_kind == RBracket {
            bal -= 1
            last_end = self.lex.token_end
          }
          self.advance(allow_regex=true)
        }
      }
      k if k.is_ident_or_keyword() => {
        last_end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      _ => break
    }
    if self.lex.token_kind == Bang {
      last_end = self.lex.token_end
      self.advance(allow_regex=true)
    }
    if self.lex.token_kind == Colon {
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      last_end = self.lex.prev_token_end
      self.lex.relex_normal(allow_regex=true)
    }
    if self.lex.token_kind == Eq {
      self.advance(allow_regex=true)
      let init = self.parse_assignment_expr(allow_in=true)
      last_end = init.end
    }
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    } else {
      break
    }
  }
  if self.lex.token_kind == Semicolon {
    last_end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  last_end
}

///|
fn Parser::skip_ambient_function_tail(self : Parser) -> Int32 raise StripError {
  self.advance(allow_regex=true)
  if self.lex.token_kind == Star {
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind.is_ident_or_keyword() {
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
    ignore(self.skip_type_parameters())
    self.lex.relex_normal(allow_regex=true)
  }
  let mut last_end = self.skip_balanced_parens_raw()
  if self.lex.token_kind == Colon {
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=true)
    last_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
  }
  if self.lex.token_kind == Semicolon {
    last_end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  last_end
}

///|
fn Parser::skip_ambient_class_tail(self : Parser) -> Int32 raise StripError {
  self.advance(allow_regex=true)
  while self.lex.token_kind != LBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == LParen {
      ignore(self.skip_balanced_parens_raw())
    } else {
      self.advance(allow_regex=true)
    }
  }
  self.skip_balanced_braces_raw()
}

///|
fn Parser::try_parse_namespace_decl(
  self : Parser,
  decl_start : Int32,
  semicolon_needed : Bool,
) -> Bool raise StripError {
  let snap = self.save()
  let ns_offset = self.lex.token_start
  self.advance(allow_regex=true)
  if self.lex.has_line_terminator_before ||
    !self.lex.token_kind.is_contextual_ident() {
    self.restore(snap)
    return false
  }
  self.advance(allow_regex=true)
  while self.lex.token_kind == Dot {
    self.advance(allow_regex=true)
    if !self.lex.token_kind.is_ident_or_keyword() {
      self.restore(snap)
      return false
    }
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind != LBrace {
    self.restore(snap)
    return false
  }
  let end = self.verify_type_only_namespace_body(ns_offset)
  self.blank_stmt(decl_start, end, semicolon_needed)
  true
}

///|
fn Parser::verify_type_only_namespace_body(
  self : Parser,
  ns_offset : Int32,
) -> Int32 raise StripError {
  self.enter_depth()
  self.advance(allow_regex=true)
  while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == KwExport {
      self.advance(allow_regex=true)
    }
    match self.lex.token_kind {
      KwInterface => {
        let start = self.lex.token_start
        if !self.try_parse_interface_decl(start, false) {
          self.leave_depth()
          raise unsupported_syntax(
            self.lex.src,
            ns_offset,
            "Instantiated namespace declarations are not supported",
          )
        }
      }
      KwType => {
        let start = self.lex.token_start
        if !self.try_parse_type_alias_decl(start, false) {
          self.leave_depth()
          raise unsupported_syntax(
            self.lex.src,
            ns_offset,
            "Instantiated namespace declarations are not supported",
          )
        }
      }
      KwNamespace => {
        let start = self.lex.token_start
        if !self.try_parse_namespace_decl(start, false) {
          self.leave_depth()
          raise unsupported_syntax(
            self.lex.src,
            ns_offset,
            "Instantiated namespace declarations are not supported",
          )
        }
      }
      _ => {
        self.leave_depth()
        raise unsupported_syntax(
          self.lex.src,
          ns_offset,
          "Instantiated namespace declarations are not supported",
        )
      }
    }
  }
  if self.lex.token_kind != RBrace {
    self.leave_depth()
    raise unexpected_token(
      self.lex.src,
      self.lex.token_start,
      "Expected '}' closing namespace",
    )
  }
  let end = self.lex.token_end
  self.advance(allow_regex=true)
  self.leave_depth()
  end
}

///|
fn Parser::try_reject_module_decl(self : Parser) -> Unit raise StripError {
  let snap = self.save()
  let mod_offset = self.lex.token_start
  self.advance(allow_regex=true)
  if !self.lex.has_line_terminator_before &&
    self.lex.token_kind.is_contextual_ident() {
    self.advance(allow_regex=true)
    while self.lex.token_kind == Dot {
      self.advance(allow_regex=true)
      if !self.lex.token_kind.is_ident_or_keyword() {
        self.restore(snap)
        return
      }
      self.advance(allow_regex=true)
    }
    if self.lex.token_kind == LBrace {
      raise unsupported_syntax(
        self.lex.src,
        mod_offset,
        "TypeScript 'module' declarations are not supported",
      )
    }
  }
  self.restore(snap)
}

///|
fn Parser::skip_optional_import_attributes(
  self : Parser,
  prev_end : Int32,
) -> Int32 raise StripError {
  if !self.lex.has_line_terminator_before &&
    (
      self.lex.token_kind == KwWith ||
      (
        self.lex.token_kind == Ident &&
        bytes_eq_ascii(self.lex.src, self.lex.token_start, b"assert") &&
        self.lex.token_end - self.lex.token_start == 6
      )
    ) {
    let snap = self.save()
    self.advance(allow_regex=true)
    if self.lex.token_kind == LBrace {
      return self.skip_balanced_braces_raw()
    }
    self.restore(snap)
  }
  prev_end
}

///|
fn Parser::parse_named_specifier_list(self : Parser) -> Int32 raise StripError {
  self.advance(allow_regex=true)
  while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
      continue
    }
    let spec_start = self.lex.token_start
    let mut is_type_spec = false
    if self.lex.token_kind == KwType {
      let snap = self.save()
      self.advance(allow_regex=true)
      match self.lex.token_kind {
        Comma | RBrace | Eof => self.restore(snap)
        KwAs => {
          self.advance(allow_regex=true)
          match self.lex.token_kind {
            Comma | RBrace | KwAs => {
              is_type_spec = true
              self.restore(snap)
            }
            _ => self.restore(snap)
          }
        }
        _ => {
          is_type_spec = true
          self.restore(snap)
        }
      }
    }
    if is_type_spec {
      self.advance(allow_regex=true)
      if self.lex.token_kind == String ||
        self.lex.token_kind.is_ident_or_keyword() {
        self.advance(allow_regex=true)
      }
      if self.lex.token_kind == KwAs {
        self.advance(allow_regex=true)
        if self.lex.token_kind == String ||
          self.lex.token_kind.is_ident_or_keyword() {
          self.advance(allow_regex=true)
        }
      }
      let spec_end = self.lex.prev_token_end
      if self.lex.token_kind == Comma {
        let comma_end = self.lex.token_end
        self.advance(allow_regex=true)
        self.blank_span(spec_start, comma_end)
      } else {
        self.blank_span(spec_start, spec_end)
      }
    } else {
      if self.lex.token_kind == String ||
        self.lex.token_kind.is_ident_or_keyword() {
        self.advance(allow_regex=true)
      } else {
        self.advance(allow_regex=true)
      }
      if self.lex.token_kind == KwAs {
        self.advance(allow_regex=true)
        if self.lex.token_kind == String ||
          self.lex.token_kind.is_ident_or_keyword() {
          self.advance(allow_regex=true)
        }
      }
      if self.lex.token_kind == Comma {
        self.advance(allow_regex=true)
      }
    }
  }
  if self.lex.token_kind == RBrace {
    let e = self.lex.token_end
    self.advance(allow_regex=true)
    e
  } else {
    self.lex.prev_token_end
  }
}

///|
fn Parser::parse_import_stmt(
  self : Parser,
  semicolon_needed : Bool,
) -> (Bool, Int32) raise StripError {
  let stmt_start = self.lex.token_start
  let snap = self.save()
  self.advance(allow_regex=true)
  if self.lex.token_kind == LParen || self.lex.token_kind == Dot {
    self.restore(snap)
    return (false, -1)
  }
  if self.lex.token_kind == String {
    let mut end = self.lex.token_end
    self.advance(allow_regex=true)
    end = self.skip_optional_import_attributes(end)
    if self.lex.token_kind == Semicolon {
      end = self.lex.token_end
      self.advance(allow_regex=true)
    }
    return (false, end)
  }
  if self.lex.token_kind == KwType {
    let type_snap = self.save()
    self.advance(allow_regex=true)
    match self.lex.token_kind {
      LBrace => {
        ignore(self.skip_balanced_braces_raw())
        if self.lex.token_kind == KwFrom {
          self.advance(allow_regex=true)
        }
        let mut end = self.lex.prev_token_end
        if self.lex.token_kind == String {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        end = self.skip_optional_import_attributes(end)
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        self.blank_stmt(stmt_start, end, semicolon_needed)
        return (true, end)
      }
      Star => {
        self.advance(allow_regex=true)
        if self.lex.token_kind == KwAs {
          self.advance(allow_regex=true)
          if self.lex.token_kind.is_ident_or_keyword() {
            self.advance(allow_regex=true)
          }
        }
        if self.lex.token_kind == KwFrom {
          self.advance(allow_regex=true)
        }
        let mut end = self.lex.prev_token_end
        if self.lex.token_kind == String {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        end = self.skip_optional_import_attributes(end)
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        self.blank_stmt(stmt_start, end, semicolon_needed)
        return (true, end)
      }
      KwFrom | Comma => self.restore(type_snap)
      k if k.is_contextual_ident() => {
        self.advance(allow_regex=true)
        if self.lex.token_kind == KwFrom {
          self.advance(allow_regex=true)
          let mut end = self.lex.prev_token_end
          if self.lex.token_kind == String {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          end = self.skip_optional_import_attributes(end)
          if self.lex.token_kind == Semicolon {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          self.blank_stmt(stmt_start, end, semicolon_needed)
          return (true, end)
        } else if self.lex.token_kind == Eq {
          raise unsupported_syntax(
            self.lex.src,
            stmt_start,
            "TypeScript 'import =' declarations are not supported",
          )
        } else {
          self.restore(type_snap)
        }
      }
      _ => self.restore(type_snap)
    }
  }
  if self.lex.token_kind.is_contextual_ident() {
    let id_snap = self.save()
    self.advance(allow_regex=true)
    if self.lex.token_kind == Eq {
      raise unsupported_syntax(
        self.lex.src,
        stmt_start,
        "TypeScript 'import =' declarations are not supported",
      )
    }
    self.restore(id_snap)
  }
  if self.lex.token_kind.is_contextual_ident() {
    self.advance(allow_regex=true)
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    }
  }
  if self.lex.token_kind == Star {
    self.advance(allow_regex=true)
    if self.lex.token_kind == KwAs {
      self.advance(allow_regex=true)
    }
    if self.lex.token_kind.is_ident_or_keyword() {
      self.advance(allow_regex=true)
    }
  } else if self.lex.token_kind == LBrace {
    ignore(self.parse_named_specifier_list())
  }
  if self.lex.token_kind == KwFrom {
    self.advance(allow_regex=true)
  }
  let mut end = self.lex.prev_token_end
  if self.lex.token_kind == String {
    end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  end = self.skip_optional_import_attributes(end)
  if self.lex.token_kind == Semicolon {
    end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  (false, end)
}

///|
fn Parser::parse_export_stmt(
  self : Parser,
  stmt_start : Int32,
  semicolon_needed : Bool,
) -> (Bool, Int32) raise StripError {
  // Current token is `KwExport`
  self.advance(allow_regex=true)
  match self.lex.token_kind {
    Eq =>
      raise unsupported_syntax(
        self.lex.src,
        stmt_start,
        "TypeScript 'export =' declarations are not supported",
      )
    KwAs => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwNamespace {
        self.advance(allow_regex=true)
        if self.lex.token_kind.is_ident_or_keyword() {
          self.advance(allow_regex=true)
        }
        let end = self.consume_optional_semi_end()
        self.blank_stmt(stmt_start, end, semicolon_needed)
        return (true, end)
      }
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected 'export as'",
      )
    }
    KwType => {
      let type_snap = self.save()
      self.advance(allow_regex=true)
      match self.lex.token_kind {
        LBrace => {
          let mut end = self.skip_balanced_braces_raw()
          if self.lex.token_kind == KwFrom {
            self.advance(allow_regex=true)
            if self.lex.token_kind == String {
              end = self.lex.token_end
              self.advance(allow_regex=true)
            }
            end = self.skip_optional_import_attributes(end)
          }
          if self.lex.token_kind == Semicolon {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          self.blank_stmt(stmt_start, end, semicolon_needed)
          return (true, end)
        }
        Star => {
          self.advance(allow_regex=true)
          if self.lex.token_kind == KwAs {
            self.advance(allow_regex=true)
            if self.lex.token_kind.is_ident_or_keyword() ||
              self.lex.token_kind == String {
              self.advance(allow_regex=true)
            }
          }
          if self.lex.token_kind == KwFrom {
            self.advance(allow_regex=true)
          }
          let mut end = self.lex.prev_token_end
          if self.lex.token_kind == String {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          end = self.skip_optional_import_attributes(end)
          if self.lex.token_kind == Semicolon {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
          self.blank_stmt(stmt_start, end, semicolon_needed)
          return (true, end)
        }
        _ => {
          self.restore(type_snap)
          if self.try_parse_type_alias_decl(stmt_start, semicolon_needed) {
            return (true, self.lex.prev_token_end)
          }
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Unexpected 'export type'",
          )
        }
      }
    }
    KwInterface => {
      if self.try_parse_interface_decl(stmt_start, semicolon_needed) {
        return (true, self.lex.prev_token_end)
      }
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected 'export interface'",
      )
    }
    KwDeclare => {
      if self.try_parse_declare_decl(stmt_start, semicolon_needed) {
        return (true, self.lex.prev_token_end)
      }
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected 'export declare'",
      )
    }
    KwNamespace => {
      if self.try_parse_namespace_decl(stmt_start, semicolon_needed) {
        return (true, self.lex.prev_token_end)
      }
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected 'export namespace'",
      )
    }
    KwModule => {
      self.try_reject_module_decl()
      raise unexpected_token(
        self.lex.src,
        self.lex.token_start,
        "Unexpected 'export module'",
      )
    }
    KwEnum =>
      raise unsupported_syntax(
        self.lex.src,
        self.lex.token_start,
        "TypeScript 'enum' declarations are not supported",
      )
    KwConst => {
      let csnap = self.save()
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwEnum {
        raise unsupported_syntax(
          self.lex.src,
          csnap.lex.token_start,
          "TypeScript 'const enum' declarations are not supported",
        )
      }
      self.restore(csnap)
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
      )
      return (false, end)
    }
    KwImport =>
      raise unsupported_syntax(
        self.lex.src,
        stmt_start,
        "TypeScript 'export import =' declarations are not supported",
      )
    LBrace => {
      let mut end = self.parse_named_specifier_list()
      if self.lex.token_kind == KwFrom {
        self.advance(allow_regex=true)
        if self.lex.token_kind == String {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
        end = self.skip_optional_import_attributes(end)
      }
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      return (false, end)
    }
    Star => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwAs {
        self.advance(allow_regex=true)
        if self.lex.token_kind.is_ident_or_keyword() ||
          self.lex.token_kind == String {
          self.advance(allow_regex=true)
        }
      }
      if self.lex.token_kind == KwFrom {
        self.advance(allow_regex=true)
      }
      let mut end = self.lex.prev_token_end
      if self.lex.token_kind == String {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      end = self.skip_optional_import_attributes(end)
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      return (false, end)
    }
    KwDefault => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == At {
        ignore(self.parse_decorators())
      }
      if self.lex.token_kind == KwInterface {
        if self.try_parse_interface_decl(stmt_start, semicolon_needed) {
          return (true, self.lex.prev_token_end)
        }
      } else if self.lex.token_kind == KwDeclare {
        if self.try_parse_declare_decl(stmt_start, semicolon_needed) {
          return (true, self.lex.prev_token_end)
        }
      } else if self.lex.token_kind == KwAbstract {
        let abs_start = self.lex.token_start
        let abs_end = self.lex.token_end
        let snap = self.save()
        self.advance(allow_regex=true)
        if !self.lex.has_line_terminator_before &&
          self.lex.token_kind == KwClass {
          self.blank_span(abs_start, abs_end)
          let end = self.parse_class(is_decl=true)
          return (false, end)
        }
        self.restore(snap)
      } else if self.lex.token_kind == KwClass {
        let end = self.parse_class(is_decl=true)
        return (false, end)
      } else if self.lex.token_kind == KwFunction ||
        self.lex.token_kind == KwAsync {
        if self.try_parse_function_overload(stmt_start) {
          return (true, self.lex.prev_token_end)
        }
        if self.lex.token_kind == KwAsync {
          let snap = self.save()
          self.advance(allow_regex=true)
          if !self.lex.has_line_terminator_before &&
            self.lex.token_kind == KwFunction {
            let end = self.parse_function_expr_or_decl(is_decl=true)
            return (false, end)
          }
          self.restore(snap)
        } else {
          let end = self.parse_function_expr_or_decl(is_decl=true)
          return (false, end)
        }
      }
      let expr = self.parse_assignment_expr(allow_in=true)
      let mut end = expr.end
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      } else if expr.trailing_as_edit_idx >= 0 {
        self.patch_edit_start_semi(expr.trailing_as_edit_idx)
      }
      return (false, end)
    }
    At => {
      ignore(self.parse_decorators())
      match self.lex.token_kind {
        KwDeclare =>
          if self.try_parse_declare_decl(stmt_start, semicolon_needed) {
            return (true, self.lex.prev_token_end)
          } else {
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Unexpected token after 'export @decorator'",
            )
          }
        KwAbstract => {
          let abs_start = self.lex.token_start
          let abs_end = self.lex.token_end
          self.advance(allow_regex=true)
          if self.lex.token_kind == KwClass {
            self.blank_span(abs_start, abs_end)
            return (false, self.parse_class(is_decl=true))
          }
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected 'class' after 'export @decorator abstract'",
          )
        }
        KwClass => return (false, self.parse_class(is_decl=true))
        _ =>
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected class declaration after 'export @decorator'",
          )
      }
    }
    KwAbstract => {
      let abs_start = self.lex.token_start
      let abs_end = self.lex.token_end
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before && self.lex.token_kind == KwClass {
        self.blank_span(abs_start, abs_end)
        let end = self.parse_class(is_decl=true)
        return (false, end)
      }
      self.restore(snap)
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
      )
      return (false, end)
    }
    KwFunction | KwAsync => {
      if self.try_parse_function_overload(stmt_start) {
        return (true, self.lex.prev_token_end)
      }
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
      )
      return (false, end)
    }
    _ => {
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
      )
      return (false, end)
    }
  }
}

///|
fn Parser::try_parse_function_overload(
  self : Parser,
  decl_start : Int32,
) -> Bool raise StripError {
  let snap = self.save()
  if self.lex.token_kind == KwAsync {
    self.advance(allow_regex=true)
    if self.lex.has_line_terminator_before || self.lex.token_kind != KwFunction {
      self.restore(snap)
      return false
    }
  }
  if self.lex.token_kind != KwFunction {
    self.restore(snap)
    return false
  }
  self.advance(allow_regex=true)
  if self.lex.token_kind == Star {
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind.is_ident_or_keyword() {
    self.advance(allow_regex=true)
  }
  if self.lex.token_kind == Lt || self.lex.token_kind == LtLt {
    let ok = try {
      ignore(self.skip_type_parameters())
      self.lex.relex_normal(allow_regex=true)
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
      return false
    }
  }
  if self.lex.token_kind != LParen {
    self.restore(snap)
    return false
  }
  let mut last_end = self.skip_balanced_parens_raw()
  if self.lex.token_kind == Colon {
    self.lex.next_type_token()
    self.skip_type(allow_conditional=true, allow_return_predicate=true)
    last_end = self.lex.prev_token_end
    self.lex.relex_normal(allow_regex=true)
  }
  if self.lex.token_kind == LBrace {
    self.restore(snap)
    return false
  }
  if self.lex.token_kind == Semicolon {
    last_end = self.lex.token_end
    self.advance(allow_regex=true)
  }
  self.blank_span(decl_start, last_end)
  true
}

///|
/// Parse variable declarators after `var`, `let`, `const`, `using`, `await using`.
/// Handles `: Type`, `!: Type`, destructuring `{ a }: T` / `[a]: T`, and trailing `as` ASI `;`.
fn Parser::parse_var_decl(
  self : Parser,
  allow_in~ : Bool,
  consume_semi~ : Bool,
) -> Int32 raise StripError {
  let mut last_end = self.lex.prev_token_end
  let mut last_trailing_as = -1
  for ;; {
    self.parse_binding_pattern()
    last_end = self.lex.prev_token_end
    if self.lex.token_kind == Bang && !self.lex.has_line_terminator_before {
      let b_start = self.lex.token_start
      let b_end = self.lex.token_end
      self.advance(allow_regex=true)
      self.blank_span(b_start, b_end)
      last_end = b_end
    }
    if self.lex.token_kind == Colon {
      let c_start = self.lex.token_start
      self.lex.next_type_token()
      self.skip_type(allow_conditional=true, allow_return_predicate=false)
      let c_end = self.lex.prev_token_end
      self.lex.relex_normal(allow_regex=true)
      self.blank_span(c_start, c_end)
      last_end = c_end
    }
    last_trailing_as = -1
    if self.lex.token_kind == Eq {
      self.advance(allow_regex=true)
      let init = self.parse_assignment_expr(allow_in~)
      last_end = init.end
      last_trailing_as = init.trailing_as_edit_idx
    }
    if self.lex.token_kind == Comma {
      self.advance(allow_regex=true)
    } else {
      break
    }
  }
  if consume_semi {
    if self.lex.token_kind == Semicolon {
      last_end = self.lex.token_end
      self.advance(allow_regex=true)
    } else if last_trailing_as >= 0 {
      self.patch_edit_start_semi(last_trailing_as)
    }
  }
  last_end
}

///|
/// True if the current token can start a variable binding (`ident`, `{`, `[`).
fn is_binding_start(k : TokenKind) -> Bool {
  k == LBrace || k == LBracket || k.is_contextual_ident()
}

///|
/// Parse a single statement. Returns `(was_blanked, stmt_end)`.
/// When `single_stmt_body` is true (e.g. body of `if`/`else`/`for`/`while`/`do`/`with`/label),
/// any blanked statement MUST start with `;` (§5.1 control-flow rule).
fn Parser::parse_statement(
  self : Parser,
  semicolon_needed~ : Bool,
  is_directive~ : Bool,
  single_stmt_body~ : Bool = false,
) -> (Bool, Int32) raise StripError {
  self.enter_depth()
  let effective_semi = semicolon_needed || single_stmt_body
  let stmt_start = self.lex.token_start
  let res : (Bool, Int32) = match self.lex.token_kind {
    Semicolon => {
      let end = self.lex.token_end
      self.advance(allow_regex=true)
      (false, end)
    }
    LBrace => {
      let end = self.parse_block_stmt()
      (false, end)
    }
    KwInterface =>
      if self.try_parse_interface_decl(stmt_start, effective_semi) {
        (true, self.lex.prev_token_end)
      } else {
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    KwType =>
      if self.try_parse_type_alias_decl(stmt_start, effective_semi) {
        (true, self.lex.prev_token_end)
      } else {
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    KwDeclare =>
      if self.try_parse_declare_decl(stmt_start, effective_semi) {
        (true, self.lex.prev_token_end)
      } else {
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    KwNamespace =>
      if self.try_parse_namespace_decl(stmt_start, effective_semi) {
        (true, self.lex.prev_token_end)
      } else {
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    KwModule => {
      self.try_reject_module_decl()
      self.parse_expr_or_labeled_stmt(is_directive~)
    }
    KwEnum => {
      self.leave_depth()
      raise unsupported_syntax(
        self.lex.src,
        stmt_start,
        "TypeScript 'enum' declarations are not supported",
      )
    }
    KwImport => {
      let (blanked, end) = self.parse_import_stmt(effective_semi)
      if blanked || end >= 0 {
        (blanked, end)
      } else {
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwExport => self.parse_export_stmt(stmt_start, effective_semi)
    At => {
      // Decorated declaration: `@dec class`, `@dec export class`, `@dec declare class`, `@dec abstract class`
      let dec_start = self.parse_decorators()
      match self.lex.token_kind {
        KwDeclare =>
          if self.try_parse_declare_decl(dec_start, effective_semi) {
            (true, self.lex.prev_token_end)
          } else {
            self.leave_depth()
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Unexpected token after decorator",
            )
          }
        KwExport => self.parse_export_stmt(dec_start, effective_semi)
        KwAbstract => {
          let abs_start = self.lex.token_start
          let abs_end = self.lex.token_end
          self.advance(allow_regex=true)
          if self.lex.token_kind == KwClass {
            self.blank_span(abs_start, abs_end)
            (false, self.parse_class(is_decl=true))
          } else {
            self.leave_depth()
            raise unexpected_token(
              self.lex.src,
              self.lex.token_start,
              "Expected 'class' after 'abstract'",
            )
          }
        }
        KwClass => (false, self.parse_class(is_decl=true))
        _ => {
          self.leave_depth()
          raise unexpected_token(
            self.lex.src,
            self.lex.token_start,
            "Expected class declaration after decorator",
          )
        }
      }
    }
    KwAbstract => {
      let abs_start = self.lex.token_start
      let abs_end = self.lex.token_end
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before && self.lex.token_kind == KwClass {
        self.blank_span(abs_start, abs_end)
        (false, self.parse_class(is_decl=true))
      } else {
        self.restore(snap)
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwClass => (false, self.parse_class(is_decl=true))
    KwFunction =>
      if self.try_parse_function_overload(stmt_start) {
        (true, self.lex.prev_token_end)
      } else {
        (false, self.parse_function_expr_or_decl(is_decl=true))
      }
    KwAsync => {
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind == KwFunction {
        self.restore(snap)
        if self.try_parse_function_overload(stmt_start) {
          (true, self.lex.prev_token_end)
        } else {
          self.advance(allow_regex=true) // consume `async`
          (false, self.parse_function_expr_or_decl(is_decl=true))
        }
      } else {
        self.restore(snap)
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwConst => {
      let csnap = self.save()
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwEnum {
        self.leave_depth()
        raise unsupported_syntax(
          self.lex.src,
          stmt_start,
          "TypeScript 'const enum' declarations are not supported",
        )
      }
      ignore(csnap)
      (false, self.parse_var_decl(allow_in=true, consume_semi=true))
    }
    KwVar => {
      self.advance(allow_regex=true)
      (false, self.parse_var_decl(allow_in=true, consume_semi=true))
    }
    KwLet => {
      let snap = self.save()
      self.advance(allow_regex=false)
      if (
          !self.lex.has_line_terminator_before &&
          is_binding_start(self.lex.token_kind)
        ) ||
        self.lex.token_kind == LBrace ||
        self.lex.token_kind == LBracket {
        (false, self.parse_var_decl(allow_in=true, consume_semi=true))
      } else {
        self.restore(snap)
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwUsing => {
      let snap = self.save()
      self.advance(allow_regex=false)
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind.is_contextual_ident() {
        (false, self.parse_var_decl(allow_in=true, consume_semi=true))
      } else {
        self.restore(snap)
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwAwait => {
      let snap = self.save()
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before && self.lex.token_kind == KwUsing {
        self.advance(allow_regex=true)
        if !self.lex.has_line_terminator_before &&
          self.lex.token_kind.is_contextual_ident() {
          (false, self.parse_var_decl(allow_in=true, consume_semi=true))
        } else {
          self.restore(snap)
          self.parse_expr_or_labeled_stmt(is_directive~)
        }
      } else {
        self.restore(snap)
        self.parse_expr_or_labeled_stmt(is_directive~)
      }
    }
    KwIf => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == LParen {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        if self.lex.token_kind == RParen {
          // Crucial: after `if (cond)` regex IS allowed! (`if (a) /re/.test(b)`)
          self.advance(allow_regex=true)
        }
      }
      let (_, first_end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
        single_stmt_body=true,
      )
      let mut end = first_end
      if self.lex.token_kind == KwElse {
        self.advance(allow_regex=true)
        let (_, else_end) = self.parse_statement(
          semicolon_needed=false,
          is_directive=false,
          single_stmt_body=true,
        )
        end = else_end
      }
      (false, end)
    }
    KwWhile | KwWith => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == LParen {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        if self.lex.token_kind == RParen {
          self.advance(allow_regex=true)
        }
      }
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
        single_stmt_body=true,
      )
      (false, end)
    }
    KwDo => {
      self.advance(allow_regex=true)
      let (_, first_end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
        single_stmt_body=true,
      )
      let mut end = first_end
      if self.lex.token_kind == KwWhile {
        self.advance(allow_regex=true)
        if self.lex.token_kind == LParen {
          self.advance(allow_regex=true)
          ignore(self.parse_expr(allow_in=true))
          if self.lex.token_kind == RParen {
            end = self.lex.token_end
            self.advance(allow_regex=true)
          }
        }
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
      }
      (false, end)
    }
    KwFor => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == KwAwait {
        self.advance(allow_regex=true)
      }
      if self.lex.token_kind == LParen {
        self.advance(allow_regex=true)
        if self.lex.token_kind != Semicolon {
          match self.lex.token_kind {
            KwVar | KwConst => {
              self.advance(allow_regex=true)
              ignore(self.parse_var_decl(allow_in=false, consume_semi=false))
            }
            KwLet => {
              let snap = self.save()
              self.advance(allow_regex=false)
              let is_decl = match self.lex.token_kind {
                LBrace | LBracket => true
                k if k.is_contextual_ident() => true
                _ => false
              }
              if is_decl {
                ignore(self.parse_var_decl(allow_in=false, consume_semi=false))
              } else {
                self.restore(snap)
                ignore(self.parse_expr(allow_in=false))
              }
            }
            KwUsing => {
              let snap = self.save()
              self.advance(allow_regex=false)
              if !self.lex.has_line_terminator_before &&
                self.lex.token_kind.is_contextual_ident() &&
                self.lex.token_kind != KwOf &&
                self.lex.token_kind != KwIn {
                ignore(self.parse_var_decl(allow_in=false, consume_semi=false))
              } else {
                self.restore(snap)
                ignore(self.parse_expr(allow_in=false))
              }
            }
            KwAwait => {
              let snap = self.save()
              self.advance(allow_regex=true)
              if !self.lex.has_line_terminator_before &&
                self.lex.token_kind == KwUsing {
                self.advance(allow_regex=true)
                ignore(self.parse_var_decl(allow_in=false, consume_semi=false))
              } else {
                self.restore(snap)
                ignore(self.parse_expr(allow_in=false))
              }
            }
            _ => ignore(self.parse_expr(allow_in=false))
          }
        }
        if self.lex.token_kind == KwIn || self.lex.token_kind == KwOf {
          self.advance(allow_regex=true)
          ignore(self.parse_expr(allow_in=true))
        } else {
          if self.lex.token_kind == Semicolon {
            self.advance(allow_regex=true)
          }
          if self.lex.token_kind != Semicolon && self.lex.token_kind != RParen {
            ignore(self.parse_expr(allow_in=true))
          }
          if self.lex.token_kind == Semicolon {
            self.advance(allow_regex=true)
          }
          if self.lex.token_kind != RParen {
            ignore(self.parse_expr(allow_in=true))
          }
        }
        if self.lex.token_kind == RParen {
          self.advance(allow_regex=true)
        }
      }
      let (_, end) = self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
        single_stmt_body=true,
      )
      (false, end)
    }
    KwSwitch => {
      self.advance(allow_regex=true)
      if self.lex.token_kind == LParen {
        self.advance(allow_regex=true)
        ignore(self.parse_expr(allow_in=true))
        if self.lex.token_kind == RParen {
          self.advance(allow_regex=true)
        }
      }
      let mut end = self.lex.prev_token_end
      if self.lex.token_kind == LBrace {
        self.advance(allow_regex=true)
        let mut case_semi = false
        while self.lex.token_kind != RBrace && self.lex.token_kind != Eof {
          if self.lex.token_kind == KwCase {
            self.advance(allow_regex=true)
            ignore(self.parse_expr(allow_in=true))
            if self.lex.token_kind == Colon {
              self.advance(allow_regex=true)
            }
            case_semi = false
          } else if self.lex.token_kind == KwDefault {
            self.advance(allow_regex=true)
            if self.lex.token_kind == Colon {
              self.advance(allow_regex=true)
            }
            case_semi = false
          } else {
            let (blanked, s_end) = self.parse_statement(
              semicolon_needed=case_semi,
              is_directive=false,
            )
            case_semi = !blanked && s_end > 0 && self.lex.src[s_end - 1] != b';'
          }
        }
        if self.lex.token_kind == RBrace {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        }
      }
      (false, end)
    }
    KwTry => {
      self.advance(allow_regex=true)
      let mut end = self.parse_block_stmt()
      if self.lex.token_kind == KwCatch {
        self.advance(allow_regex=true)
        if self.lex.token_kind == LParen {
          self.advance(allow_regex=true)
          if self.lex.token_kind != RParen {
            self.parse_binding_pattern()
            if self.lex.token_kind == Colon {
              let c_start = self.lex.token_start
              self.lex.next_type_token()
              self.skip_type(
                allow_conditional=true,
                allow_return_predicate=false,
              )
              let c_end = self.lex.prev_token_end
              self.lex.relex_normal(allow_regex=true)
              self.blank_span(c_start, c_end)
            }
          }
          if self.lex.token_kind == RParen {
            self.advance(allow_regex=true)
          }
        }
        end = self.parse_block_stmt()
      }
      if self.lex.token_kind == KwFinally {
        self.advance(allow_regex=true)
        end = self.parse_block_stmt()
      }
      (false, end)
    }
    KwReturn | KwThrow => {
      let kw_end = self.lex.token_end
      self.advance(allow_regex=true)
      let mut end = kw_end
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind != Semicolon &&
        self.lex.token_kind != RBrace &&
        self.lex.token_kind != Eof {
        let expr = self.parse_expr(allow_in=true)
        end = expr.end
        if self.lex.token_kind == Semicolon {
          end = self.lex.token_end
          self.advance(allow_regex=true)
        } else if expr.trailing_as_edit_idx >= 0 {
          self.patch_edit_start_semi(expr.trailing_as_edit_idx)
        }
      } else if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      (false, end)
    }
    KwBreak | KwContinue => {
      let mut end = self.lex.token_end
      self.advance(allow_regex=true)
      if !self.lex.has_line_terminator_before &&
        self.lex.token_kind.is_contextual_ident() {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      (false, end)
    }
    KwDebugger => {
      let mut end = self.lex.token_end
      self.advance(allow_regex=true)
      if self.lex.token_kind == Semicolon {
        end = self.lex.token_end
        self.advance(allow_regex=true)
      }
      (false, end)
    }
    _ => self.parse_expr_or_labeled_stmt(is_directive~)
  }
  self.leave_depth()
  res
}

///|
fn Parser::parse_expr_or_labeled_stmt(
  self : Parser,
  is_directive~ : Bool,
) -> (Bool, Int32) raise StripError {
  // Check labeled statement: `ident : stmt`
  if self.lex.token_kind.is_contextual_ident() {
    let snap = self.save()
    self.advance(allow_regex=false)
    if self.lex.token_kind == Colon {
      self.advance(allow_regex=true)
      return self.parse_statement(
        semicolon_needed=false,
        is_directive=false,
        single_stmt_body=true,
      )
    }
    self.restore(snap)
  }
  let expr = self.parse_expr(allow_in=true)
  let mut end = expr.end
  if self.lex.token_kind == Semicolon {
    end = self.lex.token_end
    self.advance(allow_regex=true)
  } else if expr.trailing_as_edit_idx >= 0 {
    self.patch_edit_start_semi(expr.trailing_as_edit_idx)
  }
  ignore(is_directive)
  (false, end)
}

///|
fn Parser::parse_block_stmt(self : Parser) -> Int32 raise StripError {
  self.enter_depth()
  self.advance(allow_regex=true)
  self.parse_statement_list(stop_at_rbrace=true, is_directive_scope=false)
  let end = if self.lex.token_kind == RBrace {
    let e = self.lex.token_end
    self.advance(allow_regex=true)
    e
  } else {
    self.lex.prev_token_end
  }
  self.leave_depth()
  end
}

///|
fn Parser::parse_statement_list(
  self : Parser,
  stop_at_rbrace~ : Bool,
  is_directive_scope~ : Bool,
) -> Unit raise StripError {
  let mut semicolon_needed = false
  let mut in_directive_prologue = is_directive_scope
  while self.lex.token_kind != Eof {
    if stop_at_rbrace && self.lex.token_kind == RBrace {
      break
    }
    let before_pos = self.lex.token_start
    let (blanked, end) = self.parse_statement(
      semicolon_needed~,
      is_directive=in_directive_prologue,
    )
    if !blanked {
      in_directive_prologue = false
      semicolon_needed = end > 0 && self.lex.src[end - 1] != b';'
    } else {
      semicolon_needed = false
    }
    // Safety progress guard against malformed input
    if self.lex.token_start == before_pos && self.lex.token_kind != Eof {
      self.advance(allow_regex=true)
    }
  }
}

///|
fn Parser::parse_program(self : Parser) -> Unit raise StripError {
  self.lex.next_token()
  self.parse_statement_list(stop_at_rbrace=false, is_directive_scope=true)
}
