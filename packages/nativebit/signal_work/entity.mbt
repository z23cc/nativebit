///|
/// A window's UI-thread entry point. It borrows the driver's lifetime.
pub struct WindowContext {
  priv driver : @signal.SceneDriver
}

///|
pub fn WindowContext::new(driver : @signal.SceneDriver) -> WindowContext {
  { driver, }
}

///|
/// Batch a callback as app input. Late callbacks after window teardown are ignored.
pub fn WindowContext::invoke(self : WindowContext, f : () -> Unit) -> Bool {
  guard !self.driver.root_scope().is_disposed() else { return false }
  self.driver.invoke_app(f)
  true
}

///|
/// A shared model with a distinct identity per creation, even for equal values.
/// Closing stops work immediately. A mounted view may retain its rendering
/// resources through the end of its own scope.
pub struct Entity[T] {
  priv value : @signal.Signal[T?]
  priv lifetime : @signal.Scope
  priv resources : @signal.Scope
  priv mut views : Int32
  priv mut root : @signal.Scope?
}

///|
/// Create a model on the UI thread. A closed window produces a closed model.
pub fn[T] WindowContext::entity(self : WindowContext, initial : T) -> Entity[T] {
  let root = self.driver.root_scope()
  let resources = root.child()
  let lifetime = resources.child()
  let value = lifetime.signal(Some(initial))
  let model : Entity[T] = {
    value,
    lifetime,
    resources,
    views: 0,
    root: Some(root),
  }
  lifetime.on_cleanup(() => {
    model.root = None
    value.set(None)
    if model.views == 0 {
      resources.dispose()
    }
  })
  model
}

///|
/// Tracked read. A binding sees None after the entity closes.
pub fn[T] Entity::get(self : Entity[T]) -> T? {
  if self.lifetime.is_disposed() {
    None
  } else {
    self.value.get()
  }
}

///|
/// Read without subscribing the caller.
pub fn[T] Entity::peek(self : Entity[T]) -> T? {
  if self.lifetime.is_disposed() {
    None
  } else {
    self.value.peek()
  }
}

///|
/// Publish to all readers. A closed entity cannot be revived.
pub fn[T] Entity::set(self : Entity[T], value : T) -> Bool {
  guard !self.lifetime.is_disposed() else { return false }
  self.value.set(Some(value))
  true
}

///|
/// Own effects and FrameWork tasks here so they stop on close.
pub fn[T] Entity::scope(self : Entity[T]) -> @signal.Scope {
  self.lifetime
}

///|
/// Own view-facing buffers here. The entity controls disposal of this scope.
pub fn[T] Entity::resources(self : Entity[T]) -> @signal.Scope {
  self.resources
}

///|
/// Call once per mounted view, using its independent scope in the same window.
pub fn[T] Entity::retain_until(self : Entity[T], view : @signal.Scope) -> Bool {
  guard self.root is Some(root) &&
    root.owns(view) &&
    !self.resources.owns(view) &&
    !view.owns(self.resources) else {
    return false
  }
  self.views += 1
  view.on_cleanup(() => {
    self.views -= 1
    if self.views == 0 && self.lifetime.is_disposed() {
      self.resources.dispose()
    }
  })
  true
}

///|
pub fn[T] Entity::close(self : Entity[T]) -> Unit {
  self.lifetime.dispose()
}
