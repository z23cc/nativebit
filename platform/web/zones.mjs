const zones = new Map();
export const zoneImports = {
  zone_offset(timeZone, seconds) {
    try {
      let formatter = zones.get(timeZone);
      if (!formatter) {
        formatter = new Intl.DateTimeFormat("en-US", {timeZone, timeZoneName: "longOffset"});
        if (zones.size >= 16) zones.delete(zones.keys().next().value);
        zones.set(timeZone, formatter);
      }
      const token = formatter.formatToParts(seconds * 1000).find(p => p.type === "timeZoneName")?.value;
      if (token === "GMT") return 0;
      const m = /^GMT([+-])(\d\d):(\d\d)(?::(\d\d))?$/.exec(token);
      return m ? (m[1] === "-" ? -1 : 1) * (3600*m[2] + 60*m[3] + +(m[4] || 0)) : 1000001;
    } catch (e) { return e instanceof RangeError ? 1000000 : 1000001; }
  }
};
