///|
priv struct EmojiFx {
  f : Fx
  recents : @signal.Signal[Array[String]]
  tone : @signal.Signal[@widgets.SkinTone]
  enabled : @signal.Signal[Bool]
  picked : Array[String]
}

///|
/// Six groups, two of them long enough to scroll. `x0` to `x79` stand for emoji nobody asks for.
let emoji_set : @widgets.EmojiSet = {
  let fill = (from : Int32, count : Int32) => {
    Array::makei(count, i => "10-x\{from + i}\tthing \{from + i}\t").join("\n")
  }
  let group = (lines : Array[String]) => @utf8.encode(lines.join("\n"))
  @widgets.EmojiSet::new(
    [
      group([
        "Smileys & Emotion", "10-😀\tgrinning face\thappy", "06-😃\tgrinning face with big eyes\thappy",
        "06-😄\tgrinning face with smiling eyes\tlol", "06-😁\tbeaming face with smiling eyes\t",
        "06-😂\tface with tears of joy\tlaugh lol", "06-❤️\tred heart\tlove",
        "10-😺\tgrinning cat\t",
      ]),
      group([
        "People & Body", "06+👋\twaving hand\thello", "06+👍\tthumbs up\tyes",
      ]),
      group(["Food & Drink", "06-🍇\tgrapes\tfruit", fill(0, 40)]),
      group([
        "Travel & Places", "06-🚀\trocket\tspace launch", "06-🎉\tparty popper\t",
      ]),
      group(["Objects", fill(40, 40)]),
      group(["Flags", "50-🏴\tflag: Wales\t"]),
    ],
    [(0x1F44B, 0x1F44B), (0x1F44D, 0x1F44D)],
  )
}

///|
fn emoji_part(part : UInt64) -> UInt64 {
  @widgets.part_key(700UL, part)
}

///|
let emoji_field : UInt64 = emoji_part(0x4649454CUL)

///|
let emoji_panel : UInt64 = emoji_part(0x50414E45UL)

///|
fn emoji_fx(
  recents~ : Array[String] = [],
  set~ : @widgets.EmojiSet = emoji_set,
) -> EmojiFx raise {
  let f = layered_fx()
  let recents = f.scope.signal(recents)
  let tone = f.scope.signal(@widgets.Untoned)
  let enabled = f.scope.signal(true)
  let picked : Array[String] = []
  f.ui.emoji_picker(
    f.scope,
    f.root,
    700UL,
    set,
    emoji => picked.push(emoji),
    spec=@widgets.EmojiPickerSpec::new(
      recents=() => recents.get(),
      tone=() => tone.get(),
      on_tone=t => tone.set(t),
    ),
    enabled=() => enabled.get(),
  )
  |> ignore
  f.settle_hosted()
  { f, recents, tone, enabled, picked, }
}

///|
/// Settles as under a host, which takes what the fields ask of its input method.
fn Fx::settle_hosted(self : Fx) -> Unit raise {
  self.driver.take_actions() |> ignore
  self.settle_layout()
}

///|
fn EmojiFx::press(self : EmojiFx, code : UInt32) -> Unit raise {
  self.f.press(code) |> ignore
  self.f.settle_hosted()
}

///|
fn EmojiFx::write(self : EmojiFx, text : String) -> Unit raise {
  assert_true(
    self.f.driver.focus_id(self.f.scene().find_unique_by_key(emoji_field)),
  )
  for c in text {
    self.f.type_char(c)
  }
  self.f.settle_hosted()
}

///|
/// The names of the options in the window, in order.
fn EmojiFx::names(self : EmojiFx) -> Array[String] raise {
  let all = self.f.ax()
  all.filter(r => r.role == ax_option).map(r => r.label)
}

///|
let ax_option : UInt32 = 20U

///|
/// The name of the option the keyboard is on.
fn EmojiFx::lit(self : EmojiFx) -> String raise {
  let on = self.f
    .ax()
    .filter(r => r.role == ax_option && has(r.flags, ax_active))
  on.map(r => r.label).join("|")
}

