///|
#derive(Debug, Eq)
pub(all) suberror ZoneError {
  InvalidName
  UnknownZone
  Unsupported
  BadFile
  OutOfRange
}

///|
pub enum Resolution {
  Gap
  Unique(Int64)
  Fold(Int64, Int64)
}

///|
pub struct Zoned {
  civil : @widgets.CalendarDateTime
  offset_seconds : Int32
}

///|
struct Zone {
  offset : (Int64) -> Int32 raise ZoneError
  offsets : Array[Int32]
}

///|
pub fn valid_name(name : String) -> Bool {
  !name.is_empty() &&
  name.length() <= 255 &&
  name
  .split("/")
  .all(part => {
    !part.is_empty() &&
    part
    .iter()
    .all(c => c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9' | '_' | '-' | '+'))
  })
}

///|
fn jan(year : Int32) -> Int32 {
  let y = year - 1
  365 * y + y / 4 - y / 100 + y / 400 - 719162
}

///|
fn day(d : @widgets.CalendarDate) -> Int32 {
  let days = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
  jan(d.year) +
  days[d.month - 1] +
  d.day -
  1 +
  (if d.month > 2 && jan(d.year + 1) - jan(d.year) == 366 { 1 } else { 0 })
}

///|
fn year(days : Int32) -> Int32 {
  let mut lo = 1
  let mut hi = 10000
  while lo + 1 < hi {
    let mid = (lo + hi) / 2
    if jan(mid) <= days {
      lo = mid
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn civil(t : Int64) -> @widgets.CalendarDateTime raise ZoneError {
  guard t >= -62135596800L && t < 253402300800L else { raise OutOfRange }
  let s = ((t % 86400L + 86400L) % 86400L).to_int()
  let days = ((t - s.to_int64()) / 86400L).to_int()
  let y = year(days)
  for m = 12; m > 0; m = m - 1 {
    let first = @widgets.CalendarDate::new(y, m, 1).unwrap()
    if day(first) <= days {
      let date = @widgets.CalendarDate::new(y, m, days - day(first) + 1).unwrap()
      let time = @widgets.TimeOfDay::new(s / 3600, s / 60 % 60, second=s % 60).unwrap()
      return { date, time, }
    }
  }
  raise OutOfRange
}

///|
/// Input and resolved instants are whole Unix seconds.
pub fn Zone::at(self : Zone, t : Int64) -> Zoned raise ZoneError {
  guard t >= -62135700000L && t <= 253402400000L else { raise OutOfRange }
  let offset_seconds = (self.offset)(t)
  { civil: civil(t + offset_seconds.to_int64()), offset_seconds, }
}

///|
pub fn Zone::resolve(
  self : Zone,
  value : @widgets.CalendarDateTime,
) -> Resolution raise ZoneError {
  let t = value.time
  let wall = day(value.date).to_int64() * 86400L +
    (t.hour * 3600 + t.minute * 60 + t.second).to_int64()
  let candidates = self.offsets.copy()
  // API-only providers expose offsets, not transition tables. Sample both sides.
  if candidates.is_empty() {
    for shift in [-172800L, 0L, 172800L] {
      candidates.push((self.offset)(wall + shift))
    }
  }
  let mut result = Gap
  for offset in candidates {
    let instant = wall - offset.to_int64()
    if (self.offset)(instant) == offset {
      match result {
        Gap => result = Unique(instant)
        Unique(first) if first != instant =>
          result = Fold(first.min(instant), first.max(instant))
        _ => ()
      }
    }
  }
  result
}

///|
/// Build a zone from an operating system query. Sentinel 1000000 means unknown.
pub fn provider(
  name : String,
  query : (String, Double) -> Int32,
) -> Zone raise ZoneError {
  guard valid_name(name) else { raise InvalidName }
  fn offset(t : Int64) -> Int32 raise ZoneError {
    let n = query(name, t.to_double())
    if n == 1000000 {
      raise UnknownZone
    }
    guard n >= -89999 && n <= 93599 else { raise Unsupported }
    n
  }
  offset(0L) |> ignore
  { offset, offsets: [], }
}
