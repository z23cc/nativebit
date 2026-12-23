///|
pub fn line_chart(rows : Int32, value : Value, curve~ : Curve = Linear) -> Plot {
  plot(rows, [grid(), mark(Line, value, curve~)])
}

///|
pub fn area_chart(rows : Int32, value : Value, curve~ : Curve = Linear) -> Plot {
  plot(rows, [
    grid(),
    mark(Area, value, curve~),
    {
      ..mark(Line, value, curve~),
      themed: Some((_, dark) => categorical(0, dark~)),
    },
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
  let color = (i : Int32, dark : Bool) => {
    if opening(i).unwrap_or(0) > closing(i).unwrap_or(0) {
      categorical(3, dark~)
    } else {
      categorical(2, dark~)
    }
  }
  plot(
    rows,
    [
      grid(),
      { ..mark(Rule, high, base=low), themed: Some(color), },
      {
        ..mark(Bar, closing, base=opening, radius=_ => Some(0)),
        candle: true,
        themed: Some(color),
      },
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
  dark? : Bool,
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
    [
      {
        ..mark(Cell, valid, x~),
        themed: Some((i, theme) => {
          sequential(value(i).unwrap_or(0), dark=dark.unwrap_or(theme))
        }),
      },
    ],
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

///|
/// Give a preset the same app-defined tooltip and AX value as a custom plot.
pub fn Plot::describe(
  self : Plot,
  tooltip : (Selection) -> String,
  label? : (Int32) -> String,
) -> Plot {
  { ..self, tooltip, label: if label is Some(_) { label } else { self.label }, }
}
