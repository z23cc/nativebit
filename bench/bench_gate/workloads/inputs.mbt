///|
pub const FrameIntervalNs : UInt64 = 16_000_000UL

///|
pub const W3Frames = 120

///|
pub const W3AppendCount = 8

///|
pub const W3ReplaceCount = 4

///|
pub const W5Frames = 60

///|
pub const W5Warmup = 15

///|
pub const W6Frames = 60

///|
pub const FieldWidth : Float = 1080.0

///|
pub const W3FieldHeight : Float = 42.0

///|
pub const W5Width : Float = 2560.0

///|
pub const W5Height : Float = 1440.0

///|
pub const W5FieldHeight : Float = 48.0

///|
pub const W6FieldHeight : Float = 80.0

///|
pub const W6ListHeight : Float = 620.0

///|
pub const InputSize : Float = 14.0

///|
pub const LogSize : Float = 12.0

///|
pub const LogRowHeight : Float = 20.0

///|
pub const EditorSeed = "NativeBit Phase 2 迷你工作台 🚀"

///|
pub const W5Seed = "搜索或输入命令 🚀"

///|
pub const W6Marked = "zhongwen"

///|
pub const W6MarkedSelection = 8

///|
/// Host-side, zero-based frame. Append rows arrive individually, then replace
/// revisions, then the key. Both stream sequence numbers start at one.
pub fn w3_input(
  frame : Int32,
  append : (UInt64, String) -> Unit,
  replace : (UInt64, String) -> Unit,
) -> String {
  for offset in 0..<W3AppendCount {
    let seq = (frame * W3AppendCount + offset + 1).to_uint64()
    append(seq, "[log #\{seq}] token stream payload\n")
  }
  for offset in 0..<W3ReplaceCount {
    let seq = (frame * W3ReplaceCount + offset + 1).to_uint64()
    replace(seq, "diag rev=\{seq}")
  }
  if frame % 2 == 0 {
    "a"
  } else {
    "b"
  }
}

///|
pub fn w5_input(index : Int32) -> String {
  if index < W5Warmup {
    if index % 2 == 0 {
      "a"
    } else {
      "b"
    }
  } else {
    let sequence : FixedArray[String] = ["e", "t", "a", "o", "i", "n", "s", "r"]
    sequence[(index - W5Warmup) % sequence.length()]
  }
}

///|
pub fn w5_sequence(index : Int32) -> UInt64 {
  (if index < W5Warmup { index + 1 } else { index - W5Warmup + 20 }).to_uint64()
}

///|
pub fn w6_scroll(frame : Int32) -> Double {
  (frame + 1).to_double() * 120.0
}
