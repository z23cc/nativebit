///|
pub let event_header_bytes : Int32 = 16

///|
pub let mod_shift : UInt32 = 1U

///|
pub let mod_ctrl : UInt32 = 2U

///|
pub let mod_alt : UInt32 = 4U

///|
pub let mod_meta : UInt32 = 8U

///|
/// NB Virtual Key Table v1 (`docs/phase4-spec.md` §2.1).
/// Numeric values are frozen for wire compatibility across NBFP/event-ring v1;
/// every platform host translates its OS keycodes (macOS kVK, Windows VK_*,
/// iOS UIKeyboardHIDUsage, Web KeyboardEvent.code) into this table at ingress.
pub let vk_return : UInt32 = 36U

///|
pub let vk_tab : UInt32 = 48U

///|
pub let vk_space : UInt32 = 49U

///|
pub let vk_backspace : UInt32 = 51U

///|
pub let vk_escape : UInt32 = 53U

///|
pub let vk_keypad_enter : UInt32 = 76U

///|
pub let vk_f5 : UInt32 = 96U

///|
pub let vk_f6 : UInt32 = 97U

///|
pub let vk_f7 : UInt32 = 98U

///|
pub let vk_f3 : UInt32 = 99U

///|
pub let vk_f8 : UInt32 = 100U

///|
pub let vk_f9 : UInt32 = 101U

///|
pub let vk_f11 : UInt32 = 103U

///|
pub let vk_f10 : UInt32 = 109U

///|
pub let vk_f12 : UInt32 = 111U

///|
pub let vk_home : UInt32 = 115U

///|
pub let vk_page_up : UInt32 = 116U

///|
pub let vk_forward_delete : UInt32 = 117U

///|
pub let vk_f4 : UInt32 = 118U

///|
pub let vk_end : UInt32 = 119U

///|
pub let vk_f2 : UInt32 = 120U

///|
pub let vk_page_down : UInt32 = 121U

///|
pub let vk_f1 : UInt32 = 122U

///|
pub let vk_left : UInt32 = 123U

///|
pub let vk_right : UInt32 = 124U

///|
pub let vk_down : UInt32 = 125U

///|
pub let vk_up : UInt32 = 126U

///|
/// Sentinel `keycode` used for synthetic non-hardware IME callbacks (e.g. candidate-window click).
/// Never collides with real macOS hardware `kVK_ANSI_A` (`0x00`).
pub let key_code_synthetic_ime : UInt32 = 0xFFFFFFFFU

///|
pub let key_flag_composing_before : UInt32 = 1U

///|
pub let key_flag_synthetic_ime_only : UInt32 = 2U

///|
pub let clause_style_unselected : UInt32 = 0U

///|
pub let clause_style_selected : UInt32 = 1U

///|
/// Frozen `KeyInterp::Selector` code table (`docs/phase2-spec.md` §1.1, codes 1..23).
pub let sel_move_left : UInt32 = 1U

///|
pub let sel_move_right : UInt32 = 2U

///|
pub let sel_move_up : UInt32 = 3U

///|
pub let sel_move_down : UInt32 = 4U

///|
pub let sel_delete_backward : UInt32 = 5U

///|
pub let sel_delete_forward : UInt32 = 6U

///|
pub let sel_insert_newline : UInt32 = 7U

///|
pub let sel_insert_tab : UInt32 = 8U

///|
pub let sel_insert_backtab : UInt32 = 9U

///|
pub let sel_cancel_operation : UInt32 = 10U

///|
pub let sel_move_to_beginning_of_line : UInt32 = 11U

///|
pub let sel_move_to_end_of_line : UInt32 = 12U

///|
pub let sel_move_left_and_modify_selection : UInt32 = 13U

///|
pub let sel_move_right_and_modify_selection : UInt32 = 14U

///|
pub let sel_move_up_and_modify_selection : UInt32 = 15U

///|
pub let sel_move_down_and_modify_selection : UInt32 = 16U

///|
pub let sel_delete_word_backward : UInt32 = 17U

///|
pub let sel_delete_word_forward : UInt32 = 18U

///|
pub let sel_delete_to_beginning_of_line : UInt32 = 19U

///|
pub let sel_move_word_left : UInt32 = 20U

///|
pub let sel_move_word_right : UInt32 = 21U

