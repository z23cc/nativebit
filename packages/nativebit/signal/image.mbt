///|
/// Pictures from files: a cache from keys to decoded surfaces, and the nodes
/// that show them.
///
/// Three things are kept apart. An `ImageFile` is what a key stands for: the
/// bytes, and the request for them. An `ImageEntry` is that file decoded at one
/// size: the surface and the ticket it holds, each with the host that made it.
/// An `ImageUse` is one node's interest in an entry: whether its window shows
/// it. What to do next follows from these; nothing records it.

///|
/// Where a picture comes from. The key names it in the cache, so one key always
/// means the same picture: it is loaded and decoded once, however many nodes
/// show it.
pub(all) enum ImageSource {
  /// A picture given with `ImageCache::put`, or already shown under this key.
  Key(String)
  /// The bytes of a PNG, JPEG, WebP, GIF or SVG file.
  Data(String, Bytes)
  /// Asked for the bytes when the cache has none and a node needs them. The
  /// callback takes the answer on the UI thread, at once or later; an `Err`
  /// carries the message of `ImageError::NotLoaded`.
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
/// What is known of a picture: its own size, upright, and how many frames it
/// has.
#derive(Eq, Debug)
pub(all) struct ImageInfo {
  width_px : Int32
  height_px : Int32
  frames : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum ImageStatus {
  /// On its way, or out of sight and not started. The size is there as soon as
  /// the file's header tells it, so a layout can make room for the picture.
  Loading(ImageInfo?)
  /// The picture has been decoded. It stays `Shown` while it is out of sight,
  /// also when its surface went to the budget meanwhile.
  Shown(ImageInfo)
  Failed(@engine.ImageError)
}

///|
priv struct ImageFile {
  serial : Int32
  key : String
  /// Given with `ImageCache::put`: it stays without a node.
  mut pinned : Bool
  mut load : (((Result[Bytes, String]) -> Unit) -> Unit)?
  mut cancel : () -> Unit
  mut asking : Bool
  mut ahead_users : Ref[Int32]?
  /// Counts the requests. Only the answer to the last one counts, and none once
  /// the file is dropped.
  mut ask : Int32
  mut bytes : Bytes?
  mut header : @engine.ImageHeader?
  /// It could not be loaded, or is no picture.
  mut error : @engine.ImageError?
  /// An SVG that could not be drawn in one size is not tried in another.
  mut refused : @engine.ImageError?
  /// Keeps what was read of an SVG, for its next size.
  mut kept : HeldTicket?
  /// Whether its pictures have text in fonts that changed.
  mut outdated : () -> Bool
  /// Counts the bytes given for it. An entry belongs to the edition it was made for.
  mut edition : Int32
  entries : Array[ImageEntry]
}

///|
/// A surface and the host whose context it lives in.
priv struct HeldSurface {
  host : SurfaceHost
  surface : @engine.SurfaceRef
  size : (Int32, Int32)
  cost : Int64
}

///|
/// A decoder ticket and the port that opened it.
priv struct HeldTicket {
  images : &@engine.ImagePort
  id : Int32
  /// The frame it decodes or has decoded.
  mut frame : Int32
  /// That frame is on the surface: the ticket is free for the next one.
  mut taken : Bool
}

///|
/// Where an animation is.
priv struct Playback {
  mut frame : Int32
  /// When the frame shown has had its time, `None` before it was seen.
  mut due_ns : UInt64?
  mut plays : Int32
  mut over : Bool
}

///|
priv struct ImageEntry {
  edition : Int32
  max_side : Int32
  /// An SVG drawn for one size. The entry a node starts with only finds out the size of the file.
  drawn : Bool
  mut info : ImageInfo?
  /// It was decoded since the file last changed.
  mut shown : Bool
  /// The file could not be decoded.
  mut error : @engine.ImageError?
  /// The device generation that had no room for the surface.
  mut refused_gen : UInt32?
  mut surface : HeldSurface?
  mut ticket : HeldTicket?
  mut play : Playback
  uses : Array[ImageUse]
  /// When a node last showed it, on the cache's clock.
  mut used_at : UInt64
}

///|
/// One node's interest in an entry, as of its window's last layout.
priv struct ImageUse {
  /// Not laid out yet: it may be about to be seen.
  mut fresh : Bool
  mut visible : Bool
  /// The node takes its size from the picture.
  mut sizes : Bool
  /// The picture itself is visible, and motion is not reduced.
  mut moving : Bool
  /// To be decoded before it is seen. Once only: what the budget takes back waits to be seen.
  mut ahead : Bool
}

///|
/// Decoded pictures by key. Over its budget it gives back what no window shows,
/// longest out of sight first; a picture in sight always stays.
///
/// Every window has one of its own (`SceneDriver::image_cache`). Windows of one
/// run may share one made with `ImageCache::new`: a picture both show is
/// decoded once and drawn from one surface. A window uses such a cache while a
/// node of it shows a picture of it; when the last window leaves, every surface
/// goes, so a cache made for one page is freed with the page.
struct ImageCache {
  budget : Int64
  max_pixels : Int64
  /// Every file, also one that `remove` took off its key while a node shows it.
  files : Map[Int32, ImageFile]
  keys : Map[String, ImageFile]
  mut next_serial : Int32
  /// The windows that use the cache now, each by the mark of its desk. Any of
  /// them can create, write and release its surfaces.
  windows : Array[(Ref[Bool], SurfaceHost)]
  /// Surfaces nothing holds any more. A packet in flight may still name one, so
  /// they go with the next frame.
  trash : Array[HeldSurface]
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
/// does, plus every file the cache holds, once each. Files given with `put`
/// count but are never dropped for the budget. A file of more than `max_pixels`
/// is refused before it is decoded.
pub fn ImageCache::new(
  budget_bytes~ : Int64 = 134_217_728L,
  max_pixels~ : Int64 = @engine.image_max_pixels,
) -> ImageCache {
  {
    budget: budget_bytes,
    max_pixels,
    files: Map([]),
    keys: Map([]),
    next_serial: 0,
    windows: [],
    trash: [],
    clock: 0UL,
  }
}

///|
/// Gives the file behind `key`, for `ImageSource::Key`; it stays until `remove`.
/// Nothing is decoded before a window shows it. Nodes showing the key already
/// change to the new picture.
pub fn ImageCache::put(self : ImageCache, key : String, bytes : Bytes) -> Unit {
  let file = self.file(key)
  file.pinned = true
  self.restart(file)
  self.give(file, bytes)
  self.wake()
}

///|
/// Forgets the picture of `key`. A node showing it keeps it until the node lets
/// go of it, and does not take up what is given for the key later; every other
/// node starts over.
pub fn ImageCache::remove(self : ImageCache, key : String) -> Unit {
  guard self.keys.get(key) is Some(file) else { return }
  self.keys.remove(key)
  file.pinned = false
  file.ahead_users = None
  self.drop_unused(file)
  self.wake()
}

///|
/// A cancellable Load for this cache. The visibility query stays live while queued.
pub fn ImageCache::loader(
  self : ImageCache,
  key : String,
  start : (() -> Bool, (Result[Bytes, String]) -> Unit) -> () -> Unit,
) -> ImageSource {
  Load(key, done => {
    guard self.keys.get(key) is Some(file) && file.asking else {
      return done(Err("Wrong image cache"))
    }
    let cancel = start(() => file.seen(), done)
    if file.asking {
      file.cancel = cancel
    }
  })
}

///|
fn ImageFile::stop_load(self : ImageFile) -> Unit {
  self.asking = false
  self.ahead_users = None
  let cancel = self.cancel
  self.cancel = () => ()
  cancel()
}

///|
/// Gets the picture again: from its loader if it has one, else from its bytes.
/// This is the way back from a failed load.
pub fn ImageCache::reload(self : ImageCache, key : String) -> Unit {
  guard self.keys.get(key) is Some(file) else { return }
  self.drop_unused(file)
  self.restart(file)
  if file.load is Some(_) {
    file.bytes = None
    file.header = None
    file.error = None
  }
  self.wake()
}

///|
/// What the cache holds now: surfaces, those in sight included, and files.
pub fn ImageCache::used_bytes(self : ImageCache) -> Int64 {
  let mut sum = 0L
  for _, file in self.files {
    sum = sum + file.cost()
    for entry in file.entries {
      sum = sum + entry.cost()
    }
  }
  sum
}

///|
/// Pictures held, decoded or not.
pub fn ImageCache::length(self : ImageCache) -> Int32 {
  let mut n = 0
  for _, file in self.files {
    n = n + file.entries.length()
  }
  n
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
fn ImageFile::cost(self : ImageFile) -> Int64 {
  self.bytes.map_or(0L, b => b.length().to_int64()) + self.kept_bytes()
}

///|
fn ImageFile::kept_bytes(self : ImageFile) -> Int64 {
  self.kept.map_or(0L, t => t.images.kept_bytes(t.id))
}

///|
/// Takes over the ticket of `entry`, which is done, unless it has one already.
fn ImageFile::keep(self : ImageFile, entry : ImageEntry) -> Unit {
  if self.kept is None {
    self.kept = entry.ticket
    entry.ticket = None
  } else {
    entry.close_ticket()
  }
}

///|
fn ImageFile::drop_kept(self : ImageFile) -> Unit {
  if self.kept is Some(t) {
    t.images.close(t.id)
    self.kept = None
  }
}

///|
/// Whether a window shows it or may be about to.
fn ImageFile::seen(self : ImageFile) -> Bool {
  self.entries.iter().any(e => e.uses.iter().any(u => u.visible || u.fresh))
}

///|
fn ImageEntry::cost(self : ImageEntry) -> Int64 {
  self.surface.map_or(0L, s => s.cost) +
  self.ticket.map_or(0L, t => t.images.kept_bytes(t.id))
}

///|
/// The file `key` stands for, made when there is none.
fn ImageCache::file(self : ImageCache, key : String) -> ImageFile {
  if self.keys.get(key) is Some(file) {
    return file
  }
  self.next_serial = self.next_serial + 1
  let file : ImageFile = {
    serial: self.next_serial,
    key,
    pinned: false,
    load: None,
    asking: false,
    ahead_users: None,
    cancel: () => (),
    ask: 0,
    bytes: None,
    header: None,
    error: None,
    refused: None,
    kept: None,
    outdated: () => false,
    edition: 0,
    entries: [],
  }
  self.files[file.serial] = file
  self.keys[key] = file
  file
}

///|
/// Takes what a node's source brings: a loader, or bytes where there are none.
fn ImageCache::supply(
  self : ImageCache,
  file : ImageFile,
  source : ImageSource,
) -> Unit {
  match source {
    Load(_, load) => if file.load is None { file.load = Some(load) }
    Data(_, bytes) => if file.bytes is None { self.give(file, bytes) }
    Key(_) => ()
  }
}

///|
/// The file's bytes. One that is no picture, or too big a one, ends here.
fn ImageCache::give(self : ImageCache, file : ImageFile, bytes : Bytes) -> Unit {
  file.asking = false
  file.bytes = Some(bytes)
  file.header = None
  file.error = None
  file.refused = None
  file.drop_kept()
  file.header = Some(
    @engine.read_image_header(bytes, max_pixels=self.max_pixels) catch {
      error => {
        file.error = Some(error)
        return
      }
    },
  )
  for entry in file.entries {
    entry.info = file.info()
  }
}

///|
fn ImageFile::info(self : ImageFile) -> ImageInfo? {
  if self.is_svg() {
    return self.entries
      .iter()
      .find_first(e => e.edition == self.edition && e.info is Some(_))
      .bind(e => e.info)
  }
  guard self.header is Some(header) &&
    header.upright_size() is Some((width_px, height_px)) else {
    return None
  }
  Some({ width_px, height_px, frames: header.delays_ms.length(), })
}

///|
fn ImageFile::is_svg(self : ImageFile) -> Bool {
  self.header is Some({ format: Svg, .. })
}

///|
/// Ends everything that was started for the bytes so far. The nodes of the old entries take a new
/// one with their next layout.
fn ImageCache::restart(self : ImageCache, file : ImageFile) -> Unit {
  file.stop_load()
  file.refused = None
  file.outdated = () => false
  file.drop_kept()
  file.edition = file.edition + 1
  file.entries.retain(entry => {
    self.give_back(entry)
    !entry.uses.is_empty()
  })
  for entry in file.entries {
    entry.shown = false
    entry.error = None
    entry.info = file.info()
  }
}

///|
fn ImageCache::entry(
  self : ImageCache,
  file : ImageFile,
  max_side : Int32,
  drawn~ : Bool = false,
) -> ImageEntry {
  for entry in file.entries {
    if entry.edition == file.edition &&
      entry.max_side == max_side &&
      entry.drawn == drawn {
      return entry
    }
  }
  self.clock = self.clock + 1UL
  let entry : ImageEntry = {
    edition: file.edition,
    max_side,
    drawn,
    info: file.info(),
    shown: false,
    error: file.refused,
    refused_gen: None,
    surface: None,
    ticket: None,
    play: Playback::start(),
    uses: [],
    used_at: self.clock,
  }
  file.entries.push(entry)
  entry
}

///|
fn Playback::start() -> Playback {
  { frame: 0, due_ns: None, plays: 0, over: false, }
}

///|
/// Whether a window shows the entry.
fn ImageEntry::seen(self : ImageEntry) -> Bool {
  self.uses.iter().any(u => u.visible)
}

///|
fn ImageFile::animated(self : ImageFile) -> Bool {
  self.header is Some(h) && h.delays_ms.length() > 1
}

///|
fn ImageFile::status(self : ImageFile, entry : ImageEntry) -> ImageStatus {
  if self.error is Some(error) {
    return Failed(error)
  }
  if entry.error is Some(error) {
    return Failed(error)
  }
  match entry.info {
    Some(info) if entry.shown => Shown(info)
    info =>
      if self.bytes is None && self.load is None {
        Failed(NotLoaded("no image under \{self.key}"))
      } else {
        Loading(info)
      }
  }
}

///|
/// What the entry should have decoded next: `0` for a picture in sight, `1` for
/// the next frame of an animation, `2` for one a layout needs the size of or that
/// may be shown next, `-1` for nothing. Lower goes first.
fn ImageFile::wants(self : ImageFile, entry : ImageEntry) -> Int32 {
  guard self.bytes is Some(_) &&
    entry.edition == self.edition &&
    self.error is None &&
    entry.error is None &&
    !(entry.ticket is Some({ taken: false, .. })) else {
    return -1
  }
  if self.is_svg() && !entry.drawn && entry.info is Some(_) {
    return -1
  }
  if entry.surface is None {
    if entry.seen() {
      0
    } else if entry.uses
      .iter()
      .any(u => u.ahead || (u.sizes && entry.info is None)) {
      2
    } else {
      -1
    }
  } else if self.animated() &&
    !entry.play.over &&
    entry.uses.iter().any(u => u.moving) {
    1
  } else {
    -1
  }
}

///|
/// Whether the loader should be asked: a node shows the picture, or needs its
/// size.
fn ImageFile::wants_bytes(self : ImageFile) -> Bool {
  self.bytes is None &&
  self.error is None &&
  !self.asking &&
  self.load is Some(_) &&
  self.entries.iter().any(e => e.uses.iter().any(u => u.visible || u.sizes))
}

///|
fn HeldSurface::alive(self : HeldSurface) -> Bool {
  @engine.SurfacePort::is_alive(self.host.pixels, self.surface)
}

///|
fn HeldTicket::pending(self : HeldTicket) -> Bool {
  !self.taken && self.images.poll(self.id) is Pending
}

///|
/// Whether something happened to the entry that `update` takes up: its first
/// frame is decoded, the device took its surface, or has room again.
fn ImageEntry::changed(self : ImageEntry, host : SurfaceHost) -> Bool {
  match (self.surface, self.ticket) {
    (Some(s), _) => !s.alive() && self.uses.iter().any(u => u.visible)
    (None, Some(t)) => !t.taken && !t.pending()
    (None, None) =>
      self.error is Some(OutOfMemory) &&
      self.refused_gen != Some(host.pixels.device_gen()) &&
      self.seen()
  }
}

///|
fn ImageEntry::decoding(self : ImageEntry) -> Bool {
  self.ticket is Some(t) && t.pending()
}

///|
/// Lets the port draw on, for one that draws SVG files itself. Ports without that do nothing.
fn ImageCache::work(self : ImageCache, budget_ms : Int32) -> Unit {
  for _, file in self.files {
    if file.is_svg() {
      for entry in file.entries {
        if entry.ticket is Some(t) && t.pending() {
          t.images.work(budget_ms)
          return
        }
      }
    }
  }
}

///|
/// Decodes on their way. Every one of them holds a lane, a first frame and the
/// next frame of an animation alike.
fn ImageCache::busy_lanes(self : ImageCache) -> Int32 {
  let mut n = 0
  for _, file in self.files {
    for entry in file.entries {
      if entry.ticket is Some(t) && t.pending() {
        n = n + 1
      }
    }
  }
  n
}

///|
/// Whether `step` would do something now.
fn ImageCache::ready(self : ImageCache) -> Bool {
  guard self.host() is Some(host) else { return false }
  if !self.trash.is_empty() {
    return true
  }
  let mut waiting = false
  for _, file in self.files {
    if file.wants_bytes() || (file.outdated)() {
      return true
    }
    for entry in file.entries {
      if entry.changed(host) || (file.is_svg() && entry.decoding()) {
        return true
      }
      waiting = waiting || file.wants(entry) >= 0
    }
  }
  waiting && self.busy_lanes() < image_decode_lanes
}

///|
/// One round of work after a layout: asks loaders, takes what was decoded,
/// makes room and starts what is wanted next.
fn ImageCache::step(self : ImageCache) -> Unit {
  self.empty_trash()
  guard self.host() is Some(host) else { return }
  // Copies: a loader is app code.
  for file in self.files.values().to_array() {
    if (file.outdated)() {
      self.drop_unused(file)
      self.restart(file)
    }
    if file.wants_bytes() && file.load is Some(load) {
      file.ask = file.ask + 1
      file.asking = true
      let ask = file.ask
      load(answer => self.loaded(file, ask, answer))
    }
    for entry in file.entries.copy() {
      if entry.changed(host) {
        self.update(file, entry, host)
      }
    }
  }
  self.trim()
  self.empty_trash()
  self.pump()
}

///|
fn ImageCache::loaded(
  self : ImageCache,
  file : ImageFile,
  ask : Int32,
  answer : Result[Bytes, String],
) -> Unit {
  guard file.asking && file.ask == ask else { return }
  file.cancel = () => ()
  match answer {
    Ok(bytes) => self.give(file, bytes)
    Err(message) => {
      file.asking = false
      file.error = Some(NotLoaded(message))
    }
  }
  if file.ahead_users is Some(_) {
    file.ahead_users = None
    if file.entries.is_empty() {
      if file.error is Some(_) {
        self.drop_file(file)
      } else {
        // Give the bytes an ordinary, evictable slot. Leave decoding to a node.
        file.load = None
        self.entry(file, image_default_side) |> ignore
        self.trim()
      }
    }
  }
  self.wake()
}

///|
/// Hold one interest in a load without a view. A full queue can still
/// serve a cache hit or join a request already running.
pub fn ImageCache::prefetch(
  self : ImageCache,
  source : ImageSource,
  admit~ : Bool = true,
) -> (() -> Unit)? {
  guard source is Load(key, load) else { return None }
  let existing = self.keys.get(key)
  if existing is Some({ bytes: Some(_), .. }) {
    return Some(() => ())
  }
  if !admit && !(existing is Some({ asking: true, .. })) {
    return None
  }
  let file = self.file(key)
  guard file.error is None else { return None }
  let users = file.ahead_users.unwrap_or(Ref(0))
  users.val += 1
  file.ahead_users = Some(users)
  if !file.asking {
    file.load = Some(load)
    file.ask += 1
    file.asking = true
    let ask = file.ask
    load(answer => self.loaded(file, ask, answer))
  }
  let mut live = true
  Some(() => {
    if live &&
      file.ahead_users is Some(current) &&
      physical_equal(current, users) {
      live = false
      users.val -= 1
      if users.val == 0 {
        file.ahead_users = None
        self.drop_unused(file)
      }
    }
  })
}

///|
fn ImageCache::update(
  self : ImageCache,
  file : ImageFile,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Unit {
  match (entry.surface, entry.ticket) {
    (Some(_), _) => {
      // The device took the surface with it; the file is still here.
      entry.surface = None
      self.give_back(entry)
    }
    (None, Some(t)) => self.finish(file, entry, t, host)
    (None, None) => entry.error = None
  }
}

///|
/// Starts wanted decodes while a lane is free. A picture in sight goes before
/// the next frame of an animation, and that before one only a layout asks for.
fn ImageCache::pump(self : ImageCache) -> Unit {
  guard self.host() is Some(host) else { return }
  let mut busy = self.busy_lanes()
  for rank in 0..<3 {
    for _, file in self.files {
      for entry in file.entries {
        if busy >= image_decode_lanes {
          return
        }
        if file.wants(entry) == rank {
          self.start(file, entry, host)
          if entry.ticket is Some(t) && t.pending() {
            busy = busy + 1
          }
        }
      }
    }
  }
}

///|
/// Has the entry's next frame decoded: the first while it has no surface.
fn ImageCache::start(
  self : ImageCache,
  file : ImageFile,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Unit {
  guard host.images is Some(images) &&
    file.bytes is Some(bytes) &&
    file.header is Some(header) else {
    return
  }
  if header.format is Svg && !images.draws_svg() {
    entry.error = Some(
      NotLoaded(
        "an SVG needs @graphics.install_svg(ui.driver) in the app, see docs/images.md",
      ),
    )
    return
  }
  let ticket = match entry.ticket {
    Some(t) => t
    None => {
      let id = images.open(bytes, header.format)
      if id == 0 {
        if entry.surface is None {
          self.refuse(entry, host)
        } else {
          entry.play.over = true
        }
        return
      }
      let t : HeldTicket = { images, id, frame: 0, taken: false, }
      entry.ticket = Some(t)
      t
    }
  }
  ticket.frame = if entry.surface is None {
    0
  } else {
    (entry.play.frame + 1) % header.delays_ms.length()
  }
  ticket.taken = false
  ticket.images.decode(
    ticket.id,
    frame=ticket.frame,
    max_side=if header.format is Svg && !entry.drawn {
      0
    } else {
      entry.max_side.min(host.pixels.max_size())
    },
  )
}

///|
/// The first frame is decoded: gives it a surface. A picture out of sight that
/// the budget has no room for only leaves its size.
fn ImageCache::finish(
  self : ImageCache,
  file : ImageFile,
  entry : ImageEntry,
  ticket : HeldTicket,
  host : SurfaceHost,
) -> Unit {
  file.outdated = ticket.images.outdated(ticket.id)
  let (w, h, full) = match ticket.images.poll(ticket.id) {
    Pending => return
    Failed(OutOfMemory) => {
      self.refuse(entry, host)
      return
    }
    Failed(error) => {
      entry.close_ticket()
      entry.error = Some(error)
      if file.is_svg() {
        file.refused = Some(error)
        file.drop_kept()
      }
      return
    }
    Ready(w, h, full~) => (w, h, full)
  }
  let frames = match file.header {
    Some(header) => header.delays_ms.length()
    None => 1
  }
  entry.info = Some({ width_px: full.0, height_px: full.1, frames, })
  if w == 0 {
    // Only the size.
    file.keep(entry)
    return
  }
  for u in entry.uses {
    u.ahead = false
  }
  let cost = host.pixels.surface_bytes(w, h)
  if !entry.seen() && self.used_bytes() + cost > self.budget {
    entry.close_ticket()
    return
  }
  let surface = match host.pixels.create(w, h) {
    Some(s) if write_image(host, ticket, s, w, h) => s
    made => {
      if made is Some(s) {
        @engine.SurfacePort::release(host.pixels, s)
      }
      self.refuse(entry, host)
      return
    }
  }
  entry.surface = Some({ host, surface, cost, size: (w, h), })
  entry.shown = true
  entry.play = Playback::start()
  ticket.taken = true
  if file.is_svg() {
    file.keep(entry)
  } else if frames == 1 {
    entry.close_ticket()
  }
}

///|
/// No room for the picture until the device changes.
fn ImageCache::refuse(
  self : ImageCache,
  entry : ImageEntry,
  host : SurfaceHost,
) -> Unit {
  self.give_back(entry)
  entry.error = Some(OutOfMemory)
  entry.refused_gen = Some(host.pixels.device_gen())
}

///|
fn write_image(
  host : SurfaceHost,
  ticket : HeldTicket,
  surface : @engine.SurfaceRef,
  w : Int32,
  h : Int32,
) -> Bool {
  ticket.images.place(ticket.id, surface) ||
  (
    ticket.images.pixels(ticket.id) is Some(p) &&
    p.width_px == w &&
    p.height_px == h &&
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
/// Whether the animation has a frame to show at `now_ns`, or has just come into
/// sight.
fn ImageEntry::play_due(self : ImageEntry, now_ns : UInt64) -> Bool {
  guard self.surface is Some(_) && !self.play.over else { return false }
  match self.play.due_ns {
    None => true
    Some(due) =>
      now_ns >= due &&
      self.ticket is Some(t) &&
      !t.taken &&
      !(t.images.poll(t.id) is Pending)
  }
}

///|
/// Shows the frame that is due.
fn ImageEntry::play(
  self : ImageEntry,
  header : @engine.ImageHeader,
  now_ns : UInt64,
) -> Unit {
  guard self.play_due(now_ns) && self.surface is Some(held) else { return }
  let play = self.play
  let hold = fn(frame : Int32) {
    header.delays_ms[frame].to_uint64() * 1_000_000UL
  }
  guard play.due_ns is Some(due) && self.ticket is Some(t) else {
    play.due_ns = Some(now_ns + hold(play.frame))
    return
  }
  // A frame that does not decode ends the animation where it is.
  guard t.images.poll(t.id) is Ready(w, h, ..) &&
    @engine.SurfacePort::size_px(held.host.pixels, held.surface) == Some((w, h)) else {
    self.stop()
    return
  }
  // Refused while the last frames are on their way to the screen: the next
  // window frame tries again.
  guard write_image(held.host, t, held.surface, w, h) else { return }
  t.taken = true
  play.frame = t.frame
  if play.frame == 0 {
    play.plays = play.plays + 1
  }
  // In step with the clock, unless the picture was out of sight.
  let on_time = due + hold(play.frame)
  play.due_ns = Some(
    if on_time > now_ns {
      on_time
    } else {
      now_ns + hold(play.frame)
    },
  )
  if header.plays > 0 &&
    play.frame == header.delays_ms.length() - 1 &&
    play.plays + 1 >= header.plays {
    self.stop()
  }
}

///|
fn ImageEntry::stop(self : ImageEntry) -> Unit {
  self.play.over = true
  self.close_ticket()
}

///|
fn ImageEntry::close_ticket(self : ImageEntry) -> Unit {
  if self.ticket is Some(t) {
    t.images.close(t.id)
    self.ticket = None
  }
}

///|
/// Gives back everything the entry holds, whatever it was doing.
fn ImageCache::give_back(self : ImageCache, entry : ImageEntry) -> Unit {
  entry.close_ticket()
  if entry.surface is Some(s) {
    self.trash.push(s)
    entry.surface = None
  }
  entry.play = Playback::start()
}

///|
fn ImageCache::empty_trash(self : ImageCache) -> Unit {
  while self.trash.pop() is Some(s) {
    if s.alive() {
      @engine.SurfacePort::release(s.host.pixels, s.surface)
    }
  }
}

///|
fn ImageCache::touch(self : ImageCache, entry : ImageEntry) -> Unit {
  self.clock = self.clock + 1UL
  entry.used_at = self.clock
}

///|
/// A node lets go of the entry. A decoded picture stays warm for the next one;
/// a load or a failure nobody waits for is forgotten, so a new node tries again.
fn ImageCache::unwatch(
  self : ImageCache,
  file : ImageFile,
  entry : ImageEntry,
  use_ : ImageUse,
) -> Unit {
  if entry.uses.search_by(u => physical_equal(u, use_)) is Some(i) {
    entry.uses.remove(i) |> ignore
  }
  self.touch(entry)
  if entry.uses.is_empty() {
    entry.close_ticket()
    let listed = self.keys.get(file.key) is Some(f) && physical_equal(f, file)
    if !listed ||
      file.bytes is None ||
      file.error is Some(_) ||
      entry.error is Some(_) ||
      (entry.surface is None && file.entries.length() > 1) {
      self.drop_entry(file, entry)
    } else if file.entries.iter().all(e => e.uses.is_empty()) {
      file.load = None
    }
  }
  self.trim()
  self.empty_trash()
}

///|
fn ImageCache::drop_entry(
  self : ImageCache,
  file : ImageFile,
  entry : ImageEntry,
) -> Unit {
  self.give_back(entry)
  if file.entries.search_by(e => physical_equal(e, entry)) is Some(i) {
    file.entries.remove(i) |> ignore
  }
  self.drop_file(file)
}

///|
fn ImageCache::drop_unused(self : ImageCache, file : ImageFile) -> Unit {
  for entry in file.entries.copy() {
    if entry.uses.is_empty() {
      self.drop_entry(file, entry)
    }
  }
  self.drop_file(file)
}

///|
/// Drops the file unless something needs it. A late answer finds it not asking.
fn ImageCache::drop_file(self : ImageCache, file : ImageFile) -> Unit {
  guard file.entries.is_empty() && file.ahead_users is None else { return }
  file.drop_kept()
  file.load = None
  file.stop_load()
  guard !file.pinned else { return }
  self.files.remove(file.serial)
  if self.keys.get(file.key) is Some(f) && physical_equal(f, file) {
    self.keys.remove(file.key)
  }
}

///|
/// What dropping an entry no window shows would free: its surface, what is kept
/// of a file out of sight, and the file when no node wants the picture and
/// nothing else needs it.
fn ImageFile::gain(self : ImageFile, entry : ImageEntry) -> Int64 {
  if entry.uses.is_empty() && !self.pinned && self.entries.length() == 1 {
    entry.cost() + self.cost()
  } else if self.seen() {
    entry.cost()
  } else {
    entry.cost() + self.kept_bytes()
  }
}

///|
/// Back under the budget, as far as pictures out of sight can do it. One that a
/// node still shows somewhere out of sight gives up its surface only.
fn ImageCache::trim(self : ImageCache) -> Unit {
  let mut used = self.used_bytes()
  while used > self.budget {
    let mut oldest : (ImageFile, ImageEntry)? = None
    for _, file in self.files {
      for entry in file.entries {
        if !entry.uses.iter().any(u => u.visible || u.fresh) &&
          file.gain(entry) > 0L &&
          !(oldest is Some((_, o)) && o.used_at <= entry.used_at) {
          oldest = Some((file, entry))
        }
      }
    }
    guard oldest is Some((file, entry)) else { return }
    used = used - file.gain(entry)
    if !file.seen() {
      file.drop_kept()
    }
    if entry.uses.is_empty() {
      self.drop_entry(file, entry)
    } else {
      self.give_back(entry)
    }
  }
}

///|
fn ImageCache::join(
  self : ImageCache,
  mark : Ref[Bool],
  host : SurfaceHost,
) -> Unit {
  if !mark.val {
    mark.val = true
    self.windows.push((mark, host))
  }
}

///|
/// A window stops using the cache. The last one takes every surface and ticket
/// with it: they belong to the native context the windows shared.
fn ImageCache::leave(self : ImageCache, mark : Ref[Bool]) -> Unit {
  guard mark.val else { return }
  mark.val = false
  if self.windows.search_by(w => physical_equal(w.0, mark)) is Some(i) {
    self.windows.remove(i) |> ignore
  }
  guard self.windows.is_empty() else { return }
  for _, file in self.files {
    file.drop_kept()
    for entry in file.entries {
      self.give_back(entry)
      entry.shown = false
      if entry.error is Some(OutOfMemory) {
        entry.error = None
      }
    }
  }
  self.empty_trash()
}

///|
/// One node showing a picture of the cache.
priv struct ImageView {
  cache : ImageCache
  node : NodeHandle
  /// What decides whether the picture is in sight.
  frame : NodeHandle
  auto_size : Bool
  ahead : Bool
  status : Signal[ImageStatus]
  use_ : ImageUse
  mut shows : (ImageFile, ImageEntry)?
  /// The size of the picture in points, where that is not the size of the node.
  mut size : (() -> (Float, Float))?
  max_side : Int32
  /// The longest side wanted for an SVG at the last look, in pixels. One that is new twice is
  /// drawn, so that nothing is drawn while the size changes.
  mut side : Int32
  /// The same SVG on its way in another size. The one in `shows` stays until this has a surface.
  mut next : ImageEntry?
}

///|
/// What one driver has of one cache.
priv struct ImageDesk {
  cache : ImageCache
  views : Array[ImageView]
  /// Names the window in the cache, and tells whether it is in there.
  mark : Ref[Bool]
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
  for w in board.works {
    if w.desk is Some(desk) && physical_equal(desk.cache, cache) {
      return desk
    }
  }
  let desk : ImageDesk = { cache, views: [], mark: Ref(false), }
  board.works.push({
    desk: Some(desk),
    suspend: () => (),
    ready: d => desk.ready(d),
    settle: d => desk.settle(d),
    pending: d => desk.pending(d),
    work: budget => desk.cache.work(budget),
    close: () => desk.close(),
  })
  desk
}

///|
/// The window takes its host away. Its nodes may stay mounted, but show nothing
/// from here on.
fn ImageDesk::close(self : ImageDesk) -> Unit {
  for v in self.views {
    v.use_.fresh = false
    v.use_.visible = false
    v.use_.sizes = false
    v.use_.moving = false
    v.use_.ahead = false
  }
  self.cache.leave(self.mark)
}

///|
/// The host that decodes and shows this window's images, `None` when it has no
/// decoder or its window takes no surfaces.
fn SceneDriver::image_host(self : SceneDriver) -> SurfaceHost? {
  match self.surface_host() {
    Some(host) if host.images is Some(_) && self.takes_surfaces() => Some(host)
    _ => None
  }
}

///|
fn ImageDesk::ready(self : ImageDesk, d : SceneDriver) -> Bool {
  let host = d.image_host()
  (host is Some(_)) != self.mark.val ||
  self.views.iter().any(v => v.stale(d, host)) ||
  self.cache.ready()
}

///|
/// Tells the cache what this window shows now, moves its work on, and tells the
/// nodes' readers what came of it; `true` when that wrote a signal.
fn ImageDesk::settle(self : ImageDesk, d : SceneDriver) -> Bool {
  // The last node went, and no other came in its frame. The window's own cache
  // stays with the window.
  if self.views.is_empty() &&
    d.pictures is Some(board) &&
    !(board.cache is Some(own) && physical_equal(own, self.cache)) {
    if board.works.search_by(w => {
        w.desk is Some(desk) && physical_equal(desk, self)
      })
      is Some(i) {
      board.works.remove(i) |> ignore
    }
    self.cache.leave(self.mark)
    return false
  }
  let host = d.image_host()
  match host {
    Some(h) => self.cache.join(self.mark, h)
    None => self.cache.leave(self.mark)
  }
  for v in self.views {
    v.look(d, host)
    v.resize(d)
  }
  if host is Some(_) {
    self.cache.step()
  }
  let mut wrote = false
  for v in self.views.copy() {
    if v.status.set_if_changed(v.answer(d, host)) {
      wrote = true
    }
  }
  wrote
}

///|
/// Whether a picture the window shows, or a size its layout needs, is still to
/// come.
fn ImageDesk::pending(self : ImageDesk, d : SceneDriver) -> Bool {
  let host = d.image_host()
  self.views
  .iter()
  .any(v => {
    v.stale(d, host) ||
    (v.next is Some({ error: None, .. }) && v.use_.visible) ||
    (
      !v.ahead &&
      host is Some(_) &&
      v.shows is Some((_, entry)) &&
      v.answer(d, host) is (Loading(_) | Shown(_)) &&
      (
        (v.use_.visible && entry.surface is None) ||
        (v.use_.sizes && entry.info is None)
      )
    )
  })
}

///|
/// Shows the picture `source` names on `node`, stretched over it, and answers
/// how far it has come: a tracked read. `source` is a tracked read as well; the
/// node changes to another picture when its key changes.
///
/// The file is loaded and decoded, off the UI thread, once the window shows
/// some of the node, at most `max_side` pixels wide and high; a smaller one
/// takes less of the cache's budget, so a page of thumbnails should ask for
/// one. An animated GIF plays while the window shows some of the node, and not
/// with reduced motion. The picture stays in `cache`, or the window's own, when
/// the node goes.
///
/// `frame` is looked at instead of `node` to tell whether the picture can be
/// seen, for a node that has no size until it has a picture. `auto_size` says
/// that the layout follows the picture: then a file whose size is not known is
/// fetched out of sight too. An empty node counts as one.
///
/// An SVG is drawn for the size of the node, or for `size` in points while the node waits for the
/// picture, and again when that changes. Until then the last picture is stretched. It needs a
/// window that draws SVG files (`docs/images.md`).
///
/// `ahead` loads and decodes the picture for the one likely to be shown next, after those a window
/// shows. It never counts as seen: the budget may take it back, and no snapshot waits for it.
///
/// Where the window has no decoder or takes no surfaces the status is
/// `Failed(Unavailable)`. The node's border lies on the picture and its shadow
/// around it, and its `bg` shows until the picture is there. One picture per
/// node.
pub fn SceneDriver::bind_image(
  self : SceneDriver,
  node : NodeHandle,
  source : () -> ImageSource,
  cache? : ImageCache,
  max_side~ : Int32 = image_default_side,
  frame~ : NodeHandle = node,
  auto_size~ : Bool = false,
  ahead~ : Bool = false,
  pixelated~ : Bool = false,
  size? : () -> (Float, Float),
) -> () -> ImageStatus {
  guard self.owns_node(node) && self.owns_node(frame) else {
    return () => Loading(None)
  }
  let scope = node.scope()
  let cache = match cache {
    Some(cache) => cache
    None => self.image_cache()
  }
  let view : ImageView = {
    cache,
    node,
    frame,
    auto_size,
    ahead,
    status: scope.signal(Loading(None)),
    use_: { fresh: true, visible: false, sizes: false, moving: false, ahead, },
    shows: None,
    size,
    max_side: max_side.max(1),
    side: 0,
    next: None,
  }
  let status = () => view.status.get()
  guard !scope.is_disposed() else { return status }
  let desk = self.image_desk(cache)
  desk.views.push(view)
  scope.effect(() => {
    let source = source()
    self.graph.untrack(() => {
      view.show(source, max_side.max(1))
      view.status.set_if_changed(view.answer(self, self.image_host())) |> ignore
    })
  })
  scope.on_cleanup(() => {
    if desk.views.search_by(v => physical_equal(v, view)) is Some(i) {
      desk.views.remove(i) |> ignore
    }
    // It reads the status, which holds the view.
    view.size = None
    // A packet in flight may still name the surface.
    self.graph.run_or_defer(() => view.leave())
    // Without a host no frame comes to let go of the cache.
    if desk.views.is_empty() && self.surface_host() is None {
      desk.settle(self) |> ignore
    }
  })
  self.add_picture(
    scope,
    node.id(),
    wants=(d, host, size) => view.wants(d, host, size),
    paint=(d, host, size, _) => {
      if pixelated &&
        view.shows is Some((_, entry)) &&
        entry.surface is Some(held) {
        d.scene.pixelated(node.id(), Some(held.size))
      }
      view.paint(d, host, size)
    },
    drop=_ => (),
    left_ns=(d, host, size) => view.left_ns(d, host, size),
  )
  status
}

///|
fn ImageView::show(
  self : ImageView,
  source : ImageSource,
  max_side : Int32,
) -> Unit {
  // By key, not by file: `remove` leaves this node its picture.
  if self.shows is Some((file, _)) && file.key == source.key() {
    self.cache.supply(file, source)
    return
  }
  let file = self.cache.file(source.key())
  let entry = self.cache.entry(file, max_side)
  self.use_.ahead = self.ahead
  entry.uses.push(self.use_)
  self.cache.supply(file, source)
  self.cache.touch(entry)
  self.leave()
  self.shows = Some((file, entry))
}

///|
/// The longest side an SVG should have now, in pixels. 0 when it cannot be seen or has no size.
fn ImageView::wanted_side(self : ImageView, d : SceneDriver) -> Int32 {
  guard self.use_.visible &&
    self.shows is Some((file, entry)) &&
    file.is_svg() &&
    entry.info is Some(info) &&
    entry.error is None else {
    return 0
  }
  let (w, h) = match self.size {
    Some(size) => size()
    None =>
      match d.scene.abs_rect(self.node.id()) {
        Some(r) => (r.w, r.h)
        None => (0.0, 0.0)
      }
  }
  let scale = if d.last_scale > 0.0 { d.last_scale } else { 1.0 }
  let zoom = match d.scene.settled_node(self.node.id(), d.vw, d.vh) {
    Some(n) => {
      let (sx, sy) = n.map.scale()
      sx.abs().max(sy.abs())
    }
    None => 1.0
  }
  let long = (w.max(h) * scale).to_double() * zoom
  guard long > 0 && long < 1.0e9 else { return 0 }
  let (iw, ih) = (info.width_px.to_double(), info.height_px.to_double())
  // The pixels of the window are enough for one picture, within reason.
  let window = (d.vw * scale).to_double() * (d.vh * scale).to_double()
  let most = window.clamp(min=4.0e6, max=16.0e6)
  long
  .min((most * iw.max(ih) / iw.min(ih).max(1.0e-9)).sqrt())
  .ceil()
  .to_int()
  .max(1)
}

///|
/// Whether `side` is the size of what is shown or on its way.
fn ImageView::has_side(self : ImageView, side : Int32) -> Bool {
  side == 0 ||
  (match self.next {
    Some(entry) => entry.max_side == side
    None =>
      self.shows is Some((_, entry)) && entry.drawn && entry.max_side == side
  })
}

///|
/// Asks for an SVG in the size it is shown at, and changes to that once it is there.
fn ImageView::resize(self : ImageView, d : SceneDriver) -> Unit {
  guard self.shows is Some((file, entry)) else { return }
  if entry.edition != file.edition {
    let base = self.cache.entry(file, self.max_side)
    self.use_.ahead = self.ahead
    base.uses.push(self.use_)
    self.drop_next()
    self.side = 0
    self.shows = Some((file, base))
    self.cache.unwatch(file, entry, self.use_)
    return
  }
  if !file.is_svg() {
    return
  }
  let side = self.wanted_side(d)
  if side == self.side && !self.has_side(side) {
    self.drop_next()
    let next = self.cache.entry(file, side, drawn=true)
    next.uses.push(self.use_)
    self.next = Some(next)
  }
  self.side = side
  if self.next is Some(next) && self.next_done() {
    self.next = None
    self.shows = Some((file, next))
    self.cache.unwatch(file, entry, self.use_)
    // Every size on the way would stay in memory.
    if entry.uses.is_empty() && file.entries.any(e => physical_equal(e, entry)) {
      self.cache.drop_entry(file, entry)
    }
  }
}

///|
/// Whether to change to the next size. When that cannot be drawn, the old picture stays.
fn ImageView::next_done(self : ImageView) -> Bool {
  match (self.next, self.shows) {
    (Some({ surface: Some(_), .. }), _) => true
    (Some({ error: Some(_), .. }), Some((_, entry))) => entry.surface is None
    _ => false
  }
}

///|
fn ImageView::drop_next(self : ImageView) -> Unit {
  if self.next is Some(next) && self.shows is Some((file, _)) {
    self.next = None
    self.cache.unwatch(file, next, self.use_)
  }
}

///|
fn ImageView::leave(self : ImageView) -> Unit {
  self.drop_next()
  if self.shows is Some((file, entry)) {
    self.shows = None
    self.cache.unwatch(file, entry, self.use_)
  }
}

///|
/// Whether the window shows some of the frame, whether its layout waits for the
/// picture's size, and whether an animation may play: the picture itself, not
/// only the empty part of its frame, is in sight.
fn ImageView::sight(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost?,
) -> (Bool, Bool, Bool) {
  guard host is Some(host) else { return (false, false, false) }
  let id = self.frame.id()
  let visible = !self.ahead && d.scene.in_view(id, d.vw, d.vh)
  let empty = !(d.scene.abs_rect(id) is Some(r) && r.w > 0.0 && r.h > 0.0)
  let moving = visible &&
    !d.is_still(host) &&
    d.scene.in_view(self.node.id(), d.vw, d.vh)
  (visible, self.auto_size || self.ahead || empty, moving)
}

///|
fn ImageView::look(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost?,
) -> Unit {
  let (visible, sizes, moving) = self.sight(d, host)
  let was = self.use_.visible
  self.use_.fresh = false
  self.use_.visible = visible
  self.use_.sizes = sizes
  self.use_.moving = moving
  if was && !visible && self.shows is Some((_, entry)) {
    self.cache.touch(entry)
  }
}

///|
/// Whether the window's next `settle` finds this node changed.
fn ImageView::stale(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost?,
) -> Bool {
  let use_ = self.use_
  (self.shows is Some((file, entry)) && entry.edition != file.edition) ||
  self.sight(d, host) != (use_.visible, use_.sizes, use_.moving) ||
  self.wanted_side(d) != self.side ||
  !self.has_side(self.side) ||
  self.next_done() ||
  self.status.peek() != self.answer(d, host)
}

///|
fn ImageView::answer(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost?,
) -> ImageStatus {
  if host is None && d.surface_host() is Some(_) {
    return Failed(Unavailable)
  }
  match self.shows {
    Some((file, entry)) => file.status(entry)
    None => self.status.peek()
  }
}

///|
fn ImageView::surface(self : ImageView) -> @engine.SurfaceRef? {
  match self.shows {
    Some((_, { surface: Some(s), .. })) => Some(s.surface)
    _ => None
  }
}

///|
fn SceneDriver::is_still(self : SceneDriver, host : SurfaceHost) -> Bool {
  match self.workbench {
    Some(ext) => ext.reduced_motion()
    None => (host.reduced_motion)()
  }
}

///|
fn ImageView::wants(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> Bool {
  guard size is Some(_) && self.shows is Some((file, entry)) else {
    return false
  }
  d.scene.node_surface(self.node.id()).map(s => s.surface) != self.surface() ||
  (file.animated() && entry.play_due(d.frame_ns) && !d.is_still(host))
}

///|
fn ImageView::paint(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> @engine.SurfaceRef? {
  if size is Some(_) &&
    self.shows is Some((file, entry)) &&
    file.animated() &&
    file.header is Some(header) &&
    !d.is_still(host) {
    let before = entry.play.frame
    entry.play(header, d.frame_ns)
    if entry.play.frame != before {
      self.cache.pump()
    }
  }
  self.surface()
}

///|
/// How long until the next frame is due, `None` while there is none: the
/// decoder wakes the window for one on its way, and one without a lane waits
/// for that too. The clock is the frame's and not the extension's, because
/// windows that share a cache share the animation.
fn ImageView::left_ns(
  self : ImageView,
  d : SceneDriver,
  host : SurfaceHost,
  size : (Int32, Int32)?,
) -> UInt64? {
  guard self.use_.visible &&
    size is Some(_) &&
    !d.is_still(host) &&
    self.shows is Some((file, entry)) &&
    file.animated() &&
    entry.surface is Some(_) &&
    !entry.play.over &&
    entry.ticket is Some(t) &&
    !t.taken &&
    !t.pending() else {
    return None
  }
  entry.play.due_ns.map(due => d.frame_ns_until(due))
}
