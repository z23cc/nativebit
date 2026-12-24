///|
/// The service reports half-open offsets into the original UTF-16 text.
#derive(Eq, Debug)
pub struct Word {
  start : Int32
  end : Int32
}

///|
pub struct Speaker {
  id : String
  name : String
  language : String
}

///|
/// Voice returns id, name and language separated by tabs. Commands poll,
/// pause, resume or close. Poll returns 0 while waiting, -1 at end, -2 on
/// failure, or end << 16 | start. No boundary events are required.
pub(all) struct SpeechPort {
  voice : (Int32) -> String
  begin : (String, String, Double, Double, Double) -> Int64
  command : (Int64, Int32) -> Int32
}

///|
struct Speech {
  port : SpeechPort
  scope : @signal.Scope
  mut id : Int64
  mut text : String
  mut notify : (Word?) -> Unit
  mut last : Word?
}

///|
pub fn Speech::new(scope : @signal.Scope, port : SpeechPort) -> Speech {
  let s : Speech = {
    port,
    scope,
    id: 0L,
    text: "",
    notify: _ => (),
    last: None,
  }
  scope.on_cleanup(() => s.stop())
  s
}

///|
/// Bit 1 synthesis, 2 pause/resume, 4 boundary events (voice dependent).
pub fn Speech::capabilities(self : Speech) -> Int32 {
  if self.scope.is_disposed() {
    0
  } else {
    (self.port.command)(0L, 0)
  }
}

///|
pub fn Speech::voices(self : Speech) -> Array[Speaker] {
  let out = []
  if self.capabilities() == 0 {
    return out
  }
  for i = 0; ; i = i + 1 {
    let value = (self.port.voice)(i)
    if value.is_empty() {
      break
    }
    if value.split("\t").to_array() is [id, name, language] {
      out.push({
        id: id.to_owned(),
        name: name.to_owned(),
        language: language.to_owned(),
      })
    }
  }
  out
}

///|
pub fn Speech::stop(self : Speech) -> Unit {
  guard self.id != 0L else { return }
  (self.port.command)(self.id, 3) |> ignore
  self.id = 0L
  self.text = ""
  self.last = None
  let f = self.notify
  self.notify = _ => ()
  if !self.scope.is_disposed() {
    f(None)
  }
}

///|
pub fn Speech::speak(
  self : Speech,
  text : String,
  voice? : Speaker,
  rate~ : Double = 1,
  pitch~ : Double = 1,
  volume~ : Double = 1,
  on_word~ : (Word?) -> Unit = _ => (),
) -> Result[Unit, Failure] {
  guard !self.scope.is_disposed() else { return Err(Closed) }
  guard self.id == 0L else { return Err(Busy) }
  guard !text.is_empty() &&
    rate >= 0.5 &&
    rate <= 2 &&
    pitch >= 0.5 &&
    pitch <= 2 &&
    volume >= 0 &&
    volume <= 1 else {
    return Err(Invalid)
  }
  guard text.length() <= 32767 else { return Err(Limit) }
  guard (self.capabilities() & 1) != 0 else { return Err(Unsupported) }
  let id = (self.port.begin)(
    text,
    voice.map(v => v.id).unwrap_or(""),
    rate,
    pitch,
    volume,
  )
  guard id != 0L else { return Err(NotReady) }
  self.id = id
  self.text = text
  self.notify = on_word
  Ok(())
}

///|
pub fn Speech::pause(self : Speech, paused : Bool) -> Result[Unit, Failure] {
  guard (self.capabilities() & 2) != 0 else { return Err(Unsupported) }
  guard self.id != 0L &&
    (self.port.command)(self.id, if paused { 1 } else { 2 }) == 1 else {
    return Err(NotReady)
  }
  Ok(())
}

///|
/// True while the host is still working, including when paused.
pub fn Speech::step(self : Speech) -> Result[Bool, Failure] {
  guard self.id != 0L else { return Ok(false) }
  let code = (self.port.command)(self.id, 0)
  if code < 0 {
    self.stop()
    return if code == -1 { Ok(false) } else { Err(NoDevice) }
  }
  if code > 0 {
    let start = code & 65535
    let end = code >> 16
    let valid = i => {
      i >= self.text.length() || (self.text[i].to_int() & 0xfc00) != 0xdc00
    }
    let word : Word? = if start < end &&
      end <= self.text.length() &&
      valid(start) &&
      valid(end) {
      Some({ start, end, })
    } else {
      None
    }
    if word != self.last {
      self.last = word
      (self.notify)(word)
    }
  }
  Ok(self.id != 0L)
}
