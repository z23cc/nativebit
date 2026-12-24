///|
fn Editor::step(
  self : Editor,
  dx : Int32,
  dy : Int32,
  shift : Bool,
  alt : Bool,
) -> Unit {
  let d = (self.source)()
  let active = self.active()
  if active is Some(c) {
    let row = d.rows[c.track]
    if alt || (self.edge.peek() is Some(_) && dx != 0) {
      let action = if alt { Move(dy) } else { self.edge.peek().unwrap() }
      let group = (self.selection)()
      let keys = if alt && group.contains(c.key) { group } else { [c.key] }
      let delta = dx.to_int64() * (if shift { self.rate } else { 1L })
      try {
        let p = d.preview(keys, action, delta, (self.ripple)())
        self.propose(p)
        let now = (self.source)()
        if now.clip(c.key) is Some(clip) {
          self.view.set_if_changed(
            self.view
            .peek()
            .reveal(
              now,
              if action == Right {
                clip.end()
              } else {
                clip.start
              },
              Some(now.rows[clip.track]),
            ),
          )
          |> ignore
        }
      } catch {
        e => self.reject(e)
      }
      return
    }
    if dy == 0 {
      let items = d.lanes[row].items
      let i = lower(items.length(), i => order(items[i], c) >= 0) + dx
      if i >= 0 && i < items.length() {
        self.go(items[i], shift)
      }
    } else {
      for r = row + dy; r >= 0 && r < d.lanes.length(); r = r + dy {
        let l = d.lanes[r]
        if !l.items.is_empty() {
          self.go(l.items[l.first(c.start).min(l.items.length() - 1)], shift)
          break
        }
      }
    }
  } else {
    for l in d.lanes {
      if !l.items.is_empty() {
        self.go(l.items[0], false)
        break
      }
    }
  }
}

///|
fn Editor::keys(self : Editor, slider : @signal.NodeHandle) -> Unit {
  let driver = self.ui.driver
  let bind = (node : @signal.NodeHandle, play : Bool) => {
    driver.on_keys(
      node,
      () => {
        let out : Array[(UInt32, () -> Unit)] = []
        let add = (mods, vk, fn_) => {
          out.push((@engine.chord_key(mods, vk), fn_))
        }
        let char = (mods, c, fn_) => {
          out.push((@engine.chord_char(mods, c), fn_))
        }
        let zoom = f => self.zoom(self.view.peek().width / 2, f)
        let seek = (f : Int64) => {
          let d = (self.source)()
          let f = f.max(0L).min(d.length)
          (self.seek)(f)
          self.view.set_if_changed(self.view.peek().reveal(d, f, None))
          |> ignore
        }
        for mods in [0U, @engine.mod_shift] {
          for c in ['+', '='] {
            char(mods, c, () => zoom(1.25))
          }
          char(mods, '-', () => zoom(0.8))
          for
            (vk, dx, dy) in [
              (@engine.vk_left, -1, 0),
              (@engine.vk_right, 1, 0),
              (@engine.vk_up, 0, -1),
              (@engine.vk_down, 0, 1),
            ] {
            if play {
              if dx != 0 {
                add(mods, vk, () => {
                  seek(
                    (self.head)() +
                    dx.to_int64() * (if mods == 0U { 1L } else { self.rate }),
                  )
                })
              } else if mods == 0U {
                add(mods, vk, () => {
                  seek((self.source)().jump((self.head)(), dy > 0))
                })
              }
            } else {
              add(mods, vk, () => self.step(dx, dy, mods != 0U, false))
              add(mods | @engine.mod_alt, vk, () => {
                self.step(dx, dy, mods != 0U, true)
              })
            }
          }
        }
        char(0U, '0', () => zoom(0))
        char(0U, '1', () => zoom(1 / self.view.peek().scale))
        add(0U, @engine.vk_home, () => seek(0L))
        add(0U, @engine.vk_end, () => seek((self.source)().length))
        if !play {
          for (c, a) in [('[', Left), (']', Right)] {
            char(0U, c, () => {
              if self.active() is Some(c) {
                self.focus.set(Some(c.key))
                self.edge.set(Some(a))
              }
            })
          }
          add(0U, @engine.vk_return, () => self.edge.set(None))
          add(0U, @engine.vk_space, () => {
            if self.active() is Some(c) {
              self.toggle(c.key)
            }
          })
          add(0U, @engine.vk_escape, () => {
            self.drag.set(None)
            self.edge.set(None)
            self.message.set("")
          })
        }
        out
      },
      repeat=_ => true,
    )
    |> ignore
  }
  bind(self.root, false)
  bind(slider, true)
}
