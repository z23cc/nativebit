///|
pub fn line_chart(rows : Int32, value : Value, curve~ : Curve = Linear) -> Plot {
  plot(rows, [grid(), mark(Line, value, curve~)])
}

///|
pub fn area_chart(rows : Int32, value : Value, curve~ : Curve = Linear) -> Plot {
  plot(rows, [
    grid(),
    mark(Area, value, curve~),
    mark(Line, value, curve~, color=_ => categorical(0)),
  ])
}

///|
pub fn bar_chart(
  rows : Int32,
  value : Value,
  horizontal~ : Bool = false,
) -> Plot {
  let marks = [grid(), mark(Bar, value)]
  if horizontal {
    plot(rows, marks, x=linear(), y=band())
  } else {
    plot(rows, marks, x=band())
  }
}

///|
pub fn scatter_chart(
  rows : Int32,
  x : Value,
  y : Value,
  radius~ : Value = _ => Some(3),
) -> Plot {
  plot(rows, [grid(), mark(Dot, y, x~, radius~)], x=linear())
}

///|
pub fn candlestick_chart(
  rows : Int32,
  opening : Value,
  high : Value,
  low : Value,
  closing : Value,
) -> Plot {
  let color = (i : Int32) => {
    if opening(i).unwrap_or(0) > closing(i).unwrap_or(0) {
      categorical(3)
    } else {
      categorical(2)
    }
  }
  plot(
    rows,
    [
      grid(),
      mark(Rule, high, base=low, color~),
      mark(Bar, closing, base=opening, color~, radius=_ => Some(0)),
    ],
    x=band(inner=0.35),
  )
}

///|
pub fn heatmap(
  rows : Int32,
  columns : Array[String],
  lines : Array[String],
  x : Value,
  y : Value,
  value : Value,
  dark~ : Bool = false,
) -> Plot {
  let valid = (i : Int32) => {
    if value(i) is Some(v) && finite(v) {
      y(i)
    } else {
      None
    }
  }
  plot(
    rows,
    [mark(Cell, valid, x~, color=i => sequential(value(i).unwrap_or(0), dark~))],
    x=band(categories=columns),
    y=band(categories=lines),
  )
}

///|
pub fn sparkline(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  source : () -> (Int32, Value),
  alt~ : String,
  height~ : Float = 32,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  chart(
    ui,
    sc,
    parent,
    () => {
      let (rows, value) = source()
      plot(rows, [mark(Line, value)])
    },
    alt~,
    height~,
    key~,
    interactive=false,
  )
}
