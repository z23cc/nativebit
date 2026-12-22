///|
pub(all) enum ScanEvent {
  Waiting
  Found(String, DocumentFile)
  Finished(scanned~ : Int32, skipped~ : Int32, truncated~ : Bool)
  Failed
}

///|
priv type ScanHandle

///|
#borrow(root, query, outcome)
extern "c" fn scan_start_native(
  root : Bytes,
  query : Bytes,
  outcome : FixedArray[Int32],
) -> ScanHandle = "nb_scan_start"

///|
#borrow(handle, outcome, signature)
extern "c" fn scan_poll_native(
  handle : ScanHandle,
  outcome : FixedArray[Int32],
  signature : FixedArray[UInt64],
) -> Bytes = "nb_scan_poll"

///|
#borrow(handle)
extern "c" fn scan_cancel_native(handle : ScanHandle) -> Unit = "nb_scan_cancel"

///|
/// A background recursive scan with one buffered match. Poll and dispose
/// from the UI thread. The worker does all directory access and matching.
pub struct ProjectScan {
  priv root : Bytes
  priv handle : ScanHandle
}

///|
/// Search for a nonempty, exact UTF-8 literal. The root must be a directory.
/// Hidden names, _build, node_modules, symlinks, non-text files, and files larger
/// than 128 KiB are skipped. There are limits of 4,096 entries, 1,024 file
/// attempts, 256 matches, and 12 directory levels below the root.
/// The process allows up to four active workers.
pub fn ProjectScan::start(
  root : String,
  query : String,
) -> ProjectScan raise DocumentError {
  guard root != "" && root.length() < 1024 && !root.contains("\u0000") else {
    raise InvalidPath
  }
  guard query != "" && !query.contains("\u0000") else { raise InvalidText }
  guard query.length() <= document_limit else { raise TooLarge }
  let root = @utf8.encode(root) + b"\x00"
  guard root.length() <= 1024 else { raise InvalidPath }
  let query = @utf8.encode(query)
  guard query.length() <= document_limit else { raise TooLarge }
  let outcome = FixedArray::make(1, 0)
  let handle = scan_start_native(root, query, outcome)
  guard outcome[0] == 0 else { raise Io(os_error(outcome[0])) }
  { root, handle, }
}

///|
/// Return at most one match and never wait for the worker. The relative path
/// and document in a match identify the snapshot read during the scan.
/// Finished counts evaluated text files and skipped entries. A cutoff sets
/// truncated. Root I/O failures and polling after disposal return Failed.
pub fn ProjectScan::poll(self : ProjectScan) -> ScanEvent {
  let outcome = FixedArray::make(4, 0)
  let signature = FixedArray::make(document_signature_words, 0UL)
  let packet = scan_poll_native(self.handle, outcome, signature)
  match outcome[0] {
    0 => Waiting
    1 => {
      let end = outcome[1]
      let path = @utf8.decode(packet[:end]) catch { _ => return Failed }
      let document = document_from_snapshot(
        self.root,
        packet[:end].to_owned() + b"\x00",
        packet[end:].to_owned(),
        signature,
      ) catch {
        _ => return Failed
      }
      Found(path, document)
    }
    2 =>
      Finished(
        scanned=outcome[1],
        skipped=outcome[2],
        truncated=outcome[3] != 0,
      )
    _ => Failed
  }
}

///|
/// Cancel without joining the worker. A filesystem call already in progress
/// can finish before its worker releases descriptors. Calling twice is safe.
pub fn ProjectScan::dispose(self : ProjectScan) -> Unit {
  scan_cancel_native(self.handle)
}
