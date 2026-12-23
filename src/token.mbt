///|
#derive(Eq)
priv enum TokenKind {
  Eof
  Ident
  PrivateIdent
  Number
  String
  Regex
  TemplateNoSub
  TemplateHead
  TemplateMiddle
  TemplateTail
  // Punctuators & Operators
  LParen
  RParen
  LBracket
  RBracket
  LBrace
  RBrace
  Dot
  DotDotDot
  QuestionDot
  Semicolon
  Comma
  Colon
  Question
  QuestionQuestion
  QuestionQuestionEq
  At
  Arrow
  Eq
  EqEq
  EqEqEq
  Bang
  BangEq
  BangEqEq
  Lt
  LtEq
  LtLt
  LtLtEq
  Gt
  GtEq
  GtGt
  GtGtEq
  GtGtGt
  GtGtGtEq
  Plus
  PlusPlus
  PlusEq
  Minus
  MinusMinus
  MinusEq
  Star
  StarStar
  StarEq
  StarStarEq
  Slash
  SlashEq
  Percent
  PercentEq
  Amp
  AmpAmp
  AmpEq
  AmpAmpEq
  Pipe
  PipePipe
  PipeEq
  PipePipeEq
  Caret
  CaretEq
  Tilde
  // Hard JS Keywords
  KwAwait
  KwBreak
  KwCase
  KwCatch
  KwClass
  KwConst
  KwContinue
  KwDebugger
  KwDefault
  KwDelete
  KwDo
  KwElse
  KwEnum
  KwExport
  KwExtends
  KwFalse
  KwFinally
  KwFor
  KwFunction
  KwIf
  KwImport
  KwIn
  KwInstanceof
  KwLet
  KwNew
  KwNull
  KwReturn
  KwStatic
  KwSuper
  KwSwitch
  KwThis
  KwThrow
  KwTrue
  KwTry
  KwTypeof
  KwVar
  KwVoid
  KwWhile
  KwWith
  KwYield
  // Contextual JS/TS Keywords
  KwAbstract
  KwAccessor
  KwAny
  KwAs
  KwAsserts
  KwAsync
  KwBigint
  KwBoolean
  KwConstructor
  KwDeclare
  KwFrom
  KwGet
  KwGlobal
  KwImplements
  KwInfer
  KwInterface
  KwIntrinsic
  KwIs
  KwKeyof
  KwModule
  KwNamespace
  KwNever
  KwNumber
  KwObject
  KwOf
  KwOut
  KwOverride
  KwPrivate
  KwProtected
  KwPublic
  KwReadonly
  KwRequire
  KwSatisfies
  KwSet
  KwString
  KwSymbol
  KwType
  KwUndefined
  KwUnique
  KwUnknown
  KwUsing
}

///|
/// True if `self` is an identifier or any keyword (valid as property name after `.`, in object/class/type members).
fn TokenKind::is_ident_or_keyword(self : TokenKind) -> Bool {
  match self {
    Ident
    | KwAwait
    | KwBreak
    | KwCase
    | KwCatch
    | KwClass
    | KwConst
    | KwContinue
    | KwDebugger
    | KwDefault
    | KwDelete
    | KwDo
    | KwElse
    | KwEnum
    | KwExport
    | KwExtends
    | KwFalse
    | KwFinally
    | KwFor
    | KwFunction
    | KwIf
    | KwImport
    | KwIn
    | KwInstanceof
    | KwLet
    | KwNew
    | KwNull
    | KwReturn
    | KwStatic
    | KwSuper
    | KwSwitch
    | KwThis
    | KwThrow
    | KwTrue
    | KwTry
    | KwTypeof
    | KwVar
    | KwVoid
    | KwWhile
    | KwWith
    | KwYield
    | KwAbstract
    | KwAccessor
    | KwAny
    | KwAs
    | KwAsserts
    | KwAsync
    | KwBigint
    | KwBoolean
    | KwConstructor
    | KwDeclare
    | KwFrom
    | KwGet
    | KwGlobal
    | KwImplements
    | KwInfer
    | KwInterface
    | KwIntrinsic
    | KwIs
    | KwKeyof
    | KwModule
    | KwNamespace
    | KwNever
    | KwNumber
    | KwObject
    | KwOf
    | KwOut
    | KwOverride
    | KwPrivate
    | KwProtected
    | KwPublic
    | KwReadonly
    | KwRequire
    | KwSatisfies
    | KwSet
    | KwString
    | KwSymbol
    | KwType
    | KwUndefined
    | KwUnique
    | KwUnknown
    | KwUsing => true
    _ => false
  }
}

