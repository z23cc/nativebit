///|
/// The glyph geometry one plain text field showed in a staged frame (rule
/// L3): the text it was shaped from, the shaped paragraph, its font size
/// as presented in that frame. Pointer positioning
/// reads an offset out of it only while the buffer still shows exactly
/// this text, so an offset from an older frame is never applied to a
/// different text instance.
priv struct TextGeometry {
  text : String
  shape : @engine.ShapedParagraph
  font_size : Float
}

///|
/// What one node showed in a frame (rule G1): its record key, for a data row bound with
/// `bind_record_key`, its rect, for a drag node, and its text geometry, for a plain text field.
priv struct Published {
  key : UInt64?
  rect : @nb.Rect?
  text_geom : TextGeometry?
}

///|
/// The frozen targets of rule G, including plain text fields. Each
/// staged frame records the key and rect of every registered node; `Accepted` promotes that record
/// to the published one, which `Retry` and the other results leave as it was, like the accepted
/// hit table it goes with. Input found by the published hits reads its key and rect from here.
priv struct PublishHook {
  keys : Map[UInt64, () -> UInt64?]
  rects : Map[UInt64, Bool]
  texts : Map[UInt64, Bool]
  /// Records the registered nodes for the frame being staged.
  stage : () -> Unit
  /// Makes the staged record the published one.
  promote : () -> Unit
  key : (@engine.StableId) -> UInt64?
  rect : (@engine.StableId) -> @nb.Rect?
  text_geom : (@engine.StableId) -> TextGeometry?
}

///|
fn SceneDriver::publish_hook(self : SceneDriver) -> PublishHook {
  match self.publish {
    Some(h) => h
    None => {
      let keys : Map[UInt64, () -> UInt64?] = Map([])
      let rects : Map[UInt64, Bool] = Map([])
      let texts : Map[UInt64, Bool] = Map([])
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
        let text_geom = if texts.contains(pk) {
          match self.fields.get(pk) {
            Some(Plain(b, _)) => {
              let shown = b.state.text
              // A managed field is its own text slot; an outer wrapper
              // would name its child instead.
              let named = self.scene.text_slot_of(id)
              let slot = if named.is_present() { named } else { id }
              let geom = match
                (
                  slot.is_present(),
                  self.scene.text_of(slot),
                  self.scene.shaped_of(slot),
                ) {
                (true, Some((scene_text, style)), Some(shape)) if scene_text ==
                  shown =>
                  Some({ text: shown, shape, font_size: style.font_size_pt, })
                _ => None
              }
              geom
            }
            _ => None
          }
        } else {
          None
        }
        { key, rect, text_geom, }
      }
      let h : PublishHook = {
        keys,
        rects,
        texts,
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
          for pk, _ in texts {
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
        text_geom: id => {
          match published.val.get(pack_id(id)) {
            Some(p) => p.text_geom
            None => None
          }
        },
      }
      self.publish = Some(h)
      self.root_scope.on_cleanup(() => self.publish = None)
      h
    }
  }
}

///|
/// Registers `node` for its text geometry to be published; the entry goes
/// with the node's `Scope`.
fn PublishHook::publish_text(self : PublishHook, node : NodeHandle) -> Unit {
  let pk = pack_id(node.id())
  if !self.texts.contains(pk) {
    self.texts[pk] = true
    node.scope().on_cleanup(() => self.texts.remove(pk))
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