///|
pub let sel_move_to_beginning_of_line_and_modify_selection : UInt32 = 22U

///|
pub let sel_move_to_end_of_line_and_modify_selection : UInt32 = 23U

///|
#derive(Eq, Debug)
pub(all) enum PointerPhase {
  Down
  Move
  Up
  Cancel
}

///|
#derive(Eq, Debug)
pub(all) enum PointerButton {
  Primary
  Secondary
  Aux
  Back
  Forward
}

///|
#derive(Eq, Debug)
pub(all) enum ScrollPhase {
  None
  Began
  Changed
  Ended
  Cancelled
}

///|
#derive(Eq, Debug)
pub(all) enum MomentumPhase {
  None
  Began
  Changed
  Ended
}

///|
#derive(Eq, Debug)
pub(all) enum KeyPhase {
  Down
  Up
  Repeat
}

///|
#derive(Eq, Debug)
pub(all) struct MarkedClause {
  start : UInt32
  len : UInt32
  style : UInt32
}

///|
/// Decoded `interpretKeyEvents:` sub-records (`-1` encodes `NSNotFound`).
#derive(Eq, Debug)
pub(all) enum KeyInterp {
  InsertText(Int32, Int32, String)
  Selector(UInt32)
  SetMarkedText(Int32, Int32, Int32, Int32, String, Array[MarkedClause])
  UnmarkText
  SpillRef(UInt64)
}

///|
#derive(Eq, Debug)
pub(all) enum HostEvent {
  Pointer(
    UInt32, // window_id
    UInt64, // now_ns
    UInt32, // seq_id
    PointerPhase,
    PointerButton,
    UInt32, // modifiers
    Float, // x_pt
    Float, // y_pt
  )
  Scroll(
    UInt32, // window_id
    UInt64, // now_ns
    ScrollPhase,
    MomentumPhase,
    Bool, // precise
    UInt32, // modifiers
    Float, // x_pt
    Float, // y_pt
    Float, // dx_pt
    Float, // dy_pt
  )
  Key(
    UInt32, // window_id
    UInt64, // now_ns
    UInt32, // keycode
    UInt32, // modifiers
    KeyPhase,
    Bool, // composing_before
    Bool, // synthetic_ime_only
    UInt32, // ime_session_id
    UInt64, // ime_edit_seq
    String, // unmod_chars
    Array[KeyInterp],
  )
  Signal(UInt32, UInt64, HostSignal)
}

///|
#derive(Eq, Debug)
pub suberror EventDecodeError {
  TruncatedHeader
  InvalidRecordLength(Int32)
  UnknownEventKind(UInt32)
  UnknownEnumTag(String, UInt32)
  TruncatedPayload
}

///|
fn ev_read_u16_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() | (buf[off + 1].to_uint() << 8)
}

///|
fn ev_read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
fn ev_read_u64_le(buf : FixedArray[Byte], off : Int32) -> UInt64 {
  let lo = ev_read_u32_le(buf, off).to_uint64()
  let hi = ev_read_u32_le(buf, off + 4).to_uint64()
  lo | (hi << 32)
}

///|
fn ev_read_f32_le(buf : FixedArray[Byte], off : Int32) -> Float {
  @nb.sanitize_float(Float::reinterpret_from_uint(ev_read_u32_le(buf, off)))
}

///|
/// Overflow-safe remaining-bytes check (`need <= limit - off` avoids Int32 wrap).
fn ensure_remaining(
  off : Int32,
  need : Int32,
  limit : Int32,
) -> Unit raise EventDecodeError {
  guard off >= 0 && off <= limit && need >= 0 && need <= limit - off else {
    raise TruncatedPayload
  }
}

///|
/// Advance `off` past `advance` bytes and pad up to a 4-byte boundary without exceeding `limit`.
fn advance_aligned4(
  off : Int32,
  advance : Int32,
  limit : Int32,
) -> Int32 raise EventDecodeError {
  ensure_remaining(off, advance, limit)
  let after = off + advance
  let rem = after & 3
  let pad = if rem == 0 { 0 } else { 4 - rem }
  ensure_remaining(after, pad, limit)
  after + pad
}

