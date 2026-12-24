///|
fn bytes_of(a : Array[Int32]) -> FixedArray[Byte] {
  FixedArray::makei(a.length(), i => a[i].to_byte())
}

///|
fn ints_of(b : FixedArray[Byte]) -> Array[Int32] {
  let out = []
  for x in b {
    out.push(x.to_int())
  }
  out
}

///|
fn put32(out : Array[Int32], v : UInt32) -> Unit {
  for s in [0, 8, 16, 24] {
    out.push(((v >> s) & 0xFFU).reinterpret_as_int())
  }
}

///|
fn put64(out : Array[Int32], v : UInt64) -> Unit {
  put32(out, (v & 0xFFFFFFFFUL).to_uint())
  put32(out, ((v >> 32) & 0xFFFFFFFFUL).to_uint())
}

///|
fn put16(out : Array[Int32], v : Int32) -> Unit {
  out.push(v & 0xFF)
  out.push((v >> 8) & 0xFF)
}

///|
fn ascii(s : String) -> Array[Int32] {
  let out = []
  for c in s {
    out.push(c.to_int())
  }
  out
}

///|
fn hdr(
  count : Int32,
  revision~ : UInt64 = 0UL,
  magic~ : UInt32 = 0x4E424D4EU,
  version~ : UInt32 = 1U,
  flags~ : UInt32 = 0U,
) -> Array[Int32] {
  let out = []
  put32(out, magic)
  put32(out, version)
  put32(out, flags)
  put64(out, revision)
  put32(out, count.reinterpret_as_uint())
  out
}

///|
/// Appends one raw 16-byte record plus its title and key bytes.
fn rec(
  out : Array[Int32],
  id~ : UInt32 = 1U,
  parent~ : UInt32 = 0U,
  kind~ : Int32 = 0,
  flags~ : Int32 = 1,
  mods~ : Int32 = 0,
  title~ : Array[Int32] = [],
  key~ : Array[Int32] = [],
) -> Array[Int32] {
  put32(out, id)
  put32(out, parent)
  out.push(kind)
  out.push(flags)
  put16(out, mods)
  put16(out, title.length())
  put16(out, key.length())
  out.append(title)
  out.append(key)
  out
}

///|
/// A one-record wire.
fn one(
  id~ : UInt32 = 1U,
  parent~ : UInt32 = 0U,
  kind~ : Int32 = 0,
  flags~ : Int32 = 1,
  mods~ : Int32 = 0,
  title~ : Array[Int32] = [],
  key~ : Array[Int32] = [],
) -> Array[Int32] {
  rec(hdr(1), id~, parent~, kind~, flags~, mods~, title~, key~)
}

///|
/// Renders an error by constructor, because the codec's error type is read-only outside its
/// package and cannot be built for comparison.
fn show_err(e : @menu_codec.MenuCodecError) -> String {
  match e {
    TruncatedHeader => "TruncatedHeader"
    BadMagic(m) => "BadMagic(\{m})"
    UnsupportedVersion(v) => "UnsupportedVersion(\{v})"
    NonZeroReservedFlags(f) => "NonZeroReservedFlags(\{f})"
    TooManyItems(n) => "TooManyItems(\{n})"
    TruncatedPayload => "TruncatedPayload"
    TrailingBytes(n) => "TrailingBytes(\{n})"
    InvalidItemId(i, id) => "InvalidItemId(\{i}, \{id})"
    DuplicateItemId(i, id) => "DuplicateItemId(\{i}, \{id})"
    InvalidParentId(i, id) => "InvalidParentId(\{i}, \{id})"
    InvalidItemKind(i, k) => "InvalidItemKind(\{i}, \{k})"
    InvalidItemFlags(i, f) => "InvalidItemFlags(\{i}, \{f})"
    InvalidUtf8(i) => "InvalidUtf8(\{i})"
    InvalidShortcut(i, _) => "InvalidShortcut(\{i})"
    DuplicateSystemShortcut(i, k) => "DuplicateSystemShortcut(\{i}, \{k})"
    TitleTooLong(i, n) => "TitleTooLong(\{i}, \{n})"
  }
}

///|
/// `"ok"` or the error's rendering.
fn dec_err(a : Array[Int32]) -> String {
  try {
    @menu_codec.decode_menu_snapshot(bytes_of(a)) |> ignore
    "ok"
  } catch {
    e => show_err(e)
  }
}