///|
/// True if `self` is a regular identifier or a contextual keyword (valid as a binding/variable/type-alias identifier).
fn TokenKind::is_contextual_ident(self : TokenKind) -> Bool {
  match self {
    Ident
    | KwAwait
    | KwLet
    | KwStatic
    | KwYield
    | KwAbstract
    | KwAccessor
    | KwAny
    | KwAs
    | KwAsserts
    | KwAsync
    | KwBigint
    | KwBoolean
    | KwConstructor
    | KwDeclare
    | KwFrom
    | KwGet
    | KwGlobal
    | KwImplements
    | KwInfer
    | KwInterface
    | KwIntrinsic
    | KwIs
    | KwKeyof
    | KwModule
    | KwNamespace
    | KwNever
    | KwNumber
    | KwObject
    | KwOf
    | KwOut
    | KwOverride
    | KwPrivate
    | KwProtected
    | KwPublic
    | KwReadonly
    | KwRequire
    | KwSatisfies
    | KwSet
    | KwString
    | KwSymbol
    | KwType
    | KwUndefined
    | KwUnique
    | KwUnknown
    | KwUsing => true
    _ => false
  }
}

///|
/// Zero-allocation byte-slice match helper.
fn bytes_eq_ascii(src : Bytes, start : Int32, target : Bytes) -> Bool {
  src.range_equal(start~, target, other_start=0, len=target.length())
}

