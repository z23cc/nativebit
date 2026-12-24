///|
priv enum Predicate {
  Name(String)
  And(Predicate, Predicate)
  Or(Predicate, Predicate)
  Not(Predicate)
  Always
}

///|
priv struct Sequence {
  keys : Array[UInt32]
  condition : String
  pred : Predicate
}

///|
fn predicate(text : String) -> Predicate? {
  if text == "" {
    return Some(Always)
  }
  guard text.length() <= 192 else { return None }
  let tokens = text
    .replace_all(old="(", new=" ( ")
    .replace_all(old=")", new=" ) ")
    .split(" ")
    .filter(x => !x.is_empty())
    .map(x => x.to_owned())
    .to_array()
  let mut i = 0
  fn take(word : String) -> Bool {
    guard tokens.get(i) == Some(word) else { return false }
    i += 1
    true
  }
  fn parse(level : Int32) -> Predicate? {
    let mut lhs = if take("not") {
      guard parse(3) is Some(x) else { return None }
      Not(x)
    } else if take("(") {
      guard parse(1) is Some(x) && take(")") else { return None }
      x
    } else {
      guard tokens.get(i) is Some(word) &&
        word != "and" &&
        word != "or" &&
        word != "when" &&
        word
        .iter()
        .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_' | '.' | '-')) else {
        return None
      }
      i += 1
      Name(word)
    }
    while i < tokens.length() {
      if level <= 2 && take("and") {
        guard parse(3) is Some(rhs) else { return None }
        lhs = And(lhs, rhs)
      } else if level == 1 && take("or") {
        guard parse(2) is Some(rhs) else { return None }
        lhs = Or(lhs, rhs)
      } else {
        break
      }
    }
    Some(lhs)
  }
  let result = parse(1)
  if i == tokens.length() {
    result
  } else {
    None
  }
}

///|
/// A true expression ranks by its innermost matching node. Negative tests
/// constrain a binding without inventing a node.
fn Predicate::score(self : Predicate, read : (String) -> Int32) -> Int32 {
  match self {
    Always => 0
    Name(n) => read(n)
    Not(a) => if a.score(read) < 0 { 0 } else { -1 }
    Or(a, b) => a.score(read).max(b.score(read))
    And(a, b) => {
      let x = a.score(read)
      let y = b.score(read)
      if x < 0 || y < 0 {
        -1
      } else {
        x.max(y)
      }
    }
  }
}

///|
fn Predicate::overlaps(self : Predicate, other : Predicate) -> Bool {
  let both = And(self, other)
  let index = Map([])
  both.score(name => {
    if !index.contains(name) {
      index[name] = index.length()
    }
    0
  })
  |> ignore
  if index.length() > 8 {
    return true
  }
  for bits in 0..<(1 << index.length()) {
    if both.score(n => if (bits & (1 << index[n])) != 0 { 0 } else { -1 }) >= 0 {
      return true
    }
  }
  false
}

///|
pub fn[A] CommandRegistry::key_context(
  self : CommandRegistry[A],
  node : @signal.NodeHandle,
  names : () -> Array[String],
) -> Bool {
  guard self.driver is Some(d) &&
    physical_equal(d.scene(), node.scene()) &&
    !node.scope().is_disposed() &&
    !self.owner.is_disposed() else {
    return false
  }
  let id = node.id()
  let key = (id.gen.to_uint64() << 32) |
    id.idx.reinterpret_as_uint().to_uint64()
  self.contexts[key] = names
  node.scope().on_cleanup(() => self.contexts.remove(key))
  true
}

///|
fn[A] CommandRegistry::rank(
  self : CommandRegistry[A],
  k : CommandKeys,
) -> Int32 {
  guard self.edits.peek().get(k.id) is Some(seq) &&
    seq.condition != "" &&
    self.driver is Some(d) else {
    return 0
  }
  let scene = d.scene()
  let depths = Map([])
  let mut depth = 0x7fffffff
  let id = scene.focused_id()
  let focus = if id.is_present() {
    id
  } else {
    d.root().map_or(id, root => root.id())
  }
  scene.ax_live_is_hidden(focus, key => {
    if self.contexts.get(key) is Some(read) {
      for name in read() {
        if !depths.contains(name) {
          depths[name] = depth
        }
      }
    }
    depth -= 1
    false
  })
  |> ignore
  seq.pred.score(n => depths.get(n).unwrap_or(-1))
}
