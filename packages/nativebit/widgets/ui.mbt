///|
/// What every control needs: the driver that owns the scene, and the theme as two Signals.
/// A control reads `palette` in paint and text-colour bindings only, so `set_palette` repaints
/// without a layout pass; geometry reads `metrics`.
pub struct Ui {
  driver : @signal.SceneDriver
  palette : @signal.Signal[Palette]
  metrics : @signal.Signal[Metrics]
  priv words : (WidgetText, String) -> String
  priv locale : (() -> Locale)?
  priv auto : Ref[UInt64]
}

///|
pub fn Ui::new(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  palette~ : Palette = Palette::light(),
  metrics~ : Metrics = Metrics::regular(),
) -> Ui {
  {
    driver,
    palette: scope.signal(palette),
    metrics: scope.signal(metrics),
    words: (_, english) => english,
    locale: None,
    auto: Ref(0x7000_0000_0000_0000UL),
  }
}

///|
/// Hot-swaps the colours. Nothing is rebuilt and nothing is measured again.
pub fn Ui::set_palette(self : Ui, palette : Palette) -> Unit {
  self.palette.set_if_changed(palette) |> ignore
}

///|
pub fn Ui::set_metrics(self : Ui, metrics : Metrics) -> Unit {
  self.metrics.set_if_changed(metrics) |> ignore
}

///|
/// A key for a node the caller never looks up.
pub fn Ui::next_key(self : Ui) -> UInt64 {
  self.auto.val = self.auto.val + 1UL
  self.auto.val
}

///|
/// The key of a part of the control keyed `key`. The owner's key is mixed before the salt goes in.
/// XORed as they are, two owners whose keys differ by as much as two salts do would share a part.
pub fn part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let z = key + 0x9E3779B97F4A7C15UL
  let z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  let z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  let mixed = (z ^ (z >> 31) ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
/// The key of one of several like parts: a cell, a segment, an item.
fn part_key_at(key : UInt64, salt : UInt64, index : UInt64) -> UInt64 {
  part_key(part_key(key, salt), index)
}

///|
/// The chords that run again while held: arrows and Page keys, with or without Shift.
fn arrow_repeats(chord : UInt32) -> Bool {
  let keys = [
    @engine.vk_left, @engine.vk_right, @engine.vk_up, @engine.vk_down, @engine.vk_page_up,
    @engine.vk_page_down,
  ]
  keys.any(vk => {
    chord == @engine.chord_key(0U, vk) ||
    chord == @engine.chord_key(@engine.mod_shift, vk)
  })
}

///|
fn Ui::scene(self : Ui) -> @engine.Scene {
  self.driver.scene()
}

///|
/// A box owned by `sc`, not yet in any parent: what `show_in` and `for_each_in` builders return.
pub fn Ui::new_box(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  @signal.NodeHandle::box(
    sc,
    self.scene(),
    if key == 0UL {
      self.next_key()
    } else {
      key
    },
    layout~,
  )
}

///|
fn Ui::add_box(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.new_box(sc, key, layout~)
  parent.append(node) |> ignore
  node
}

///|
/// A text leaf whose content, size and colour follow the closures. Only a size change is
/// measured again.
fn Ui::new_text(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  content : () -> String,
  size~ : (Metrics) -> Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool = false,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let style : @engine.TextStyle = {
    font_size_pt: size(self.metrics.peek()),
    color: color(self.palette.peek()),
    wrap,
    format,
  }
  let node = @signal.NodeHandle::text(
    sc,
    self.scene(),
    if key == 0UL {
      self.next_key()
    } else {
      key
    },
    "",
    style~,
    layout~,
  )
  node.bind_text(content)
  self.bind_text_style(sc, node, size, color, wrap, format~)
  node
}

///|
fn Ui::add_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  content : () -> String,
  size~ : (Metrics) -> Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool = false,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.new_text(
    sc,
    key,
    content,
    size~,
    color~,
    wrap~,
    format~,
    layout~,
  )
  parent.append(node) |> ignore
  node
}

