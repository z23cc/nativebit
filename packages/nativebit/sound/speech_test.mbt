///|
test "speech preserves UTF-16 spans, suppresses duplicate events and stops on disposal" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let calls = []
  let rows = []
  let event = Ref(0)
  let say = @sound.Speech::new(sc, {
    voice: i => if i == 0 { "id\tRobin\ten-US" } else { "" },
    begin: (t, id, r, p, v) => {
      calls.push((t, id, r, p, v))
      9L
    },
    command: (id, op) => {
      if id == 0L {
        return 7
      }
      rows.push((id, op))
      if op == 0 {
        event.val
      } else {
        1
      }
    },
  })
  let text = "Red 🐦 blue sky."
  let voices = say.voices()
  assert_eq(voices.length(), 1)
  assert_eq(voices[0].name, "Robin")
  assert_eq(voices[0].language, "en-US")
  let seen : Array[String?] = []
  let notify = (w : @sound.Word?) => {
    seen.push(w.map(range => text[range.start:range.end].to_owned()))
  }
  assert_true(
    say.speak(
      text,
      voice=voices[0],
      rate=0.5,
      pitch=2,
      volume=0.75,
      on_word=notify,
    )
    is Ok(_),
  )
  assert_eq(calls, [(text, "id", 0.5, 2.0, 0.75)])
  assert_true(say.speak(text) is Err(Busy))
  assert_true(say.pause(true) is Ok(_))
  assert_true(say.pause(false) is Ok(_))
  assert_eq(rows, [(9L, 1), (9L, 2)])
  for
    code in [
      3 << 16,
      (6 << 16) | 4,
      (6 << 16) | 4,
      (6 << 16) | 5,
      (5 << 16) | 4,
      (11 << 16) | 7,
      50 << 16,
      0,
    ] {
    event.val = code
    assert_eq(say.step(), Ok(true))
  }
  assert_eq(seen, [Some("Red"), Some("🐦"), None, Some("blue"), None])
  event.val = -1
  assert_eq(say.step(), Ok(false))
  assert_eq(rows.last(), Some((9L, 3)))
  assert_true(say.speak(text, on_word=notify) is Ok(_))
  let n = rows.length()
  sc.dispose()
  event.val = 3 << 16
  assert_eq(say.step(), Ok(false))
  assert_eq(rows.length(), n + 1)
  assert_eq(rows.last(), Some((9L, 3)))
  assert_eq(say.capabilities(), 0)
  assert_true(say.speak(text) is Err(Closed))
}

///|
test "missing speech and borders, rejected settings and async failure" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let caps = Ref(0)
  let say = @sound.Speech::new(sc, {
    voice: _ => "",
    begin: (_, _, _, _, _) => 2L,
    command: (id, _) => if id == 0L { caps.val } else { -2 },
  })
  assert_true(say.speak("A") is Err(Unsupported))
  caps.val = 1
  assert_true(say.pause(true) is Err(Unsupported))
  assert_true(say.speak("") is Err(Invalid))
  assert_true(say.speak("X", volume=1.1) is Err(Invalid))
  assert_true(say.speak("X", rate=0.0 / 0.0) is Err(Invalid))
  assert_true(say.speak("X", pitch=1.0 / 0.0) is Err(Invalid))
  assert_true(say.speak("X".repeat(32768)) is Err(Limit))
  let words = []
  assert_true(say.speak("A", on_word=w => words.push(w)) is Ok(_))
  assert_eq(say.step(), Err(NoDevice))
  assert_eq(words, [None])
  sc.dispose()
}
