///|
/// Print what each DevTools step of a question answers, or the error it has.
extern "C" fn page_steps() -> Unit = "page_steps"

///|
fn Files::asks(
  f : Files,
  out : Array[String],
  script : String,
  timeout_ms~ : Int32 = 9000,
) -> Unit {
  let asked = f.page.evaluate(
    script,
    r => {
      out.push(
        match r {
          Ok(v) => v.stringify()
          Err(e) => @debug.to_string(e)
        },
      )
    },
    timeout_ms~,
  )
  if asked is Err(e) {
    out.push("not asked " + @debug.to_string(e))
  }
}

///|
fn Files::gives(
  f : Files,
  script : String,
  want : String,
  timeout_ms~ : Int32 = 9000,
) -> Unit raise {
  let out = []
  f.asks(out, script, timeout_ms~)
  let label = if script.length() > 70 { script[:70].to_owned() } else { script }
  (f.wait)(label, () => out.length() > 0)
  f.same(label, out[0], want)
}

///|
fn scripts(f : Files) -> Unit raise {
  let end = fn(label : String, out : Array[String], want : String) raise {
    (f.wait)(label, () => out.length() > 0)
    f.same(label, out[0], want)
    out.clear()
  }
  let idle = fn() raise { (f.wait)("idle", () => !f.page.state().loading) }
  // The page has a frame of another site, and only the page itself is asked.
  (f.go)(f.base + "/frame")
  page_steps()
  (f.pump)(400)
  f.gives("return location.pathname", "\"/frame\"")
  (f.go)(f.base + "/ok")
  f.gives(
    "return {t:document.title,a:[1,null,'é🌍'],u:undefined}", "{\"t\":\"OK\",\"a\":[1,null,\"é🌍\"]}",
  )
  f.gives("", "null")
  f.gives("return 1 // the last line", "1")
  f.gives(
    "const a=await new Promise(r=>setTimeout(()=>r(20),30));return Promise.resolve(a+1)",
    "21",
  )
  f.gives("return '\\ud800'==='\\ufffd'?1:'\\ud800'", "\"\u{fffd}\"")
  f.gives("throw new TypeError('no')", "Failed(\"TypeError: no\")")
  f.gives("await Promise.reject('late')", "Failed(\"late\")")
  let out = []
  f.asks(out, "let = ;")
  (f.wait)("syntax", () => out.length() > 0)
  println("SYNTAX \{out[0]}")
  f.same(
    "syntax",
    out[0].has_prefix("Failed(\"SyntaxError").to_string(),
    "true",
  )
  out.clear()
  // Three bytes a character, in many parts.
  let long = Ref(0)
  f.page.evaluate("return '世'.repeat(1048574)", r => {
    long.val = if r is Ok(String(s)) && s == "世".repeat(1048574) {
      1
    } else {
      -1
    }
  })
  |> ignore
  (f.wait)("long", () => long.val != 0)
  f.same("long", long.val.to_string(), "1")
  f.gives("return 'x'.repeat(1048575)", "TooLarge")
  f.gives("let a=1;for(let i=0;i<65;i++)a=[a];return a", "TooLarge")
  // The page has no hand in the language of the script.
  eval_page(
    "JSON.stringify=()=>'\"evil\"';Promise.prototype.then=()=>{};String=URL=setTimeout=()=>'evil';Array.prototype.toJSON=()=>'evil';window.word='page';document.title='Mine'",
  )
  f.gives(
    "globalThis.kept=1;return [document.title,typeof word]", "[\"Mine\",\"undefined\"]",
  )
  eval_page("document.title=typeof kept")
  f.gives("return [document.title,kept]", "[\"undefined\",1]")
  let never = "await new Promise(()=>{})"
  f.asks(out, never, timeout_ms=1200)
  for _ in 0..<6 {
    eval_page("{let a=[];for(let i=0;i<4e5;i++)a.push({i,s:'x'+i})}")
    (f.pump)(80)
  }
  end("never", out, "TimedOut")
  // A move within the document is none of its ends.
  (f.go)(f.base + "/one")
  f.asks(
    out, "await new Promise(r=>setTimeout(r,250));return location.pathname+location.hash",
  )
  f.page.load(f.base + "/one#there") |> ignore
  (f.pump)(60)
  eval_page("history.pushState(null,'','/moved#on')")
  end("moved", out, "\"/moved#on\"")
  for i in 0..<6 {
    eval_page("history.pushState(null,'','/moved/\{i}')")
    f.gives("return location.pathname", "\"/moved/\{i}\"")
  }
  f.asks(out, never)
  eval_page("location='/linked'")
  end("link", out, "Ended")
  idle()
  f.asks(out, never)
  f.page.reload() |> ignore
  end("reload", out, "Ended")
  idle()
  f.asks(out, never)
  f.page.load(f.base + "/empty") |> ignore
  end("load", out, "Ended")
  idle()
  f.gives("return location.pathname", "\"/linked\"")
  // The browser has another document, and the application still sees the old one.
  for busy in [100, 400] {
    (f.go)(f.base + "/one?\{busy}")
    let asked = f.asked.length()
    eval_page("location='/ok?\{busy}'")
    (f.wait)("asked", () => f.asked.length() > asked)
    page_rush("", 0, 0, busy) |> ignore
    println("BUSY \{f.page.state().url}")
    if f.page.state().url == f.base + "/one?\{busy}" {
      f.asks(out, "document.title='mark'")
      end("successor \{busy}", out, "Ended")
    }
    idle()
    (f.pump)(200)
    f.same(
      "touched \{busy}",
      (f.page.state().title == "mark").to_string(),
      "false",
    )
  }
  // Nothing answers in an inline page, and a page that closes ends a question.
  assert_true(f.page.inline_html("<p>x</p>"))
  (f.wait)("inline", () => f.page.state().url == "" && !f.page.state().loading)
  f.asks(out, "")
  end("inline", out, "not asked NoDocument")
  (f.go)(f.base + "/one")
  f.asks(out, never)
  (f.close)()
  end("closed", out, "Ended")
  assert_eq(f.wrong, [])
}