///|
test "the picker shows the groups by name and picks what is pressed" {
  let w = emoji_fx()
  let all = w.f.ax()
  let labels = all.map(r => r.label)
  assert_true(labels.contains("Smileys & Emotion"))
  assert_eq(w.names()[:3].to_owned(), [
    "grinning face", "grinning face with big eyes", "grinning face with smiling eyes",
  ])
  let cell = all
    .iter()
    .find_first(r => r.label == "beaming face with smiling eyes")
  assert_true(w.f.driver.push_ax_action_packed(1, cell.unwrap().packed))
  assert_eq(w.picked, ["😁"])
  assert_eq(w.f.scene().duplicate_key_count(), 0)
}

///|
test "cells stand side by side under the name of their group" {
  let w = emoji_fx()
  let panel = w.f.key_rect(emoji_panel)
  let cell = (row : UInt64, column : UInt64) => {
    let line = @widgets.part_key(emoji_part(0x524F5753UL), row)
    w.f.key_rect(
      @widgets.part_key(@widgets.part_key(line, 0x43454C4CUL), column),
    )
  }
  for column in 0..<7 {
    let r = cell(1UL, column.to_uint64())
    assert_eq(r.x, panel.x + Float::from_int(column) * 36.0)
    assert_eq(r.y, panel.y + 36.0)
    assert_eq((r.w, r.h), ((36.0 : Float), (36.0 : Float)))
  }
  assert_eq(cell(3UL, 1UL).y, panel.y + 3.0 * 36.0)
}

///|
test "arrows walk the grid across sections and Up leaves it" {
  let w = emoji_fx(recents=["🎉", "👍🏽", "no emoji", "🚀"])
  // What the set does not have is left out, and a recent one keeps its tone.
  assert_eq(w.names()[:3].to_owned(), [
    "party popper", "thumbs up, medium", "rocket",
  ])
  w.write("")
  assert_eq(w.lit(), "")
  w.press(@engine.vk_down)
  assert_true(w.f.on(emoji_panel))
  assert_eq(w.lit(), "party popper")
  w.press(@engine.vk_right)
  w.press(@engine.vk_right)
  assert_eq(w.lit(), "rocket")
  w.press(@engine.vk_down)
  assert_eq(w.lit(), "grinning face with smiling eyes")
  w.press(@engine.vk_down)
  w.press(@engine.vk_up)
  w.press(@engine.vk_right)
  w.press(@engine.vk_up)
  // The row above is shorter.
  assert_eq(w.lit(), "rocket")
  w.press(@engine.vk_left)
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["👍🏽"])
  w.press(@engine.vk_space)
  assert_eq(w.picked.length(), 2)
  w.press(@engine.vk_up)
  assert_true(w.f.on(emoji_field))
  w.press(@engine.vk_down)
  w.press(@engine.vk_end)
  assert_eq(w.lit(), "flag: Wales")
  w.press(@engine.vk_page_up)
  assert_true(w.lit() != "flag: Wales")
  w.press(@engine.vk_home)
  assert_eq(w.lit(), "party popper")
}

///|
test "a search ranks names over keywords and Return picks the first" {
  let w = emoji_fx()
  w.write("rocket")
  assert_eq(w.lit(), "rocket")
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["🚀"])
  w.press(@engine.vk_escape)
  assert_eq(w.names()[0], "grinning face")
  // A word of the name, whole words in any order, then words that are not in the name.
  w.write("heart red")
  assert_eq(w.names()[0], "red heart")
  w.press(@engine.vk_escape)
  w.write("lol")
  assert_true(w.names().contains("face with tears of joy"))
  w.press(@engine.vk_escape)
  w.write("zzzz")
  assert_true(w.names().is_empty())
  assert_true(w.f.ax().iter().any(r => r.label == "No emoji found"))
  w.press(@engine.vk_return)
  w.press(@engine.vk_down)
  assert_true(w.f.on(emoji_field))
  assert_eq(w.picked, ["🚀"])
}