///|
fn decode_utf16_le(
  buf : FixedArray[Byte],
  off : Int32,
  code_units : Int32,
  limit : Int32,
) -> String raise EventDecodeError {
  let byte_len = code_units * 2
  ensure_remaining(off, byte_len, limit)
  let sb = StringBuilder()
  let mut i = 0
  while i < code_units {
    let cu = ev_read_u16_le(buf, off + i * 2).reinterpret_as_int()
    if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < code_units {
      let lo = ev_read_u16_le(buf, off + (i + 1) * 2).reinterpret_as_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
        sb.write_char(Int32::unsafe_to_char(cp))
        i = i + 2
        continue
      }
    }
    if cu >= 0xD800 && cu <= 0xDFFF {
      sb.write_char('\u{FFFD}')
    } else {
      sb.write_char(Int32::unsafe_to_char(cu))
    }
    i = i + 1
  }
  sb.to_string()
}

///|
/// Decode a C→MoonBit binary event ring buffer (`docs/phase1-spec.md` §2.4).
/// Uses overflow-safe remaining-byte bounds checks throughout.
/// Optional `byte_len` allows decoding a prefix of a reusable buffer with zero extra copies.
pub fn decode_event_ring(
  buf : FixedArray[Byte],
  byte_len~ : Int32 = -1,
) -> Array[HostEvent] raise EventDecodeError {
  let events : Array[HostEvent] = []
  let total = if byte_len < 0 {
    buf.length()
  } else {
    guard byte_len <= buf.length() else { raise TruncatedHeader }
    byte_len
  }
  let mut pos = 0
  while pos < total {
    guard event_header_bytes <= total - pos else { raise TruncatedHeader }
    let kind = ev_read_u16_le(buf, pos)
    let byte_len = ev_read_u16_le(buf, pos + 2).reinterpret_as_int()
    guard byte_len >= event_header_bytes &&
      byte_len % 4 == 0 &&
      byte_len <= total - pos else {
      raise InvalidRecordLength(byte_len)
    }
    let window_id = ev_read_u32_le(buf, pos + 4)
    let now_ns = ev_read_u64_le(buf, pos + 8)
    let payload_off = pos + event_header_bytes
    let record_end = pos + byte_len
    match kind {
      1U => {
        ensure_remaining(payload_off, 16, record_end)
        let seq_id = ev_read_u32_le(buf, payload_off)
        let phase_raw = buf[payload_off + 4].to_uint()
        let phase : PointerPhase = match phase_raw {
          0U => Down
          1U => Move
          2U => Up
          3U => Cancel
          _ => raise UnknownEnumTag("PointerPhase", phase_raw)
        }
        let btn_raw = buf[payload_off + 5].to_uint()
        let button : PointerButton = match btn_raw {
          0U => Primary
          1U => Secondary
          2U => Aux
          3U => Back
          4U => Forward
          _ => raise UnknownEnumTag("PointerButton", btn_raw)
        }
        let modifiers = ev_read_u16_le(buf, payload_off + 6)
        let x_pt = ev_read_f32_le(buf, payload_off + 8)
        let y_pt = ev_read_f32_le(buf, payload_off + 12)
        events.push(
          Pointer(
            window_id, now_ns, seq_id, phase, button, modifiers, x_pt, y_pt,
          ),
        )
      }
      2U => {
        ensure_remaining(payload_off, 24, record_end)
        let sp_raw = buf[payload_off].to_uint()
        let sp : ScrollPhase = match sp_raw {
          0U => None
          1U => Began
          2U => Changed
          3U => Ended
          4U => Cancelled
          _ => raise UnknownEnumTag("ScrollPhase", sp_raw)
        }
        let mp_raw = buf[payload_off + 1].to_uint()
        let mp : MomentumPhase = match mp_raw {
          0U => None
          1U => Began
          2U => Changed
          3U => Ended
          _ => raise UnknownEnumTag("MomentumPhase", mp_raw)
        }
        let precise = buf[payload_off + 2].to_uint() != 0U
        let modifiers = ev_read_u16_le(buf, payload_off + 4)
        let x_pt = ev_read_f32_le(buf, payload_off + 8)
        let y_pt = ev_read_f32_le(buf, payload_off + 12)
        let dx_pt = ev_read_f32_le(buf, payload_off + 16)
        let dy_pt = ev_read_f32_le(buf, payload_off + 20)
        events.push(
          Scroll(
            window_id, now_ns, sp, mp, precise, modifiers, x_pt, y_pt, dx_pt, dy_pt,
          ),
        )
      }
      3U => {
        ensure_remaining(payload_off, 24, record_end)
        let keycode = ev_read_u32_le(buf, payload_off)
        let modifiers = ev_read_u16_le(buf, payload_off + 4)
        let kp_raw = buf[payload_off + 6].to_uint()
        let kphase : KeyPhase = match kp_raw {
          0U => Down
          1U => Up
          2U => Repeat
          _ => raise UnknownEnumTag("KeyPhase", kp_raw)
        }
        let key_flags = buf[payload_off + 7].to_uint()
        let composing_before = (key_flags & key_flag_composing_before) != 0U
        let synthetic_ime_only = (key_flags & key_flag_synthetic_ime_only) != 0U
        let unmod_len = ev_read_u16_le(buf, payload_off + 8).reinterpret_as_int()
        let interp_count = ev_read_u16_le(buf, payload_off + 10).reinterpret_as_int()
        let ime_session_id = ev_read_u32_le(buf, payload_off + 12)
        let ime_edit_seq = ev_read_u64_le(buf, payload_off + 16)
        let text_start = payload_off + 24
        let unmod_chars = decode_utf16_le(
          buf, text_start, unmod_len, record_end,
        )
        let mut cursor = advance_aligned4(text_start, unmod_len * 2, record_end)
        let interps : Array[KeyInterp] = []
        for i = 0; i < interp_count; i = i + 1 {
          ensure_remaining(cursor, 4, record_end)
          let tag = ev_read_u16_le(buf, cursor)
          let sub_len = ev_read_u16_le(buf, cursor + 2).reinterpret_as_int()
          guard sub_len >= 4 &&
            sub_len % 4 == 0 &&
            sub_len <= record_end - cursor else {
            raise InvalidRecordLength(sub_len)
          }
          let sub_end = cursor + sub_len
          let sub_body = cursor + 4
          match tag {
            0U => {
              ensure_remaining(sub_body, 12, sub_end)
              let repl_start = ev_read_u32_le(buf, sub_body).reinterpret_as_int()
              let repl_len = ev_read_u32_le(buf, sub_body + 4).reinterpret_as_int()
              let ulen = ev_read_u16_le(buf, sub_body + 8).reinterpret_as_int()
              let s = decode_utf16_le(buf, sub_body + 12, ulen, sub_end)
              let consumed_end = advance_aligned4(
                sub_body + 12,
                ulen * 2,
                sub_end,
              )
              guard consumed_end == sub_end else {
                raise InvalidRecordLength(sub_len)
              }
              interps.push(InsertText(repl_start, repl_len, s))
            }
            1U => {
              guard sub_len == 8 else { raise InvalidRecordLength(sub_len) }
              interps.push(Selector(ev_read_u32_le(buf, sub_body)))
            }
            2U => {
              ensure_remaining(sub_body, 20, sub_end)
              let repl_start = ev_read_u32_le(buf, sub_body).reinterpret_as_int()
              let repl_len = ev_read_u32_le(buf, sub_body + 4).reinterpret_as_int()
              let sel_start = ev_read_u32_le(buf, sub_body + 8).reinterpret_as_int()
              let sel_len = ev_read_u32_le(buf, sub_body + 12).reinterpret_as_int()
              let ulen = ev_read_u16_le(buf, sub_body + 16).reinterpret_as_int()
              let clause_count = ev_read_u16_le(buf, sub_body + 18).reinterpret_as_int()
              let marked_start = sub_body + 20
              let s = decode_utf16_le(buf, marked_start, ulen, sub_end)
              let mut cl_off = advance_aligned4(marked_start, ulen * 2, sub_end)
              let clauses : Array[MarkedClause] = []
              for c = 0; c < clause_count; c = c + 1 {
                ensure_remaining(cl_off, 12, sub_end)
                clauses.push({
                  start: ev_read_u32_le(buf, cl_off),
                  len: ev_read_u32_le(buf, cl_off + 4),
                  style: ev_read_u32_le(buf, cl_off + 8),
                })
                cl_off = cl_off + 12
              }
              guard cl_off == sub_end else {
                raise InvalidRecordLength(sub_len)
              }
              interps.push(
                SetMarkedText(
                  repl_start, repl_len, sel_start, sel_len, s, clauses,
                ),
              )
            }
            3U => {
              guard sub_len == 4 else { raise InvalidRecordLength(sub_len) }
              interps.push(UnmarkText)
            }
            4U => {
              guard sub_len == 12 else { raise InvalidRecordLength(sub_len) }
              interps.push(SpillRef(ev_read_u64_le(buf, sub_body)))
            }
            _ => raise UnknownEnumTag("KeyInterp", tag)
          }
          cursor = sub_end
        }
        guard cursor == record_end else { raise InvalidRecordLength(byte_len) }
        events.push(
          Key(
            window_id, now_ns, keycode, modifiers, kphase, composing_before, synthetic_ime_only,
            ime_session_id, ime_edit_seq, unmod_chars, interps,
          ),
        )
      }
      4U => {
        ensure_remaining(payload_off, 16, record_end)
        let skind = ev_read_u32_le(buf, payload_off)
        let arg0 = ev_read_u32_le(buf, payload_off + 4)
        let arg1 = ev_read_f32_le(buf, payload_off + 8)
        let arg2 = ev_read_f32_le(buf, payload_off + 12)
        let sig : HostSignal = match skind {
          0U => AppearanceChanged(arg0 != 0U)
          1U => CloseRequested
          2U => WindowOccluded
          3U => WindowExposed
          4U =>
            ViewportChanged(
              arg0.reinterpret_as_int(),
              arg1.to_int(),
              if arg2 > 0.0 {
                arg2
              } else {
                1.0
              },
            )
          5U => WindowFocusChanged(arg0 != 0U)
          6U =>
            WindowMoved(
              @nb.sanitize_float(Float::reinterpret_from_uint(arg0)),
              @nb.sanitize_float(arg1),
            )
          _ => raise UnknownEnumTag("HostSignal", skind)
        }
        events.push(Signal(window_id, now_ns, sig))
      }
      _ => raise UnknownEventKind(kind)
    }
    pos = record_end
  }
  events
}

