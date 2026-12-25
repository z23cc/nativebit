///|
pub const MAX_ENTRIES = 256

///|
pub const MAX_OPEN_FOLDERS = 16

///|
pub const MAX_FOLDER_DEPTH = 12

///|
#derive(Eq, Debug)
pub(all) enum Kind {
  Directory
  File
  Symlink
  Other
}

///|
#derive(Eq, Debug)
pub(all) struct Entry {
  name : String
  kind : Kind
}

///|
pub(all) struct Listing {
  entries : Array[Entry]
  truncated : Bool
  watch_error : String?
}

///|
/// Relative paths use "/" separators, with "" identifying the root.
pub struct Scan {
  path : String
  folder_id : Int64
  priv ticket : Int64
}

///|
#derive(Eq, Debug)
pub(all) enum FolderStatus {
  Loading
  Ready(truncated~ : Bool, watch_error~ : String?)
  Failed(String)
}

///|
#derive(Eq, Debug)
pub struct Row {
  path : String
  name : String
  kind : Kind
  depth : Int32
  folder : FolderStatus?
}

///|
priv struct Folder {
  id : Int64
  mut queued : Int64?
  mut listing : Result[Listing, String]?
}

///|
/// Bounded, demand-loaded directory hierarchy. All paths identify visible rows
/// by their location relative to the root.
struct Tree {
  folders : Map[String, Folder]
  mut serial : Int64
  mut active : Scan?
  mut selection : String?
}

///|
pub fn Tree::new() -> Tree {
  {
    folders: { "": { id: 1L, queued: Some(1L), listing: None, } },
    serial: 1L,
    active: None,
    selection: None,
  }
}

///|
fn Tree::serial_next(self : Tree) -> Int64 {
  self.serial += 1L
  self.serial
}

///|
pub fn Tree::selected(self : Tree) -> String? {
  self.selection
}

///|
pub fn Tree::folder_id(self : Tree, path : String) -> Int64? {
  self.folders.get(path).map(folder => folder.id)
}

///|
fn child_path(path : String, name : String) -> String {
  if path == "" {
    name
  } else {
    path + "/" + name
  }
}

///|
fn Tree::kind_at(self : Tree, path : String) -> Kind? {
  if path == "" {
    return Some(Directory)
  }
  let (dir, name) = match path.rev_find("/") {
    Some(i) => (path[:i].to_owned(), path[i + 1:].to_owned())
    None => ("", path)
  }
  guard self.folders.get(dir) is Some({ listing: Some(Ok(listing)), .. }) else {
    return None
  }
  listing.entries
  .search_by(entry => entry.name == name)
  .map(i => listing.entries[i].kind)
}

///|
pub fn Tree::select(self : Tree, path : String) -> Bool {
  guard self.kind_at(path) is Some(_) && self.selection != Some(path) else {
    return false
  }
  self.selection = Some(path)
  true
}

///|
fn Tree::prune(self : Tree, path : String, keep_row : Bool) -> Unit {
  let prefix = path + "/"
  for key in self.folders.keys().collect() {
    if key == path || key.has_prefix(prefix) {
      self.folders.remove(key)
    }
  }
  if self.selection is Some(selected) &&
    ((!keep_row && selected == path) || selected.has_prefix(prefix)) {
    self.selection = if keep_row { Some(path) } else { None }
  }
}

///|
/// Collapse an open non-root folder, or queue a scan for a visible directory.
/// The return value reports whether the tree changed.
pub fn Tree::toggle(self : Tree, path : String) -> Bool {
  guard path != "" && self.kind_at(path) is Some(Directory) else {
    return false
  }
  if self.folders.contains(path) {
    self.prune(path, true)
    return true
  }
  guard self.folders.length() < MAX_OPEN_FOLDERS &&
    path.split("/").count() <= MAX_FOLDER_DEPTH else {
    return false
  }
  let id = self.serial_next()
  self.folders[path] = { id, queued: Some(id), listing: None, }
  true
}

///|
/// Queue a rescan for an open folder. Requests coalesce, including when an
/// invalidation occurs during another scan of the same folder.
pub fn Tree::refresh(self : Tree, path : String) -> Bool {
  guard self.folders.get(path) is Some(folder) && folder.queued is None else {
    return false
  }
  folder.queued = Some(self.serial_next())
  true
}

