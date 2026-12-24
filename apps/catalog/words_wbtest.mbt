///|
/// Only app copy may remain. Review the list against the page builder before
/// accepting new text. Check scene text as well as spoken labels and values.
fn app_words(
  build : (Demo, @signal.Scope, @signal.NodeHandle) -> Unit,
) -> String raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=960,
    viewport_h=6000,
  )
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(960)).with_h(Pt(6000)),
    )
    .unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc).with_words((_, english) => {
    "«" + english + "»"
  })
  let demo : Demo = {
    ui,
    video: { base: Desktop("/"), open: (_, _, _) => None, },
    open: "",
    window_keys: Ref(() => []),
  }
  build(demo, sc, root)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  let seen : Map[String, Bool] = Map([])
  let collect = (s : String) => {
    if !(s.has_prefix("«") && s.has_suffix("»")) &&
      s.iter().any(c => c is ('A'..<='Z' | 'a'..<='z')) {
      seen[s] = true
    }
  }
  fn walk(id : @engine.StableId) -> Unit {
    let scene = driver.scene()
    if scene.text_of(id) is Some((text, _)) {
      collect(text)
    }
    for child in scene.children_ids(id) {
      walk(child)
    }
  }
  walk(root.id())
  let ax = @host.decode_nbax_v7(driver.encode_ax_packet_v7(1U).unwrap()).unwrap()
  assert_false(ax.tree_truncated || ax.str_truncated)
  for node in ax.nodes {
    collect(node.label)
    collect(node.inline_value)
  }
  let words = seen.keys().to_array()
  words.sort()
  words.join("\n")
}

///|
test "only app text stays in Latin script on Buttons" {
  inspect(
    app_words(buttons_page),
    content=(
      #|B
      #|I
      #|S
      #|U
      #|Bold
      #|Info
      #|Soft
      #|Ghost
      #|Solid
      #|Button
      #|Danger
      #|Italic
      #|Toggle
      #|★ Star
      #|Neutral
      #|Outline
      #|Success
      #|Warning
      #|Disabled
      #|Underline
      #|Text style
      #|Link and copy
      #|Not available
      #|Read the docs
      #|Strikethrough
      #|Star this page
      #|Text styles on: 1
      #|Nothing pressed yet
      #|Surfaces and tones of one control.
      #|Text that goes somewhere, and a copy that reports back.
      #|A button that stays on. In a group, Left and Right move without changing any.
    ),
  )
}

///|
test "only app text stays in Latin script on Feedback" {
  inspect(
    app_words(feedback_page),
    content=(
      #|Tip
      #|Save
      #|Sync
      #|Saved
      #|Seats
      #|Delete
      #|Remove
      #|Upload
      #|Callout
      #|Show me
      #|Download
      #|Progress
      #|Skeleton
      #|Add member
      #|Refreshing
      #|Team seats
      #|Empty state
      #|New version
      #|Alert dialog
      #|Build failed
      #|Delete file…
      #|Open project
      #|No answer yet
      #|Show estimate
      #|Low disk space
      #|No projects yet
      #|3 of 3 seats in use
      #|A note in the page.
      #|Available seats · 0
      #|Close with changes…
      #|All files are on disk.
      #|2 errors in apps/studio.
      #|What an empty list shows.
      #|0.2.0 is ready to install.
      #|This one can be dismissed.
      #|Projects you open appear here.
      #|Blocks the size of what is loading.
      #|Less than 1 GB is left on this volume.
      #|Show an estimate to try the actions below.
      #|A question that must be answered. Escape cancels.
      #|Try adding a member when all three seats are taken.

    ),
  )
}

///|
/// Includes the existing calendar and time-field defaults until the date formats land.
test "Inputs app copy and the current calendar and time defaults" {
  inspect(
    app_words(inputs_page),
    content=(
      #|A
      #|A7
      #|AM
      #|Fr
      #|Mo
      #|Q4
      #|Sa
      #|Su
      #|Th
      #|Tu
      #|We
      #|⌘Q
      #|PIN
      #|⇧⌘K
      #|Band
      #|Bern
      #|City
      #|Code
      #|Gain
      #|Rust
      #|Stay
      #|Tags
      #|Owner
      #|Paris
      #|Plain
      #|Price
      #|Seats
      #|Swift
      #|Berlin
      #|Cities
      #|Design
      #|Labels
      #|London
      #|Urgent
      #|MoonBit
      #|New tab
      #|Opacity
      #|Success
      #|20 to 65
      #|Calendar
      #|Checkbox
      #|Disabled
      #|Due date
      #|Languages
      #|Next year
      #|Next month
      #|Time field
      #|Four digits
      #|Multi-select
      #|Number input
      #|Open palette
      #|Range slider
      #|Disabled hour
      #|One-time code
      #|Previous year
      #|Previous month
      #|Range calendar
      #|Shortcut input
      #|Disabled minute
      #|Find by initial
      #|2026-12-09, today
      #|All notifications
      #|At least 10 apart.
      #|Gain  8×
      #|Band  2–32
      #|Logarithmic sliders
      #|Rust, Swift, Kotlin
      #|Opens, 09:00 to 17:00
      #|With seconds, 12 hour
      #|Waiting for six digits.
      #|Opens, 09:00 to 17:00 hour
      #|With seconds, 12 hour hour
      #|Click, then press the keys.
      #|With seconds, 12 hour AM/PM
      #|Opens, 09:00 to 17:00 minute
      #|Paste 123-456 into any cell.
      #|With seconds, 12 hour minute
      #|With seconds, 12 hour second
      #|Delete removes the focused tag.
      #|A single date, weekends refused.
      #|Pick the first day, then the last.
      #|Type digits, or use the arrow keys.
      #|Partial selection. Press to select all.
      #|Hold a button to repeat. Shift steps by ten.
      #|Each step doubles the value. Use Up and Down.
      #|Open the list or focus the tree. Press B twice.
      #|Picked options are tags. Backspace removes the last.
    ),
  )
}

///|
test "only app text stays in Latin script on the number pad" {
  inspect(
    app_words(pad_section),
    content=(
      #|PIN
      #|Amount
      #|PIN ○○○○
      #|Number pad and rolling text
      #|The pad types into the application's own text. Hold ⌫ to clear it; the keyboard types too.
    ),
  )
}
