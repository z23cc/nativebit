export const zoneImports = {
  zone_offset(timeZone, seconds) {
    try {
      const token = new Intl.DateTimeFormat("en-US", {timeZone, timeZoneName: "longOffset"})
        .formatToParts(seconds * 1000).find(p => p.type === "timeZoneName")?.value;
      if (token === "GMT") return 0;
      const m = /^GMT([+-])(\d\d):(\d\d)(?::(\d\d))?$/.exec(token);
      return m ? (m[1] === "-" ? -1 : 1) * (3600*m[2] + 60*m[3] + +(m[4] || 0)) : 1000001;
    } catch (e) { return e instanceof RangeError ? 1000000 : 1000001; }
  }
};
