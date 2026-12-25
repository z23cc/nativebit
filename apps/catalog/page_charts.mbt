///|
fn charts_page(d : Demo, sc : @signal.Scope, page : @signal.NodeHandle) -> Unit {
  let ui = d.ui
  let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  let visits : Array[Double] = [42, 68, 57, 89, 72, 96, 84]
  let orders : Array[Double] = [18, 24, 21, 35, 31, 28, 37]
  let dark = () => ui.palette.get().bg_surface.g() < 128
  let visitors : @charts.Value = i => Some(visits[i])
  let sales : @charts.Value = i => Some(orders[i])
  let day = (x : Double) => days[x.to_int()]
  let integer = (x : Double) => x.to_int().to_string()
  let readout = (i : Int32) => days[i] + " · " + integer(visits[i]) + " visits"
  let show = sc.signal(true)
  let appear = @charts.AppearScope::new()
  d.section(
    sc,
    page,
    "Visits this week",
    "Move over the chart or use the arrow keys. Escape clears the value.",
    body => {
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          let blue = _ => @charts.categorical(0, dark=dark())
          let marks = [
            @charts.grid(),
            @charts.area(visitors, curve=Natural, color=blue),
            @charts.line(visitors, curve=Natural, color=blue, width=2.5),
          ]
          marks.push(
            @charts.line(
              sales,
              color=_ => @charts.categorical(2, dark=dark()),
              width=2,
            ).shown(show.get()),
          )
          @charts.plot(7, marks, format_x=day, format_y=integer, tooltip=hit => {
            let i = hit.row
            if show.get() {
              readout(i) + " · " + integer(orders[i]) + " orders"
            } else {
              readout(i)
            }
          })
        },
        alt="Visits peaked Saturday at 96",
        key=3021UL,
        height=192,
        motion=ui.driver.surface_ext(),
        appear_scope=appear,
        appear_key="visits-week",
      )
      |> ignore
      let row = d.line(sc, body)
      @charts.legend(ui, sc, row, 3022UL, "Visits", () => {
        @charts.categorical(0, dark=dark())
      })
      |> ignore
      @charts.legend(
        ui,
        sc,
        row,
        3023UL,
        "Orders",
        () => @charts.categorical(2, dark=dark()),
        visible=() => show.get(),
        toggle=v => show.set(v),
      )
      |> ignore
    },
  )
  d.section(sc, page, "Daily orders", "Canvas · weekday labels rotated 45°", body => {
    let labels = @graphics.text_cache(ui.driver)
    let week = [
      "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
    ]
    @graphics.drawing(
      ui,
      sc,
      body,
      (canvas, w, h) => {
        let palette = ui.palette.get()
        let step = (w - 38) / 7
        let width = (step * 0.65).min(54)
        let base = h - 66
        for i, n in orders {
          let x = 38.0 + (i.to_double() + 0.5) * step
          let height = n * 2
          let bar = @vector.Path::new()
          bar.round_rect(
            { x: x - width / 2, y: base - height, w: width, h: height, },
            5,
            5,
            1,
            1,
          )
          canvas.fill(
            bar,
            Solid(@charts.categorical(if n == 37 { 2 } else { 0 }, dark=dark())),
          )
          let value = labels.measure(integer(n), size=12, weight=600) catch {
            _ => continue
          }
          canvas.text(
            value,
            x,
            base - height - 6,
            Solid(palette.text_primary),
            anchor=Middle,
          )
          let name = labels.measure(week[i], size=12) catch { _ => continue }
          canvas.save()
          canvas.transform(
            @vector.Affine::translate(x + 3, base + 14).multiply(
              @vector.Affine::rotate(-0.7853981634),
            ),
          )
          canvas.text(name, 0, 0, Solid(palette.text_primary), anchor=End)
          canvas.restore()
        }
      },
      alt="Orders from Monday through Sunday: 18, 24, 21, 35, 31, 28, 37",
      layout=@engine.LayoutStyle::default().with_h(Pt(164)),
    )
    |> ignore
  })
  d.section(sc, page, "Order mix", "Stacked bars · online and in store", body => {
    @charts.chart(
      ui,
      sc,
      body,
      () => {
        @charts.plot(
          7,
          [
            @charts.grid(),
            @charts.bar(sales, stack="sales"),
            @charts.bar(i => Some(visits[i] - orders[i]), stack="sales"),
          ],
          x=@charts.band(max_width=48),
          format_x=day,
          format_y=integer,
          tooltip=hit => readout(hit.row),
        )
      },
      alt="Daily orders by channel",
      height=148,
    )
    |> ignore
  })
  d.section(
    sc,
    page,
    "Activity",
    "Heatmap · darker blues in light mode mean more activity.",
    body => {
      let hours = ["8 am", "10 am", "Noon", "2 pm", "4 pm", "6 pm", "8 pm"]
      let intensity = (i : Int32) => {
        ((i * 17 + i / 7 * 13) % 23).to_double() / 22
      }
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          @charts.heatmap(
            49,
            days,
            hours,
            i => Some((i % 7).to_double()),
            i => Some((i / 7).to_double()),
            i => Some(intensity(i)),
            dark=dark(),
          ).describe(hit => {
            let i = hit.row
            days[i % 7] +
            " " +
            hours[i / 7] +
            " · " +
            integer(intensity(i) * 100) +
            "%"
          })
        },
        alt="Activity by day and hour",
        height=174,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Share and reach",
    "Donut and radar · visits by weekday",
    body => {
      let row = ui.surface(sc, body, layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        gap: 12,
      })
      for
        p in [
          @charts.pie_chart(7, visitors, hole=0.58),
          @charts.radar_chart(7, visitors, maximum=100),
        ] {
        let box = ui.surface(sc, row, layout={
          ..@engine.LayoutStyle::default().with_w(Pt(0)),
          flex_grow: 1,
        })
        @charts.chart(
          ui,
          sc,
          box,
          () => p.describe(hit => readout(hit.row), label=i => days[i]),
          alt="Weekly visits, highest Saturday",
          height=164,
        )
        |> ignore
      }
    },
  )
  d.section(
    sc,
    page,
    "Traffic sources",
    "Sankey · search and referrals to sign-ups and purchases",
    body => {
      let names = ["Search", "Referral", "Website", "Sign-up", "Purchase"]
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          @charts.sankey(5, [
            { source: 0, target: 2, value: 65, },
            { source: 1, target: 2, value: 35, },
            { source: 2, target: 3, value: 57, },
            { source: 2, target: 4, value: 43, },
          ]).describe(hit => names[hit.row], label=i => names[i])
        },
        alt="Search contributes 65% of visits",
        height=126,
      )
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "Sales by region",
    "Treemap · each tile represents a market",
    body => {
      let names = ["North", "West", "Central", "East", "South"]
      let values : Array[Double] = [34, 17, 13, 28, 8]
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          @charts.treemap(7, i => if i < 5 { Some(values[i]) } else { None }, parent=i => {
            if i >= 5 {
              None
            } else if i < 3 {
              Some(5)
            } else {
              Some(6)
            }
          }).describe(
            hit => names[hit.row] + " · " + integer(values[hit.row]) + "%",
            label=i => names[i],
          )
        },
        alt="Sales by region, North leads at 34%",
        height=116,
      )
      |> ignore
    },
  )
  d.section(sc, page, "本周访问量", "每天的访问次数", parent => {
    let counts = sc.signal([1200000.0, 2500000.0, 1900000.0, 3400000.0])
    let day = ["周一", "周二", "周三", "周四"]
    let selected : @signal.Signal[@charts.Selection?] = sc.signal(None)
    @charts.chart(
      ui,
      sc,
      parent,
      () => {
        let data = counts.get()
        let value : @charts.Value = i => data.get(i)
        @charts.plot(
          data.length(),
          [@charts.grid(), @charts.line(value, curve=Natural)],
          format_x=x => day[x.to_int()],
          format_y=y => y.to_int().to_string(),
          tooltip=hit => {
            day[hit.row] + "，" + data[hit.row].to_int().to_string() + " 次"
          },
        )
      },
      alt="本周访问量，周四最高",
      height=180,
      on_hover=hit => selected.set(hit),
    )
    |> ignore
  })
  strokes_section(d, sc, page)
  d.section(
    sc,
    page,
    "联动图表",
    "拖选时段放大，拖动平移。按住 Shift 再拖选，按 0 复位。",
    body => {
      let range : @signal.Signal[(Double, Double)?] = sc.signal(None)
      for channel in 0..<2 {
        let value = (i : Int32) => {
          let t = i.to_double() / 6
          45.0 +
          24.0 * @math.sin(t + channel.to_double()) +
          9.0 * @math.sin(t * 4)
        }
        let title = if channel == 0 { "进站人数" } else { "出站人数" }
        ui.text(sc, body, () => title, size=13, color=p => p.text_primary)
        |> ignore
        @charts.chart(
          ui,
          sc,
          body,
          () => {
            let color = @charts.categorical(channel * 2, dark=dark())
            let read : @charts.Value = i => Some(value(i))
            @charts.plot(
              61,
              [
                @charts.grid(),
                @charts.area(read, color=_ => color),
                @charts.line(read, color=_ => color, width=2),
              ],
              format_x=i => integer(i) + "分",
              format_y=integer,
              tooltip=s => title + " " + integer(value(s.row)),
            )
          },
          alt=title,
          domain=() => range.get(),
          on_domain=r => range.set(r),
          height=112,
        )
        |> ignore
      }
      ui.button(sc, body, 30291UL, () => "显示完整时段", () => {
        range.set(None)
      })
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "导出图表",
    "复制图形与文字，粘贴到文档或绘图工具。",
    body => {
      let mut latest : @charts.Frame? = None
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          @charts.plot(
            7,
            [@charts.grid(), @charts.bar(sales)],
            format_x=day,
            format_y=integer,
          )
        },
        alt="每日订单",
        height=135,
        on_frame=f => latest = f,
      )
      |> ignore
      let row = d.line(sc, body)
      let result = sc.signal("")
      let done = (ok : Bool) => {
        result.set(if ok { "已复制" } else { "无法复制" })
      }
      ui.button(sc, row, 30292UL, () => "复制 SVG", () => {
        if latest is Some(f) {
          ui.driver.request_copy(f.svg(), r => done(r is Done))
        }
      })
      |> ignore
      ui.button(sc, row, 30293UL, () => "复制 PNG", () => {
        if latest is Some(f) {
          let bytes = f.png(@graphics.text_cache(ui.driver), scale=2) catch {
            _ => return done(false)
          }
          ui.driver.copy_data(Png(bytes), r => done(r is Done))
        }
      })
      |> ignore
      ui.text(sc, body, () => result.get(), size=12, color=p => p.text_muted)
      |> ignore
    },
  )
  d.section(
    sc,
    page,
    "分区着色",
    "示例港区的日均客流。移动指针或按方向键查看各区。",
    body => {
      let names = ["北湾", "港西", "旧城", "东丘", "南站", "新港"]
      let volume = [25.0, 14.0, 52.0, 37.0, 68.0, 41.0]
      let rings : Array[Json] = [
        [[0, 3], [1, 5], [4, 6], [5, 4], [3, 3], [0, 3]],
        [[0, 3], [3, 3], [2, 1], [0, 2], [0, 3]],
        [[3, 3], [5, 4], [6, 2], [5, 1], [2, 1], [3, 3]],
        [[4, 6], [7, 5], [9, 3], [6, 2], [5, 4], [4, 6]],
        [[2, 1], [5, 1], [6, 2], [7, 0], [4, -1], [2, 1]],
        [[6, 2], [9, 3], [10, 1], [7, 0], [6, 2]],
      ]
      let features = rings.map(r => {
        (
          {
            "type": "Feature",
            "geometry": { "type": "Polygon", "coordinates": [r] },
          } : Json)
      })
      let geo = try! @charts.regions({
        "type": "FeatureCollection",
        "features": Json::array(features),
      })
      @charts.chart(
        ui,
        sc,
        body,
        () => {
          geo
          .map_chart(i => volume.get(i), format=integer)
          .describe(
            s => names[s.row] + " · " + integer(volume[s.row]) + " 万人",
            label=i => names[i],
          )
        },
        alt="各区客流，南站最多",
        height=220,
      )
      |> ignore
    },
  )
}
