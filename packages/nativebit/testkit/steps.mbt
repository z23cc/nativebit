///|
/// Presses the one match at the middle of its visible part, through the driver's pointer path,
/// after the covered-control check in `point`.
pub fn App::press(self : App, sel : Selector) -> Unit raise {
  self.tap(sel, Primary, check_enabled=true)
}

///|
fn App::tap(
  self : App,
  sel : Selector,
  button : @engine.PointerButton,
  check_enabled~ : Bool = false,
) -> Unit raise {
  let node = self.find(sel)
  if check_enabled && (node.flags & @host.ax_node_flag_enabled) == 0U {
    fail(
      "testkit: \"\{node.label}\" is disabled. On screen: \{self.screen_text()}",
    )
  }
  let (x, y) = self.point(sel)
  self.driver.push_pointer(x, y, Down, button~)
  self.driver.push_pointer(x, y, Up, button~)
  self.settle()
}

///|
/// A secondary press (the context-menu button) on the one match.
pub fn App::press_right(self : App, sel : Selector) -> Unit raise {
  self.tap(sel, Secondary)
}

///|
/// Moves the pointer over the one match, without pressing.
pub fn App::hover(self : App, sel : Selector) -> Unit raise {
  let (x, y) = self.point(sel)
  self.driver.push_pointer(x, y, Move)
  self.settle()
}

///|
/// Drags from the middle of one match to the middle of another, with a move in between, as a hand
/// would drag.
pub fn App::drag(self : App, from : Selector, to : Selector) -> Unit raise {
  let a = self.point(from)
  let b = self.point(to)
  self.driver.push_pointer(a.0, a.1, Down)
  self.driver.push_pointer((a.0 + b.0) / 2.0, (a.1 + b.1) / 2.0, Move)
  self.driver.push_pointer(b.0, b.1, Move)
  self.driver.push_pointer(b.0, b.1, Up)
  self.settle()
}

///|
/// Wheels over the one match by `dy` points (a line is about 40).
pub fn App::wheel(
  self : App,
  sel : Selector,
  dy~ : Float = 120.0,
) -> Unit raise {
  let (x, y) = self.point(sel)
  self.driver.push_scroll(x, y, 0.0, dy) |> ignore
  self.settle()
}

///|
/// Focuses the one match by pressing it, then types `text` into it as text, the way the host
/// delivers typed characters.
pub fn App::type_into(self : App, sel : Selector, text : String) -> Unit raise {
  self.tap(sel, Primary, check_enabled=true)
  self.type_text(text)
}

///|
/// Types `text` into whatever has focus.
pub fn App::type_text(self : App, text : String) -> Unit raise {
  guard !text.is_empty() else { return }
  self.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  self.settle()
}

///|
/// Empties the one match: focus it, select all, then delete, so text wider than the field and
/// multi-unit characters go too.
pub fn App::clear(self : App, sel : Selector) -> Unit raise {
  self.tap(sel, Primary, check_enabled=true)
  self.driver.push_key(@signal.KeyInput::chord(self.driver.primary_mod(), 'a'))
  |> ignore
  self.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
  |> ignore
  self.settle()
}

///|
/// Presses one key by name: `Enter`, `Tab`, `Escape`, `Backspace`, `Delete`, the arrows, `Home`,
/// `End`, `PageUp`, `PageDown`, `Space`, or a single character, with any of the modifiers set.
pub fn App::key(
  self : App,
  name : String,
  shift~ : Bool = false,
  meta~ : Bool = false,
  ctrl~ : Bool = false,
  alt~ : Bool = false,
) -> Unit raise {
  let mut mods = 0U
  for
    (on, bit) in [
      (shift, @engine.mod_shift),
      (meta, @engine.mod_meta),
      (ctrl, @engine.mod_ctrl),
      (alt, @engine.mod_alt),
    ] {
    if on {
      mods = mods | bit
    }
  }
  if name == "Backspace" || name == "Delete" {
    let sel = if name == "Backspace" {
      @engine.sel_delete_backward
    } else {
      @engine.sel_delete_forward
    }
    self.driver.push_key(@signal.KeyInput::selector(sel, mods~)) |> ignore
    self.settle()
    return
  }
  let code = match name {
    "Enter" => @engine.vk_return
    "Tab" => @engine.vk_tab
    "Escape" => @engine.vk_escape
    "Left" => @engine.vk_left
    "Right" => @engine.vk_right
    "Up" => @engine.vk_up
    "Down" => @engine.vk_down
    "Home" => @engine.vk_home
    "End" => @engine.vk_end
    "PageUp" => @engine.vk_page_up
    "PageDown" => @engine.vk_page_down
    "Space" => @engine.vk_space
    _ => 0U
  }
  if code != 0U {
    self.driver.push_key(@signal.KeyInput::key(code, mods~)) |> ignore
  } else if name.length() == 1 {
    for ch in name {
      self.driver.push_key(@signal.KeyInput::chord(mods, ch)) |> ignore
    }
  } else {
    fail("testkit: unknown key \"\{name}\"")
  }
  self.settle()
}

///|
/// Gives the one match keyboard focus through an accessibility focus action, not by reaching into
/// the scene.
pub fn App::focus(self : App, sel : Selector) -> Unit raise {
  let node = self.find(sel)
  guard self.driver.push_ax_action_packed(2, node.packed_id) else {
    fail(
      "testkit: \"\{node.label}\" cannot take focus. On screen: \{self.screen_text()}",
    )
  }
  self.settle()
}

///|
/// One Tab stop forwards, or backwards with `shift`.
pub fn App::tab(self : App, shift~ : Bool = false) -> Unit raise {
  self.key("Tab", shift~)
}

///|
/// Resizes the window. The next frames lay out against the new size.
pub fn App::resize(self : App, w : Float, h : Float) -> Unit raise {
  self.width = w
  self.height = h
  self.driver.set_viewport(w, h)
  self.settle()
}

///|
/// Switches the palette the controls read, as a system theme change does.
pub fn App::set_dark(self : App, dark : Bool) -> Unit raise {
  guard self.owned else {
    fail("testkit: set_dark only works for apps opened with open")
  }
  self.ui.set_palette(
    if dark {
      @widgets.Palette::dark()
    } else {
      @widgets.Palette::light()
    },
  )
  self.settle()
}

///|
/// Drops files on the window, as the host delivers a drop.
pub fn App::drop_files(self : App, paths : Array[String]) -> Unit raise {
  self.driver.push_files_dropped(paths) |> ignore
  self.settle()
}