///|
fn enc_err(snap : @menu_codec.MenuSnapshot) -> String {
  try {
    @menu_codec.encode_menu_snapshot(snap) |> ignore
    "ok"
  } catch {
    e => show_err(e)
  }
}

///|
fn snap_of(
  items : Array[@menu_codec.MenuRow],
  revision~ : UInt64 = 1UL,
) -> @menu_codec.MenuSnapshot {
  { revision, items, }
}

///|
fn roundtrip(snap : @menu_codec.MenuSnapshot) -> @menu_codec.MenuSnapshot raise {
  @menu_codec.decode_menu_snapshot(@menu_codec.encode_menu_snapshot(snap))
}

///|
/// A raw `MenuRow` literal, so tests can build rows the smart constructors never produce.
fn raw_row(
  kind : @menu_codec.MenuItemKind,
  id~ : UInt32 = 1U,
  parent_id~ : UInt32 = 0U,
  title~ : String = "T",
  enabled~ : Bool = true,
  checked~ : Bool = false,
  shortcut~ : @menu_codec.MenuShortcut? = None,
  role~ : @menu_codec.MenuRole = Normal,
) -> @menu_codec.MenuRow {
  { id, parent_id, kind, title, enabled, checked, shortcut, role, }
}

///|
fn act_row(id : UInt32, parent : UInt32, title : String) -> @menu_codec.MenuRow {
  @menu_codec.MenuRow::action(id, parent, title)
}

///|
fn sub_row(id : UInt32, parent : UInt32, title : String) -> @menu_codec.MenuRow {
  @menu_codec.MenuRow::submenu(id, parent, title)
}

///|
test "constants match the NBMN v1 spec" {
  assert_eq(@menu_codec.menu_wire_magic, 0x4E424D4EU)
  assert_eq(@menu_codec.menu_wire_version, 1U)
  assert_eq(@menu_codec.menu_max_items, 4096)
  assert_eq(@menu_codec.menu_max_title_utf8_bytes, 1024)
  assert_eq(@menu_codec.menu_max_key_utf8_bytes, 16)
}

///|
test "empty snapshot encodes to a bare header and round-trips" {
  let bytes = @menu_codec.encode_menu_snapshot(
    @menu_codec.MenuSnapshot::empty(),
  )
  assert_eq(ints_of(bytes), hdr(0, revision=0UL))
  assert_eq(bytes.length(), 24)
  let back = @menu_codec.decode_menu_snapshot(bytes)
  assert_eq(back, @menu_codec.MenuSnapshot::empty())
  // A nonzero revision survives with no items.
  assert_eq(roundtrip(snap_of([], revision=77UL)), snap_of([], revision=77UL))
}

///|
test "golden bytes for one action with a system shortcut" {
  let snap = snap_of(
    [
      @menu_codec.MenuRow::action(
        1U,
        0U,
        "Hi",
        checked=true,
        shortcut=@menu_codec.MenuShortcut::system("q", @engine.mod_meta),
      ),
    ],
    revision=0x0102030405060708UL,
  )
  let bytes = @menu_codec.encode_menu_snapshot(snap)
  assert_eq(ints_of(bytes), [
    0x4E, 0x4D, 0x42, 0x4E, // magic "NBMN" little-endian
     0x01, 0x00, 0x00, 0x00, // version
     0x00, 0x00, 0x00, 0x00, // reserved flags
     0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, // revision, full 64 bits
     0x01, 0x00, 0x00, 0x00, // count
     0x01, 0x00, 0x00, 0x00, // id
     0x00, 0x00, 0x00, 0x00, // parent
     0x00, // kind Action
     0x0F, // enabled | checked | has shortcut | system
     0x08, 0x00, // key mods = Meta
     0x02, 0x00, // title len
     0x01, 0x00, // key len
     0x48, 0x69, // "Hi"
     0x71, // "q"
  ])
  assert_eq(@menu_codec.decode_menu_snapshot(bytes), snap)
}

