///|
/// What one node showed in a frame (rule G1): its record key, for a data row bound with
/// `bind_record_key`, and its rect, for a drag node.
priv struct Published {
  key : UInt64?
  rect : @nb.Rect?
}

///|
/// The frozen targets of rule G, reachable only through `on_drag` and `bind_record_key`. Each
/// staged frame records the key and rect of every registered node; `Accepted` promotes that record
/// to the published one, which `Retry` and the other results leave as it was, like the accepted
/// hit table it goes with. Input found by the published hits reads its key and rect from here.
priv struct PublishHook {
  keys : Map[UInt64, () -> UInt64?]
  rects : Map[UInt64, Bool]
  /// Records the registered nodes for the frame being staged.
  stage : () -> Unit
  /// Makes the staged record the published one.
  promote : () -> Unit
  key : (@engine.StableId) -> UInt64?
  rect : (@engine.StableId) -> @nb.Rect?
}

///|
fn SceneDriver::publish_hook(self : SceneDriver) -> PublishHook {
  match self.publish {
    Some(h) => h
    None => {
      let keys : Map[UInt64, () -> UInt64?] = Map([])
      let rects : Map[UInt64, Bool] = Map([])
      let staged : Ref[Map[UInt64, Published]] = Ref(Map([]))
      let published : Ref[Map[UInt64, Published]] = Ref(Map([]))
      let record = (pk : UInt64) => {
        let id = unpack_id(pk)
        let key = match keys.get(pk) {
          Some(f) => self.graph.untrack(f)
          None => None
        }
        let rect = if rects.contains(pk) {
          self.scene.abs_rect(id)
        } else {
          None
        }
        { key, rect, }
      }
      let h : PublishHook = {
        keys,
        rects,
        stage: () => {
          let next : Map[UInt64, Published] = Map([])
          for pk, _ in keys {
            next[pk] = record(pk)
          }
          for pk, _ in rects {
            if !next.contains(pk) {
              next[pk] = record(pk)
            }
          }
          staged.val = next
        },
        promote: () => published.val = staged.val,
        key: id => {
          match published.val.get(pack_id(id)) {
            Some(p) => p.key
            None => None
          }
        },
        rect: id => {
          match published.val.get(pack_id(id)) {
            Some(p) => p.rect
            None => None
          }
        },
      }
      self.publish = Some(h)
      h
    }
  }
}

///|
/// Registers `node` for its rect to be published; the entry goes with the node's `Scope`.
fn PublishHook::publish_rect(self : PublishHook, node : NodeHandle) -> Unit {
  let pk = pack_id(node.id())
  if !self.rects.contains(pk) {
    self.rects[pk] = true
    node.scope().on_cleanup(() => self.rects.remove(pk))
  }
}

///|
/// Binds the record a data row shows: `key` names that record now (for a row of a virtual list,
/// the key of the record at the row's index), `None` while the row shows none. Each staged frame records it, and a click or AX
/// Press on the row reads the record its accepted frame showed through `input_record`, so data
/// that moved under the row since does not redirect the activation (rule G). Rebinding replaces
/// the reader; the binding goes with the node's `Scope`. Returns `false` for a node of another
/// scene or one already released.
pub fn SceneDriver::bind_record_key(
  self : SceneDriver,
  node : NodeHandle,
  key : () -> UInt64?,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let h = self.publish_hook()
  let pk = pack_id(node.id())
  if !h.keys.contains(pk) {
    node.scope().on_cleanup(() => h.keys.remove(pk))
  }
  h.keys[pk] = key
  true
}
