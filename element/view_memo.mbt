///|
/// The last decision is about view construction, not frame acceptance.
#derive(Eq, Debug)
pub(all) enum ViewDecision {
  Cold
  InputsChanged
  Reused
}

///|
#derive(Eq, Debug)
pub struct ViewMemoStats {
  builds : UInt64
  reuses : UInt64
  last : ViewDecision?
}

///|
/// One retained declaration per app-owned view slot. Inputs must be immutable
/// snapshots and include every dependency, including event destinations.
pub struct ViewMemo[Input, Msg] {
  priv build : (Input) -> Element[Msg]
  priv same : (Input, Input) -> Bool
  priv mut cached : (Input, Element[Msg])?
  priv mut builds : UInt64
  priv mut reuses : UInt64
  priv mut last : ViewDecision?
}

///|
pub fn[Input : Eq, Msg] ViewMemo::new(
  build : (Input) -> Element[Msg],
) -> ViewMemo[Input, Msg] {
  ViewMemo::by(build, (a, b) => a == b)
}

///|
/// Use a custom equality check for large immutable inputs. Equality must
/// imply equivalent rendering, actions and accessibility semantics.
pub fn[Input, Msg] ViewMemo::by(
  build : (Input) -> Element[Msg],
  same : (Input, Input) -> Bool,
) -> ViewMemo[Input, Msg] {
  { build, same, cached: None, builds: 0UL, reuses: 0UL, last: None, }
}

///|
/// Descendants are sealed on attachment. Copy every mutable root buffer
/// so the caller can apply per-frame modifiers without editing the cache.
fn[Msg] Element::fresh_root(self : Element[Msg]) -> Element[Msg] {
  {
    ..self,
    kind: match self.kind {
      Box(kids) => Box(kids.copy())
      Text(_, _, _) => self.kind
    },
    is_frozen: false,
    state_deltas: self.state_deltas.copy(),
    keymap_bindings: self.keymap_bindings.copy(),
    transform_deltas: self.transform_deltas.copy(),
    springs: self.springs.copy(),
  }
}

///|
/// Returns a fresh, editable root even on a cache hit. Bind frame-local
/// actions here, after rendering. No arena indices or stable IDs are cached.
pub fn[Input, Msg] ViewMemo::render(
  self : ViewMemo[Input, Msg],
  input : Input,
) -> Element[Msg] {
  if self.cached is Some((previous, root)) && (self.same)(previous, input) {
    self.reuses += 1UL
    self.last = Some(Reused)
    return root.fresh_root()
  }
  let root = (self.build)(input)
  root.seal()
  self.builds += 1UL
  self.last = Some(if self.cached is None { Cold } else { InputsChanged })
  self.cached = Some((input, root))
  root.fresh_root()
}

///|
/// Release the retained input and tree. Counters are cumulative.
pub fn[Input, Msg] ViewMemo::clear(self : ViewMemo[Input, Msg]) -> Unit {
  self.cached = None
  self.last = None
}

///|
pub fn[Input, Msg] ViewMemo::stats(
  self : ViewMemo[Input, Msg],
) -> ViewMemoStats {
  { builds: self.builds, reuses: self.reuses, last: self.last, }
}

///|
/// Only labels and counters cross the inspection boundary. Use stable,
/// unique, non-empty labels independent of user input.
pub fn view_updates_json(rows : Array[(String, ViewMemoStats)]) -> String {
  Json::array(
    rows.map(row => {
      let (id, stats) = row
      let last : Json = match stats.last {
        None => Json::null()
        Some(Cold) => Json::string("cold")
        Some(InputsChanged) => Json::string("inputsChanged")
        Some(Reused) => Json::string("reused")
      }
      {
        "id": Json::string(id),
        "builds": Json::number(stats.builds.to_double()),
        "reuses": Json::number(stats.reuses.to_double()),
        "last": last,
      }
    }),
  ).stringify()
}
