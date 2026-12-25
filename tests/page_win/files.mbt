///|
#borrow(text, out)
extern "C" fn nb_page_file(
  op : Int32,
  text : String,
  count : Int32,
  out : FixedArray[UInt16],
  cap : Int32,
) -> Int32 = "page_file"

///|
fn page_file(op : Int32, text : String) -> String {
  let buf : FixedArray[UInt16] = FixedArray::make(400000, 0)
  let n = nb_page_file(op, text, text.length(), buf, buf.length())
  let out = StringBuilder()
  for i in 0..<n {
    out.write_char(buf[i].to_int().unsafe_to_char())
  }
  out.to_string()
}

///|
priv struct Files {
  page : @signal.WebPage
  base : String
  folder : String
  got : Array[@signal.WebDownload]
  asked : Array[(String, @signal.WebNavigation)]
  wrong : Array[String]
  pump : (Int32) -> Unit raise
  wait : (String, () -> Bool) -> Unit raise
  truth : (String) -> Unit raise
  go : (String) -> Unit raise
  close : () -> Unit
}

///|
/// One run on the hosted machine has to tell everything, so a wrong value does not end it.
fn Files::same(f : Files, label : String, real : String, want : String) -> Unit {
  let short = (s : String) => {
    if s.length() > 300 {
      s[:300].to_owned()
    } else {
      s
    }
  }
  println("FILE \{label}: \{short(real)}")
  if real != want {
    println("WRONG \{label}: want \{short(want)}")
    f.wrong.push(label)
  }
}

///|
fn Files::list(f : Files) -> String {
  page_file(0, f.folder)
}

///|
/// The document on the screen stays, and `pending` ends as for a refused download.
fn Files::fetch(f : Files, path : String) -> @signal.WebDownload raise {
  let count = f.got.length()
  assert_true(f.page.load(f.base + path))
  (f.wait)(path, () => f.got.length() > count && !f.page.state().loading)
  let state = f.page.state()
  f.same(
    path + " state",
    "\{state.url} \{@debug.to_string(state.error)} \{@debug.to_string(state.pending)}",
    f.base + "/one Some(Download) None",
  )
  (f.truth)(path)
  let file = f.got[count]
  println(
    "OFFER \{file.url} \{if file.name.length() > 60 { file.name[:60].to_owned() } else { file.name }} \{@debug.to_string(file.total)}",
  )
  file
}

///|
fn link(address : String, name~ : String = "") -> Unit {
  eval_page(
    "{const a=document.createElement('a');a.href='\{address}';a.download='\{name}';document.body.append(a);a.click()}",
  )
}

///|
fn step(key : String) -> Unit {
  eval_page("fetch('/release?step=\{key}')")
}

///|
fn text(file : @signal.WebDownload) -> String {
  @debug.to_string(file.state.peek())
}

///|
fn Files::ends(
  f : Files,
  label : String,
  file : @signal.WebDownload,
  want : @signal.WebDownloadState,
) -> Unit raise {
  (f.wait)(label, () => !(file.state.peek() is (Asking | Running(_))))
  f.same(label, text(file), @debug.to_string(want))
}

///|
fn Files::half(f : Files, file : @signal.WebDownload) -> Unit raise {
  (f.wait)("half", () => file.state.peek() is Running(n) && n >= 100000L)
  println("HALF \{text(file)} \{f.list()} DOWNLOADS \{page_file(5, "")}")
}