///|
test "full round trip keeps submenus, actions, separators, flags, roles and shortcuts" {
  let sys_o = @menu_codec.MenuShortcut::system("o", @engine.mod_meta)
  let sys_s = @menu_codec.MenuShortcut::system("s", @engine.mod_ctrl)
  let sys_q = @menu_codec.MenuShortcut::system("q", @engine.mod_meta)
  let sys_h = @menu_codec.MenuShortcut::system("h", @engine.mod_meta)
  let snap = snap_of(
    [
      @menu_codec.MenuRow::submenu(1U, 0U, "File"),
      @menu_codec.MenuRow::action(2U, 1U, "Open", shortcut=sys_o),
      @menu_codec.MenuRow::action(3U, 1U, "Save", shortcut=sys_s),
      @menu_codec.MenuRow::separator(1U),
      @menu_codec.MenuRow::separator(1U, id=11U),
      @menu_codec.MenuRow::action(4U, 1U, "Quit", role=AppQuit, shortcut=sys_q),
      @menu_codec.MenuRow::action(5U, 1U, "Hide", role=AppHide, shortcut=sys_h),
      @menu_codec.MenuRow::action(6U, 0U, "Disabled", enabled=false),
      @menu_codec.MenuRow::action(7U, 0U, "Checked", checked=true),
      @menu_codec.MenuRow::action(
        8U,
        0U,
        "Disabled+Checked",
        enabled=false,
        checked=true,
      ),
      @menu_codec.MenuRow::action(
        9U,
        0U,
        "Runtime",
        shortcut=@menu_codec.MenuShortcut::runtime_only(),
      ),
      @menu_codec.MenuRow::submenu(12U, 1U, "Nested", enabled=false),
      @menu_codec.MenuRow::action(13U, 12U, "中文 ✓ 😀"),
      @menu_codec.MenuRow::action(0xFFFFFFFFU, 12U, ""),
    ],
    revision=0x123456789ABCDEF0UL,
  )
  let back = roundtrip(snap)
  assert_eq(back, snap)
  assert_eq(back.revision, 0x123456789ABCDEF0UL)
  assert_eq(back.items.length(), 14)
  // Roles and ownership are preserved individually.
  assert_eq(back.items[5].role, @menu_codec.AppQuit)
  assert_eq(back.items[6].role, @menu_codec.AppHide)
  assert_eq(back.items[2].shortcut, Some(sys_s))
  assert_eq(
    back.items[10].shortcut,
    Some(@menu_codec.MenuShortcut::runtime_only()),
  )
  assert_eq(back.items[10].shortcut.unwrap().owner, @menu_codec.Runtime)
  // The encoding is deterministic.
  assert_eq(
    ints_of(@menu_codec.encode_menu_snapshot(snap)),
    ints_of(@menu_codec.encode_menu_snapshot(back)),
  )
}

///|
test "revision above 32 bits survives and reaches both halves of the wire" {
  for
    rev in [
      0x1_0000_0001UL, 0xFFFF_FFFF_FFFF_FFFFUL, 0x8000_0000_0000_0000UL, 0x1_0000_0000UL,
    ] {
    let snap = snap_of([@menu_codec.MenuRow::action(1U, 0U, "A")], revision=rev)
    let bytes = @menu_codec.encode_menu_snapshot(snap)
    let b = ints_of(bytes)
    let lo = (b[12] | (b[13] << 8) | (b[14] << 16) | (b[15] << 24))
      .reinterpret_as_uint()
      .to_uint64()
    let hi = (b[16] | (b[17] << 8) | (b[18] << 16) | (b[19] << 24))
      .reinterpret_as_uint()
      .to_uint64()
    assert_eq(lo | (hi << 32), rev)
    assert_eq(@menu_codec.decode_menu_snapshot(bytes).revision, rev)
  }
}

///|
test "system shortcut keys are case-folded and either primary modifier is accepted" {
  for key in ["q", "w", "h", "o", "s"] {
    for mods in [@engine.mod_meta, @engine.mod_ctrl] {
      let sc = @menu_codec.MenuShortcut::system(key, mods)
      let back = roundtrip(
        snap_of([@menu_codec.MenuRow::action(1U, 0U, "A", shortcut=sc)]),
      )
      assert_eq(back.items[0].shortcut, Some(sc))
    }
  }
  let upper = roundtrip(
    snap_of([
      @menu_codec.MenuRow::action(
        1U,
        0U,
        "A",
        shortcut=@menu_codec.MenuShortcut::system("Q", @engine.mod_meta),
      ),
    ]),
  )
  assert_eq(
    upper.items[0].shortcut,
    Some(@menu_codec.MenuShortcut::system("q", @engine.mod_meta)),
  )
}