///|
fn Ui::bind_text_style(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  size : (Metrics) -> Float,
  color : (Palette) -> @nb.Color,
  wrap : Bool,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
) -> Unit {
  let scene = self.scene()
  let id = node.id()
  sc.effect(() => {
    let style : @engine.TextStyle = {
      font_size_pt: size(self.metrics.get()),
      color: color(self.palette.get()),
      wrap,
      format,
    }
    if scene.is_valid(id) {
      scene.set_text_style(id, style) |> ignore
    }
  })
}

///|
/// Mouse-only panels can opt out of focus. Otherwise focusable while enabled. Disabled drops focus, click and Tab together.
fn control_flags(
  enabled : Bool,
  extra : UInt32,
  focusable~ : Bool = true,
) -> UInt32 {
  if enabled {
    if focusable {
      @engine.ctrl_focusable | extra
    } else {
      extra
    }
  } else {
    @engine.ctrl_disabled | (extra & @engine.ctrl_virtual_list)
  }
}

///|
fn Ui::bind_ax_label(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  label : () -> String,
) -> Unit {
  sc.effect(() => self.driver.set_ax_label(node, label()) |> ignore)
}

///|
fn always() -> Bool {
  true
}

///|
fn identity_layout(l : @engine.LayoutStyle) -> @engine.LayoutStyle {
  l
}

///|
/// The same driver, palette and key space with another `Metrics` signal: a region of the page
/// that is sized on its own, such as a tab strip that has to fit a narrow window.
pub fn Ui::with_metrics(self : Ui, metrics : @signal.Signal[Metrics]) -> Ui {
  { ..self, metrics, }
}

///|
/// A text leaf in a fixed size and a themed colour. `content` is a reactive read. `format` is its
/// weight, slant, family, alignment, line height and line limit (`TextFormat::new`).
pub fn Ui::text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  content : () -> String,
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool = false,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  self.add_text(
    sc,
    parent,
    key,
    content,
    size=_ => size,
    color~,
    wrap~,
    format~,
    layout~,
  )
}

///|
/// A plain box with an optional themed paint: cards, badges, swatches and the like.
pub fn Ui::surface(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : (Palette) -> @engine.PaintStyle,
  deltas? : (Palette) -> Array[@engine.StateDelta],
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout~)
  if paint is Some(f) {
    node.bind_paint(() => Some(f(self.palette.get())))
  }
  if deltas is Some(f) {
    node.bind_style_deltas(() => f(self.palette.get()))
  }
  node
}