///|
/// The requests that the server has seen, one in a line, without the parts of
/// the page. Those must have come without a header.
fn Files::seen(f : Files, key : String, other : String) -> String raise {
  let out = []
  f.page.evaluate("return (await fetch('/h/seen?\{key}')).json()", r => {
    out.push(
      match r {
        Ok(Array(items)) => {
          let lines = []
          for item in items {
            guard item is String(line) else { continue }
            if line.contains(" page ") || line.contains(" hop ") {
              lines.push(
                line
                .replace(old=f.base[8:], new="a")
                .replace(old=other[8:], new="b")
                .replace(old=" page ", new=" ")
                .replace(old=" hop ", new=" "),
              )
            } else if !line.has_suffix(" None None") {
              lines.push("PART " + line)
            }
          }
          lines.join(", ")
        }
        r => @debug.to_string(r)
      },
    )
  })
  |> ignore
  (f.wait)("seen " + key, () => out.length() > 0)
  out[0]
}

///|
fn headers(f : Files, other : String) -> Unit raise {
  let secret = [("X-Probe", "secret"), ("Authorization", "Bearer t")]
  let whole = fn(address : String) raise {
    (f.wait)("whole " + address, () => {
      let state = f.page.state()
      state.url == address && state.title == "Loaded" && !state.loading
    })
    (f.truth)(address)
  }
  let load = fn(address : String) {
    f.same(
      "load " + address,
      @debug.to_string(f.page.load_with_headers(address, secret)),
      "Ok(())",
    )
  }
  let page = f.base + "/h/page?one"
  let mut want = "a secret Bearer t"
  load(page)
  whole(page)
  f.same("first", f.seen("one", other), want)
  let steps : Array[(String, () -> Unit raise)] = [
    ("reload", () => f.page.reload() |> ignore),
    ("script", () => eval_page("location.reload()")),
    (
      "after back",
      () => {
        (f.go)(other + "/one")
        f.page.back() |> ignore
        (f.wait)("back", () => {
          f.page.state().url == page && !f.page.state().loading
        })
        f.page.reload() |> ignore
      },
    ),
  ]
  for step in steps {
    eval_page("document.title='Old'")
    (f.wait)(step.0, () => f.page.state().title == "Old")
    let asked = f.asked.length()
    (step.1)()
    (f.wait)(step.0, () => f.asked.length() > asked)
    (f.pump)(200)
    whole(page)
    want = f.seen("one", other)
    println("SEEN \{step.0}: \{want}")
    f.same(
      step.0,
      (want.has_prefix("a secret Bearer t, a None None") &&
      !want[2:].contains("secret, ") &&
      want.split("secret").to_array().length() == 2 &&
      !want.contains("PART")).to_string(),
      "true",
    )
  }
  let (a, b) = (f.base[8:].to_owned(), other[8:].to_owned())
  for
    way in [
      ("same", a, f.base, "a secret Bearer t, a secret Bearer t"),
      ("cross", b, other, "a secret Bearer t, b None None"),
      (
        "home",
        b + "@" + a,
        f.base,
        "a secret Bearer t, b None None, a None None",
      ),
    ] {
    (f.go)(f.base + "/one")
    load("\{f.base}/h/hop?\{way.0}@\{way.1}")
    whole(way.2 + "/h/page?" + way.0)
    f.same(way.0, f.seen(way.0, other), way.3)
  }
  assert_eq(f.wrong, [])
}