///|
test "the item and title limits are inclusive on both sides of the codec" {
  let full = Array::makei(4096, _ => @menu_codec.MenuRow::separator(0U))
  assert_eq(roundtrip(snap_of(full)).items.length(), 4096)
  let over = Array::makei(4097, _ => @menu_codec.MenuRow::separator(0U))
  assert_eq(enc_err(snap_of(over)), "TooManyItems(4097)")
  assert_eq(dec_err(hdr(4097)), "TooManyItems(4097)")
  assert_eq(dec_err(hdr(-1)), "TooManyItems(-1)")
  let max_title = String::make(1024, 'a')
  let ok = roundtrip(snap_of([@menu_codec.MenuRow::action(1U, 0U, max_title)]))
  assert_eq(ok.items[0].title, max_title)
  let long_title = String::make(1025, 'a')
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::action(1U, 0U, long_title)])),
    "TitleTooLong(0, 1025)",
  )
  // The limit counts UTF-8 bytes, not characters: 342 three-byte chars are 1026 bytes.
  let wide = String::make(342, '中')
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::submenu(1U, 0U, wide)])),
    "TitleTooLong(0, 1026)",
  )
  assert_eq(
    dec_err(one(title=Array::makei(1025, _ => 0x61))),
    "TitleTooLong(0, 1025)",
  )
  assert_eq(dec_err(one(title=Array::makei(1024, _ => 0x61))), "ok")
}

///|
test "decode rejects truncated headers, bad magic, versions, and reserved flags" {
  assert_eq(dec_err([]), "TruncatedHeader")
  assert_eq(dec_err(hdr(0)[:23].to_owned()), "TruncatedHeader")
  assert_eq(dec_err(hdr(0, magic=0x4E424D4FU)), "BadMagic(1312968015)")
  assert_eq(dec_err(hdr(0, magic=0U)), "BadMagic(0)")
  assert_eq(dec_err(hdr(0, version=0U)), "UnsupportedVersion(0)")
  assert_eq(dec_err(hdr(0, version=2U)), "UnsupportedVersion(2)")
  assert_eq(dec_err(hdr(0, flags=1U)), "NonZeroReservedFlags(1)")
  assert_eq(
    dec_err(hdr(0, flags=0x80000000U)),
    "NonZeroReservedFlags(2147483648)",
  )
  // The magic is checked before the version.
  assert_eq(dec_err(hdr(0, magic=1U, version=9U, flags=1U)), "BadMagic(1)")
}

///|
test "decode rejects truncated payloads and trailing bytes" {
  // The header promises a record that never comes.
  assert_eq(dec_err(hdr(1)), "TruncatedPayload")
  // A partial record header.
  let partial = hdr(1)
  partial.append([1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0])
  assert_eq(dec_err(partial), "TruncatedPayload")
  // The record's title overruns the buffer.
  let short_title = one(title=ascii("abc"))
  short_title.pop() |> ignore
  assert_eq(dec_err(short_title), "TruncatedPayload")
  // The record's key overruns the buffer.
  let short_key = one(flags=0x0D, mods=8, key=ascii("q"))
  short_key.pop() |> ignore
  assert_eq(dec_err(short_key), "TruncatedPayload")
  // The second of two records is missing.
  assert_eq(dec_err(rec(hdr(2), id=1U, title=ascii("a"))), "TruncatedPayload")
  // Trailing bytes after the last record.
  let trailing = one(title=ascii("ok"))
  trailing.append([9, 9, 9])
  assert_eq(dec_err(trailing), "TrailingBytes(3)")
  let header_only = hdr(0)
  header_only.push(0)
  assert_eq(dec_err(header_only), "TrailingBytes(1)")
  assert_eq(dec_err(one(title=ascii("ok"))), "ok")
}

///|
test "item ids: zero is only valid for separators and ids are unique" {
  assert_eq(dec_err(one(id=0U, kind=0)), "InvalidItemId(0, 0)")
  assert_eq(dec_err(one(id=0U, kind=1)), "InvalidItemId(0, 0)")
  assert_eq(dec_err(one(id=0U, kind=2, flags=0)), "ok")
  // Several id-less separators are fine.
  let seps = rec(rec(hdr(2), id=0U, kind=2, flags=0), id=0U, kind=2, flags=0)
  assert_eq(dec_err(seps), "ok")
  let dup = rec(rec(hdr(2), id=5U, title=ascii("a")), id=5U, title=ascii("b"))
  assert_eq(dec_err(dup), "DuplicateItemId(1, 5)")
  // A separator with an id takes part in uniqueness.
  let sep_dup = rec(rec(hdr(2), id=5U, kind=2, flags=0), id=5U)
  assert_eq(dec_err(sep_dup), "DuplicateItemId(1, 5)")
  // The encoder agrees.
  assert_eq(enc_err(snap_of([act_row(0U, 0U, "A")])), "InvalidItemId(0, 0)")
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::submenu(0U, 0U, "S")])),
    "InvalidItemId(0, 0)",
  )
  assert_eq(
    enc_err(
      snap_of([act_row(3U, 0U, "A"), act_row(4U, 0U, "B"), act_row(3U, 0U, "C")]),
    ),
    "DuplicateItemId(2, 3)",
  )
  assert_eq(
    enc_err(
      snap_of([act_row(3U, 0U, "A"), @menu_codec.MenuRow::separator(0U, id=3U)]),
    ),
    "DuplicateItemId(1, 3)",
  )
}

