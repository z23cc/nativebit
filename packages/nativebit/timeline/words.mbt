///|
pub(all) struct Words {
  label : String
  playhead : String
  locked : String
  muted : String
  selected : String
  start : String
  length : String
  left : String
  right : String
  frames : String
  refused : String
  overlap : String
  bounds : String
  changed : String
  invalid : String
}

///|
pub fn Words::english() -> Words {
  {
    label: "Timeline",
    playhead: "Playhead",
    locked: "locked",
    muted: "muted",
    selected: "selected",
    start: "start",
    length: "length",
    left: "trim start",
    right: "trim end",
    frames: "frames",
    refused: "Edit refused",
    overlap: "overlap",
    bounds: "outside bounds",
    changed: "data changed",
    invalid: "Not allowed",
  }
}
