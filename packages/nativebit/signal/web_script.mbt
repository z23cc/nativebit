///|
#derive(Eq, Debug)
pub(all) enum WebScriptError {
  /// By this host, or by a page with `scripts=false`.
  Unsupported
  /// No approved document is on display. Inline HTML is not one.
  NoDocument
  /// 64 questions are open.
  Busy
  /// The script, its answer, or more than 64 levels of nesting.
  TooLarge
  /// What the script threw, as text.
  Failed(String)
  /// Nobody waits any longer. The script can still run.
  TimedOut
  /// The document is gone, or the application has asked for another one.
  Ended
}

///|
priv struct WebQuestion {
  generation : Int32
  script : String
  done : (Result[Json, WebScriptError]) -> Unit
}

///|
/// Run the body of an async function in the document on display and hand over
/// what it returns as JSON, once. `Err` says that `done` will not be called.
/// The script shares the DOM with the page but no variables or built-in objects.
/// The document is still the page's, so check the answer like any input.
pub fn WebPage::evaluate(
  self : WebPage,
  script : String,
  done : (Result[Json, WebScriptError]) -> Unit,
  timeout_ms~ : Int32 = 30000,
) -> Result[Unit, WebScriptError] {
  guard self.scripts && self.port.capabilities.controls_navigation else {
    return Err(Unsupported)
  }
  guard self.live && self.report.peek().url != "" else {
    return Err(NoDocument)
  }
  guard script.length() <= 1048576 else { return Err(TooLarge) }
  guard self.questions.length() < 64 else { return Err(Busy) }
  self.asked += 1
  let question = { generation: self.generation, script, done, }
  self.questions[self.asked] = question
  guard self.ask(self.asked, question, timeout_ms.max(1)) else {
    self.questions.remove(self.asked)
    return Err(Unsupported)
  }
  Ok(())
}

///|
/// Only the renderer knows which document runs. If its address is another one, the
/// page has moved or is gone. The host will report either, so `m` asks again.
fn WebPage::ask(
  self : WebPage,
  id : Int32,
  question : WebQuestion,
  ms : Int32,
) -> Bool {
  let expression = "(async run=>{const here=()=>new URL(" +
    self.report.peek().url.escape() +
    ").href.split('#')[0]===location.href.split('#')[0];" +
    "if(!here())await new Promise(r=>setTimeout(r,50));if(!here())return'm';" +
    // No parser takes half a surrogate pair, which is \udXXX in JSON.
    "try{const s=(JSON.stringify(await run())??'null').replace(/\\\\(ud...|.)/g,m=>m.length>2?'\\ufffd':m);" +
    "return s.length>1048576?'l':'v'+s}" +
    "catch(e){let s='Error';try{s=String(e)}catch{}return('e'+s).slice(0,4096).replace(/\\p{Cs}/gu,'\ufffd')}" +
    "})(async function(){\n" +
    question.script +
    "\n})"
  (self.port.command)(Evaluate(id, question.generation, ms, expression))
}

///|
/// What came of a question: `v` and JSON, `e` and a message, `l` too large, `m`
/// moved, `t` timed out. `read` is a JSON parser, which this package has not.
pub fn WebPage::answer(
  self : WebPage,
  id : Int32,
  text : String,
  read : (String) -> Json raise,
) -> Unit {
  guard self.questions.get(id) is Some(question) else { return }
  let result : Result[Json, WebScriptError] = match text {
    [.. "m"] => {
      self.ask(id, question, 0) |> ignore
      return
    }
    [.. "v", .. rest] if web_shallow(rest) =>
      Ok(read(rest.to_owned())) catch {
        _ => Err(Failed("JSON"))
      }
    [.. "e", .. rest] => Err(Failed(rest.to_owned()))
    [.. "t"] => Err(TimedOut)
    _ => Err(TooLarge)
  }
  self.questions.remove(id)
  (question.done)(result)
}

///|
/// Whether JSON has at most 64 levels. A deeper value could end a program that
/// walks or frees it, so nobody builds one.
fn web_shallow(text : StringView) -> Bool {
  let mut levels = 0
  let mut quoted = false
  let mut i = 0
  while i < text.length() && levels <= 64 {
    match text[i] {
      '"' => quoted = !quoted
      '\\' => i += 1
      '[' | '{' if !quoted => levels += 1
      ']' | '}' if !quoted => levels -= 1
      _ => ()
    }
    i += 1
  }
  levels <= 64
}

///|
/// The questions of every document but this one end.
fn WebPage::leave(self : WebPage, generation : Int32) -> Unit {
  for id, question in self.questions.copy() {
    if question.generation != generation && self.questions.contains(id) {
      self.questions.remove(id)
      (question.done)(Err(Ended))
    }
  }
}
