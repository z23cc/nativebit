///|
/// Host keys are read when they run (rule H). A key from a window or a script
/// waits in the driver's one input queue whole: the session it was stamped
/// with, its edit sequence, its characters and the platform's
/// interpretations. Its session, a repeated edit, what it types and where it
/// goes are decided only once every focus, pointer and window event ahead of
/// it took effect.

///|
/// Where a host key comes from, which decides how its IME session is read.
#derive(Eq, Debug)
pub(all) enum KeySource {
  /// A desktop window. A stamped key quotes the session the window had, and
  /// an edit sequence it already sent is not applied twice. A key the window
  /// did not interpret for a field (no session: a secret field, or one typed
  /// before the window learned of the field) types its characters; a stamped
  /// one types only its `InsertText`, its characters name a chord.
  Window
  /// A replay script numbering sessions as Elm does: session `n` is the
  /// driver's `n + base`, and only the current one runs. Session `0` is
  /// unstamped: its IME operations land on the field that owns the IME when
  /// it runs, and it confirms no edit sequence. Only `InsertText` types.
  Script(UInt32)
}

///|
priv struct HostKey {
  source : KeySource
  code : UInt32
  mods : UInt32
  repeat : Bool
  /// The window flagged the key composing or synthetic: IME-only.
  ime : Bool
  session : UInt32
  seq : UInt64
  chars : String
  interps : Array[@engine.KeyInterp]
  batch : UInt64
  /// Snapshot at key arrival, whether the field takes HTML, and the optional
  /// attachment delivery bound to its input session.
  paste : (Clip, Bool, (() -> Unit)?)?
}

///|
/// What a key carries besides its `KeyInput`: whether its characters may be
/// typed, and for a host key its input batch and the clipboard it saw.
priv struct KeyOrigin {
  batch : UInt64
  paste : (Clip, Bool, (() -> Unit)?)?
  types : Bool
}

///|
let plain_key : KeyOrigin = { batch: 0UL, paste: None, types: true, }

///|
/// Edit sequences and clipboard state of host keys.
priv struct HostKeys {
  mut replaying : Bool
  mut active : KeyInput?
  /// A native control reached by Tab since the last submission.
  mut tab_target : @engine.StableId
  /// The IME session whose host edits `ack_seq` counts, and the highest edit
  /// sequence the driver applied in it.
  mut ack_session : UInt32
  mut ack_seq : UInt64
  /// The IME session and the edit sequence of the host edit that runs, 0
  /// without one.
  mut running : (UInt32, UInt64)
  /// The newest input batch that read the clipboard for a paste.
  mut read_batch : UInt64
  /// The last a cut or copy of input batch `clip_batch` wrote: later pastes of
  /// the same batch read it.
  mut clip_batch : UInt64
  mut clip : Clip
  /// Where the binding that runs now was heard.
  mut place : KeyPlace?
}

///|
fn HostKeys::new() -> HostKeys {
  {
    replaying: false,
    active: None,
    tab_target: @engine.StableId::invalid(),
    ack_session: 0U,
    ack_seq: 0UL,
    running: (0U, 0UL),
    read_batch: 0UL,
    clip_batch: 0UL,
    clip: Clip::text(""),
    place: None,
  }
}

///|
/// Inserted text is already resolved, including Option and AltGr.
let text_mods_mask : UInt32 = (
    @engine.mod_ctrl | @engine.mod_meta | @engine.mod_alt
  ) ^
  0xFFFF_FFFFU

