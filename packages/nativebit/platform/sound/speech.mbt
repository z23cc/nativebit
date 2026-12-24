///|
#borrow(b)
extern "C" fn speaker(index : Int32, b : Bytes) -> Int32 = "nb_speaker"

///|
#borrow(text, id)
extern "C" fn say(
  text : String,
  n : Int32,
  id : String,
  m : Int32,
  r : Double,
  p : Double,
  v : Double,
) -> Int64 = "nb_say"

///|
extern "C" fn speech_cmd(h : Int64, k : Int32) -> Int32 = "nb_speech_cmd"

///|
pub fn speech() -> @api.SpeechPort {
  {
    voice: i => {
      let b = Bytes::make(4096, 0)
      let n = speaker(i, b)
      @utf16.decode_lossy(b[:n * 2], endianness=Little)
    },
    begin: (t, id, r, p, v) => say(t, t.length(), id, id.length(), r, p, v),
    command: speech_cmd,
  }
}
