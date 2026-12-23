///|
/// Pictures from files: a cache from keys to decoded surfaces, and the nodes
/// that show them.

///|
/// Where a picture comes from. The key names it in the cache, so one key always
/// means the same picture: it is loaded and decoded once, however many nodes
/// show it.
pub(all) enum ImageSource {
  /// A picture given with `ImageCache::put`, or already shown under this key.
  Key(String)
  /// The bytes of a PNG, JPEG, WebP or GIF file.
  Data(String, Bytes)
  /// Asked for the bytes when the cache has none. The callback takes the answer
  /// on the UI thread, at once or later; an `Err` carries the message of
  /// `ImageError::NotLoaded`.
  Load(String, ((Result[Bytes, String]) -> Unit) -> Unit)
}

///|
/// `Data` under a key made of the bytes themselves.
pub fn ImageSource::bytes(bytes : Bytes) -> ImageSource {
  let mut hash = 0xcbf29ce484222325UL
  for b in bytes {
    hash = (hash ^ b.to_uint64()) * 0x100000001b3UL
  }
  Data("bytes:\{bytes.length()}:\{hash}", bytes)
}

///|
pub fn ImageSource::key(self : ImageSource) -> String {
  match self {
    Key(key) | Data(key, _) | Load(key, _) => key
  }
}