///|
test "the skin tone goes to the emoji that take one, in the grid and in the search" {
  let w = emoji_fx()
  w.tone.set(Dark)
  w.write("waving hand")
  assert_eq(w.lit(), "waving hand, dark")
  w.press(@engine.vk_return)
  w.press(@engine.vk_escape)
  w.write("rocket")
  w.press(@engine.vk_return)
  assert_eq(w.picked, ["👋🏿", "🚀"])
  // The strip: Medium is the fourth.
  let all = w.f.ax()
  let medium = all.iter().find_first(r => r.label == "medium").unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, medium.packed))
  assert_eq(w.tone.peek(), @widgets.Medium)
}

///|
test "a group brings its row to the top, out of a search too" {
  let w = emoji_fx()
  w.write("cat")
  let all = w.f.ax()
  let food = all.iter().find_first(r => r.label == "Food & Drink").unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, food.packed))
  for _ in 0..<4 {
    w.f.frame()
  }
  assert_eq(w.names()[:1].to_owned().length(), 1)
  assert_true(w.names().contains("grapes"))
  let on = w.f
    .ax()
    .filter(r => r.label == "Food & Drink" && has(r.flags, ax_checked))
  assert_eq(on.length(), 1)
  w.write("")
  w.press(@engine.vk_down)
  assert_eq(w.lit(), "grapes")
}

///|
test "recents wait until the picker is left" {
  let w = emoji_fx()
  w.write("")
  w.recents.set(["🚀"])
  w.f.settle_hosted()
  assert_eq(w.names()[0], "grinning face")
  let other = w.f.ui.button(w.f.scope, w.f.root, 90UL, () => "Other", () => ())
  w.f.settle_hosted()
  assert_true(w.f.driver.focus_id(other.id()))
  w.f.settle_hosted()
  assert_eq(w.names()[0], "rocket")
}

///|
test "inside a popover Escape empties the search first and then closes it" {
  let f = layered_fx()
  let open = f.scope.signal(true)
  let anchor = f.ui.button(f.scope, f.root, 90UL, () => "Emoji", () => ())
  assert_true(
    f.ui.popover(
      f.scope,
      91UL,
      anchor,
      () => open.get(),
      (sc, at) => f.ui.emoji_picker(sc, at, 700UL, emoji_set, _ => ()) |> ignore,
      _ => open.set(false),
      width=() => 0.0,
    ),
  )
  f.settle_hosted()
  assert_true(f.on(emoji_field))
  f.type_char('c')
  f.settle_hosted()
  f.press(@engine.vk_escape) |> ignore
  f.settle_hosted()
  assert_true(open.peek())
  assert_true(f.on(emoji_field))
  f.press(@engine.vk_escape) |> ignore
  f.settle_hosted()
  assert_false(open.peek())
}

///|
test "newer emoji can be left out, and bad lines are" {
  let set = @widgets.EmojiSet::new(
    [
      b"Things\n10-\xe2\x98\x95\told cup\tdrink\nbad line\n>0-\xe2\x9a\xbd\tnew ball\t\n",
    ],
    [],
    newest=(13, 1),
  )
  let w = emoji_fx(set~)
  assert_eq(w.names(), ["old cup"])
}

///|
test "a disabled picker takes neither focus nor a press" {
  let w = emoji_fx()
  w.enabled.set(false)
  w.f.settle_hosted()
  w.press(@engine.vk_tab)
  assert_false(w.f.focused().is_present())
  let r = w.f.key_rect(emoji_panel)
  w.f.driver.push_pointer(r.x + 18.0, r.y + 54.0, Down)
  w.f.driver.push_pointer(r.x + 18.0, r.y + 54.0, Up)
  assert_true(w.picked.is_empty())
}