///|
test "parents must be earlier submenus" {
  // Unknown parent.
  assert_eq(dec_err(one(parent=9U)), "InvalidParentId(0, 9)")
  // Child before its parent submenu (parent-first order is violated).
  let child_first = rec(
    rec(hdr(2), id=2U, parent=1U, title=ascii("c")),
    id=1U,
    kind=1,
    title=ascii("p"),
  )
  assert_eq(dec_err(child_first), "InvalidParentId(0, 1)")
  // A submenu cannot be its own parent.
  assert_eq(dec_err(one(kind=1, parent=1U)), "InvalidParentId(0, 1)")
  // An Action is not a valid parent.
  let action_parent = rec(
    rec(hdr(2), id=1U, title=ascii("a")),
    id=2U,
    parent=1U,
    title=ascii("b"),
  )
  assert_eq(dec_err(action_parent), "InvalidParentId(1, 1)")
  // A separator is not a valid parent either.
  let sep_parent = rec(
    rec(hdr(2), id=1U, kind=2, flags=0),
    id=2U,
    parent=1U,
    title=ascii("b"),
  )
  assert_eq(dec_err(sep_parent), "InvalidParentId(1, 1)")
  // Parent-first order is accepted.
  let ok = rec(
    rec(hdr(2), id=1U, kind=1, title=ascii("p")),
    id=2U,
    parent=1U,
    title=ascii("c"),
  )
  assert_eq(dec_err(ok), "ok")
  // The encoder agrees.
  assert_eq(
    enc_err(snap_of([act_row(2U, 1U, "c"), sub_row(1U, 0U, "p")])),
    "InvalidParentId(0, 1)",
  )
  assert_eq(
    enc_err(snap_of([act_row(1U, 0U, "a"), act_row(2U, 1U, "b")])),
    "InvalidParentId(1, 1)",
  )
  assert_eq(enc_err(snap_of([act_row(1U, 7U, "a")])), "InvalidParentId(0, 7)")
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::separator(5U)])),
    "InvalidParentId(0, 5)",
  )
}

///|
test "unknown kinds are rejected" {
  assert_eq(dec_err(one(kind=3)), "InvalidItemKind(0, 3)")
  assert_eq(dec_err(one(kind=0xFF)), "InvalidItemKind(0, 255)")
  for kind in [0, 1, 2] {
    let flags = if kind == 2 { 0 } else { 1 }
    assert_eq(dec_err(one(kind~, flags~)), "ok")
  }
}

///|
test "decode rejects invalid item flags" {
  // Reserved bits 6 and 7.
  for f in [0x40, 0x80, 0xC0, 0xC1] {
    assert_eq(dec_err(one(flags=f)), "InvalidItemFlags(0, \{f})")
  }
  // Role 3 does not exist.
  assert_eq(dec_err(one(flags=0x31)), "InvalidItemFlags(0, 49)")
  // Non-Action rows cannot carry a role, a check mark, or any shortcut flag.
  for kind in [1, 2] {
    for f in [0x11, 0x21, 0x03, 0x05, 0x0D] {
      assert_eq(dec_err(one(kind~, flags=f)), "InvalidItemFlags(0, \{f})")
    }
  }
  // A Separator cannot be enabled and has no title or key.
  assert_eq(dec_err(one(kind=2, flags=1)), "InvalidItemFlags(0, 1)")
  assert_eq(
    dec_err(one(kind=2, flags=0, title=ascii("x"))),
    "InvalidItemFlags(0, 0)",
  )
  assert_eq(
    dec_err(one(kind=2, flags=0, key=ascii("q"))),
    "InvalidItemFlags(0, 0)",
  )
  // The encoder refuses the same combinations.
  assert_eq(
    enc_err(snap_of([{ ..sub_row(1U, 0U, "S"), role: AppQuit, }])),
    "InvalidItemFlags(0, 16)",
  )
  assert_eq(
    enc_err(snap_of([{ ..sub_row(1U, 0U, "S"), role: AppHide, }])),
    "InvalidItemFlags(0, 32)",
  )
  assert_eq(
    enc_err(snap_of([{ ..sub_row(1U, 0U, "S"), checked: true, }])),
    "InvalidItemFlags(0, 2)",
  )
  assert_eq(
    enc_err(snap_of([{ ..@menu_codec.MenuRow::separator(0U), checked: true, }])),
    "InvalidItemFlags(0, 2)",
  )
  assert_eq(
    enc_err(snap_of([{ ..@menu_codec.MenuRow::separator(0U), title: "x", }])),
    "InvalidItemFlags(0, 256)",
  )
}