///|
/// Default widget copy, with the arguments needed to translate complete phrases.
/// Add each new case to all words/locales/*.json files and run scripts/generate_words.py before CI --check.
pub enum WidgetText {
  DiffChanges(Int32)
  DiffOverview
  CodeInformation
  SearchLimit
  InvalidRegex
  Regex
  WholeWord
  SpellIgnore
  SpellLearn
  /// Return the active language tag, or "" for the system default.
  SpellingLanguage
  IgnoreCase
  OpenLink
  CopyLink
  CommandTitle
  SearchPrompt
  NoCommands
  Searching
  Results(String, Int32)
  Checked(String)
  Mixed(String)
  Unchecked(String)
  Clear
  ClearField(String)
  Copy
  Copied
  CopyFailed
  Busy(String)
  Dismiss(String)
  More(Int32)
  Loading
  Loaded
  LoadFailed
  Failure(String)
  Retry
  Remove(String)
  SelectAll
  Search
  NoMatches
  PreviousOptions
  NextOptions
  Required
  PatternMismatch
  TooShort(Int32)
  TooLong(Int32)
  InvalidNumber
  InvalidDate
  Decrease(String)
  Increase(String)
  Minimum(String)
  Maximum(String)
  DecimalSeparator
  Delete
  RecordShortcut
  PressKeys
  Recording(String)
  NoShortcut(String)
  ShortcutLabel(String, String)
  StatusBar
  TitleBar
  MenuBar
  Breadcrumb
  Table
  Resize
  ScrollArea
  Minimize
  Restore
  Maximize
  Close
  MoreTools
  HiddenPath
  HiddenTabs
  CurrentPage(String)
  Unsaved(String)
  CloseTab(String)
  Open
  Actions
  VerticalScroll
  HorizontalScroll
  Points(Int32)
  Back
  BackTo(String)
  PreviousPage
  NextPage
  PreviousSlide
  NextSlide
  Page(Int32)
  CurrentPageNumber(Int32)
  PagePosition(Int32, Int32)
  StepPosition(Int32, Int32)
  SkipTour
  CurrentStep(String)
  DoneStep(String)
  ErrorStep(String)
  Slide(Int32)
  SlidePosition(String, Int32, Int32)
  SlideRange(Int32, Int32, Int32)
  CurrentSlide(String)
  Zoom
  ZoomOut
  ZoomIn
  Fit
  FitToWindow
  ZoomReset(String)
  EditCell(String)
  ResizeColumn(String, Int32)
  SortedAscending
  SortedDescending
  NoPictures
  Picture
  PreviousPicture
  NextPicture
  LoadingPicture
  PictureNumber(Int32)
  PicturePosition(Int32, Int32)
  CurrentPicture(String)
  Log
  TerminalOutput
  Following
  Paused
  Play
  Pause
  Seek
  Volume
  Mute
  Unmute
  PlaybackRate
  FullScreen
  Compare
  JumpToLatest
  After
  Modified
  Binary
  New
  Deleted
  Rename
  Mode
  Changes
  Added
  Context
  UnchangedLines(Int32)
  ExpandUpward
  ExpandDownward
  Comments(Int32)
  Before
  Comment
  LineNumbers
  Matches(Int32)
  CodeEditor
  Undo
  Redo
  FindAndReplace
  Previous
  Next
  ReplaceAll
  Find
  ReplaceWith
  Replace
  SelectNext
  SelectNextHint
  Fold
  FoldHint
  Complete
  CompleteHint
  Issues
  IssuesHint
  Completing
  FoldKeys
  Cursors(Int32)
  IssueCount(Int32)
  Completions
  FoldedSource
  Suggestions
  SourceLines
  Bold
  Italic
  Underline
  Strikethrough
  Code
  Link
  TextStyle
  AddressHint
  Apply
  RemoveLink
  Text
  Heading1
  Heading2
  Heading3
  BulletedList
  NumberedList
  ToDoList
  Quote
  CodeBlock
  Divider
  PreviousYear
  NextYear
  PreviousYears
  NextYears
  NextMonth
  PreviousMonth
  Monday
  Tuesday
  Wednesday
  Thursday
  Friday
  Saturday
  Sunday
  Today(String)
  Hour
  Minute
  Second
  Period
  Year
  Month
  Day
  Morning
  Afternoon
  Time
  SelectDate
  Red
  Green
  Blue
  Hue
  Saturation
  Brightness
  Lightness
  Chroma
  Alpha
  Incompatible(String)
  Color
  CssColor
  Presets
  PickFromScreen
  Emoji
  Recent
  NoEmoji
  SkinTone
  SearchEmoji
  ToneDefault
  ToneLight
  ToneMediumLight
  ToneMedium
  ToneMediumDark
  ToneDark
  UnexpectedClosingDelimiter
  UnclosedDelimiter
  MenuServices
  MenuEdit
  MenuWindow
  AboutApp(String)
  HideApp(String)
  QuitApp(String)
  HideOthers
  ShowAll
  Cut
  Paste
  BringAllToFront
  Shortcuts
  RecordKey
  ResetKey
  ReservedKey
  KeyTaken(String)
  PdfPages
  PdfOutline
  PdfPrepare
  PdfPrint
  LookUp
  BoardPick(String)
  BoardPlace(String, Int32, Int32)
  BoardMoving(String, String)
  BoardDropped(String, String)
  BoardBack
  BoardRemoved
  BoardColumn(String, Int32, Int32)
  Details
  Cancel
  UpdateChecking
  UpdateNewest(String)
  UpdateFound(String, String)
  UpdateLoading(String)
  UpdateReady(String)
  UpdateBroken
  UpdateVersion(String)
  UpdateSize(String, String)
  UpdateLater
  UpdateSkip
  UpdateInstall
  UpdateVerifying
  UpdatePart(String, String)
  UpdateRefused
  UpdateReopens(String)
  UpdateAtQuit
  UpdateRestart
  UpdateWaiting(String)
  UpdateOffline
  UpdateStorage
  UpdateFolder
  UpdateUnsupported
  UpdateUnverified
  UpdateNotes
}

