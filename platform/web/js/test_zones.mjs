import assert from "node:assert/strict";
import {zoneImports as host} from "../zones.mjs";

for (const timeZone of ["Asia/Kathmandu", "America/New_York", "UTC"]) {
  for (const t of [1767283200, 1782921600]) {
    const formatted = new Intl.DateTimeFormat("en-GB", {timeZone, timeStyle:"medium"});
    assert.equal(formatted.format(1000*t),
      new Date(1000*(t+host.zone_offset(timeZone,t))).toISOString().slice(11,19));
  }
}
assert.equal(host.zone_offset("Invalid/Zone",0),1000000);
