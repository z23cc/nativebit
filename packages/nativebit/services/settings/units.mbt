///|
/// Uk has miles and pints beside kilograms and Celsius.
#derive(Eq, Debug)
pub(all) enum Measure {
  Metric
  Us
  Uk
}

///|
#derive(Eq, Debug)
pub(all) enum Temperature {
  Celsius
  Fahrenheit
}

///|
#derive(Eq, Debug)
pub struct Units {
  measure : Measure
  temperature : Temperature
}

///|
/// What the user chose in the system. Where the system has no such setting,
/// the custom of the region (CLDR), which follows a change of the region.
pub fn Source::units(self : Source, sc : @signal.Scope) -> @signal.Memo[Units] {
  let region = sc.signal(self.current.region)
  sc.on_cleanup((self.changes().listen)(s => region.set(s.region)))
  let id = self.serial
  let measure = self.measure.watch(sc, id)
  let temperature = self.temperature.watch(sc, id)
  sc.memo(() => {
    let region = region.get()
    {
      measure: measure
      .get()
      .unwrap_or(
        match region {
          "US" | "LR" => Us
          "GB" | "MM" => Uk
          _ => Metric
        },
      ),
      temperature: temperature
      .get()
      .unwrap_or(
        if region is ("US" | "BS" | "BZ" | "KY" | "PR" | "PW") {
          Fahrenheit
        } else {
          Celsius
        },
      ),
    }
  })
}

///|
/// For hosts and tests. None leaves the value to the region.
pub fn Source::publish_units(
  self : Source,
  measure : Measure?,
  temperature : Temperature?,
) -> Unit {
  self.measure.publish(measure)
  self.temperature.publish(temperature)
}
