///|
priv struct Input {
  mut marked : Bool
  mut edit_seq : UInt64
}

///|
fn Input::handle(self : Input, demo : Demo, event : @engine.HostEvent) -> Unit {
  match event {
    Scroll(_, _, _, _, _, _, _, _, _, dy) if dy != 0.0 =>
      demo.history_move(if dy > 0.0 { 3 } else { -3 })
    Key(_, _, vk, mods, phase, composing, synthetic, _, seq, base, interps) if phase !=
      Up => {
      self.edit_seq = self.edit_seq.max(seq)
      if (mods & @engine.mod_meta) != 0U {
        if base == "v" || base == "V" {
          demo.queue(@terminal.encode_key(Text(@host.clipboard_get_text())))
        }
        return
      }
      if (mods & @engine.mod_shift) != 0U {
        if vk == @engine.vk_page_up || vk == @engine.vk_page_down {
          demo.history_move(
            if vk == @engine.vk_page_up {
              demo.rows
            } else {
              -demo.rows
            },
          )
          return
        }
      }
      if (mods & @engine.mod_ctrl) != 0U && !composing && !synthetic {
        if base.iter().next() is Some(ch) {
          let key = @terminal.encode_key(Control(ch))
          if !key.is_empty() {
            demo.queue(key)
            return
          }
        }
      }
      let mut committed = false
      for interp in interps {
        match interp {
          InsertText(_, _, text) => {
            demo.queue(@terminal.encode_key(Text(text)))
            self.marked = false
            committed = true
          }
          SetMarkedText(_) => self.marked = true
          UnmarkText => self.marked = false
          _ => ()
        }
      }
      if !committed && !composing && !self.marked && !synthetic {
        if special_key(vk) is Some(key) {
          demo.queue(@terminal.encode_key(key))
        }
      }
    }
    _ => ()
  }
}

///|
fn special_key(vk : UInt32) -> @terminal.Key? {
  if vk == @engine.vk_return || vk == @engine.vk_keypad_enter {
    Some(Enter)
  } else if vk == @engine.vk_backspace {
    Some(Backspace)
  } else if vk == @engine.vk_tab {
    Some(Tab)
  } else if vk == @engine.vk_escape {
    Some(Escape)
  } else if vk == @engine.vk_up {
    Some(Up)
  } else if vk == @engine.vk_down {
    Some(Down)
  } else if vk == @engine.vk_right {
    Some(Right)
  } else if vk == @engine.vk_left {
    Some(Left)
  } else if vk == @engine.vk_home {
    Some(Home)
  } else if vk == @engine.vk_end {
    Some(End)
  } else if vk == @engine.vk_forward_delete {
    Some(Delete)
  } else if vk == @engine.vk_page_up {
    Some(PageUp)
  } else if vk == @engine.vk_page_down {
    Some(PageDown)
  } else {
    None
  }
}
