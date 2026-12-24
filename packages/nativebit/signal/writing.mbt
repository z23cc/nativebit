///|
pub using @engine {type WritingDirection}

///|
priv struct Writing {
  flow : @engine.WritingFlow
  context : ContextKey[(() -> WritingDirection)?]
  mut window : () -> WritingDirection
  wrap : (&@engine.TextLayoutPort) -> &@engine.TextLayoutPort
  layer : (Scope, NodeHandle) -> Unit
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
  let context : ContextKey[(() -> WritingDirection)?] = ContextKey::new(None)
  let state : Writing = {
    flow,
    context,
    window: () => Ltr,
    wrap: port => flow.port(port),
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