///|
/// Zero-allocation keyword classifier switched by byte length and first byte.
fn classify_ident(src : Bytes, start : Int32, end : Int32) -> TokenKind {
  let len = end - start
  if len < 2 || len > 11 {
    return Ident
  }
  let first = src[start]
  match len {
    2 =>
      match first {
        b'a' => if bytes_eq_ascii(src, start, b"as") { KwAs } else { Ident }
        b'd' => if bytes_eq_ascii(src, start, b"do") { KwDo } else { Ident }
        b'i' =>
          if bytes_eq_ascii(src, start, b"if") {
            KwIf
          } else if bytes_eq_ascii(src, start, b"in") {
            KwIn
          } else if bytes_eq_ascii(src, start, b"is") {
            KwIs
          } else {
            Ident
          }
        b'o' => if bytes_eq_ascii(src, start, b"of") { KwOf } else { Ident }
        _ => Ident
      }
    3 =>
      match first {
        b'a' => if bytes_eq_ascii(src, start, b"any") { KwAny } else { Ident }
        b'f' => if bytes_eq_ascii(src, start, b"for") { KwFor } else { Ident }
        b'g' => if bytes_eq_ascii(src, start, b"get") { KwGet } else { Ident }
        b'l' => if bytes_eq_ascii(src, start, b"let") { KwLet } else { Ident }
        b'n' => if bytes_eq_ascii(src, start, b"new") { KwNew } else { Ident }
        b'o' => if bytes_eq_ascii(src, start, b"out") { KwOut } else { Ident }
        b's' => if bytes_eq_ascii(src, start, b"set") { KwSet } else { Ident }
        b't' => if bytes_eq_ascii(src, start, b"try") { KwTry } else { Ident }
        b'v' => if bytes_eq_ascii(src, start, b"var") { KwVar } else { Ident }
        _ => Ident
      }
    4 =>
      match first {
        b'c' => if bytes_eq_ascii(src, start, b"case") { KwCase } else { Ident }
        b'e' =>
          if bytes_eq_ascii(src, start, b"else") {
            KwElse
          } else if bytes_eq_ascii(src, start, b"enum") {
            KwEnum
          } else {
            Ident
          }
        b'f' => if bytes_eq_ascii(src, start, b"from") { KwFrom } else { Ident }
        b'n' => if bytes_eq_ascii(src, start, b"null") { KwNull } else { Ident }
        b't' =>
          if bytes_eq_ascii(src, start, b"this") {
            KwThis
          } else if bytes_eq_ascii(src, start, b"true") {
            KwTrue
          } else if bytes_eq_ascii(src, start, b"type") {
            KwType
          } else {
            Ident
          }
        b'v' => if bytes_eq_ascii(src, start, b"void") { KwVoid } else { Ident }
        b'w' => if bytes_eq_ascii(src, start, b"with") { KwWith } else { Ident }
        _ => Ident
      }
    5 =>
      match first {
        b'a' =>
          if bytes_eq_ascii(src, start, b"async") {
            KwAsync
          } else if bytes_eq_ascii(src, start, b"await") {
            KwAwait
          } else {
            Ident
          }
        b'b' =>
          if bytes_eq_ascii(src, start, b"break") {
            KwBreak
          } else {
            Ident
          }
        b'c' =>
          if bytes_eq_ascii(src, start, b"catch") {
            KwCatch
          } else if bytes_eq_ascii(src, start, b"class") {
            KwClass
          } else if bytes_eq_ascii(src, start, b"const") {
            KwConst
          } else {
            Ident
          }
        b'f' =>
          if bytes_eq_ascii(src, start, b"false") {
            KwFalse
          } else {
            Ident
          }
        b'i' =>
          if bytes_eq_ascii(src, start, b"infer") {
            KwInfer
          } else {
            Ident
          }
        b'k' =>
          if bytes_eq_ascii(src, start, b"keyof") {
            KwKeyof
          } else {
            Ident
          }
        b'n' =>
          if bytes_eq_ascii(src, start, b"never") {
            KwNever
          } else {
            Ident
          }
        b's' =>
          if bytes_eq_ascii(src, start, b"super") {
            KwSuper
          } else {
            Ident
          }
        b't' =>
          if bytes_eq_ascii(src, start, b"throw") {
            KwThrow
          } else {
            Ident
          }
        b'u' =>
          if bytes_eq_ascii(src, start, b"using") {
            KwUsing
          } else {
            Ident
          }
        b'w' =>
          if bytes_eq_ascii(src, start, b"while") {
            KwWhile
          } else {
            Ident
          }
        b'y' =>
          if bytes_eq_ascii(src, start, b"yield") {
            KwYield
          } else {
            Ident
          }
        _ => Ident
      }
    6 =>
      match first {
        b'b' =>
          if bytes_eq_ascii(src, start, b"bigint") {
            KwBigint
          } else {
            Ident
          }
        b'd' =>
          if bytes_eq_ascii(src, start, b"delete") {
            KwDelete
          } else {
            Ident
          }
        b'e' =>
          if bytes_eq_ascii(src, start, b"export") {
            KwExport
          } else {
            Ident
          }
        b'g' =>
          if bytes_eq_ascii(src, start, b"global") {
            KwGlobal
          } else {
            Ident
          }
        b'i' =>
          if bytes_eq_ascii(src, start, b"import") {
            KwImport
          } else {
            Ident
          }
        b'm' =>
          if bytes_eq_ascii(src, start, b"module") {
            KwModule
          } else {
            Ident
          }
        b'n' =>
          if bytes_eq_ascii(src, start, b"number") {
            KwNumber
          } else {
            Ident
          }
        b'o' =>
          if bytes_eq_ascii(src, start, b"object") {
            KwObject
          } else {
            Ident
          }
        b'p' =>
          if bytes_eq_ascii(src, start, b"public") {
            KwPublic
          } else {
            Ident
          }
        b'r' =>
          if bytes_eq_ascii(src, start, b"return") {
            KwReturn
          } else {
            Ident
          }
        b's' =>
          if bytes_eq_ascii(src, start, b"static") {
            KwStatic
          } else if bytes_eq_ascii(src, start, b"string") {
            KwString
          } else if bytes_eq_ascii(src, start, b"switch") {
            KwSwitch
          } else if bytes_eq_ascii(src, start, b"symbol") {
            KwSymbol
          } else {
            Ident
          }
        b't' =>
          if bytes_eq_ascii(src, start, b"typeof") {
            KwTypeof
          } else {
            Ident
          }
        b'u' =>
          if bytes_eq_ascii(src, start, b"unique") {
            KwUnique
          } else {
            Ident
          }
        _ => Ident
      }
    7 =>
      match first {
        b'a' =>
          if bytes_eq_ascii(src, start, b"asserts") {
            KwAsserts
          } else {
            Ident
          }
        b'b' =>
          if bytes_eq_ascii(src, start, b"boolean") {
            KwBoolean
          } else {
            Ident
          }
        b'd' =>
          if bytes_eq_ascii(src, start, b"declare") {
            KwDeclare
          } else if bytes_eq_ascii(src, start, b"default") {
            KwDefault
          } else {
            Ident
          }
        b'e' =>
          if bytes_eq_ascii(src, start, b"extends") {
            KwExtends
          } else {
            Ident
          }
        b'f' =>
          if bytes_eq_ascii(src, start, b"finally") {
            KwFinally
          } else {
            Ident
          }
        b'p' =>
          if bytes_eq_ascii(src, start, b"private") {
            KwPrivate
          } else {
            Ident
          }
        b'r' =>
          if bytes_eq_ascii(src, start, b"require") {
            KwRequire
          } else {
            Ident
          }
        b'u' =>
          if bytes_eq_ascii(src, start, b"unknown") {
            KwUnknown
          } else {
            Ident
          }
        _ => Ident
      }
    8 =>
      match first {
        b'a' =>
          if bytes_eq_ascii(src, start, b"abstract") {
            KwAbstract
          } else if bytes_eq_ascii(src, start, b"accessor") {
            KwAccessor
          } else {
            Ident
          }
        b'c' =>
          if bytes_eq_ascii(src, start, b"continue") {
            KwContinue
          } else {
            Ident
          }
        b'd' =>
          if bytes_eq_ascii(src, start, b"debugger") {
            KwDebugger
          } else {
            Ident
          }
        b'f' =>
          if bytes_eq_ascii(src, start, b"function") {
            KwFunction
          } else {
            Ident
          }
        b'o' =>
          if bytes_eq_ascii(src, start, b"override") {
            KwOverride
          } else {
            Ident
          }
        b'r' =>
          if bytes_eq_ascii(src, start, b"readonly") {
            KwReadonly
          } else {
            Ident
          }
        _ => Ident
      }
    9 =>
      match first {
        b'i' =>
          if bytes_eq_ascii(src, start, b"interface") {
            KwInterface
          } else if bytes_eq_ascii(src, start, b"intrinsic") {
            KwIntrinsic
          } else {
            Ident
          }
        b'n' =>
          if bytes_eq_ascii(src, start, b"namespace") {
            KwNamespace
          } else {
            Ident
          }
        b'p' =>
          if bytes_eq_ascii(src, start, b"protected") {
            KwProtected
          } else {
            Ident
          }
        b's' =>
          if bytes_eq_ascii(src, start, b"satisfies") {
            KwSatisfies
          } else {
            Ident
          }
        b'u' =>
          if bytes_eq_ascii(src, start, b"undefined") {
            KwUndefined
          } else {
            Ident
          }
        _ => Ident
      }
    10 =>
      match first {
        b'i' =>
          if bytes_eq_ascii(src, start, b"implements") {
            KwImplements
          } else if bytes_eq_ascii(src, start, b"instanceof") {
            KwInstanceof
          } else {
            Ident
          }
        _ => Ident
      }
    11 =>
      match first {
        b'c' =>
          if bytes_eq_ascii(src, start, b"constructor") {
            KwConstructor
          } else {
            Ident
          }
        _ => Ident
      }
    _ => Ident
  }
}
