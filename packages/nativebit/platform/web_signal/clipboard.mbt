///|
fn host_command_copy(
  id_lo : Int32,
  id_hi : Int32,
  text : String,
  generation : Int32,
) -> Int32 = "host" "command_copy"

///|
fn copy_png(
  id : Int32,
  instance : Int32,
  generation : Int32,
  data : String,
  size : Int32,
  text : String,
) -> Int32 = "host" "copy_png"

///|
pub fn[A] SignalWebEntry::enable_data_copy(self : SignalWebEntry[A]) -> Unit {
  guard self.web is Some(web) else { return }
  web
  .driver()
  .set_data_writer(
    Some((png, _, text, done) => {
      guard !png.is_empty() && web.host.state() is Mounted else {
        return done(Unsupported)
      }
      web.next_copy += 1
      let id = web.next_copy
      let g = web.host.generation()
      web.copies[id] = r => {
        done(
          match r {
            Done => Done
            Denied => Denied
            Unavailable => Unsupported
          },
        )
      }
      let code = copy_png(
        id,
        web.copy_session,
        g,
        @web.pack_bytes_view_u16(png[:]),
        png.length(),
        text,
      )
      if code != -1 {
        web.finish_copy(id, code, g)
      }
    }),
  )
}

///|
pub fn[A] SignalWebEntry::push_files(
  self : SignalWebEntry[A],
  data : String,
) -> Unit {
  guard self.web is Some(web) && self.takes_png() else { return }
  let rows : Array[(String, String, Double, String)] = @json.from_json(
    @json.parse(data),
  ) catch {
    _ => return
  }
  guard !rows.is_empty() && rows.length() <= 4096 else { return }
  let files : Array[@signal.PasteFile] = rows.map(row => {
    let (name, mime, size, key) = row
    { name, mime, size: size.to_int64(), key, }
  })
  web.driver().push_clip_data(web.published_session(), WebFiles(files))
  self.input_boundary()
}

///|
/// Requests a clipboard write using the browser's current user activation.
/// Completion reports whether the platform accepted the write.
pub fn SignalWebDriver::copy_text(
  self : SignalWebDriver,
  text : String,
  done : (Bool) -> Unit,
) -> Unit {
  self.request_copy(text, result => done(result is Done))
}

///|
fn SignalWebDriver::request_copy(
  self : SignalWebDriver,
  text : String,
  done : (@signal.ClipboardResult) -> Unit,
) -> Unit {
  guard self.host.state() is Mounted else {
    done(Unavailable)
    return
  }
  self.next_copy = self.next_copy + 1
  let id = self.next_copy
  let generation = self.host.generation()
  self.copies[id] = done
  self.last_clipboard = text
  let code = host_command_copy(id, self.copy_session, text, generation)
  if code != -1 {
    self.finish_copy(id, code, generation)
  }
}

///|
/// Completes a pending clipboard command once. Old mounts cannot finish a
/// write on behalf of the current mount.
pub fn SignalWebDriver::finish_copy(
  self : SignalWebDriver,
  id : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  guard self.host.state() is Mounted && generation == self.host.generation() else {
    return
  }
  if self.copies.get(id) is Some(done) {
    self.copies.remove(id)
    done(
      match code {
        0 => Done
        1 => Denied
        _ => Unavailable
      },
    )
  }
}

///|
/// Completes a clipboard command from the page's `nb_wb_finish_copy(lo, hi, code, generation)`.
/// `hi` is the driver instance the write started in: every driver numbers its copies from one,
/// so a reply from an earlier session in the same Wasm instance must not complete a new one.
pub fn SignalWebDriver::finish_host_copy(
  self : SignalWebDriver,
  lo : Int32,
  hi : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  if hi == self.copy_session {
    self.finish_copy(lo, code, generation)
  }
}

///|
/// Installs the browser clipboard port for opt-in Signal commands. Process
/// activation commands from the input event to preserve user activation.
pub fn SignalWebDriver::enable_command_clipboard(
  self : SignalWebDriver,
) -> Unit {
  self
  .driver()
  .set_clipboard_writer(Some((text, done) => self.request_copy(text, done)))
}

///|
pub fn SignalWebDriver::dispatch_activation(
  self : SignalWebDriver,
  action : String,
) -> Int32 {
  let code = self.host.dispatch_activation(action)
  if code >= 0 {
    self.driver().flush_commands() |> ignore
  }
  code
}