///|
/// Queues one key-down or repeat from a host behind the input ahead of it.
/// `batch` numbers the host's dispatch batches, from `1`; a primary-mod `V`
/// reads the clipboard now, for a paste that may run later, when the field
/// with the focus has it.
pub fn SceneDriver::push_host_key(
  self : SceneDriver,
  source : KeySource,
  code : UInt32,
  mods : UInt32,
  repeat~ : Bool = false,
  ime~ : Bool = false,
  session~ : UInt32 = 0U,
  seq~ : UInt64 = 0UL,
  chars~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
  batch~ : UInt64 = 0UL,
) -> Unit {
  let chord = @engine.normalize_chord(code, mods, chars)
  // One without formatting is for some fields only, so it reads when it runs.
  let paste = match self.clipboard_reader {
    Some(read) if chord == @engine.chord_char(self.primary_mod, 'v') &&
      self.focused_field() is Some(_) => {
      if batch > self.keys.read_batch {
        self.keys.read_batch = batch
      }
      let rich = self.takes_html()
      let owner = self.ime_session
      if source is Window &&
        !ime &&
        self.clipboard_data is Some(get) &&
        self.takes_clip_data() &&
        get() is Some(data) {
        Some((Clip::text(""), rich, Some(() => self.deliver_data(owner, data))))
      } else {
        Some((self.read_clip(read, rich), rich, None))
      }
    }
    _ => None
  }
  let key : HostKey = {
    source,
    code,
    mods,
    repeat,
    ime,
    session,
    seq,
    chars,
    interps,
    batch,
    paste,
  }
  let apply = () => self.apply_host_key(key)
  guard self.begin_consume(Deliver(apply)) else { return }
  apply()
  self.end_consume()
}

///|
/// The host edit the driver applied last: its IME session and edit sequence.
/// The window keeps its own text mirror until this confirms its edits. For a
/// `TextTarget` it is at least the number of the text the window is to show.
pub fn SceneDriver::confirmed_edit(self : SceneDriver) -> (UInt32, UInt64) {
  let { ack_session, ack_seq, .. } = self.keys
  guard self.focused_field() is Some(Doc(t, _)) else {
    return (ack_session, ack_seq)
  }
  let shown = (t.mirror)(self.ime_session).number
  if ack_session == self.ime_session && ack_seq > shown {
    (ack_session, ack_seq)
  } else {
    (self.ime_session, shown)
  }
}

///|
/// Takes the clipboard writes still queued, in order, leaving every other
/// action. A host hands them to the system clipboard before it reads it for
/// the next paste.
pub fn SceneDriver::take_clipboard_writes(self : SceneDriver) -> Array[Clip] {
  let out = []
  let rest = []
  for a in self.outbox {
    match a {
      ClipboardWrite(text) => out.push(Clip::text(text))
      ClipboardWriteRich(clip) => out.push(clip)
      _ => rest.push(a)
    }
  }
  if !out.is_empty() {
    self.outbox = rest
  }
  out
}

