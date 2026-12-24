///|
fn speaker(i : Int32) -> String = "host" "speaker"

///|
fn say(t : String, id : String, r : Double, p : Double, v : Double) -> Int32 = "host" "say"

///|
fn speech_cmd(h : Int32, k : Int32) -> Int32 = "host" "speech_cmd"

///|
pub fn speech() -> @api.SpeechPort {
  {
    voice: speaker,
    begin: (t, id, r, p, v) => say(t, id, r, p, v).to_int64(),
    command: (h, k) => speech_cmd(h.to_int(), k),
  }
}