///|
test "titles and keys must be valid UTF-8 without NUL" {
  let bad_titles : Array[Array[Int32]] = [
    [0xFF], // never valid
    [0x80], // lone continuation
    [0xC3], // truncated 2-byte
    [0xC0, 0x80], // overlong NUL
    [0xC1, 0xBF], // overlong
    [0xE0, 0x80, 0x80], // overlong 3-byte
    [0xED, 0xA0, 0x80], // UTF-16 surrogate
    [0xF0, 0x80, 0x80, 0x80], // overlong 4-byte
    [0xF4, 0x90, 0x80, 0x80], // above U+10FFFF
    [0xF5, 0x80, 0x80, 0x80], // invalid lead
    [0xE4, 0xB8], // truncated 3-byte
    [0xF0, 0x9F, 0x98], // truncated 4-byte
    [0x61, 0x00, 0x62], // embedded NUL
    [0x00], // NUL only
  ]
  for t in bad_titles {
    assert_eq(dec_err(one(title=t)), "InvalidUtf8(0)")
  }
  // Valid multi-byte titles are accepted.
  for
    t in [
      [0xC3, 0xA9],
      [0xE4, 0xB8, 0xAD],
      [0xF0, 0x9F, 0x98, 0x80],
      [0xED, 0x9F, 0xBF],
      [0xF4, 0x8F, 0xBF, 0xBF],
    ] {
    assert_eq(dec_err(one(title=t)), "ok")
  }
  // Invalid key bytes.
  assert_eq(dec_err(one(flags=0x0D, mods=8, key=[0xFF])), "InvalidUtf8(0)")
  assert_eq(dec_err(one(flags=0x0D, mods=8, key=[0x00])), "InvalidUtf8(0)")
  // The error names the failing record.
  let second = rec(rec(hdr(2), id=1U, title=ascii("ok")), id=2U, title=[0xFF])
  assert_eq(dec_err(second), "InvalidUtf8(1)")
  // The encoder refuses an embedded NUL.
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::action(1U, 0U, "a\u{0}b")])),
    "InvalidUtf8(0)",
  )
  assert_eq(
    enc_err(snap_of([@menu_codec.MenuRow::submenu(1U, 0U, "\u{0}")])),
    "InvalidUtf8(0)",
  )
}

///|
fn is_invalid_shortcut(e : String, idx : Int32) -> Bool {
  e == "InvalidShortcut(\{idx})"
}

///|
test "encode rejects shortcuts that are not allowed" {
  let meta = @engine.mod_meta
  let ctrl = @engine.mod_ctrl
  let act = (sc : @menu_codec.MenuShortcut) => {
    snap_of([@menu_codec.MenuRow::action(1U, 0U, "A", shortcut=sc)])
  }
  // Only Actions may carry shortcuts.
  let sc = @menu_codec.MenuShortcut::system("q", meta)
  assert_true(
    is_invalid_shortcut(
      enc_err(snap_of([raw_row(Submenu, shortcut=Some(sc))])),
      0,
    ),
  )
  assert_true(
    is_invalid_shortcut(
      enc_err(snap_of([raw_row(Separator, id=0U, title="", shortcut=Some(sc))])),
      0,
    ),
  )
  assert_true(
    is_invalid_shortcut(
      enc_err(
        snap_of([
          raw_row(
            Submenu,
            shortcut=Some(@menu_codec.MenuShortcut::runtime_only()),
          ),
        ]),
      ),
      0,
    ),
  )
  // Cmd+M is reserved for the Runtime, as is every key outside q/w/h/o/s.
  for key in ["m", "M", "a", "z", "1", ",", " ", "é", "中", "qq", "", "\u{0}"] {
    assert_true(
      is_invalid_shortcut(
        enc_err(act(@menu_codec.MenuShortcut::system(key, meta))),
        0,
      ),
    )
  }
  // A system shortcut needs exactly one primary modifier.
  let shift = @engine.mod_shift
  for
    mods in [
      0U,
      shift,
      meta | shift,
      meta | ctrl,
      ctrl | shift,
      @engine.mod_alt,
      meta | @engine.mod_alt,
      16U,
    ] {
    assert_true(
      is_invalid_shortcut(
        enc_err(act(@menu_codec.MenuShortcut::system("q", mods))),
        0,
      ),
    )
  }
  // The error names the failing record.
  assert_true(
    is_invalid_shortcut(
      enc_err(
        snap_of([
          @menu_codec.MenuRow::action(1U, 0U, "ok"),
          @menu_codec.MenuRow::action(
            2U,
            0U,
            "bad",
            shortcut=@menu_codec.MenuShortcut::system("m", meta),
          ),
        ]),
      ),
      1,
    ),
  )
}

