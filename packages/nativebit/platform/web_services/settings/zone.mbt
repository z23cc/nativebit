///|
fn offset(name : String, seconds : Double) -> Int32 = "host" "zone_offset"

///|
/// Install zoneImports from platform/web/zones.mjs in the host imports.
pub fn zone(name : String) -> @zone.Zone raise @zone.ZoneError {
  @zone.provider(name, offset)
}
