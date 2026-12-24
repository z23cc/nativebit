///|
pub type Value = (Int32) -> Double?

///|
pub(all) enum Curve {
  Natural
  Linear
  Step
}

///|
priv enum Kind {
  Line
  Area
  Bar
  Rule
  Dot
  Cell
  Grid
  Pie(Double)
  Arc(Double, Double, Double)
  RadialLine(Double)
  RadialGrid(Int32)
  Sankey(Array[Flow])
  Treemap((Int32) -> Int32?)
  Regions(Regions, ((Double) -> String)?)
}

///|
pub struct Mark {
  priv kind : Kind
  priv visible : Bool
  priv candle : Bool
  value : Value
  x : Value
  base : Value
  radius : Value
  color : ((Int32) -> @nb.Color)?
  priv themed : ((Int32, Bool) -> @nb.Color)?
  curve : Curve
  secondary : Bool
  stack : String?
  width : Double
}

///|
/// For cells, x and value are category indices. For bars, base and value are endpoints.
fn mark(
  kind : Kind,
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  base~ : Value = _ => Some(0),
  radius~ : Value = _ => Some(3),
  color? : (Int32) -> @nb.Color,
  curve~ : Curve = Linear,
  secondary~ : Bool = false,
  stack? : String,
  width~ : Double = 1.5,
) -> Mark {
  {
    kind,
    visible: true,
    candle: false,
    value,
    x,
    base,
    radius,
    color,
    themed: None,
    curve,
    secondary,
    stack,
    width,
  }
}

///|
pub fn grid() -> Mark {
  mark(Grid, _ => None, width=0.7)
}

///|
pub struct Plot {
  priv cache : (Array[Series], Int32, Array[Extent])?
  rows : Int32
  marks : Array[Mark]
  x : Scale
  y : Scale
  y2 : Scale
  align_ticks : Bool
  format_x : ((Double) -> String)?
  format_y : ((Double) -> String)?
  format_y2 : ((Double) -> String)?
  tooltip : (Selection) -> String
  label : ((Int32) -> String)?
}

///|
pub fn plot(
  rows : Int32,
  marks : Array[Mark],
  x~ : Scale = point(),
  y~ : Scale = linear(),
  y2~ : Scale = linear(),
  align_ticks~ : Bool = true,
  format_x? : (Double) -> String,
  format_y? : (Double) -> String,
  format_y2? : (Double) -> String,
  tooltip~ : (Selection) -> String = hit => hit.row.to_string(),
  label? : (Int32) -> String,
) -> Plot {
  {
    cache: None,
    rows: rows.max(0),
    marks,
    x: if x.kind is Point && !(y.kind is Band) && marks.any(m => m.kind is Bar) {
      band(reverse=x.reverse)
    } else {
      x
    },
    y,
    y2,
    align_ticks,
    format_x,
    format_y,
    format_y2,
    tooltip,
    label,
  }
}

///|
pub fn categorical(i : Int32, dark~ : Bool = false) -> @nb.Color {
  let rgb = @nb.Color::rgb
  let colors = if dark {
    [
      rgb(124, 185, 255),
      rgb(254, 211, 106),
      rgb(43, 177, 155),
      rgb(244, 157, 194),
      rgb(165, 135, 247),
      rgb(253, 132, 90),
      rgb(143, 211, 195),
      rgb(211, 177, 250),
    ]
  } else {
    [
      rgb(38, 91, 183),
      rgb(218, 129, 25),
      rgb(0, 123, 108),
      rgb(195, 66, 123),
      rgb(103, 72, 159),
      rgb(220, 87, 52),
      rgb(27, 151, 176),
      rgb(137, 98, 52),
    ]
  }
  colors[(i % 8 + 8) % 8]
}

///|
pub fn sequential(t : Double, dark~ : Bool = false) -> @nb.Color {
  let f = unit(t)
  let mix = (a : Double, b : Double) => (a + (b - a) * f).round().to_int()
  if dark {
    @nb.Color::rgb(mix(31, 133), mix(53, 225), mix(78, 255))
  } else {
    @nb.Color::rgb(mix(225, 18), mix(242, 68), mix(255, 153))
  }
}

///|
priv struct Sample {
  row : Int32
  x : Double
  y : Double
  base : Double
  r : Double
}

///|
priv struct Series {
  mut ordered : Bool
  index : Int32
  mark : Mark
  values : Array[Sample]
  group : Int32
}

///|
priv struct Extent {
  mut lo : Double
  mut hi : Double
}

///|
fn Extent::add(self : Extent, v : Double) -> Unit {
  self.lo = self.lo.min(v)
  self.hi = self.hi.max(v)
}

///|
fn Extent::pair(self : Extent) -> (Double, Double) {
  if self.lo > self.hi {
    (0, 1)
  } else {
    (self.lo, self.hi)
  }
}