///|
test "decode rejects malformed shortcut fields" {
  let sys = 0x0D // enabled | has shortcut | system
  let rt = 0x05 // enabled | has shortcut
  let meta = @engine.mod_meta.reinterpret_as_int()
  // Cmd+M is reserved for the Runtime.
  assert_true(
    is_invalid_shortcut(dec_err(one(flags=sys, mods=meta, key=ascii("m"))), 0),
  )
  // Non-ASCII, multi-byte, uppercase-but-not-system, and empty keys.
  for key in [[0xC3, 0xA9], [0xE4, 0xB8, 0xAD], ascii("qq"), ascii("a"), []] {
    assert_true(
      is_invalid_shortcut(dec_err(one(flags=sys, mods=meta, key~)), 0),
    )
  }
  // Key longer than 16 bytes.
  assert_true(
    is_invalid_shortcut(
      dec_err(one(flags=sys, mods=meta, key=Array::makei(17, _ => 0x71))),
      0,
    ),
  )
  // No primary modifier, or the wrong combination.
  for mods in [0, 1, 4, 9, 10, 2 | 8, 16] {
    assert_true(
      is_invalid_shortcut(dec_err(one(flags=sys, mods~, key=ascii("q"))), 0),
    )
  }
  // A runtime shortcut carries neither key nor modifiers on the wire.
  assert_true(is_invalid_shortcut(dec_err(one(flags=rt, key=ascii("q"))), 0))
  assert_true(is_invalid_shortcut(dec_err(one(flags=rt, mods=meta)), 0))
  assert_true(
    is_invalid_shortcut(dec_err(one(flags=rt, mods=meta, key=ascii("q"))), 0),
  )
  assert_eq(dec_err(one(flags=rt)), "ok")
  // Shortcut fields without the flag.
  assert_true(is_invalid_shortcut(dec_err(one(flags=1, mods=meta)), 0))
  assert_true(is_invalid_shortcut(dec_err(one(flags=1, key=ascii("q"))), 0))
  assert_true(
    is_invalid_shortcut(dec_err(one(flags=1, mods=meta, key=ascii("q"))), 0),
  )
  // The system bit without the shortcut bit.
  assert_true(is_invalid_shortcut(dec_err(one(flags=0x09)), 0))
  // The valid forms decode to the expected shortcut.
  let ok = @menu_codec.decode_menu_snapshot(
    bytes_of(one(flags=sys, mods=meta, key=ascii("Q"))),
  )
  assert_eq(
    ok.items[0].shortcut,
    Some(@menu_codec.MenuShortcut::system("q", @engine.mod_meta)),
  )
}

///|
test "non-action rows with shortcut flags are rejected on the wire" {
  for kind in [1, 2] {
    assert_eq(
      dec_err(one(kind~, flags=0x0D, mods=8, key=ascii("q"))),
      "InvalidItemFlags(0, 13)",
    )
  }
}