///|
/// A picture that is there: its own size, upright, and how many frames it has.
#derive(Eq, Debug)
pub(all) struct ImageInfo {
  width_px : Int32
  height_px : Int32
  frames : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum ImageStatus {
  Loading
  Shown(ImageInfo)
  Failed(@engine.ImageError)
}

///|
priv enum ImageStage {
  /// Without bytes, and nobody asked for them yet.
  Empty
  /// The loader has been asked.
  Asked
  /// Has bytes, waits for a decode.
  Queued
  Decoding
  Ready
  Broken(@engine.ImageError)
}

///|
/// Where the next frame of an animation is.
priv struct Playback {
  mut frame : Int32
  /// When the frame shown has had its time, `None` before it was seen.
  mut due_ns : UInt64?
  /// The ticket is on the frame after `frame`.
  mut asked : Bool
  mut plays : Int32
  mut over : Bool
}

///|
priv struct ImageEntry {
  id : String
  key : String
  max_side : Int32
  mut load : (((Result[Bytes, String]) -> Unit) -> Unit)?
  mut asks : Int32
  mut bytes : Bytes?
  mut header : @engine.ImageHeader?
  mut stage : ImageStage
  mut info : ImageInfo?
  mut ticket : Int32
  mut surface : @engine.SurfaceRef?
  mut surface_cost : Int64
  /// The device generation that had no room for the surface.
  mut refused_gen : UInt32?
  mut play : Playback
  mut watchers : Int32
  mut used_at : UInt64
  /// Moves with what `status` answers.
  mut version : Int32
}

///|
/// Decoded pictures by key. Over its budget it gives back the ones no node
/// shows, least recently shown first; a picture on a node always stays.
///
/// Every window has one of its own (`SceneDriver::image_cache`). Windows of one
/// run may share one made with `ImageCache::new`: a picture both show is
/// decoded once and drawn from one surface.
struct ImageCache {
  budget : Int64
  max_pixels : Int64
  files : Map[String, Bytes]
  entries : Map[String, ImageEntry]
  /// The windows that use the cache now. Any of them can create, write and
  /// release its surfaces.
  windows : Array[(SceneDriver, SurfaceHost)]
  mut clock : UInt64
}

///|
/// How many files decode at a time.
let image_decode_lanes : Int32 = 4

///|
/// Pictures are decoded at most this wide and high unless a node asks for more.
pub let image_default_side : Int32 = 2048

///|
/// `budget_bytes` counts surfaces as the window's `PixelPort::surface_bytes`
/// does, plus the files they were decoded from. A file of more than
/// `max_pixels` is refused before it is decoded.
pub fn ImageCache::new(
  budget_bytes~ : Int64 = 134_217_728L,
  max_pixels~ : Int64 = @engine.image_max_pixels,
) -> ImageCache {
  {
    budget: budget_bytes,
    max_pixels,
    files: Map([]),
    entries: Map([]),
    windows: [],
    clock: 0UL,
  }
}

///|
/// Gives the file behind `key`, for `ImageSource::Key`; it stays until `remove`.
/// Nothing is decoded before a node shows it. Nodes showing the key already
/// change to the new picture.
pub fn ImageCache::put(self : ImageCache, key : String, bytes : Bytes) -> Unit {
  self.files[key] = bytes
  for entry in self.under(key) {
    self.close_ticket(entry)
    self.give(entry, bytes)
  }
  self.wake()
}

///|
/// Forgets the file and the pictures of `key`. A picture a node shows stays
/// until the node lets go of it.
pub fn ImageCache::remove(self : ImageCache, key : String) -> Unit {
  self.files.remove(key)
  for entry in self.under(key) {
    if entry.watchers == 0 {
      self.drop_entry(entry)
    }
  }
}

///|
/// Gets the picture again: from its loader if it has one, else from its bytes.
/// This is the way back from a failed load.
pub fn ImageCache::reload(self : ImageCache, key : String) -> Unit {
  for entry in self.under(key) {
    if entry.watchers == 0 {
      self.drop_entry(entry)
      continue
    }
    self.reset(entry)
    if entry.load is Some(_) {
      entry.bytes = None
      entry.stage = Empty
    }
    entry.version = entry.version + 1
  }
  self.wake()
}

///|
/// What the decoded pictures take now, shown ones included.
pub fn ImageCache::used_bytes(self : ImageCache) -> Int64 {
  let mut sum = 0L
  for _, entry in self.entries {
    sum = sum + entry.cost()
  }
  sum
}

///|
/// Pictures held, decoded or not.
pub fn ImageCache::length(self : ImageCache) -> Int32 {
  self.entries.length()
}

///|
fn ImageCache::under(self : ImageCache, key : String) -> Array[ImageEntry] {
  let found : Array[ImageEntry] = []
  for _, entry in self.entries {
    if entry.key == key {
      found.push(entry)
    }
  }
  found
}

///|
fn ImageCache::host(self : ImageCache) -> SurfaceHost? {
  self.windows.get(0).map(w => w.1)
}

///|
/// Something arrived outside a frame: the windows may be asleep.
fn ImageCache::wake(self : ImageCache) -> Unit {
  for w in self.windows {
    if w.1.images is Some(images) {
      images.wake_after(0)
    }
  }
}

///|
fn ImageEntry::cost(self : ImageEntry) -> Int64 {
  self.surface_cost +
  (match self.bytes {
    Some(b) => b.length().to_int64()
    None => 0L
  })
}

///|
fn ImageEntry::status(self : ImageEntry) -> ImageStatus {
  match (self.stage, self.info) {
    (Broken(error), _) => Failed(error)
    (_, Some(info)) => Shown(info)
    (Empty, _) if self.load is None =>
      Failed(NotLoaded("no image under \{self.key}"))
    _ => Loading
  }
}

///|
fn ImageEntry::animated(self : ImageEntry) -> Bool {
  self.header is Some(h) && h.delays_ms.length() > 1
}

///|
fn Playback::start() -> Playback {
  { frame: 0, due_ns: None, asked: false, plays: 0, over: false, }
}

///|
fn ImageCache::entry(
  self : ImageCache,
  source : ImageSource,
  max_side : Int32,
) -> ImageEntry {
  let key = source.key()
  let id = "\{max_side}|\{key}"
  let entry = match self.entries.get(id) {
    Some(entry) => entry
    None => {
      let entry : ImageEntry = {
        id,
        key,
        max_side,
        load: None,
        asks: 0,
        bytes: None,
        header: None,
        stage: Empty,
        info: None,
        ticket: 0,
        surface: None,
        surface_cost: 0L,
        refused_gen: None,
        play: Playback::start(),
        watchers: 0,
        used_at: 0UL,
        version: 0,
      }
      self.entries[id] = entry
      entry
    }
  }
  if source is Load(_, load) && entry.load is None {
    entry.load = Some(load)
  }
  if entry.stage is Empty {
    let known = match source {
      Data(_, bytes) => Some(bytes)
      _ =>
        match self.files.get(key) {
          Some(bytes) => Some(bytes)
          None =>
            self
            .under(key)
            .iter()
            .find_first(e => e.bytes is Some(_))
            .bind(e => e.bytes)
        }
    }
    if known is Some(bytes) {
      self.give(entry, bytes)
    }
  }
  entry
}

///|
/// The entry has its file: a file that is no picture, or too big a one, ends here.
fn ImageCache::give(
  self : ImageCache,
  entry : ImageEntry,
  bytes : Bytes,
) -> Unit {
  entry.bytes = Some(bytes)
  entry.info = None
  entry.play = Playback::start()
  entry.version = entry.version + 1
  let header = @engine.read_image_header(bytes, max_pixels=self.max_pixels) catch {
    error => {
      entry.header = None
      entry.stage = Broken(error)
      return
    }
  }
  entry.header = Some(header)
  entry.stage = Queued
}

///|
fn ImageCache::loaded(
  self : ImageCache,
  entry : ImageEntry,
  ask : Int32,
  answer : Result[Bytes, String],
) -> Unit {
  guard entry.stage is Asked && entry.asks == ask else { return }
  match answer {
    Ok(bytes) => self.give(entry, bytes)
    Err(message) => {
      entry.stage = Broken(NotLoaded(message))
      entry.version = entry.version + 1
    }
  }
  if entry.watchers == 0 {
    self.unused(entry)
  }
  self.wake()
}

///|
/// Whether `step` would move this entry on.
fn ImageCache::has_work(
  self : ImageCache,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Bool {
  guard entry.watchers > 0 else { return false }
  match entry.stage {
    Empty => entry.load is Some(_)
    Asked => false
    Queued => self.decoding() < image_decode_lanes
    Decoding =>
      host.images is Some(images) && !(images.poll(entry.ticket) is Pending)
    Ready =>
      !(entry.surface is Some(s) &&
      @engine.SurfacePort::is_alive(host.pixels, s))
    Broken(OutOfMemory) =>
      entry.refused_gen is Some(gen) && gen != host.pixels.device_gen()
    Broken(_) => false
  }
}

///|
fn ImageCache::decoding(self : ImageCache) -> Int32 {
  let mut n = 0
  for _, entry in self.entries {
    if entry.stage is Decoding {
      n = n + 1
    }
  }
  n
}

///|
/// Asks loaders, starts decodes and takes finished ones.
fn ImageCache::step(self : ImageCache) -> Unit {
  guard self.host() is Some(host) else { return }
  // A copy: a loader is app code.
  let entries = self.entries.values().collect()
  for entry in entries {
    guard self.has_work(entry, host) else { continue }
    match entry.stage {
      Empty =>
        if entry.load is Some(load) {
          entry.asks = entry.asks + 1
          entry.stage = Asked
          let ask = entry.asks
          load(answer => self.loaded(entry, ask, answer))
        }
      Decoding => self.finish(entry, host)
      Ready | Broken(_) => {
        // The device took the surface with it; the file is still here.
        entry.stage = Queued
        entry.surface = None
        entry.surface_cost = 0L
        entry.play = Playback::start()
      }
      _ => ()
    }
    if entry.stage is Queued && self.has_work(entry, host) {
      self.start(entry, host)
    }
  }
}

///|
fn ImageCache::fail(
  self : ImageCache,
  entry : ImageEntry,
  error : @engine.ImageError,
) -> Unit {
  self.close_ticket(entry)
  entry.stage = Broken(error)
  entry.version = entry.version + 1
}

///|
/// Opens the entry's file with the decoder and asks for `frame`.
fn ImageEntry::decode(
  self : ImageEntry,
  host : SurfaceHost,
  frame : Int32,
) -> @engine.ImageError? {
  guard host.images is Some(images) &&
    self.bytes is Some(bytes) &&
    self.header is Some(header) else {
    return Some(Unavailable)
  }
  if self.ticket == 0 {
    self.ticket = images.open(bytes, header.format)
    if self.ticket == 0 {
      return Some(OutOfMemory)
    }
  }
  images.decode(
    self.ticket,
    frame~,
    max_side=self.max_side.min(host.pixels.max_size()),
  )
  None
}

///|
fn ImageCache::start(
  self : ImageCache,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Unit {
  match entry.decode(host, 0) {
    Some(error) => self.fail(entry, error)
    None => entry.stage = Decoding
  }
}

///|
fn ImageCache::finish(
  self : ImageCache,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Unit {
  guard host.images is Some(images) && entry.header is Some(header) else {
    return
  }
  let (w, h) = match images.poll(entry.ticket) {
    Pending => return
    Failed(error) => {
      self.fail(entry, error)
      return
    }
    Ready(w, h) => (w, h)
  }
  self.drop_surface(entry)
  let surface = match host.pixels.create(w, h) {
    Some(s) if write_image(host, entry.ticket, s, w, h) => s
    made => {
      if made is Some(s) {
        @engine.SurfacePort::release(host.pixels, s)
      }
      entry.refused_gen = Some(host.pixels.device_gen())
      self.fail(entry, OutOfMemory)
      return
    }
  }
  if !entry.animated() {
    self.close_ticket(entry)
  }
  entry.surface = Some(surface)
  entry.surface_cost = host.pixels.surface_bytes(w, h)
  entry.refused_gen = None
  entry.play = Playback::start()
  entry.stage = Ready
  // The header has the size as stored; the decoder turned the picture upright.
  let turned = (w > h && header.width_px < header.height_px) ||
    (w < h && header.width_px > header.height_px)
  entry.info = Some(
    if turned {
      {
        width_px: header.height_px,
        height_px: header.width_px,
        frames: header.delays_ms.length(),
      }
    } else {
      {
        width_px: header.width_px,
        height_px: header.height_px,
        frames: header.delays_ms.length(),
      }
    },
  )
  entry.version = entry.version + 1
  self.trim()
}

///|
fn write_image(
  host : SurfaceHost,
  ticket : Int32,
  surface : @engine.SurfaceRef,
  w : Int32,
  h : Int32,
) -> Bool {
  guard host.images is Some(images) else { return false }
  images.place(ticket, surface) ||
  (
    images.pixels(ticket) is Some(p) &&
    p.width_px == w &&
    p.height_px == h &&
    p.is_valid() &&
    host.pixels.upload(
      surface,
      { x: 0, y: 0, w, h, },
      p.pixels,
      offset=0,
      stride=p.stride,
    )
  )
}

///|
/// Whether the animation has something to do at `now_ns`: a frame to ask for,
/// or one to show.
fn ImageEntry::play_due(
  self : ImageEntry,
  host : SurfaceHost,
  now_ns : UInt64,
) -> Bool {
  guard self.stage is Ready && self.animated() && !self.play.over else {
    return false
  }
  let play = self.play
  guard play.asked && play.due_ns is Some(due) else { return true }
  now_ns >= due &&
  host.images is Some(images) &&
  !(images.poll(self.ticket) is Pending)
}

///|
/// Shows the frame that is due and has the one after it decoded ahead.
fn ImageCache::play(
  self : ImageCache,
  entry : ImageEntry,
  host : SurfaceHost,
  now_ns : UInt64,
) -> Unit {
  guard entry.play_due(host, now_ns) &&
    entry.header is Some(header) &&
    entry.surface is Some(surface) &&
    host.images is Some(images) else {
    return
  }
  let play = entry.play
  let count = header.delays_ms.length()
  let hold = fn(frame : Int32) {
    header.delays_ms[frame].to_uint64() * 1_000_000UL
  }
  let next = (play.frame + 1) % count
  match play.due_ns {
    None => play.due_ns = Some(now_ns + hold(play.frame))
    Some(due) if play.asked && now_ns >= due =>
      match images.poll(entry.ticket) {
        Pending => return
        Ready(w, h) if @engine.SurfacePort::size_px(host.pixels, surface) ==
          Some((w, h)) => {
          // Refused while the last frames are on their way to the screen: the
          // next one tries again.
          guard write_image(host, entry.ticket, surface, w, h) else { return }
          play.frame = next
          play.asked = false
          if next == 0 {
            play.plays = play.plays + 1
          }
          // In step with the clock, unless the picture was out of sight.
          let on_time = due + hold(next)
          play.due_ns = Some(
            if on_time > now_ns {
              on_time
            } else {
              now_ns + hold(next)
            },
          )
          if header.plays > 0 &&
            next == count - 1 &&
            play.plays + 1 >= header.plays {
            self.stop(entry)
            return
          }
        }
        // A frame that does not decode ends the animation where it is.
        _ => {
          self.stop(entry)
          return
        }
      }
    _ => ()
  }
  if !play.asked {
    match entry.decode(host, (play.frame + 1) % count) {
      Some(_) => self.stop(entry)
      None => play.asked = true
    }
  }
}

///|
fn ImageCache::stop(self : ImageCache, entry : ImageEntry) -> Unit {
  entry.play.over = true
  self.close_ticket(entry)
}

///|
fn ImageCache::watch(self : ImageCache, entry : ImageEntry) -> Unit {
  entry.watchers = entry.watchers + 1
  self.touch(entry)
}

///|
fn ImageCache::touch(self : ImageCache, entry : ImageEntry) -> Unit {
  self.clock = self.clock + 1UL
  entry.used_at = self.clock
}

///|
fn ImageCache::unwatch(self : ImageCache, entry : ImageEntry) -> Unit {
  entry.watchers = entry.watchers - 1
  self.touch(entry)
  if entry.watchers == 0 {
    self.unused(entry)
  }
}

///|
/// No node shows the entry: what it was doing stops, and it may be evicted.
fn ImageCache::unused(self : ImageCache, entry : ImageEntry) -> Unit {
  self.close_ticket(entry)
  match entry.stage {
    Decoding => entry.stage = Queued
    Ready => entry.play.asked = false
    // A new node tries a failed picture again.
    Broken(_) | Empty => self.drop_entry(entry)
    Asked | Queued => ()
  }
  self.trim()
}

///|
fn ImageCache::trim(self : ImageCache) -> Unit {
  let mut used = self.used_bytes()
  while used > self.budget {
    let mut oldest : ImageEntry? = None
    for _, entry in self.entries {
      if entry.watchers == 0 &&
        entry.cost() > 0L &&
        !(oldest is Some(o) && o.used_at <= entry.used_at) {
        oldest = Some(entry)
      }
    }
    guard oldest is Some(entry) else { return }
    used = used - entry.cost()
    self.drop_entry(entry)
  }
}

///|
fn ImageCache::drop_entry(self : ImageCache, entry : ImageEntry) -> Unit {
  self.close_ticket(entry)
  self.drop_surface(entry)
  self.entries.remove(entry.id)
}

///|
fn ImageCache::drop_surface(self : ImageCache, entry : ImageEntry) -> Unit {
  if entry.surface is Some(s) && self.host() is Some(host) {
    @engine.SurfacePort::release(host.pixels, s)
  }
  entry.surface = None
  entry.surface_cost = 0L
}

///|
fn ImageCache::close_ticket(self : ImageCache, entry : ImageEntry) -> Unit {
  if entry.ticket != 0 &&
    self.host() is Some(host) &&
    host.images is Some(images) {
    images.close(entry.ticket)
  }
  entry.ticket = 0
}

///|
/// Back to its file, as if never decoded.
fn ImageCache::reset(self : ImageCache, entry : ImageEntry) -> Unit {
  self.close_ticket(entry)
  self.drop_surface(entry)
  entry.info = None
  entry.refused_gen = None
  entry.play = Playback::start()
  if entry.bytes is Some(_) && entry.header is Some(_) {
    entry.stage = Queued
  }
}

///|
/// A window opens or closes. The last one takes every surface with it: they
/// belong to the native context the windows shared.
fn ImageCache::set_window(
  self : ImageCache,
  driver : SceneDriver,
  host : SurfaceHost?,
) -> Unit {
  let at = self.windows.search_by(w => physical_equal(w.0, driver))
  if at is Some(_) && host is None && self.windows.length() == 1 {
    for _, entry in self.entries {
      match entry.stage {
        Decoding | Ready | Broken(OutOfMemory) => {
          self.reset(entry)
          entry.version = entry.version + 1
        }
        _ => ()
      }
    }
  }
  match (at, host) {
    (Some(i), Some(host)) => self.windows[i] = (driver, host)
    (Some(i), None) => self.windows.remove(i) |> ignore
    (None, Some(host)) => self.windows.push((driver, host))
    (None, None) => ()
  }
}

///|
/// One node showing a picture of the cache.
priv struct ImageView {
  driver : SceneDriver
  cache : ImageCache
  node : NodeHandle
  status : Signal[ImageStatus]
  mut entry : ImageEntry?
  mut seen : Int32
  /// The last frame showed some of the node.
  mut visible : Bool
}

///|
/// What one driver has of one cache.
priv struct ImageDesk {
  cache : ImageCache
  views : Array[ImageView]
}

///|
/// The window's own cache, made on first use: `bind_image` without a `cache`
/// uses it.
pub fn SceneDriver::image_cache(self : SceneDriver) -> ImageCache {
  let board = self.picture_board()
  match board.cache {
    Some(cache) => cache
    None => {
      let cache = ImageCache::new()
      board.cache = Some(cache)
      cache
    }
  }
}

///|
fn SceneDriver::image_desk(self : SceneDriver, cache : ImageCache) -> ImageDesk {
  let board = self.picture_board()
  for desk in board.desks {
    if physical_equal(desk.cache, cache) {
      return desk
    }
  }
  let desk : ImageDesk = { cache, views: [], }
  board.desks.push(desk)
  board.works.push({
    ready: () => {
      desk.views.iter().any(v => v.stale()) ||
      (
        cache.host() is Some(host) &&
        cache.entries.values().any(e => cache.has_work(e, host))
      )
    },
    settle: () => {
      cache.step()
      let mut wrote = false
      for v in desk.views.copy() {
        if v.sync() {
          wrote = true
        }
      }
      wrote
    },
    pending: () => {
      desk.views
      .iter()
      .any(v => {
        v.stale() ||
        (v.entry is Some(e) && e.stage is (Asked | Queued | Decoding)) ||
        (v.entry is Some(e) && e.stage is Empty && e.load is Some(_))
      })
    },
    window: host => cache.set_window(self, host),
  })
  cache.set_window(self, board.host)
  desk
}

///|
/// Shows the picture `source` names on `node`, stretched over it, and answers
/// how far it has come: a tracked read. `source` is a tracked read as well; the
/// node changes to another picture when its key changes.
///
/// The file is decoded off the UI thread, at most `max_side` pixels wide and
/// high; a smaller one takes less of the cache's budget, so a page of
/// thumbnails should ask for one. An animated GIF plays while the window shows
/// some of the node, and not with reduced motion. The picture stays in `cache`,
/// or the window's own, when the node goes.
///
/// The node's border and shadow are not drawn, and its `bg` shows until the
/// picture is there. One picture per node.
pub fn SceneDriver::bind_image(
  self : SceneDriver,
  node : NodeHandle,
  source : () -> ImageSource,
  cache? : ImageCache,
  max_side~ : Int32 = image_default_side,
) -> () -> ImageStatus {
  let scope = node.scope()
  let cache = match cache {
    Some(cache) => cache
    None => self.image_cache()
  }
  let view : ImageView = {
    driver: self,
    cache,
    node,
    status: scope.signal(Loading),
    entry: None,
    seen: 0,
    visible: false,
  }
  let status = () => view.status.get()
  guard !scope.is_disposed() && node.is_alive() else { return status }
  let desk = self.image_desk(cache)
  desk.views.push(view)
  scope.effect(() => {
    let source = source()
    self.graph.untrack(() => view.show(source, max_side.max(1)))
  })
  scope.on_cleanup(() => {
    if desk.views.search_by(v => physical_equal(v, view)) is Some(i) {
      desk.views.remove(i) |> ignore
    }
    // A packet in flight may still name the surface.
    self.graph.run_or_defer(() => view.leave())
  })
  self.add_picture(scope, {
    id: node.id(),
    wants: (host, size) => view.wants(host, size),
    paint: (host, size, _) => view.paint(host, size),
    drop: _ => (),
    due_ns: () => view.due_ns(),
  })
  status
}

///|
fn ImageView::show(
  self : ImageView,
  source : ImageSource,
  max_side : Int32,
) -> Unit {
  let entry = self.cache.entry(source, max_side)
  if self.entry is Some(old) && physical_equal(old, entry) {
    self.sync() |> ignore
    return
  }
  self.cache.watch(entry)
  self.leave()
  self.entry = Some(entry)
  self.seen = entry.version - 1
  self.sync() |> ignore
}

///|
fn ImageView::leave(self : ImageView) -> Unit {
  if self.entry is Some(old) {
    self.entry = None
    self.cache.unwatch(old)
  }
}

///|
fn ImageView::stale(self : ImageView) -> Bool {
  self.entry is Some(e) && e.version != self.seen
}

///|
/// Tells the node's readers what became of its picture. Each window does so for
/// its own nodes, inside its own frame.
fn ImageView::sync(self : ImageView) -> Bool {
  guard self.entry is Some(e) && e.version != self.seen else { return false }
  self.seen = e.version
  self.status.set_if_changed(e.status())
}

///|
fn ImageView::surface(self : ImageView) -> @engine.SurfaceRef? {
  match self.entry {
    Some({ stage: Ready, surface, .. }) => surface
    _ => None
  }
}

///|
fn ImageView::still(self : ImageView, host : SurfaceHost) -> Bool {
  (self.driver.workbench is Some(ext) && ext.reduced_motion()) ||
  (host.reduced_motion)()
}

///|
fn ImageView::wants(
  self : ImageView,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Bool {
  guard size is Some(_) && self.entry is Some(entry) else { return false }
  self.driver.scene.node_surface(self.node.id()).map(s => s.surface) !=
  self.surface() ||
  (
    entry.animated() &&
    entry.play_due(host, self.driver.frame_ns) &&
    !self.still(host)
  )
}

///|
fn ImageView::paint(
  self : ImageView,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Unit {
  self.visible = size is Some(_)
  guard self.entry is Some(entry) else { return }
  if self.visible && entry.animated() && !self.still(host) {
    let now = self.driver.frame_ns
    self.cache.play(entry, host, now)
    if self.due_ns() is Some(due) && host.images is Some(images) {
      let left = if due > now { due - now } else { 0UL }
      images.wake_after(((left + 999_999UL) / 1_000_000UL).to_int())
    }
  }
  self.driver.show_surface(self.node.id(), host, self.surface())
}

///|
/// When the next frame is due, `None` while there is none or it still decodes:
/// the decoder wakes the window for that.
fn ImageView::due_ns(self : ImageView) -> UInt64? {
  guard self.visible &&
    self.driver.surface_host() is Some(host) &&
    self.entry is Some(entry) &&
    entry.stage is Ready &&
    entry.animated() &&
    !entry.play.over &&
    !self.still(host) &&
    !(host.images is Some(images) &&
    entry.ticket != 0 &&
    images.poll(entry.ticket) is Pending) else {
    return None
  }
  entry.play.due_ns
}
