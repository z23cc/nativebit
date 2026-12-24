///|
priv struct EditorBlock {
  id : UInt64
  height : Float
  mut start : Int32
  mut at : Int32
  build : (@signal.Scope, @signal.NodeHandle) -> Unit
}

///|
/// Insert below a zero-based source line. Call the returned function to remove
/// it or before installing a different height. Deleting its line retires it.
pub fn EditorAssist::block(
  self : EditorAssist,
  line : Int32,
  height : Float,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
) -> () -> Unit {
  self.sync()
  let view = self.source.split("\n").to_array().get(line)
  guard view is Some(row) && height > 0 && height + code_gap <= 100000 else {
    return () => ()
  }
  self.serial += 1UL
  let id = self.serial
  let start = row.start_offset()
  self.blocks.update(bs => {
    bs + [{ id, height, start, at: start + row.length(), build, }]
  })
  () => self.blocks.update(bs => bs.filter(b => b.id != id))
}

///|
fn EditorAssist::gaps(self : EditorAssist) -> Array[(Int32, Float)] {
  self.sync()
  self.blocks
  .get()
  .filter_map(b => {
    guard b.start >= 0 else { return None }
    Some((b.at, b.height + code_gap))
  })
}

///|
fn EditorAssist::mount_blocks(
  self : EditorAssist,
  sc : @signal.Scope,
  outer : @signal.NodeHandle,
  field : @signal.NodeHandle,
) -> Unit {
  let scene = field.scene()
  // mount_code_field places line numbers immediately before the text.
  let gutter = scene.children_ids(outer.id())[0]
  @signal.for_each_in(
    sc,
    outer,
    () => {
      self.sync()
      self.blocks
      .get()
      .filter_map(b => if b.start >= 0 { Some(b.id) } else { None })
    },
    (child, id) => {
      let blocks = self.blocks.peek()
      let block = blocks[blocks.search_by(b => b.id == id).unwrap()]
      let layout = @engine.LayoutStyle::default().with_h(Pt(0))
      let node = @signal.NodeHandle::box(child, scene, 0UL, layout~)
      let content = @signal.NodeHandle::box(child, scene, 0UL, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(block.height)),
        flex_shrink: 0,
        overflow: Clip,
      })
      // A button in the block must not start the enclosing code selection drag.
      self.editor.driver.on_drag(node, _ => ()) |> ignore
      node.append(content) |> ignore
      (block.build)(child, content)
      self.editor.driver.on_layout(node, _ => {
        if scene.shaped_of(field.id()) is Some(sp) &&
          scene.layout_rect(node.id()) is Some(rect) &&
          scene.layout_rect(field.id()) is Some(origin) &&
          scene.layout_rect(gutter) is Some(numbers) {
          let mut y = sp.height_pt
          for line in sp.lines {
            if line.utf16_start > block.at {
              y = line.baseline_y_pt - line.ascent_pt
              break
            }
          }
          for other in self.blocks.peek() {
            if other.start >= 0 && other.at == block.at && other.id >= id {
              y -= other.height + code_gap
            }
          }
          let top = origin.y + y + code_gap
          scene.set_layout_rect(node.id(), { ..rect, y: top, h: block.height, })
          return scene.set_layout(node.id(), { ..layout, margin_l: numbers.w, })
        }
        false
      })
      |> ignore
      node
    },
  )
}

///|
let code_gap : Float = 4