///|
/// Rescan an open folder and its open descendants after their path binding changes.
pub fn Tree::refresh_subtree(self : Tree, path : String) -> Unit {
  let prefix = path + "/"
  for candidate in self.folders.keys() {
    if path == "" || candidate == path || candidate.has_prefix(prefix) {
      ignore(self.refresh(candidate))
    }
  }
}

///|
/// Return the oldest queued scan. Call complete for every issued scan,
/// including a scan whose folder was collapsed while the scan was in flight.
pub fn Tree::next_scan(self : Tree) -> Scan? {
  guard self.active is None else { return None }
  let mut oldest : Scan? = None
  for path, folder in self.folders {
    if folder.queued is Some(ticket) &&
      !(oldest is Some(scan) && scan.ticket < ticket) {
      oldest = Some({ path, folder_id: folder.id, ticket, })
    }
  }
  if oldest is Some(scan) && self.folders.get(scan.path) is Some(folder) {
    folder.queued = None
  }
  self.active = oldest
  oldest
}

///|
fn normalize_listing(listing : Listing) -> Listing {
  let seen : Map[String, Bool] = Map([])
  let entries : Array[Entry] = []
  let mut truncated = listing.truncated
  if listing.entries.length() > MAX_ENTRIES {
    truncated = true
  }
  for entry in listing.entries[:listing.entries.length().min(MAX_ENTRIES)] {
    let name = entry.name
    if name == "" ||
      name == "." ||
      name == ".." ||
      name.contains("/") ||
      name.contains("\u0000") ||
      seen.contains(name) {
      truncated = true
      continue
    }
    seen[name] = true
    entries.push(entry)
  }
  entries.sort_by((a, b) => {
    match (a.kind, b.kind) {
      (Directory, Directory) => a.name.compare(b.name)
      (Directory, _) => -1
      (_, Directory) => 1
      _ => a.name.compare(b.name)
    }
  })
  { ..listing, entries, truncated, }
}

///|
/// Complete a scan and reconcile the visible subtree. Late results for a
/// collapsed or replaced folder are discarded.
pub fn Tree::complete(
  self : Tree,
  scan : Scan,
  result : Result[Listing, String],
) -> Bool {
  guard self.active is Some(active) &&
    active.ticket == scan.ticket &&
    active.path == scan.path else {
    return false
  }
  self.active = None
  guard self.folders.get(scan.path) is Some(folder) &&
    folder.id == scan.folder_id else {
    return false
  }
  let previous = folder.listing
  folder.listing = Some(result.map(normalize_listing))
  if previous is Some(Ok(listing)) {
    for entry in listing.entries {
      let path = child_path(scan.path, entry.name)
      match self.kind_at(path) {
        None => self.prune(path, false)
        Some(kind) =>
          if entry.kind == Directory && kind != Directory {
            self.prune(path, true)
          }
      }
    }
  }
  true
}

///|
fn Tree::append_rows(
  self : Tree,
  out : Array[Row],
  path : String,
  entry : Entry,
  depth : Int32,
  compact : Bool,
) -> Unit {
  let folder = self.folders.get(path)
  if compact &&
    depth > 0 &&
    folder
    is Some(
      {
        listing: Some(
          Ok(
            {
              entries: [{ kind: Directory, name, }],
              truncated: false,
              watch_error: None,
            },
          ),
        ),
        ..
      },
    ) {
    self.append_rows(
      out,
      child_path(path, name),
      { name: child_path(entry.name, name), kind: Directory, },
      depth,
      true,
    )
    return
  }
  let status = folder.map(f => {
    match f.listing {
      Some(Ok({ truncated, watch_error, .. })) =>
        Ready(truncated~, watch_error~)
      Some(Err(error)) => Failed(error)
      None => Loading
    }
  })
  out.push({ path, name: entry.name, kind: entry.kind, depth, folder: status, })
  if folder is Some({ listing: Some(Ok(listing)), .. }) {
    for child in listing.entries {
      self.append_rows(
        out,
        child_path(path, child.name),
        child,
        depth + 1,
        compact,
      )
    }
  }
}

///|
/// Depth-first snapshot of the visible rows, including the root.
pub fn Tree::rows(self : Tree, compact~ : Bool = false) -> Array[Row] {
  let rows = []
  self.append_rows(rows, "", { name: "", kind: Directory, }, 0, compact)
  rows
}

///|
/// Selection and reveal can address any directory represented by this row.
pub fn Row::covers(self : Row, path : String) -> Bool {
  self.path == path ||
  (
    path.length() > self.path.length() - self.name.length() &&
    self.path.has_prefix(path + "/") &&
    !path.has_suffix("/")
  )
}
