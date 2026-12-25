///|
#derive(Eq, Debug)
pub(all) enum WebScriptError {
  /// This host runs no scripts of the application, or the page has `scripts=false`.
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
/// what it returns as JSON, once. A promise is awaited, `undefined` is `null`.
/// `Err` says that nothing was asked and `done` will not be called.
///
/// The script has the DOM of the page, but a JavaScript world of its own. The
/// page cannot change its `JSON` or `Promise`, and its variables are out of
/// reach. The document is still the page's, so check the answer like any input.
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
  let id = self.asked
  let question = { generation: self.generation, script, done, }
  self.questions[id] = question
  if self.ask(id, question, if timeout_ms > 0 { timeout_ms } else { 1 }) {
    return Ok(())
  }
  self.questions.remove(id)
  Err(Unsupported)
}

///|
/// The last word is the renderer's: only it knows which document runs. If the
/// address is another one, the page has moved within its document or is gone.
/// The host reports either, so the answer `m` asks again.
fn WebPage::ask(
  self : WebPage,
  id : Int32,
  question : WebQuestion,
  ms : Int32,
) -> Bool {
  let url = self.report.peek().url
    .replace_all(old="\\", new="\\\\")
    .replace_all(old="\"", new="\\\"")
  (self.port.command)(
    Evaluate(
      id,
      question.generation,
      ms,
      "(async run=>{const here=()=>new URL(\"" +
      url +
      "\").href.split('#')[0]===location.href.split('#')[0];" +
      "if(!here())await new Promise(r=>setTimeout(r,50));if(!here())return'm';" +
      // Half a surrogate pair is written as \udXXX, and no parser takes it.
      "try{const s=(JSON.stringify(await run())??'null').replace(/\\\\(ud...|.)/g,m=>m.length>2?'\\ufffd':m);" +
      "return s.length>1048576?'l':'v'+s}" +
      "catch(e){let s='Error';try{s=String(e)}catch{}return('e'+s).slice(0,4096)}" +
      "})(async function(){\n" +
      question.script +
      "\n})",
    ),
  )
}

///|
/// What came of a question: `v` and JSON, `e` and a message, `l` too large, `m`
/// moved, `t` timed out. `read` parses JSON, which this package does not import.
pub fn WebPage::answer(
  self : WebPage,
  id : Int32,
  text : String,
  read : (String) -> Json?,
) -> Unit {
  guard self.questions.get(id) is Some(question) else { return }
  let result : Result[Json, WebScriptError] = match text {
    [.. "m"] => {
      self.ask(id, question, 0) |> ignore
      return
    }
    [.. "v", .. rest] if web_shallow(rest) =>
      match read(rest.to_owned()) {
        Some(value) => Ok(value)
        None => Err(Failed("JSON"))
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
  while i < text.length() {
    match text[i] {
      '"' => quoted = !quoted
      '\\' => i += 1
      '[' | '{' if !quoted => levels += 1
      ']' | '}' if !quoted => levels -= 1
      _ => ()
    }
    guard levels <= 64 else { return false }
    i += 1
  }
  true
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