///|
fn collect(p : Plot) -> (Array[Series], Int32, Array[Extent]) {
  let extents = Array::makei(3, _ => Extent::{
    lo: @double.infinity,
    hi: -@double.infinity,
  })
  let groups : Map[(Bool, String), Int32] = Map([])
  let stacks : Map[(Int32, Int32, Bool), Double] = Map([])
  let mut count = 0
  let series = []
  for index, m in p.marks {
    if !m.visible {
      continue
    }
    let axis = if m.secondary { 2 } else { 1 }
    let mut group = count
    if m.kind is Bar {
      if m.stack is Some(name) {
        let k = (m.secondary, name)
        if groups.get(k) is Some(g) {
          group = g
        } else {
          groups[k] = count
          count += 1
        }
      } else {
        count += 1
      }
    }
    let values = []
    series.push(Series::{ ordered: true, index, mark: m, values, group, })
    if m.kind
      is (Grid
      | Pie(_)
      | Arc(_, _, _)
      | RadialLine(_)
      | RadialGrid(_)
      | Sankey(_)
      | Treemap(_)
      | Regions(_, _)) {
      continue
    }
    for i in 0..<p.rows {
      guard (m.x)(i) is Some(x) &&
        finite(x) &&
        (m.value)(i) is Some(v) &&
        finite(v) else {
        continue
      }
      let mut y = v
      let mut base = 0.0
      if m.kind is Bar && m.stack is Some(_) {
        let k = (group, i, v < 0)
        base = stacks.get(k).unwrap_or(0)
        y = v + base
        if !finite(y) {
          continue
        }
        stacks[k] = y
      } else if m.kind is (Area | Bar | Rule) {
        guard (m.base)(i) is Some(b) && finite(b) else { continue }
        base = b
      }
      let r = if m.kind is (Dot | Bar | Cell) {
        (m.radius)(i).unwrap_or(0)
      } else {
        0.0
      }
      if m.kind is Dot && (!finite(r) || r <= 0) {
        continue
      }
      extents[0].add(x)
      extents[axis].add(y)
      if m.kind is (Area | Bar | Rule) {
        extents[axis].add(base)
      }
      if values.last() is Some(prev) && prev.x > x {
        series[series.length() - 1].ordered = false
      }
      values.push(Sample::{
        row: i,
        x,
        y,
        base,
        r: if finite(r) {
          r.max(0)
        } else {
          0
        },
      })
    }
  }
  (series, count.max(1), extents)
}

///|
/// Keep the series in its color and selection slot when hiding it.
pub fn Mark::shown(self : Mark, visible : Bool) -> Mark {
  { ..self, visible, }
}

///|
#derive(Eq, Debug, Hash)
pub(all) struct Selection {
  mark : Int32
  row : Int32
}

///|
pub fn line(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  color? : (Int32) -> @nb.Color,
  width~ : Double = 1.5,
  curve~ : Curve = Linear,
  secondary~ : Bool = false,
) -> Mark {
  mark(Line, value, x~, color?, width~, curve~, secondary~)
}

///|
pub fn area(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  base~ : Value = _ => Some(0),
  color? : (Int32) -> @nb.Color,
  curve~ : Curve = Linear,
  secondary~ : Bool = false,
) -> Mark {
  mark(Area, value, x~, base~, color?, curve~, secondary~)
}

///|
pub fn bar(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  base~ : Value = _ => Some(0),
  color? : (Int32) -> @nb.Color,
  radius~ : Value = _ => Some(3),
  secondary~ : Bool = false,
  stack? : String,
) -> Mark {
  mark(Bar, value, x~, base~, color?, radius~, secondary~, stack?)
}

///|
pub fn rule(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  base~ : Value = _ => Some(0),
  color? : (Int32) -> @nb.Color,
  width~ : Double = 1.5,
  secondary~ : Bool = false,
) -> Mark {
  mark(Rule, value, x~, base~, color?, width~, secondary~)
}

///|
pub fn dot(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  color? : (Int32) -> @nb.Color,
  radius~ : Value = _ => Some(3),
  secondary~ : Bool = false,
) -> Mark {
  mark(Dot, value, x~, color?, radius~, secondary~)
}

///|
pub fn cell(
  value : Value,
  x~ : Value = i => Some(i.to_double()),
  color? : (Int32) -> @nb.Color,
  radius~ : Value = _ => Some(3),
) -> Mark {
  mark(Cell, value, x~, color?, radius~)
}

///|
pub fn pie(
  value : Value,
  hole~ : Double = 0,
  color? : (Int32) -> @nb.Color,
) -> Mark {
  mark(Pie(hole), value, color?)
}

///|
pub fn arc(
  start : Double,
  end : Double,
  hole~ : Double = 0,
  color? : (Int32) -> @nb.Color,
) -> Mark {
  mark(Arc(start, end, hole), _ => None, color?)
}

///|
pub fn radial_line(
  value : Value,
  maximum~ : Double = 1,
  color? : (Int32) -> @nb.Color,
  width~ : Double = 1.5,
) -> Mark {
  mark(RadialLine(maximum), value, color?, width~)
}

///|
pub fn radial_grid(levels~ : Int32 = 4) -> Mark {
  mark(RadialGrid(levels), _ => None)
}