///|
#derive(Eq, Debug)
pub suberror EventEncodeError {
  RecordTooLarge(Int32)
  SubrecordTooLarge(Int32)
  FieldOverflow(String)
}

///|
fn ev_push_u16_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
}

///|
fn ev_push_u32_le(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn ev_push_u64_le(out : Array[Byte], v : UInt64) -> Unit {
  ev_push_u32_le(out, (v & 0xFFFFFFFFUL).to_uint())
  ev_push_u32_le(out, ((v >> 32) & 0xFFFFFFFFUL).to_uint())
}

///|
fn ev_push_f32_le(out : Array[Byte], v : Float) -> Unit {
  ev_push_u32_le(out, @nb.sanitize_float(v).reinterpret_as_uint())
}

///|
fn ev_pad4_len(raw_bytes : Int32) -> Int32 {
  let rem = raw_bytes & 3
  if rem == 0 {
    raw_bytes
  } else {
    raw_bytes + (4 - rem)
  }
}

///|
fn ev_push_utf16_padded4(out : Array[Byte], s : String) -> Unit {
  let n = s.length()
  for i = 0; i < n; i = i + 1 {
    ev_push_u16_le(out, s.code_unit_at(i).to_uint())
  }
  let rem = (n * 2) & 3
  if rem != 0 {
    for _i = 0; _i < 4 - rem; _i = _i + 1 {
      out.push(b'\x00')
    }
  }
}

///|
fn ev_push_header(
  out : Array[Byte],
  kind : UInt32,
  byte_len : Int32,
  window_id : UInt32,
  now_ns : UInt64,
) -> Unit {
  ev_push_u16_le(out, kind)
  ev_push_u16_le(out, byte_len.reinterpret_as_uint())
  ev_push_u32_le(out, window_id)
  ev_push_u64_le(out, now_ns)
}

///|
/// Single-writer binary event ring encoder — exact wire inverse of `decode_event_ring`.
/// Strictly validates `u16` record/subrecord budgets (`<= 65532 B`) and field widths with
/// zero silent truncation. Satisfies `decode_event_ring(encode_event_ring(e)) == sanitize(e)`.
pub fn encode_event_ring(
  events : Array[HostEvent],
) -> FixedArray[Byte] raise EventEncodeError {
  let out : Array[Byte] = []
  let max_rec_bytes = 65532
  for ev in events {
    match ev {
      Pointer(win, now_ns, seq_id, phase, button, modifiers, x_pt, y_pt) => {
        if modifiers > 0xFFFFU {
          raise FieldOverflow("modifiers")
        }
        ev_push_header(out, 1U, 32, win, now_ns)
        ev_push_u32_le(out, seq_id)
        let ph : Byte = match phase {
          Down => b'\x00'
          Move => b'\x01'
          Up => b'\x02'
          Cancel => b'\x03'
        }
        let bt : Byte = match button {
          Primary => b'\x00'
          Secondary => b'\x01'
          Aux => b'\x02'
          Back => b'\x03'
          Forward => b'\x04'
        }
        out.push(ph)
        out.push(bt)
        ev_push_u16_le(out, modifiers)
        ev_push_f32_le(out, x_pt)
        ev_push_f32_le(out, y_pt)
      }
      Scroll(win, now_ns, sp, mp, precise, modifiers, x_pt, y_pt, dx_pt, dy_pt) => {
        if modifiers > 0xFFFFU {
          raise FieldOverflow("modifiers")
        }
        ev_push_header(out, 2U, 40, win, now_ns)
        let sp_b : Byte = match sp {
          None => b'\x00'
          Began => b'\x01'
          Changed => b'\x02'
          Ended => b'\x03'
          Cancelled => b'\x04'
        }
        let mp_b : Byte = match mp {
          None => b'\x00'
          Began => b'\x01'
          Changed => b'\x02'
          Ended => b'\x03'
        }
        out.push(sp_b)
        out.push(mp_b)
        out.push(if precise { b'\x01' } else { b'\x00' })
        out.push(b'\x00')
        ev_push_u16_le(out, modifiers)
        ev_push_u16_le(out, 0U)
        ev_push_f32_le(out, x_pt)
        ev_push_f32_le(out, y_pt)
        ev_push_f32_le(out, dx_pt)
        ev_push_f32_le(out, dy_pt)
      }
      Key(
        win,
        now_ns,
        keycode,
        modifiers,
        kphase,
        composing_before,
        synthetic_ime_only,
        ime_session_id,
        ime_edit_seq,
        unmod_chars,
        interps,
      ) => {
        if modifiers > 0xFFFFU {
          raise FieldOverflow("modifiers")
        }
        let unmod_len = unmod_chars.length()
        if unmod_len > 0x7FFF {
          raise RecordTooLarge(unmod_len * 2)
        }
        if interps.length() > 0xFFFF {
          raise FieldOverflow("interp_count")
        }
        let mut total_bytes = 16 + 24 + ev_pad4_len(unmod_len * 2)
        let sub_lens : Array[Int32] = []
        for interp in interps {
          let sl = match interp {
            InsertText(_, _, s) => {
              let ulen = s.length()
              if ulen > 0x7FFF {
                raise SubrecordTooLarge(ulen * 2)
              }
              16 + ev_pad4_len(ulen * 2)
            }
            Selector(_) => 8
            SetMarkedText(_, _, _, _, s, clauses) => {
              let ulen = s.length()
              let cl = clauses.length()
              if ulen > 0x7FFF || cl > 0x1555 {
                raise SubrecordTooLarge(max_rec_bytes + 4)
              }
              24 + ev_pad4_len(ulen * 2) + cl * 12
            }
            UnmarkText => 4
            SpillRef(_) => 12
          }
          if sl > max_rec_bytes {
            raise SubrecordTooLarge(sl)
          }
          if sl > max_rec_bytes - total_bytes {
            raise RecordTooLarge(total_bytes + sl)
          }
          total_bytes = total_bytes + sl
          sub_lens.push(sl)
        }
        if total_bytes > max_rec_bytes {
          raise RecordTooLarge(total_bytes)
        }
        ev_push_header(out, 3U, total_bytes, win, now_ns)
        ev_push_u32_le(out, keycode)
        ev_push_u16_le(out, modifiers)
        let kp_b : Byte = match kphase {
          Down => b'\x00'
          Up => b'\x01'
          Repeat => b'\x02'
        }
        out.push(kp_b)
        let mut kflags = 0U
        if composing_before {
          kflags = kflags | key_flag_composing_before
        }
        if synthetic_ime_only {
          kflags = kflags | key_flag_synthetic_ime_only
        }
        out.push((kflags & 0xFFU).to_byte())
        ev_push_u16_le(out, unmod_len.reinterpret_as_uint())
        ev_push_u16_le(out, interps.length().reinterpret_as_uint())
        ev_push_u32_le(out, ime_session_id)
        ev_push_u64_le(out, ime_edit_seq)
        ev_push_utf16_padded4(out, unmod_chars)
        for i = 0; i < interps.length(); i = i + 1 {
          let sl = sub_lens[i]
          match interps[i] {
            InsertText(repl_start, repl_len, s) => {
              ev_push_u16_le(out, 0U)
              ev_push_u16_le(out, sl.reinterpret_as_uint())
              ev_push_u32_le(out, repl_start.reinterpret_as_uint())
              ev_push_u32_le(out, repl_len.reinterpret_as_uint())
              ev_push_u16_le(out, s.length().reinterpret_as_uint())
              ev_push_u16_le(out, 0U)
              ev_push_utf16_padded4(out, s)
            }
            Selector(code) => {
              ev_push_u16_le(out, 1U)
              ev_push_u16_le(out, 8U)
              ev_push_u32_le(out, code)
            }
            SetMarkedText(repl_start, repl_len, sel_start, sel_len, s, clauses) => {
              ev_push_u16_le(out, 2U)
              ev_push_u16_le(out, sl.reinterpret_as_uint())
              ev_push_u32_le(out, repl_start.reinterpret_as_uint())
              ev_push_u32_le(out, repl_len.reinterpret_as_uint())
              ev_push_u32_le(out, sel_start.reinterpret_as_uint())
              ev_push_u32_le(out, sel_len.reinterpret_as_uint())
              ev_push_u16_le(out, s.length().reinterpret_as_uint())
              ev_push_u16_le(out, clauses.length().reinterpret_as_uint())
              ev_push_utf16_padded4(out, s)
              for cl in clauses {
                ev_push_u32_le(out, cl.start)
                ev_push_u32_le(out, cl.len)
                ev_push_u32_le(out, cl.style)
              }
            }
            UnmarkText => {
              ev_push_u16_le(out, 3U)
              ev_push_u16_le(out, 4U)
            }
            SpillRef(id) => {
              ev_push_u16_le(out, 4U)
              ev_push_u16_le(out, 12U)
              ev_push_u64_le(out, id)
            }
          }
        }
      }
      Signal(win, now_ns, sig) => {
        ev_push_header(out, 4U, 32, win, now_ns)
        let (sk, u1, f1, f2) : (UInt32, UInt32, Float, Float) = match sig {
          AppearanceChanged(dark) =>
            (0U, if dark { 1U } else { 0U }, (0.0 : Float), (0.0 : Float))
          CloseRequested => (1U, 0U, (0.0 : Float), (0.0 : Float))
          WindowOccluded => (2U, 0U, (0.0 : Float), (0.0 : Float))
          WindowExposed => (3U, 0U, (0.0 : Float), (0.0 : Float))
          ViewportChanged(w_px, h_px, scale) =>
            (
              4U,
              w_px.reinterpret_as_uint(),
              Float::from_int(h_px),
              if scale > 0.0 {
                scale
              } else {
                (1.0 : Float)
              },
            )
          WindowFocusChanged(focused) =>
            (5U, if focused { 1U } else { 0U }, (0.0 : Float), (0.0 : Float))
          WindowMoved(x, y) => (6U, x.reinterpret_as_uint(), y, (0.0 : Float))
        }
        ev_push_u32_le(out, sk)
        ev_push_u32_le(out, u1)
        ev_push_f32_le(out, f1)
        ev_push_f32_le(out, f2)
      }
    }
  }
  FixedArray::from_array(out)
}

///|
/// Dimensionless zoom before converting the wheel distance to local points.
pub fn wheel_factor(dy : Float, precise : Bool) -> Double {
  @math.exp(
    (-dy.to_double() * (if precise { 0.01 } else { 0.005 })).clamp(
      min=-100,
      max=100,
    ),
  )
}