///|
fn files(f : Files, mode : String) -> Unit raise {
  let folder = f.folder
  match mode {
    "file-names" => {
      let names = []
      let user = page_file(5, "")
      for i in 0..<7 {
        let file = f.fetch(if i == 6 { "/d/type?" } else { "/d/name?\{i}" })
        f.same("the user's folder \{i}", page_file(5, ""), user)
        let name = file.name
        f.same(
          "name \{i}",
          (!name.contains("/") &&
          !name.contains("\\") &&
          !name.contains(":") &&
          !name.has_prefix(".") &&
          !name.has_suffix(".") &&
          !name.has_suffix(" ") &&
          name.length() is (1..<=200) &&
          !name.to_upper().has_prefix("CON.")).to_string(),
          "true",
        )
        // Only the folder of the test may make the path too long.
        let short = "\{i}" +
          (if name.length() > 60 {
            name[name.length() - 60:].to_owned()
          } else {
            name
          })
        let path = "\{folder}\\\{short}"
        assert_true(file.save(path))
        f.ends("save \{i}", file, Done)
        names.push(short)
        names.sort()
        let real = f.list().split("\n").map(x => x.to_owned()).to_array()
        real.sort()
        f.same("list \{i}", real.join("\n"), names.join("\n"))
        f.same("bytes \{i}", page_file(1, path), "new")
        let mark = page_file(2, path)
        println("MARK \{mark}")
        f.same("mark \{i}", mark.contains("ZoneId=3").to_string(), "true")
      }
    }
    "file-pieces" => {
      let file = f.fetch("/d/pieces?one")
      f.same("total", @debug.to_string(file.total), "Some(300000)")
      let path = folder + "\\a b.bin"
      assert_true(file.save(path))
      f.half(file)
      f.same("not there yet", page_file(1, path), "!none")
      step("one")
      (f.wait)("second", () => file.state.peek() is Running(n) && n >= 200000L)
      step("one")
      f.ends("whole", file, Done)
      f.same("list", f.list(), "a b.bin")
      f.same("size", page_file(1, path).length().to_string(), "300000")
      f.same("again", file.save(folder + "\\again").to_string(), "false")
    }
    "file-broken" => {
      page_file(3, folder + "\\old") |> ignore
      for name in ["broken", "broken-tag"] {
        let file = f.fetch("/d/\{name}?\{name}")
        assert_true(file.save(folder + "\\a"))
        f.half(file)
        step(name)
        f.ends(name, file, Failed(LoadFailed))
        (f.pump)(500)
        f.same(name + " list", f.list(), "old")
        f.same(
          name + " offers",
          f.got.length().to_string(),
          "\{if name == "broken" { 1 } else { 2 }}",
        )
      }
    }
    "file-cancel" => {
      page_file(3, folder + "\\old") |> ignore
      let file = f.fetch("/d/pieces?asking")
      file.cancel()
      f.same("asking", text(file), "Failed(Cancelled)")
      (f.pump)(500)
      f.same("asking list", f.list(), "old")
      println("DOWNLOADS after \{page_file(5, "")}")
      for wait in [false, true] {
        let file = f.fetch("/d/pieces?running")
        assert_true(file.save(folder + "\\old", overwrite=true))
        if wait {
          f.half(file)
        }
        file.cancel()
        println("CANCELLED \{f.list()}")
        (f.pump)(700)
        f.same("running \{wait}", text(file), "Failed(Cancelled)")
        f.same("running list \{wait}", f.list(), "old")
        f.same("running old \{wait}", page_file(1, folder + "\\old"), "old")
      }
      println("DOWNLOADS after \{page_file(5, "")}")
    }
    "file-closed" | "file-exit" => {
      let asking = f.fetch("/d/pieces?closed1")
      let running = f.fetch("/d/pieces?closed2")
      let started = f.fetch("/d/pieces?closed3")
      assert_true(running.save(folder + "\\a"))
      f.half(running)
      assert_true(started.save(folder + "\\b"))
      if mode == "file-exit" {
        return
      }
      link("/d/name?0")
      (f.close)()
      for file in [asking, running, started] {
        f.same("closed", text(file), "Failed(Cancelled)")
        f.same("closed save", file.save(folder + "\\c").to_string(), "false")
        file.cancel()
      }
      println("CLOSED \{f.list()}")
      (f.pump)(2500)
      f.same("closed list", f.list(), "")
      f.same("closed count", f.got.length().to_string(), "3")
    }
    "file-places" => {
      page_file(3, folder + "\\old") |> ignore
      page_file(4, folder + "\\folder") |> ignore
      // Files of somebody else, one beside a download that ends well and one beside one that fails.
      for name in ["old.nbpart", "late.nbpart"] {
        page_file(3, "\{folder}\\\{name}") |> ignore
      }
      let file = f.fetch("/d/name?0")
      for
        bad in [
          "x",
          "",
          "..\\x",
          folder[2:].to_owned(),
          folder[:2].to_owned() + "x",
          folder,
          folder + "\\",
          folder + "\\folder",
          folder + "\\none\\x",
          folder + "\\old",
          folder + "\\old:stream",
          folder + "\\x:y",
          "\\\\?\\" + folder + "\\x",
          "\\\\.\\NUL",
        ] {
        f.same("place \{bad}", file.save(bad).to_string(), "false")
      }
      f.same(
        "over a folder",
        file.save(folder + "\\folder", overwrite=true).to_string(),
        "false",
      )
      f.same("still asking", text(file), "Asking")
      assert_true(file.save(folder + "\\old", overwrite=true))
      f.ends("over a file", file, Done)
      f.same("new", page_file(1, folder + "\\old"), "new")
      // A file that appears while the bytes arrive is not replaced.
      let file = f.fetch("/d/pieces?late")
      assert_true(file.save(folder + "\\late"))
      f.half(file)
      page_file(3, folder + "\\late") |> ignore
      step("late")
      step("late")
      f.ends("late", file, Failed(LoadFailed))
      f.same("late text", page_file(1, folder + "\\late"), "old")
      f.same("list", f.list(), "folder\nlate\nlate.nbpart\nold\nold.nbpart")
      for name in ["old.nbpart", "late.nbpart"] {
        f.same(name, page_file(1, "\{folder}\\\{name}"), "old")
      }
    }
    // The second download without a click makes WebView2 ask for a permission.
    "file-again" =>
      for i in 1..<3 {
        link("/d/plain?again\{i}")
        (f.wait)("again \{i}", () => f.got.length() == i)
        f.got[i - 1].cancel()
      }
    "file-four" => {
      let files = Array::makei(4, i => f.fetch("/d/name?0&\{i}"))
      (f.go)(f.base + "/one")
      assert_true(f.page.load(f.base + "/d/name?0&5"))
      (f.wait)("fifth", () => f.page.state().error == Some(Download))
      let count = f.asked.length()
      link("/d/name?0&6")
      (f.pump)(600)
      f.same("not asked", (f.asked.length() - count).to_string(), "0")
      f.same("not offered", f.got.length().to_string(), "4")
      files[0].cancel()
      assert_true(files[1].save(folder + "\\a"))
      f.ends("second", files[1], Done)
      f.fetch("/d/name?0&7").cancel()
    }
    _ => {
      let next = fn(label : String, want : String) raise {
        (f.wait)(label, () => f.got.length() == 1)
        let file = f.got[0]
        f.got.clear()
        (f.truth)(label)
        f.same(label, @debug.to_string(f.asked), want)
        f.asked.clear()
        file
      }
      link("/d/plain?1", name="my file.txt")
      let file = next("link", "[(\"\{f.base}/d/plain?1\", Link)]")
      f.same("name", file.name, "my file.txt")
      assert_true(file.save("\{folder}\\\{file.name}"))
      f.ends("saved", file, Done)
      f.same("text", page_file(1, folder + "\\my file.txt"), "new")
      // WebView2 follows the redirect by itself. Only the last address is a question.
      link("/d/hop?1")
      let file = next("hop", "[(\"\{f.base}/d/name?0&1\", Link)]")
      f.same("hop address", file.url, f.base + "/d/name?0&1")
      file.cancel()
      link("/d/plain?2")
      link("/d/plain?3")
      (f.pump)(1500)
      println("BOTH \{f.got.length()}")
      f.got.each(d => d.cancel())
      f.got.clear()
      for (path, error) in [("/d/NO-link", "Denied"), ("/d/hop-no?1", "Denied")] {
        (f.go)(f.base + "/one")
        link(path)
        (f.wait)(path, () => f.page.state().error is Some(_))
        (f.pump)(200)
        (f.truth)(path)
        f.same(path, @debug.to_string(f.page.state().error), "Some(\{error})")
        f.same(path + " offers", f.got.length().to_string(), "0")
      }
      (f.go)(f.base + "/one")
      link("/d/missing?1")
      (f.pump)(1500)
      println(
        "MISSING \{f.got.length()} \{@debug.to_string(f.page.state().error)} \{@debug.to_string(f.asked.last())}",
      )
      f.got.each(d => println("MISSING \{d.name} \{text(d)}"))
      f.got.each(d => d.cancel())
      f.got.clear()
      // The page's own load of a refused address never leaves, whatever the server would answer.
      (f.go)(f.base + "/one")
      eval_page("location='/d/NO-page'")
      (f.wait)("denied page", () => f.page.state().error == Some(Denied))
      (f.go)(f.base + "/d/frame?1")
      (f.wait)("frame", () => f.got.length() == 1)
      f.same(
        "frame",
        @debug.to_string(f.asked.last()),
        "Some((\"\{f.base}/d/name?0&1\", Link))",
      )
      f.got[0].cancel()
      f.same("list", f.list(), "my file.txt")
    }
  }
  println("DOWNLOADS end \{page_file(5, "")}")
  assert_eq(f.wrong, [])
}