///|
test "each system shortcut key can be owned once, case-insensitively" {
  let act = (id : UInt32, key : String, mods : UInt32) => {
    @menu_codec.MenuRow::action(
      id,
      0U,
      "A",
      shortcut=@menu_codec.MenuShortcut::system(key, mods),
    )
  }
  let meta = @engine.mod_meta
  let ctrl = @engine.mod_ctrl
  assert_eq(
    enc_err(snap_of([act(1U, "s", meta), act(2U, "S", meta)])),
    "DuplicateSystemShortcut(1, S)",
  )
  assert_eq(
    enc_err(snap_of([act(1U, "S", meta), act(2U, "s", meta)])),
    "DuplicateSystemShortcut(1, s)",
  )
  // The modifier does not make the key a different owner.
  assert_eq(
    enc_err(snap_of([act(1U, "q", meta), act(2U, "q", ctrl)])),
    "DuplicateSystemShortcut(1, q)",
  )
  // Distinct keys are fine, and runtime shortcuts never conflict.
  let rt = @menu_codec.MenuShortcut::runtime_only()
  let many = snap_of([
    act(1U, "q", meta),
    act(2U, "w", meta),
    act(3U, "h", meta),
    act(4U, "o", meta),
    act(5U, "s", meta),
    @menu_codec.MenuRow::action(6U, 0U, "R1", shortcut=rt),
    @menu_codec.MenuRow::action(7U, 0U, "R2", shortcut=rt),
  ])
  assert_eq(roundtrip(many), many)
  // The wire agrees, with the raw (unnormalized) key in the error.
  let two = (k1 : String, k2 : String) => {
    rec(
      rec(hdr(2), id=1U, flags=0x0D, mods=8, key=ascii(k1)),
      id=2U,
      flags=0x0D,
      mods=8,
      key=ascii(k2),
    )
  }
  assert_eq(dec_err(two("s", "s")), "DuplicateSystemShortcut(1, s)")
  assert_eq(dec_err(two("s", "S")), "DuplicateSystemShortcut(1, S)")
  assert_eq(dec_err(two("S", "s")), "DuplicateSystemShortcut(1, s)")
  assert_eq(dec_err(two("s", "q")), "ok")
}

///|
test "decode order: a structurally bad later record is reported at its own index" {
  let wire = rec(
    rec(hdr(3), id=1U, kind=1, title=ascii("p")),
    id=2U,
    parent=1U,
    title=ascii("ok"),
  )
  rec(wire, id=3U, parent=2U, title=ascii("bad parent: an Action")) |> ignore
  assert_eq(dec_err(wire), "InvalidParentId(2, 2)")
}

///|
test "truncating any prefix of a valid wire is rejected, never accepted" {
  let snap = snap_of(
    [
      @menu_codec.MenuRow::submenu(1U, 0U, "File"),
      @menu_codec.MenuRow::action(
        2U,
        1U,
        "Open",
        shortcut=@menu_codec.MenuShortcut::system("o", @engine.mod_meta),
      ),
      @menu_codec.MenuRow::separator(1U),
    ],
    revision=0x1_0000_0002UL,
  )
  let full = ints_of(@menu_codec.encode_menu_snapshot(snap))
  assert_eq(dec_err(full), "ok")
  for n in 0..<full.length() {
    assert_true(dec_err(full[:n].to_owned()) != "ok")
  }
  // Any byte appended is trailing garbage.
  let longer = full.copy()
  longer.push(0)
  assert_eq(dec_err(longer), "TrailingBytes(1)")
}

///|
test "native menu groups round trip with translated words and stable parent ids" {
  let items = [@menu_codec.MenuRow::submenu(1U, 0U, "Notes")]
  let words = s => if s == "Quit {app}" { "{app} beenden" } else { "test " + s }
  for
    role in [
      @menu_codec.MenuRole::Standard(About),
      Standard(Services),
      AppHide,
      Standard(HideOthers),
      Standard(ShowAll),
      AppQuit,
    ] {
    items.append(
      @menu_codec.standard_menu(
        role,
        items.length().reinterpret_as_uint() + 1U,
        1U,
        app="Notes",
        words~,
      ),
    )
  }
  items.append(
    @menu_codec.standard_menu(Standard(Edit), 8U, 0U, app="Notes", words~),
  )
  items.append(
    @menu_codec.standard_menu(Standard(Window), 15U, 0U, app="Notes", words~),
  )
  let bytes = @menu_codec.encode_menu_snapshot({ revision: 1UL, items, })
  let snap = @menu_codec.decode_menu_snapshot(bytes)
  assert_eq(snap.items, items)
  assert_eq(items[1].title, "test About Notes")
  assert_eq(items[6].title, "Notes beenden")
  assert_true(items[2].kind is Submenu)
  assert_true(items[6].role is AppQuit)
  assert_eq(items[6].shortcut.unwrap().key, "q")
  assert_true(items[8].role is Standard(Undo))
  assert_eq(items[8].parent_id, 8U)
  assert_true(items[14].role is Standard(Window))
  assert_eq(items[17].parent_id, 15U)
}