///|
fn SceneDriver::apply_host_key(self : SceneDriver, k : HostKey) -> Unit {
  self.sync_ime_owner() |> ignore
  let current = self.ime_session
  // The session the key runs under, and whether it counts as a host edit.
  let (stamp, counted) = match k.source {
    Window => (k.session, k.seq > 0UL)
    Script(_) if k.session == 0U =>
      (if k.interps.is_empty() { 0U } else { current }, false)
    Script(base) if k.session + base == current => (current, k.seq > 0UL)
    Script(_) => return
  }
  let keys = self.keys
  if counted && stamp == keys.ack_session && k.seq <= keys.ack_seq {
    return
  }
  let types = k.source is Window && k.session == 0U
  let key = (chars : String, sel : UInt32, ime : Bool, mods : UInt32, types) => {
    let ev : KeyInput = {
      key_code: k.code,
      mods,
      chars,
      selector: sel,
      synthetic_ime: ime,
      repeat: k.repeat,
      ime_session: stamp,
    }
    self.apply_key(ev, origin={ batch: k.batch, paste: k.paste, types, })
  }
  if k.interps.is_empty() {
    key(k.chars, 0U, k.ime, k.mods, types) |> ignore
  }
  if counted {
    keys.running = (stamp, k.seq)
  }
  // AppKit supplies both a base key and its layout translation. A terminal
  // opting into Meta needs the former even when Option produced text.
  let interps = if !k.ime &&
    self.primary_mod == @engine.mod_meta &&
    (k.mods & @engine.mod_alt) != 0U &&
    k.interps is [InsertText(_, _, _) | SetMarkedText(_, _, _, _, _, _)] &&
    self.has_key_meaning(KeyInput::key(k.code, mods=k.mods, chars=k.chars)) {
    key(k.chars, 0U, false, k.mods, false) |> ignore
    []
  } else if self.focused_field() is Some(Doc(_, _)) {
    settled_apart(k.interps)
  } else {
    k.interps
  }
  for i, interp in interps {
    // Each interpretation reads what the one before it wrote.
    if i > 0 {
      self.settle(true)
      // A session that ended meanwhile (a controlled reload discarded the
      // composition, or focus moved) abandons the rest of the key.
      if self.ime_session != current {
        break
      }
    }
    match interp {
      // A replacement range (a TSF SetText over existing text) is kept; -1
      // targets the composition or selection.
      InsertText(start, len, text) =>
        // A window that was given a newer text before its composition arrived
        // here says that it types what settles it.
        if k.ime ||
          start >= 0 ||
          (self.focused_field() is Some(Doc(t, _)) && (t.is_composing)()) {
          self.apply_ime_commit(text, stamp, start, len) |> ignore
        } else {
          // The platform already decided this is text, e.g. AltGr arrives as
          // Ctrl+Alt. Chords without text never carry InsertText.
          key(text, 0U, false, k.mods & text_mods_mask, true) |> ignore
        }
      Selector(sel) => {
        // A key that the field took as a chord is done, whatever else the platform has for it.
        let tier = key(k.chars, sel, k.ime, k.mods, types)
        if (tier is L2 && k.paste is Some((_, _, Some(_)))) ||
          (tier is L3 && self.focused_field() is Some(Doc(_, _))) {
          break
        }
      }
      SetMarkedText(start, len, sel_start, sel_len, text, clauses) =>
        self.apply_ime_marked(
          text, sel_start, sel_len, clauses, stamp, start, len,
        )
        |> ignore
      UnmarkText => self.apply_ime_unmark(stamp) |> ignore
      SpillRef(_) => ()
    }
  }
  keys.running = (0U, 0UL)
  // An edit quoting a session that ended (a Tab or a blur it caused, or one
  // stamped before) was not applied to the session the window now mirrors.
  if counted && stamp == self.ime_session {
    if keys.ack_session != stamp {
      keys.ack_session = stamp
      keys.ack_seq = 0UL
    }
    if k.seq > keys.ack_seq {
      keys.ack_seq = k.seq
    }
  }
}

///|
/// What a primary-mod `V` pastes: what a cut or copy earlier in its own batch
/// wrote, else the clipboard as the key found it, else the clipboard now. So
/// does a field that takes HTML when the key found another one with the focus,
/// unless that is a newer text.
fn SceneDriver::pasted(
  self : SceneDriver,
  origin : KeyOrigin,
  read : () -> String,
  rich~ : Bool = false,
) -> Clip {
  if origin.batch != 0UL && origin.batch == self.keys.clip_batch {
    return self.keys.clip
  }
  if origin.paste is Some((clip, for_rich, _)) && (for_rich || !rich) {
    return clip
  }
  let wrote = self.outbox
    .rev_iter()
    .find_first(a => a is (ClipboardWrite(_) | ClipboardWriteRich(_)))
  let now = match wrote {
    // Not with the host yet.
    Some(ClipboardWrite(text)) => Clip::text(text)
    Some(ClipboardWriteRich(clip)) => clip
    _ => self.read_clip(read, rich)
  }
  match origin.paste {
    Some((clip, _, _)) if clip.text != now.text => clip
    _ => now
  }
}

///|
/// A cut or copy. Later pastes of the same batch read it. Once a newer batch
/// read the clipboard, the write is too late for the system clipboard: it
/// would overwrite what that batch found there.
fn SceneDriver::write_clipboard(
  self : SceneDriver,
  origin : KeyOrigin,
  clip : Clip,
) -> Unit {
  if origin.batch != 0UL {
    self.keys.clip_batch = origin.batch
    self.keys.clip = clip
  }
  if origin.batch == 0UL || self.keys.read_batch <= origin.batch {
    self.outbox.push(
      if clip.html.is_empty() {
        ClipboardWrite(clip.text)
      } else {
        ClipboardWriteRich(clip)
      },
    )
  }
}