///|
/// The words of the update dialog, from the English sentence with `{name}` and `{value}` in it.
pub fn Ui::update_word(
  self : Ui,
  label : String,
  name~ : String = "",
  value~ : String = "",
) -> String {
  let english = label
    .replace(old="{name}", new=name)
    .replace(old="{value}", new=value)
  let key : WidgetText = match label {
    "Cancel" => Cancel
    "Close" => Close
    "Retry" => Retry
    "Checking for updates" => UpdateChecking
    "{name} is up to date" => UpdateNewest(name)
    "{name} {value} is available" => UpdateFound(name, value)
    "Downloading version {name}" => UpdateLoading(name)
    "Version {name} is ready to install" => UpdateReady(name)
    "The update failed" => UpdateBroken
    "You have version {name}." => UpdateVersion(name)
    "You have version {name}. The download is {value} MB." =>
      UpdateSize(name, value)
    "Later" => UpdateLater
    "Skip this version" => UpdateSkip
    "Install" => UpdateInstall
    "Checking the download" => UpdateVerifying
    "{name} of {value} MB" => UpdatePart(name, value)
    "The installation did not start. Try again." => UpdateRefused
    "{name} closes and opens again with the new version." => UpdateReopens(name)
    "Install on quit" => UpdateAtQuit
    "Restart now" => UpdateRestart
    "It will be installed when you quit {name}." => UpdateWaiting(name)
    "The update server could not be reached." => UpdateOffline
    "There was no room or no access to save the update." => UpdateStorage
    "The app cannot be changed where it is. Move it to a folder you can write to." =>
      UpdateFolder
    "This copy cannot update itself." => UpdateUnsupported
    "The update could not be verified, so it was not installed." =>
      UpdateUnverified
    "Release notes" => UpdateNotes
    _ => return english
  }
  self.word(key, english)
}

///|
/// The words of `@menu_codec.standard_menu`, which puts the app's name in place of `{app}`.
pub fn Ui::menu_word(self : Ui, label : String) -> String {
  let key : WidgetText = match label {
    "Services" => MenuServices
    "Edit" => MenuEdit
    "Window" => MenuWindow
    "About {app}" => AboutApp("{app}")
    "Hide {app}" => HideApp("{app}")
    "Quit {app}" => QuitApp("{app}")
    "Hide Others" => HideOthers
    "Show All" => ShowAll
    "Undo" => Undo
    "Redo" => Redo
    "Cut" => Cut
    "Copy" => Copy
    "Paste" => Paste
    "Select All" => SelectAll
    "Minimize" => Minimize
    "Zoom" => Zoom
    "Bring All to Front" => BringAllToFront
    _ => return label
  }
  self.word(key, label)
}

///|
fn Ui::word(self : Ui, key : WidgetText, english : String) -> String {
  (self.words)(key, english)
}

///|
/// Read the active language in words to update mounted controls.
/// Return the English argument for any untranslated case.
pub fn Ui::with_words(self : Ui, words : (WidgetText, String) -> String) -> Ui {
  { ..self, words, }
}

///|
fn Ui::fallback(
  self : Ui,
  custom : String,
  key : WidgetText,
  en : String,
) -> String {
  if custom.is_empty() {
    self.word(key, en)
  } else {
    custom
  }
}
