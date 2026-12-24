///|
pub using @engine {type WritingDirection}

///|
priv struct Writing {
  flow : @engine.WritingFlow
  context : ContextKey[(() -> WritingDirection)?]
  mut window : () -> WritingDirection
  wrap : (&@engine.TextLayoutPort) -> &@engine.TextLayoutPort
  roving : (@engine.StableId, UInt32) -> UInt32
  layer : (Scope, NodeHandle) -> Unit
  navigate : (
    &@engine.TextLayoutPort,
    @engine.StableId,
    @engine.TextEditState,
    UInt32,
    Bool,
  ) -> @engine.TextEditState?
  physical : (Scope, NodeHandle) -> Scope
}

///|
fn SceneDriver::layout_port(
  self : SceneDriver,
  host : &@engine.TextLayoutPort,
) -> &@engine.TextLayoutPort {
  match self.writing {
    None => host
    Some(w) => (w.wrap)(host)
  }
}

///|
fn SceneDriver::writing_state(self : SceneDriver) -> Writing {
  if self.writing is Some(state) {
    return state
  }
  let flow = @engine.WritingFlow::new(self.scene)
  flow.enable_carets(@graphemes.next_boundary)
  let context : ContextKey[(() -> WritingDirection)?] = ContextKey::new(None)
  let state : Writing = {
    flow,
    context,
    window: () => Ltr,
    wrap: port => flow.port(port),
    navigate: (port, id, state, sel, shift) => {
      flow.visual_move(port, id, state, sel, shift)
    },
    physical: (scope, root) => {
      guard root.is_alive() && physical_equal(root.scene(), self.scene) else {
        return scope
      }
      let child = scope.child()
      child.provide(context, Some(() => Ltr))
      flow.set(Some(root.id()), Some(Ltr))
      child.on_cleanup(() => flow.set(Some(root.id()), None))
      child
    },
    roving: (id, key) => {
      if flow.direction_at(id) is Rtl {
        flip_arrow(key)
      } else {
        key
      }
    },
    layer: (scope, wrapper) => {
      if context.get(scope) is Some(read) {
        scope.effect(() => flow.set(Some(wrapper.id()), Some(read())))
      }
    },
  }
  self.writing = Some(state)
  state
}

///|
/// Bind once at window construction or on a dedicated child scope and its root node.
/// Layers declared in that scope inherit the same direction across the layer stack.
pub fn SceneDriver::bind_direction(
  self : SceneDriver,
  scope : Scope,
  read : () -> WritingDirection,
  root? : NodeHandle,
) -> Unit {
  guard !scope.is_disposed() else { return }
  if root is Some(node) &&
    (!node.is_alive() || !physical_equal(node.scene(), self.scene)) {
    return
  }
  let state = self.writing_state()
  match root {
    Some(_) => scope.provide(state.context, Some(read))
    None => state.window = read
  }
  let id = root.map(node => node.id())
  scope.effect(() => state.flow.set(id, Some(read())))
  scope.on_cleanup(() => {
    if id is None {
      state.window = () => Ltr
    }
    state.flow.set(id, None)
  })
}

///|
pub fn SceneDriver::direction(
  self : SceneDriver,
  scope : Scope,
) -> WritingDirection {
  guard self.writing is Some(state) else { return Ltr }
  state.context.get(scope).unwrap_or(state.window)()
}

///|
/// A coordinate surface such as a time axis keeps its internal x increasing to the right.
/// Construct the children in the returned scope so layers and scroll readers agree.
pub fn SceneDriver::physical_scope(
  self : SceneDriver,
  scope : Scope,
  root : NodeHandle,
) -> Scope {
  guard self.writing is Some(w) else { return scope }
  (w.physical)(scope, root)
}

///|
fn flip_arrow(key : UInt32) -> UInt32 {
  if key == @engine.vk_left {
    @engine.vk_right
  } else if key == @engine.vk_right {
    @engine.vk_left
  } else {
    key
  }
}

///|
/// Direction resolved by the last layout, including internal physical surfaces.
pub fn SceneDriver::direction_at(
  self : SceneDriver,
  id : @engine.StableId,
) -> WritingDirection {
  guard self.writing is Some(w) else { return Ltr }
  w.flow.direction_at(id)
}
