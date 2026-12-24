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

const Base = Intl.DateTimeFormat;
let opens = 0;
try {
  Intl.DateTimeFormat = class extends Base { constructor(...args) { super(...args); opens++; } };
  const start = performance.now();
  for (let i=0;i<200;i++) assert.ok(Math.abs(host.zone_offset("Europe/Paris",1767283200+3600*i)) < 86400);
  console.log("Intl 200 conversions",performance.now()-start,"ms");
  assert.equal(opens,1);
} finally { Intl.DateTimeFormat = Base; }
