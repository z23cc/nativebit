///|
/// Only app copy may remain. Review the list against the page builder before
/// accepting new text. Check scene text as well as spoken labels and values.
fn app_words(page : Page) -> String raise {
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
    web: None,
    spelling: sample_spelling,
    ui,
    uuid: () => None,
    video: { base: Desktop("/"), open: (_, _, _) => None, },
    open: "zh-Hans",
    window_keys: Ref(() => []),
  }
  (page.build)(demo, sc, root)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  let seen : Map[String, Bool] = Map([])
  let collect = (s : String) => {
    let s = strip_words(s).trim().to_owned()
    if s.iter().any(c => c is ('A'..<='Z' | 'a'..<='z')) {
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
  assert_false(ax.tree_truncated)
  // The long Markdown sample exceeds the AX value budget. Walk its full
  // scene text above and check exactly what is spoken in the packet too.
  assert_true(!ax.str_truncated || page.slug == "text-view")
  for node in ax.nodes {
    collect(node.label)
    collect(node.inline_value)
  }
  let words = seen.keys().to_array()
  words.sort()
  words.join("\n")
}

///|
fn strip_words(text : String) -> String {
  let buf = StringBuilder()
  let mut depth = 0
  for c in text {
    if c == '«' {
      depth += 1
    } else if c == '»' && depth > 0 {
      depth -= 1
    } else if depth == 0 {
      buf.write_char(c)
    }
  }
  buf.to_string()
}

///|
test "only application text remains in Latin script across the catalog" {
  let all = StringBuilder()
  for page in pages() {
    all.write_string("== " + page.slug + " ==\n")
    all.write_string(app_words(page))
    all.write_string("\n")
  }
  inspect(
    all.to_string(),
    content=(
      #|== buttons ==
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
      #|Custom
      #|Danger
      #|Italic
      #|Toggle
      #|★ Star
      #|Neutral
      #|Outline
      #|Starred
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
      #|== labels ==
      #|G
      #|AL
      #|AT
      #|GH
      #|⌘K
      #|Add
      #|Esc
      #|Grid
      #|Info
      #|Lake
      #|Next
      #|Badge
      #|Draft
      #|guest
      #|Accent
      #|Avatar
      #|Danger
      #|Remove
      #|Review
      #|Deutsch
      #|English
      #|Neutral
      #|Package
      #|Success
      #|Summary
      #|Version
      #|Warning
      #|你好，Mina
      #|Approved
      #|Key caps
      #|Language
      #|Overview
      #|Published
      #|Reviewers
      #|0.2.0-rc.1
      #|File paths
      #|Paragraphs
      #|Text marks
      #|Alan Turing
      #|Load French
      #|Ada Lovelace
      #|Ctrl+Shift+P
      #|Grace Hopper
      #|Right to left
      #|Find in a scan
      #|Letter spacing
      #|Greedy / Pretty
      #|z23cc/nativebit
      #|Description list
      #|NORTH COAST RAIL
      #|Names and values.
      #|Reading direction
      #|TO       Lake View
      #|Press ￼ to count: 0
      #|BOARDING PASS   08:15
      #|FROM     West Station
      #|LAKE LINE    /   0724
      #|SEAT     12A    CAR 04
      #|Inbox 42 · שלום · مرحبا
      #|A short status or count.
      #|NativeBit   RELEASE   01
      #|Documents/Research/Archi…
      #|Documents/Re…6/Report.pdf
      #|…Archives/2026/Report.pdf
      #|OBSERVATION LOG · 21:45 UTC
      #|Balanced title · justified body
      #|Shortcuts next to what they do.
      #|Start, middle and end truncation
      #|Solid  Dotted  Dashed  Wavy  Double
      #|A paragraph setting and a wider run.
      #|Initials on a colour picked by the name.
      #|One label spans two columns and two rows.
      #|Documents/Research/Archives/2026/Report.pdf
      #|A beginner’s field guide to the stars at night
      #|Underlines, strikethrough and an inline button
      #|Mirror this page without changing its language.
      #|Switch languages without resetting the file count.
      #|Drag to select. Double-click a word or triple-click a line.
      #|After sunset, let your eyes adjust to the dark. Look for the brightest stars first, then trace the lines between them.
      #|Signals, retained layout and GPU painting for desktop and web apps written in MoonBit. A long value wraps under itself.
      #|At the edge of the forest the last train slows down. For a moment, every window fills with the evening sky. Then it is dark.
      #|Am Waldrand wird der letzte Zug langsamer. Für einen Augenblick spiegelt sich der Abendhimmel in jedem Fenster. Die Fahrt geht weiter.
      #|== disclosure ==
      #|Orders
      #|Delivery
      #|Accordion
      #|Open pass
      #|Questions
      #|NB 482 016
      #|Collapsible
      #|Express  82
      #|Several open
      #|Boarding pass
      #|Order summary
      #|Track package
      #|More questions
      #|Welcome credit
      #|Price breakdown
      #|Total    $25.00
      #|Tracked shipping
      #|Advanced settings
      #|2 × Field notebook
      #|Do you ship abroad?
      #|One header, one region.
      #|Can I change my address?
      #|How do I return an item?
      #|When will my order ship?
      #|One section open at a time.
      #|Yes, until the parcel leaves.
      #|Toggle the breakdown to check the total.
      #|Open the pass, then fold it during the fade.
      #|Orders placed before 2 pm leave the same day.
      #|Each section opens on its own; one always stays.
      #|Follow a shipment from the list to its tracking page.
      #|Print the label from your order within 30 days and drop the parcel at any pickup point. The refund arrives a few days after we receive it.
      #|== feedback ==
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
      #|== inputs ==
      #|A
      #|A7
      #|Q4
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
      #|Message
      #|MoonBit
      #|New tab
      #|Opacity
      #|Project
      #|Success
      #|20 to 65
      #|App.java
      #|Calendar
      #|Checkbox
      #|Disabled
      #|Due date
      #|Languages
      #|London  •
      #|Not ready
      #|Form rules
      #|Time field
      #|Four digits
      #|Multi-select
      #|Number input
      #|Open palette
      #|Range slider
      #|One-time code
      #|src/main/java
      #|Range calendar
      #|Shortcut input
      #|Compact folders
      #|Copy attachment
      #|Find by initial
      #|2026-12-12, Event
      #|2026-12-17, Event
      #|All notifications
      #|At least 10 apart.
      #|Gain  8×
      #|Band  2–32
      #|Logarithmic sliders
      #|Rust, Swift, Kotlin
      #|Opens, 09:00 to 17:00
      #|With seconds, 12 hour
      #|Waiting for six digits.
      #|Click, then press the keys.
      #|Paste 123-456 into any cell.
      #|Delete removes the focused tag.
      #|The pagge is ready for releese.
      #|A single date, weekends refused.
      #|Pick the first day, then the last.
      #|Type digits, or use the arrow keys.
      #|Paste a PNG or files to attach them.
      #|Partial selection. Press to select all.
      #|Hold a button to repeat. Shift steps by ten.
      #|Each step doubles the value. Use Up and Down.
      #|拖动手柄可调整数值，按住 Shift 加速，按住 Alt 微调。在最后一栏试试输入直引号。
      #|Combine folders with a single child directory.
      #|Picked options are tags. Backspace removes the last.
      #|Press B twice in the tree. Space checks a city. Enter selects it.
      #|A four digit code: pattern, length and required rules report on blur.
      #|Right-click an underlined word for suggestions. Tab back to select all.
      #|== pickers ==
      #|L
      #|M
      #|S
      #|Day
      #|Fri
      #|Mon
      #|PIN
      #|Sat
      #|Thu
      #|Tue
      #|Wed
      #|Hour
      #|Size
      #|Braga
      #|Dates
      #|Fixed
      #|Flags
      #|Osaka
      #|Porto
      #|Amount
      #|Berlin
      #|Cities
      #|Lisbon
      #|London
      #|Lunch?
      #|Minute
      #|Period
      #|rocket
      #|Coimbra
      #|Meeting
      #|Objects
      #|Symbols
      #|Contacts
      #|Keywords
      #|PIN ○○○○
      #|Teammate
      #|Add emoji
      #|Keyword 1
      #|Keyword 2
      #|Keyword 3
      #|Keyword 4
      #|Keyword 5
      #|Keyword 6
      #|Keyword 7
      #|Keyword 8
      #|Keyword 9
      #|Swipe row
      #|zany face
      #|Activities
      #|Date wheel
      #|Leo Martin
      #|Mon, 09:30
      #|Time wheel
      #|thumbs up,
      #|Appointment
      #|Destination
      #|star-struck
      #|Destinations
      #|Emoji picker
      #|Food & Drink
      #|Wheel picker
      #|Wrapped tags
      #|kissing face
      #|melting face
      #|party popper
      #|smiling face
      #|winking face
      #|Berlin, Osaka
      #|People & Body
      #|Search cities
      #|grinning face
      #|Travel & Places
      #|Animals & Nature
      #|Nothing done yet
      #|face with tongue
      #|upside-down face
      #|Smileys & Emotion
      #|face savoring food
      #|Build 1204 is green
      #|face blowing a kiss
      #|slightly smiling face
      #|face with tears of joy
      #|smiling face with halo
      #|smiling face with tear
      #|grinning squinting face
      #|grinning face with sweat
      #|smiling face with hearts
      #|winking face with tongue
      #|Your invoice for December
      #|squinting face with tongue
      #|Number pad and rolling text
      #|grinning face with big eyes
      #|smiling face with heart-eyes
      #|kissing face with closed eyes
      #|rolling on the floor laughing
      #|beaming face with smiling eyes
      #|kissing face with smiling eyes
      #|smiling face with smiling eyes
      #|Design review moved to Thursday
      #|grinning face with smiling eyes
      #|Search by name or choose a teammate.
      #|Lisbon, Porto, Coimbra, Braga, Aveiro
      #|Choose a city. Clear with ⌘ Backspace.
      #|Press a month title to browse months and years.
      #|Chips wrap by width; past two lines they fold into a count.
      #|In a popover or in the page. Arrows walk the grid; the recent ones are the application's.
      #|The pad types into the application's own text. Hold ⌫ to clear it; the keyboard types too.
      #|Drag a row sideways, all the way to run its first action. The … button has the same actions.
      #|Turn, drag, press a row or use the keys. Hours and minutes go round; weekends cannot be chosen.
      #|== overlays ==
      #|Top
      #|Edit
      #|File
      #|Help
      #|Left
      #|Undo
      #|View
      #|Error
      #|Right
      #|Sheet
      #|Bottom
      #|Toasts
      #|Upload
      #|Actions
      #|Commands
      #|Disabled
      #|Hover card
      #|Waiting: 0
      #|Ada Lovelace
      #|Keyboard shortcuts
      #|Nothing picked yet
      #|Menu bar and menu button
      #|Rest the pointer on the name, or move focus to it.
      #|Hover or focus to unfold the stack and pause its timers.
      #|A modal panel from any edge. Drag the bottom grip between three heights.
      #|Rows follow a command registry, so disabled and checked agree everywhere. F10 moves focus into the bar.
      #|== navigation ==
      #|B
      #|I
      #|U
      #|PIN
      #|Bold
      #|Card
      #|Cart
      #|Crop
      #|Dock
      #|Done
      #|Draw
      #|Home
      #|Move
      #|Play
      #|Redo
      #|Text
      #|Tour
      #|Undo
      #|main
      #|work
      #|Count
      #|Dunes
      #|Files
      #|Inbox
      #|Notes
      #|Share
      #|Tasks
      #|Tools
      #|UTF-8
      #|110 pt
      #|Forest
      #|Italic
      #|Places
      #|Review
      #|Select
      #|2 items
      #|Comment
      #|Confirm
      #|Folders
      #|Glacier
      #|Harbour
      #|MoonBit
      #|Payment
      #|Profile
      #|Results
      #|Stepper
      #|Toolbar
      #|Welcome
      #|Widgets
      #|Carousel
      #|Checkout
      #|Packages
      #|Projects
      #|Settings
      #|main.mbt
      #|Left dock
      #|More work
      #|NativeBit
      #|Tab strip
      #|Underline
      #|Zoom work
      #|sheet.mbt
      #|Controls ·
      #|Navigation
      #|Open files
      #|Start tour
      #|▾ Controls
      #|Close Notes
      #|Close Tasks
      #|Few results
      #|Insert link
      #|Second stop
      #|group:Files
      #|toolbar.mbt
      #|Close Review
      #|Insert table
      #|Ln 12, Col 4
      #|Open level 2
      #|Your invoice
      #|carousel.mbt
      #|menu_bar.mbt
      #|Meeting notes
      #|Notifications
      #|Vertical tabs
      #|Name and photo
      #|breadcrumb.mbt
      #|pagination.mbt
      #|Pressed here: 0
      #|More group:Files
      #|Navigation stack
      #|Resizable panels
      #|Zoom group:Files
      #|Master and detail
      #|Untitled document
      #|Go back to the end
      #|Nothing pressed yet
      #|Open them all again
      #|Controls · toolbar.mbt
      #|Left dock pane divider
      #|Controls · menu_bar.mbt
      #|Title bar and status bar
      #|Breadcrumb and pagination
      #|Outline.md
      #|Notes.md
      #|Tasks.md
      #|Use Up and Down to change sections.
      #|The middle of a long path folds into a menu.
      #|Goes round, and moves by itself only when asked to.
      #|Reminders
      #|
      #|Team meeting at 10:30
      #|Review release notes
      #|Drag a tab to a side to split. Shift+F10 opens its menu.
      #|Folders, messages and detail share a stack on small screens.
      #|A spotlight over real controls, with a card beside the target.
      #|Drag a divider or double-click to reset. Use ↑ and ↓ in Tools.
      #|What does not fit goes into a menu. One Tab stop, arrows inside.
      #|The centre stays in the middle while the sides leave room for it.
      #|Wizard steps, across and down; narrow room folds to the current step.
      #|A covered page keeps its state. Alt+Left goes back, and focus with it.
      #|Drag a tab, or press Alt+Shift with an arrow, to move it. Delete closes it.
      #|== data ==
      #|Q1
      #|Q2
      #|Rae
      #|x64
      #|Alex
      #|Done
      #|East
      #|Iris
      #|Leon
      #|Maya
      #|Pine
      #|Size
      #|West
      #|14 MB
      #|16 MB
      #|18 MB
      #|48 MB
      #|ARM64
      #|Apr 4
      #|Atlas
      #|Board
      #|Build
      #|Cedar
      #|Feb 2
      #|Feb 8
      #|Jan 1
      #|Jan 7
      #|Jun 6
      #|Linux
      #|Lumen
      #|Mar 3
      #|Mar 9
      #|May 5
      #|North
      #|Orbit
      #|Owner
      #|Ready
      #|South
      #|Stage
      #|Table
      #|To do
      #|Total
      #|macOS
      #|Active
      #|Apr 10
      #|Builds
      #|NB–101
      #|NB–102
      #|NB–103
      #|NB–104
      #|NB–105
      #|NB–106
      #|Passed
      #|Region
      #|Reload
      #|Review
      #|Studio
      #|Target
      #|History
      #|Invoice
      #|Project
      #|Service
      #|Skipped
      #|Windows
      #|B · Rate
      #|Done · 1
      #|Mar 9999
      #|Platform
      #|Search 1
      #|Search 2
      #|Search 3
      #|Search 4
      #|Search 5
      #|Timeline
      #|A · Units
      #|Add tests
      #|Billing 1
      #|Billing 2
      #|Billing 3
      #|Billing 4
      #|Billing 5
      #|C · Total
      #|Data grid
      #|Edit copy
      #|Fix links
      #|Gateway 1
      #|Gateway 2
      #|Gateway 3
      #|Gateway 4
      #|Gateway 5
      #|Run tests
      #|Storage 1
      #|Storage 2
      #|Storage 3
      #|Storage 4
      #|Storage 5
      #|To do · 3
      #|Universal
      #|6 projects
      #|Check tabs
      #|Copy range
      #|Hide owner
      #|Test touch
      #|Wide sheet
      #|Async value
      #|Build #4993
      #|Build #4994
      #|Build #4995
      #|Build #4996
      #|Build #4997
      #|Build #4998
      #|Build #4999
      #|Build #5000
      #|In progress
      #|Notify team
      #|Pick a font
      #|Archive build
      #|Build release
      #|December 2026
      #|Publish notes
      #|Release board
      #|Release steps
      #|Build timeline
      #|Review changes
      #|In progress · 2
      #|Release history
      #|• Build release
      #|Simulate failure
      #|• Review changes
      #|Sortable · 6 steps
      #|Build artifacts by platform.
      #|Scroll sideways to snap to a build.
      #|Drag a card, or use Space and the arrow keys.
      #|Scroll through 5,000 builds by month, or use the arrow keys.
      #|The two marked steps move together. Drag or use Space and arrows.
      #|Double-click a cell or press F2 to edit its formula. Enter saves it.
      #|Refresh the build report in one second. The last result stays visible.
      #|10,000 columns and 100,000 rows. Drag a quarter or double-click a divider.
      #|Sort by multiple headers. Use F2 to edit and Shift with arrows to select a range.
      #|== color ==
      #|CSS
      #|Hue
      #|RGB
      #|Blue
      #|OKLCH
      #|Accent
      #|Chroma
      #|#17a77c
      #|#2786da
      #|#7651cf
      #|#e04d58
      #|#ebbd43
      #|#f68c3f
      #|Popover
      #|#bd47ad80
      #|Lightness
      #|Color picker
      #|Saved  #2786da
      #|Accent  #2786da
      #|RGB and opacity
      #|rgb(39 134 218)
      #|Disabled  #2786da
      #|Display P3 and HDR
      #|sRGB   ·   Headroom unknown
      #|The same color in a compact button.
      #|Drag to preview. Escape restores the starting color.
      #|Red and green on the plane, blue on the vertical track.
      #|P3 red, green, blue, diffuse white and four times white.
      #|Adjust lightness, chroma and hue. Out-of-gamut colors keep their coordinates.
      #|== backgrounds ==
      #|Blur
      #|Conic
      #|Shift
      #|Clouds
      #|Dashed
      #|Dotted
      #|Radial
      #|Screen
      #|Borders
      #|Multiply
      #|Original
      #|Gradients
      #|Path clip
      #|Four sides
      #|Hard edges
      #|Hue + blur
      #|With grain
      #|1 pt, gap 7
      #|4 pt, gap 4
      #|Eight stops
      #|Equal sides
      #|Five colors
      #|Border, 3 pt
      #|Linear, 135°
      #|12 pt, gap 20
      #|Gradient text
      #|Moving a fill
      #|Slanted lines
      #|Working on it…
      #|Accent to clear
      #|Delete 3 files?
      #|One turn in 3 s
      #|One turn in 4 s
      #|Two dark colors
      #|Text and borders
      #|One line in 0.6 s
      #|Circle at a corner
      #|Continuous corners
      #|Follows the slider
      #|Soft light + sepia
      #|Filters and blending
      #|Striped border, 8 pt
      #|Blur what lies behind
      #|Soft pictures and grain
      #|Clouds, one turn in 24 s
      #|The same, one turn in 20 s
      #|The corners join the widths of adjacent sides.
      #|Linear, radial and conic, with two to eight stops.
      #|Smoothing at the same radius, with an outline and shadow.
      #|Line 1 runs on behind the panel and past both of its edges
      #|Line 2 runs on behind the panel and past both of its edges
      #|Line 3 runs on behind the panel and past both of its edges
      #|Line 4 runs on behind the panel and past both of its edges
      #|Line 5 runs on behind the panel and past both of its edges
      #|Line 6 runs on behind the panel and past both of its edges
      #|Line 7 runs on behind the panel and past both of its edges
      #|Line 8 runs on behind the panel and past both of its edges
      #|The same gradient, with a circle blended over the left half.
      #|Line width, gap and color. The background shows between them.
      #|The same fills over the letters or in the ring of the border.
      #|Colors that run into each other, or clouds. Grain breaks up the bands.
      #|One number shifts it, without layout. Loops rest when motion is reduced.
      #|The color of a panel lies over what is behind it, blurred. With less transparency it is opaque.
      #|What moves behind the panel is blurred again in every frame. A change in the panel itself blurs nothing.
      #|One gradient runs on through every line of a paragraph. A run with its own color keeps it, and so does the 🚀 emoji. An underline stays flat.
      #|== effects ==
      #|Depth
      #|Paper
      #|Pause
      #|Water
      #|Ripple
      #|Shopping
      #|Afterglow
      #|Behind a header
      #|Everything in one place
      #|Light on the ground of a pool
      #|The last frame fades as the light moves.
      #|Change pages again while the wave is moving.
      #|Projects, notes and files, on every device you own.
      #|Bread, olives, two lemons, coffee, and something for Sunday.
      #|Move the pointer over it. Its place is an input, so to follow it compiles nothing.
      #|The colors come from the theme. It is drawn at half the size and 30 times a second.
      #|It does not read the time, so it is drawn when an input changes and costs nothing between.
      #|== system ==
      #|HID
      #|MIDI
      #|Mute
      #|Next
      #|Play
      #|Show
      #|Allow
      #|Pause
      #|Sleep
      #|Trash
      #|de-DE
      #|zh-TW
      #|Accent
      #|Hidden
      #|Notify
      #|Online
      #|Reveal
      #|Serial
      #|Speech
      #|#2786da
      #|Seconds
      #|Open URL
      #|Waveform
      #|Move dial
      #|Next word
      #|Open file
      #|Tray icon
      #|Add recent
      #|No receipt
      #|Pack notes
      #|Update app
      #|Voice memo
      #|Now playing
      #|Page insets
      #|Export notes
      #|Screen color
      #|Device status
      #|Notifications
      #|Ready to send
      #|Create receipt
      #|Forget skipped
      #|Keyboard opens
      #|Ready to check
      #|Serial and HID
      #|Start at login
      #|TCP half-close
      #|Keyboard closes
      #|Request receipt
      #|Software update
      #|System services
      #|Choose an action
      #|Controller 1 · 0
      #|Waiting for data
      #|Check as at start
      #|Check destination
      #|Check for updates
      #|Download redirect
      #|Ready to compress
      #|Window preferences
      #|[Blue] moon rising
      #|0 / 12 s · Sound on
      #|No recent documents
      #|No update installed
      #|TW · Sun · 12h · 100%
      #|First light · North Pier
      #|Permission not requested
      #|Full motion · Normal contrast
      #|Top 0 · bottom 0 · keyboard 0
      #|Silent simulation · 12 seconds
      #|Simulated devices. Choose an input.
      #|Check the archive before sharing it.
      #|Simulated input. No device required.
      #|Simulated sleep, network and startup.
      #|Simulation only. Files stay untouched.
      #|Lose the connection during the download
      #|Try the media keys in a silent preview.
      #|Simulate a sample and save it in memory.
      #|Simulated permission and app indicators.
      #|Simulated tray. Show it, then pause sync.
      #|Step through word boundaries without sound.
      #|Switch profiles here without changing the system.
      #|Simulation only. Review the destination before continuing.
      #|Simulated receipt. Close the write side and read the reply.
      #|A simulated server and app. Nothing is downloaded or installed.
      #|Simulated here; a phone reports the real safe area and keyboard.
      #|Click to move, drag to select, use the arrow keys with or without Shift.
      #|== fonts ==
      #|Lilex
      #|Default
      #|wdth 25
      #|Bold · 700
      #|Flex fi 12
      #|Failed → Ui
      #|Roboto Flex
      #|Hello, 世界 🌏
      #|Text shadows
      #|WH 1171   京都
      #|Mixed scripts
      #|Parcel labels
      #|Regular · 400
      #|Dispatch notes
      #|Light and shade
      #|MW 8049   Paris
      #|Aa Bb 0123 {} =>
      #|Unavailable → Ui
      #|Align tracking numbers
      #|Width, grade and ligatures
      #|wdth 151 · GRAD 150 · liga off
      #|Compare with the interface font
      #|Select across columns or resize the window.
      #|A monospaced family bundled with the catalog.
      #|First available family, then system fallback.
      #|A sharp offset and a soft glow on the last word.
      #|A damaged file leaves the interface font in place.
      #|Latin on demand · system fallback for Han and emoji
      #|The last train from Kyoto arrives at dusk. Scan each parcel before it leaves the platform and set aside any torn labels. The Paris shipment is due at noon tomorrow. Keep it in the blue crates by the west door until the courier signs for it.
      #|== charts ==
      #|Fri
      #|Mon
      #|Sat
      #|Sun
      #|Thu
      #|Tue
      #|Wed
      #|4 pm
      #|8 am
      #|8 pm
      #|East
      #|Noon
      #|Ship
      #|Test
      #|West
      #|Build
      #|North
      #|South
      #|Orders
      #|Search
      #|Source
      #|Visits
      #|复制 PNG
      #|复制 SVG
      #|Central
      #|Sign-up
      #|Website
      #|Activity
      #|Purchase
      #|Referral
      #|Order mix
      #|Daily orders
      #|Sales by region
      #|Share and reach
      #|Traffic sources
      #|Lines and curves
      #|Visits this week
      #|Daily orders by channel
      #|Activity by day and hour
      #|Visits peaked Saturday at 96
      #|No connection under the pointer
      #|Weekly visits, highest Saturday
      #|Search contributes 65% of visits
      #|拖选时段放大，拖动平移。按住 Shift 再拖选，按 0 复位。
      #|Stacked bars · online and in store
      #|Canvas · weekday labels rotated 45°
      #|Donut and radar · visits by weekday
      #|Sales by region, North leads at 34%
      #|Treemap · each tile represents a market
      #|Source goes to Build and Test, and both go to Ship
      #|Sankey · search and referrals to sign-ups and purchases
      #|Heatmap · darker blues in light mode mean more activity.
      #|Sharp at every scale. Move over a connection to pick it out.
      #|Orders from Monday through Sunday: 18, 24, 21, 35, 31, 28, 37
      #|Curves of different widths, one with round ends and two dashed
      #|Move over the chart or use the arrow keys. Escape clears the value.
      #|== web-page ==
      #|Offline
      #|Show evening
      #|Harbour at dawn
      #|Coastal landscape
      #|Coastal observations
      #|06:15   •   12 °C   •   Wind SE 4 kn
      #|An offline HTML report with a picture embedded in the document.
      #|== video ==
      #|Repeat
      #|First light
      #|Sunrise over three ridges
      #|A four-second silent clip. Scrub while paused to inspect a frame.
      #|== media ==
      #|AL
      #|AT
      #|BL
      #|DK
      #|GH
      #|TH
      #|PDF
      #|Note
      #|Codes
      #|Dunes
      #|AVIF …
      #|WebP …
      #|Glacier
      #|OpenEXR
      #|JPEG XL …
      #|Pixel art
      #|Pressed 0
      #|Reviewers
      #|Floor plan
      #|Tony Hoare
      #|Alan Turing
      #|Ada Lovelace
      #|Donald Knuth
      #|Grace Hopper
      #|Ground floor
      #|Media viewer
      #|Zoom and pan
      #|Barbara Liskov
      #|Compare curves
      #|Harbour at dawn
      #|Smoothed lighthouse
      #|Edit me at any scale
      #|Pixelated lighthouse
      #|Article 5901234123457
      #|Avatar with a picture
      #|Link to the NativeBit page
      #|In view: 640 × 480 pt from 0, 0
      #|The third picture cannot be loaded.
      #|Find a year or open the chart index.
      #|Text is drawn at the size it is shown at.
      #|Arrows change the picture, + and - zoom, Escape closes.
      #|Initials show while it loads and when it cannot be shown.
      #|Drag or scroll to move. Ctrl or Command with the wheel zooms.
      #|The same animated PNG, enlarged with smoothing and with sharp pixels.
      #|Compare raw, Reinhard and ACES. Point at a sample to read its linear value.
      #|QR and bar codes drawn from their modules; the reader says the label, not the content.
      #|== svg ==
      #|Zoom
      #|80 pt
      #|160 pt
      #|320 pt
      #|560 pt
      #|The card
      #|SVG as an image
      #|Too much to draw
      #|A card that says Scalable
      #|A file that asks for too much
      #|Drawn again for every size, so it stays sharp.
      #|The last picture stays until the sharp one is ready.
      #|Its references unfold into a billion shapes. It ends as TooComplex.
      #|== turns ==
      #|Lean
      #|Turn
      #|12 fps
      #|Volume
      #|6 steps
      #|Lean 0°
      #|RECEIVED
      #|Stations
      #|Turn -8°
      #|Spin both
      #|Two sides
      #|Straighten
      #|On a spring
      #|Station Café
      #|Station stops
      #|Turn and lean
      #|1   ·   Harbor
      #|2   ·   Market
      #|9   ·   Summit
      #|Back on Sunday
      #|Original · −8°
      #|Total    $12.50
      #|10   ·   Terminal
      #|Follow the system
      #|Straighten a scan
      #|5   ·   University
      #|6   ·   Maple Park
      #|8   ·   North Hill
      #|7   ·   Lake Street
      #|Requests per second
      #|4   ·   Civic Center
      #|Pictures and effects
      #|3   ·   Arts District
      #|Two seconds, one turn
      #|A card that says Scalable
      #|Blue line   /   Northbound
      #|2 flat whites  ·  1 croissant
      #|Flip the pass to see where to board.
      #|What is on the card works where it shows.
      #|A new angle turns the arrow from where it is.
      #|Compare the original receipt with the corrected copy.
      #|They turn with the card, and a card can turn in another.
      #|Scroll down to hide the route. Scroll up to bring it back.
      #|Compare six equal jumps with a sweep capped at 12 frames per second.
      #|== timeline ==
      #|Snap
      #|Undo
      #|Intro
      #|Music
      #|Outro
      #|Piano
      #|Bridge
      #|Finale
      #|Harbor
      #|Ripple
      #|Titles
      #|Arrival
      #|Credits
      #|Opening
      #|Picture
      #|Ambience
      #|Dialogue
      #|Playhead
      #|Prologue
      #|Timeline
      #|Departure
      #|Interview
      #|Voiceover
      #|The bridge
      #|Lower third
      #|Music · muted
      #|Dialogue · locked
      #|Intro 00:00:00:09
      #|Outro 00:00:06:24
      #|Bridge 00:00:04:15
      #|Credits, Titles, start 00:00:06:24, length 00:00:01:16
      #|Harbor, Picture, start 00:00:04:15, length 00:00:01:20
      #|Arrival, Picture, start 00:00:00:00, length 00:00:01:20
      #|Prologue, Titles, start 00:00:00:09, length 00:00:01:14
      #|Departure, Picture, start 00:00:06:05, length 00:00:02:10
      #|Lower third, Titles, start 00:00:02:28, length 00:00:02:01
      #|The bridge, Picture, start 00:00:01:24, length 00:00:02:02
      #|Piano, Music · muted, start 00:00:02:03, length 00:00:03:10
      #|Finale, Music · muted, start 00:00:06:00, length 00:00:02:15
      #|Opening, Music · muted, start 00:00:00:00, length 00:00:01:29
      #|Ambience, Dialogue · locked, start 00:00:05:22, length 00:00:02:23
      #|Interview, Dialogue · locked, start 00:00:00:00, length 00:00:02:11
      #|Voiceover, Dialogue · locked, start 00:00:02:20, length 00:00:02:23
      #|Drag clips or their edges. Shift-click adds to the selection. Drag empty space to select a group.
      #|Arrows select · Alt + arrows move · [ or ] trims with arrows · Enter exits trim · Tab for playhead · 0 fits
      #|== nodes ==
      #|Fog
      #|Top
      #|Blur
      #|Hand
      #|Redo
      #|Tone
      #|Undo
      #|Blend
      #|Color
      #|Depth
      #|Image
      #|Photo
      #|Title
      #|depth
      #|Amount
      #|Bottom
      #|Export
      #|Middle
      #|on top
      #|Node graph
      #|8 nodes, 8 connections
      #|Fog, inputs 2, outputs 1
      #|Blur, inputs 1, outputs 1
      #|Tone, inputs 0, outputs 0
      #|Color, inputs 2, outputs 1
      #|Photo, inputs 0, outputs 2
      #|Title, inputs 0, outputs 1
      #|Export, inputs 1, outputs 0
      #|Blend, inputs 3, outputs 1, locked
      #|Drag nodes to move and ports to connect, or use arrows, Space, Alt with arrows, and C.
      #|== text-view ==
      #|FK
      #|Me
      #|No
      #|PK
      #|UK
      #|id
      #|no
      #|v1
      #|Apr
      #|Feb
      #|Jan
      #|Mar
      #|Now
      #|Yes
      #|end
      #|int
      #|yes
      #|Cart
      #|Code
      #|Docs
      #|Join
      #|Name
      #|Next
      #|Note
      #|Prev
      #|SCAN
      #|Ship
      #|Shop
      #|Work
      #|code
      #|date
      #|main
      #|shop
      #|Build
      #|Cheap
      #|Check
      #|Clean
      #|Early
      #|Fresh
      #|Go on
      #|Goods
      #|Group
      #|HTTPS
      #|Later
      #|Leave
      #|North
      #|Paid?
      #|South
      #|Staff
      #|Stars
      #|Stock
      #|fails
      #|Change
      #|Design
      #|Guests
      #|Losses
      #|Orders
      #|PARCEL
      #|Packed
      #|Parcel
      #|People
      #|Pricey
      #|Region
      #|Steady
      #|Target
      #|Useful
      #|orders
      #|string
      #|tracks
      #|Approve
      #|Archive
      #|Collect
      #|Formula
      #|Gateway
      #|Me, Cat
      #|Morning
      #|Packing
      #|Publish
      #|Results
      #|Ship it
      #|Shipped
      #|Softmax
      #|Storage
      #|mermaid
      #|moonbit
      #|Diagrams
      #|Dispatch
      #|Formulas
      #|Make tea
      #|Markdown
      #|Refunded
      #|Shelf<T>
      #|Sit down
      #|Tempting
      #|Variance
      #|Web shop
      #|accepted
      #|declined
      #|of all n
      #|of all ￼
      #|Collected
      #|ID: REQ-1
      #|Inventory
      #|Losses 40
      #|Orders DB
      #|Requested
      #|Streaming
      #|Useful 80
      #|parcel_id
      #|sums to 1
      #|sums to ￼
      #|#2 on shop
      #|#3 on main
      #|4. Refused
      #|Budget 120
      #|Energy 120
      #|First shop
      #|scanned_at
      #|+dispatch()
      #|3. Accepted
      #|First stall
      #|Fresh bread
      #|Go upstairs
      #|Often asked
      #|Scan parcel
      #|Second shop
      #|Start again
      #|Truffle oil
      #|start → 待付款
      #|Cart → Paid?
      #|Clean → Join
      #|Join → Group
      #|Order report
      #|Rarely asked
      #|Release plan
      #|Risk: Medium
      #|Shop history
      #|What changed
      #|promo active
      #|+String aisle
      #|A working day
      #|Fast checkout
      #|Group → Check
      #|Long document
      #|Session cache
      #|Shipped → end
      #|Weekly report
      #|alt: in stock
      #|label printed
      #|start on main
      #|Address valid?
      #|Ask for laptop
      #|Checkout suite
      #|Clearer errors
      #|Find in report
      #|Pack the order
      #|Parcel records
      #|Visits
      #|[HTTPS]
      #|Web shop opens
      #|alt [in stock]
      #|else: sold out
      #|full dashboard
      #|1 → 0..*
      #|stores
      #|Being fulfilled
      #|Collect → Clean
      #|Payment methods
      #|Send a reminder
      #|else [sold out]
      #|start → Packing
      #|Authorizes
      #|[TLS]
      #|Collect the data
      #|Mindmap, 7 nodes
      #|Orders by region
      #|Orders per month
      #|Picking a parcel
      #|Read the numbers
      #|Review address ↗
      #|Ship, 2025-01-20
      #|Streaming report
      #|Type: simulation
      #|West: 278, 9.59%
      #|待付款 → choice: 付款
      #|2024: Second shop
      #|Approve → Publish
      #|East: 431, 14.87%
      #|Gateway → Storage
      #|Publish → Archive
      #|Timeline, 3 times
      #|Write the summary
      #|start → Requested
      #|+String trackingId
      #|+take(int count) T
      #|Find in a document
      #|Links report here.
      #|South: 986, 34.01%
      #|Verification: Test
      #|West : 278 (9.59%)
      #|2. Create the order
      #|Cards and transfers
      #|East : 431 (14.87%)
      #|North: 1204, 41.53%
      #|Packed within a day
      #|Pie chart, 4 slices
      #|Tracking the return
      #|What to stock first
      #|2021: Web shop opens
      #|A delivery exception
      #|Budget → Energy: 120
      #|Collected → Refunded
      #|Online shop [System]
      #|South : 986 (34.01%)
      #|Being fulfilled → end
      #|Ends after 30 minutes
      #|Footnotes and details
      #|North : 1204 (41.53%)
      #|Pack the order → Ship
      #|Requested → Collected
      #|User journey, 4 tasks
      #|Make tea: score 5 (Me)
      #|Quoted inside a quote.
      #|Reads and writes
      #|[SQL]
      #|Send a reminder → Cart
      #|Shop → Goods, → People
      #|Web shop → 访客: 5. 显示结果
      #|访客 → Web shop: 1. 提交订单
      #|Doc Ref: tests/checkout
      #|Goods → Fresh, → Packed
      #|Orders: 40, 70, 95, 110
      #|Target: 30, 55, 80, 100
      #|Truffle oil: [0.9, 0.3]
      #|People → Staff, → Guests
      #|Pick the next experiment
      #|Quadrant chart, 2 points
      #|Fresh bread: [0.25, 0.85]
      #|One page instead of three
      #|XY chart, 2 rows, 4 points
      #|https://example.com/report
      #|A line of text with ￼ in it
      #|Flowchart, 4 nodes, 3 links
      #|Flowchart, 7 nodes, 7 links
      #|Flowchart, 8 nodes, 7 links
      #|Flowchart, 8 nodes, 8 links
      #|Sit down: score 4 (Me, Cat)
      #|Ask for laptop: score 1 (Me)
      #|Scan parcel → Address valid?
      #|2019: First stall, First shop
      #|HTML stays text: <b>bold</b>.
      #|It needs an owner and a date.
      #|Orders → Web shop: 4. Refused
      #|Code, 2025-01-10 to 2025-01-15
      #|Docs, 2025-01-21 to 2025-01-28
      #|Go upstairs: score 3 (Me, Cat)
      #|Orders → Web shop: 3. Accepted
      #|Block diagram, 5 blocks, 1 link
      #|Card network
      #|Authorizes charges
      #|Check → Approve, → Clean: fails
      #|Small steps are easier to undo.
      #|packet-beta
      #|0-15: "Source Port"
      #|the color of its link a^2 + b^2
      #|Card network, Authorizes charges
      #|Design, 2025-01-06 to 2025-01-10
      #|Gantt chart, 2 sections, 4 tasks
      #|Git graph, 3 commits, 2 branches
      #|Note, 待付款: Ends after 30 minutes
      #|Packing → Shipped: label printed
      #|Sankey diagram, 4 nodes, 3 links
      #|Select across blocks, then copy.
      #|Energy → Useful: 80, → Losses: 40
      #|Note, Orders: Packed within a day
      #|Shopper
      #|Browses and places orders
      #|ER diagram, 2 entities, 1 relation
      #|C4 diagram, 4 elements, 3 relations
      #|Class diagram, 2 classes, 1 relation
      #|Ledger
      #|[PostgreSQL]
      #|Orders and stock
      #|Text: Confirm payment in two seconds
      #|\frac{1}{n} \sum_i (x_i - \bar{x})^2
      #|An order, from the page to the parcel
      #|Ledger [PostgreSQL], Orders and stock
      #|Storefront
      #|[MoonBit]
      #|Catalog and cart
      #|State diagram, 3 states, 3 transitions
      #|State diagram, 4 states, 8 transitions
      #|Web shop → Orders: 2. Create the order
      #|\sigma(z)_i = e^{z_i} / \sum_j e^{z_j}
      #|Parcel, +String trackingId, +dispatch()
      #|SCAN, int parcel_id FK, date scanned_at
      #|Stock → Pack the order, → Weekly report
      #|Orders per week, highest in the last one
      #|Requirement diagram, 2 items, 1 relation
      #|Paid? → Stock: yes, → Send a reminder: no
      #|A line of text with e^{i\pi} + 1 = 0 in it
      #|Choose Review address to see its link here.
      #|Who tells what to whom, and in which order:
      #|A formula in a quote takes its softer color:
      #|Sequence diagram, 3 participants, 5 messages
      #|What it cannot draw stays as it was written:
      #|Shares of a whole, and when the work happens:
      #|\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
      #|How the work grew, and two kinds of measured chart:
      #|Right-click the dashboard link to copy its address.
      #|choice → 待付款: declined, → Being fulfilled: accepted
      #|Address valid? → Dispatch: Yes, → Review address ↗: No
      #|10,000 blocks, of which only those on screen are built.
      #|What an order can be, and what makes it something else:
      #|PARCEL, int id PK, string code UK – SCAN: 1 -- 0..* tracks
      #|The chance that a visitor buys is a curve between 0 and 1:
      #|Press Enter for the next match. Select a task to update it.
      #|What it cannot set stays as it was written: $$\unknown{x}$$
      #|In a list, one that is wider than the view scrolls sideways:
      #|Shopper, Browses and places orders → Storefront: Visits [HTTPS]
      #|The campaign started here on Monday, two days before the others
      #|When things happened, how a day feels, and how ideas hang together:
      #|The mean moves with the sample, and its error shrinks with the root of n:
      #|The mean moves with the sample, and its error shrinks with the root of ￼:
      #|Shelf<T>, +String aisle, +take(int count) T – Parcel: o -- 1 → 0..*
      #|stores
      #|Checkout suite, Type: simulation, Doc Ref: tests/checkout → 
      #|Fast checkout:
      #|Text that grows at its end. Finished blocks and the selection in them stay.
      #|中文里的公式，例如 \sigma^2，与正文对齐；设样本量为n，均值为\bar{x}。\text{转化率} = \frac{a}{b} 里的中文用界面字体。
      #|Notes are numbered in the order they are read, and details open where they stand.
      #|\bar{x} = \frac{1}{n} \sum_{i=1}^{n} x_i, \qquad \mathrm{SE} = \frac{s}{\sqrt{n}}
      #|p(\mathbf{x}) = \frac{1}{1 + e^{-(\beta_0 + \boldsymbol{\beta}^{\top} \mathbf{x})}}
      #|Wallets, which now ask for the name of the account holder only when the bank needs it
      #|Mermaid diagrams. A diagram is one character to the selection, and copies as its source.
      #|TeX between dollar signs. A formula is one character to the selection, and copies as its TeX.
      #|Fast checkout, ID: REQ-1, Text: Confirm payment in two seconds, Risk: Medium, Verification: Test
      #|Storefront [MoonBit], Catalog and cart → Ledger: Reads and writes [SQL], → Card network: Authorizes [TLS]
      #|In a quote or a list, too. One that is wider than the view gets smaller, down to 80 %, and scrolls sideways below that:
      #|\text{转化率} = \frac{\text{下单人数}}{\text{访问人数}} \times 100\%, \qquad f(x) = \begin{cases} 1 & \text{如果 } x > 0 \\ 0 & \text{否则} \end{cases}
      #|Orders grew 12% over last week, mostly from the new checkout flow. See the full dashboard or ask in #sales #growth. 中文段落同样可用：涨幅：5%，详见 https://example.com/report。
      #|fn growth(now : Double, before : Double) -> Double {
      #|  // Both numbers are for a whole week, and "before" is never zero in this report.
      #|  (now - before) / before * 100.0
      #|}
      #|A formula stands on the baseline of its line, and a comma stays with it: ￼, ￼, (￼). One that is higher than its line, like ￼, makes room for itself. It has the color of its link ￼.
      #|A formula stands on the baseline of its line, and a comma stays with it: f(x), x_1, (y^2). One that is higher than its line, like \sum_{i=1}^{n} \frac{x_i}{n}, makes room for itself. It has the color of its link a^2 + b^2.
      #|\begin{pmatrix} \cos\theta & -\sin\theta \\ \sin\theta & \cos\theta \end{pmatrix} \begin{pmatrix} x \\ y \end{pmatrix} = \begin{pmatrix} x\cos\theta - y\sin\theta \\ x\sin\theta + y\cos\theta \end{pmatrix}, \qquad \left| \frac{\partial (u, v)}{\partial (x,
      #|== rich-editor ==
      #|Find
      #|Rust
      #|Empty
      #|Notes
      #|A note
      #|Tables
      #|Add row
      #|Details
      #|Entry 1
      #|Document
      #|Language
      #|Questions
      #|Add column
      #|Header row
      #|INI editor
      #|Add section
      #|Align right
      #|Blanks: all
      #|Delete rows
      #|Select port
      #|Release plan
      #|Editor guides
      #|Long document
      #|Code languages
      #|Delete columns
      #|Questions to read
      #|releases/current/
      #|Can I change my order?
      #|Who does what, and by when:
      #|178 / 280 characters, 41 words
      #|Grows as you type. / lists blocks and @ lists people.
      #|10,000 blocks, of which only those on screen are built.
      #|Visible blanks, indent guides, column rulers and diff bars.
      #|Alt + drag selects columns. Ctrl or Cmd + / toggles comments.
      #|Choose a sample, then edit it. Each language keeps your changes.
      #|Select text to style or link it. Tab changes the level in a list.
      #|Grows from four lines to twelve, then scrolls. Ctrl or Cmd + F finds and replaces.
      #|[server]
      #|host = localhost
      #|port = 8080
      #|root	= /var/www/site/public
      #|; Restart to apply
      #|Every box leaves with a list of what is in it. Put the list in the box before you close it.
      #|Tab goes to the next cell. Drag over cells to select them, or the line after a cell to size its column.
      #|The arrow opens and closes them. They start open where you can edit, and closed where you can only read.
      #|fn sum(xs : Array[Int]) -> Int {
      #|    let mut n = 0
      #|
      #|    // 宽字符对齐列标尺
      #|	for x in xs {
      #|		n = n + x
      #|	}
      #|    n
      #|}
      #|fn price(count: u32) -> u32 {
      #|  // Two for the price of one
      #|  let pairs = count / 2;
      #|  (pairs + count % 2) * 12
      #|}
      #|== diff ==
      #|Send
      #|Reset
      #|Accept
      #|Delete
      #|Revert
      #|↓ Next
      #|Comment
      #|Resolve
      #|Unified
      #|Edit lines
      #|↑ Previous
      #|retries: 3,
      #|version: 2,
      #|workers: 2,
      #|workers: 8,
      #|Accept lines
      #|Next comment
      #|Revert lines
      #|cache: true,
      #|timeout: 15,
      #|timeout: 30,
      #|config.mbt  3
      #|Review changes
      #|let config = {
      #|queue: "fast",
      #|4   retries: 3,
      #|region: "west",
      #|1 let config = {
      #|12   version: 2,
      #|13   workers: 2,
      #|13   workers: 8,
      #|3   timeout: 15,
      #|3   timeout: 30,
      #|host: "release",
      #|host: "staging",
      #|11   cache: true,
      #|No lines selected.
      #|14   queue: "fast",
      #|5   region: "west",
      #|config.mbt   +4  −3
      #|2   host: "release",
      #|2   host: "staging",
      #|Is 30 seconds enough for a cold start?
      #|Select code to copy. Press or drag on the line numbers to pick lines, then comment on them, accept or revert only those, or edit the new ones.
      #|== log ==
      #|Clear
      #|Filter
      #|$ moon test
      #|Open editor
      #|$ moon check
      #|Build stream
      #|PASS  layout
      #|PASS  parser
      #|PASS  widgets
      #|Warnings only
      #|OK  No warnings
      #|Terminal output
      #|3 passed  0 failed
      #|FETCH  Cache ready
      #|PASS   Model tests
      #|WARN   Retry in 2s
      #|DONE   Report saved
      #|PASS   Layout tests
      #|10 PASS   Model tests
      #|12 WARN   Retry in 2s
      #|13 FETCH  Cache ready
      #|18 PASS   Model tests
      #|20 WARN   Retry in 2s
      #|21 FETCH  Cache ready
      #|BUILD  Compiling core
      #|TRACE  Restored state
      #|11 PASS   Layout tests
      #|15 DONE   Report saved
      #|19 PASS   Layout tests
      #|23 DONE   Report saved
      #|9 BUILD  Compiling core
      #|14 TRACE  Restored state
      #|17 BUILD  Compiling core
      #|22 TRACE  Restored state
      #|─────  Waiting for edits
      #|16 ─────  Waiting for edits
      #|24 ─────  Waiting for edits
      #|· Ctrl+Tab → · Ctrl+Shift+Tab ←
      #|Scroll up to pause following. Filter by a word such as PASS.
      #|Type at the prompt to echo text. Ctrl+Tab leaves the terminal.
      #|
    ),
  )
}
