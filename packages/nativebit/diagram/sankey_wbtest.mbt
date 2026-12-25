///|
fn sankey_of(source : String) -> Sankey raise Refused {
  read_sankey(Reader::new(source))
}

///|
fn sankey_refused(source : String) -> Bool {
  let _ = sankey_of(source) catch { _ => return true }
  false
}

///|
fn check_sankey_layout(source : String) -> Placed raise {
  let s = sankey_of(source) catch { _ => fail("refused: " + source) }
  let d = s.diagram(in_english)
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes) catch { _ => fail("place refused: " + source) }
  assert_eq(placed.boxes.length(), s.nodes.length())
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(
    placed.width > 0.0 &&
    placed.width < 1.0e6 &&
    placed.height > 0.0 &&
    placed.height < 1.0e6,
  )
  for b in placed.boxes {
    assert_true(
      b.x >= 0.0 &&
      b.y >= 0.0 &&
      b.w > 0.0 &&
      b.h > 0.0 &&
      b.x + b.w <= placed.width + 0.01 &&
      b.y + b.h <= placed.height + 0.01,
    )
  }
  // No two bars in the same column or across columns meet.
  for i, a in placed.boxes {
    for b in placed.boxes[i + 1:] {
      assert_false(a.meets(b), msg="bars meet in: " + source)
    }
  }
  let label_boxes = placed.middles.mapi((i, m) => {
    let (w, h) = sizes[i]
    Box::{ x: m.0 - w / 2.0, y: m.1 - h / 2.0, w, h, }
  })
  for i, lb in label_boxes {
    assert_true(
      lb.x >= -0.01 &&
      lb.y >= -0.01 &&
      lb.x + lb.w <= placed.width + 0.01 &&
      lb.y + lb.h <= placed.height + 0.01,
      msg="label outside bounds: " + d.texts[i].text,
    )
    for b in placed.boxes {
      assert_false(lb.meets(b), msg="label meets bar: " + d.texts[i].text)
    }
    for j in (i + 1)..<label_boxes.length() {
      assert_false(
        lb.meets(label_boxes[j]),
        msg="labels overlap: '\{d.texts[i].text}' and '\{d.texts[j].text}'",
      )
    }
  }
  for l in s.links {
    assert_true(placed.boxes[l.from].x < placed.boxes[l.to].x)
  }
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    let bands = (placed.behind)(p)
    assert_eq(bands.length(), s.links.length())
    assert_true((placed.strokes)(p).is_empty())
    for st in bands {
      assert_true(st.width >= 1.0 && st.x0 < st.x3)
    }
  }
  placed
}

///|
let uk_energy_sankey : String =
  #|sankey-beta
  #|
  #|%% source,target,value
  #|Electricity grid,Over generation / exports,104.453
  #|Electricity grid,Heating and cooling - homes,113.726
  #|Electricity grid,H2 conversion,27.14
  #|Electricity grid,Industry,342.165
  #|Electricity grid,Road transport,37.797
  #|Electricity grid,Agriculture,4.412
  #|Electricity grid,Heating and cooling - commercial,40.858
  #|Electricity grid,Losses,56.691
  #|Electricity grid,Rail transport,7.863
  #|Electricity grid,Lighting & appliances - commercial,90.008
  #|Electricity grid,Lighting & appliances - homes,93.494
  #|Gas imports,Ngas,40.719
  #|Gas reserves,Ngas,82.233
  #|Gas,Heating and cooling - homes,193.026
  #|Gas,Losses,2.44
  #|Gas,Thermal generation,151.891
  #|Gas,Agriculture,2.096
  #|Gas,Industry,48.58
  #|Geothermal,Electricity grid,7.013
  #|H2 conversion,H2,20.897
  #|H2 conversion,Losses,6.242
  #|H2,Road transport,20.897
  #|Hydro,Electricity grid,6.995
  #|Liquid,Industry,121.066
  #|Liquid,International shipping,128.69
  #|Liquid,Road transport,135.835
  #|Liquid,Domestic aviation,14.458
  #|Liquid,International aviation,206.267
  #|Liquid,Agriculture,3.64
  #|Liquid,National navigation,33.218
  #|Liquid,Rail transport,4.413
  #|Marine algae,Bio-conversion,4.375
  #|Ngas,Gas,122.952
  #|Nuclear,Thermal generation,839.978
  #|Oil imports,Oil,504.287
  #|Oil reserves,Oil,107.703
  #|Oil,Liquid,611.99
  #|Other waste,Solid,56.587
  #|Other waste,Bio-conversion,77.81
  #|Pumped heat,Heating and cooling - homes,193.026
  #|Pumped heat,Heating and cooling - commercial,70.672
  #|Solar PV,Electricity grid,59.901
  #|Solar Thermal,Heating and cooling - homes,19.263
  #|Solar,Solar Thermal,19.263
  #|Solar,Solar PV,59.901
  #|Solid,Agriculture,0.882
  #|Solid,Thermal generation,400.12
  #|Solid,Industry,46.477
  #|Thermal generation,Electricity grid,525.531
  #|Thermal generation,Losses,787.129
  #|Thermal generation,District heating,79.329
  #|Tidal,Electricity grid,9.452
  #|UK land based bioenergy,Bio-conversion,182.01
  #|Wave,Electricity grid,19.013
  #|Wind,Electricity grid,289.366
  #|Agricultural 'waste',Bio-conversion,124.729
  #|Bio-conversion,Liquid,0.597
  #|Bio-conversion,Losses,26.862
  #|Bio-conversion,Solid,280.322
  #|Bio-conversion,Gas,81.144

///|
let sankey_real_examples : Array[String] = [
  // 1. Mermaid docs basic example with blank line
  "sankey-beta\n\nAgricultural 'waste',Bio-conversion,124.729\nBio-conversion,Liquid,0.597\nBio-conversion,Losses,26.862\nBio-conversion,Solid,280.322\nBio-conversion,Gas,81.144",
  // 2. Mermaid docs full 60-link UK energy diagram
   uk_energy_sankey,
  // 3. Mermaid docs commas in double quotes
   "sankey-beta\n\n\"Bio-conversion, liquid\",Liquid,0.597\n\"Bio-conversion, losses\",Losses,26.862",
  // 4. Mermaid docs escaped double quotes inside double quotes
   "sankey-beta\n\n\"Pumped \"\"heat\"\"\",\"Heating and cooling, \"\"homes\"\"\",193.026\n\"Pumped \"\"heat\"\"\",\"Heating and cooling, \"\"commercial\"\"\",70.672",
  // 5. Multiline quoted CSV field
   "sankey-beta\n\"Primary\nEnergy\",Grid,120\nGrid,\"Home\nUse\",95\nGrid,Loss,25",
  // 6. Plain `sankey` header alias
   "sankey\nSolar,Grid,10\nWind,Grid,20\nGrid,Homes,30",
  // 7. Frontmatter config (from corpus blocks.jsonl)
   "---\nconfig:\n  sankey:\n    showValues: false\n---\nsankey-beta\n\nSearchEngine,Homepage,100\nSocialMedia,Homepage,80\nDirectVisit,Homepage,60\nHomepage,Products,150\nHomepage,Blog,50\nHomepage,About,40\nProducts,Purchase,80\nProducts,Exit,70\nBlog,Products,30\nBlog,Exit,20",
  // 8. Init directive with linkColor and nodeAlignment
   "%%{init: {'sankey': {'linkColor': 'source', 'nodeAlignment': 'justify'}}}%%\nsankey-beta\nRevenue,Gross Profit,680\nRevenue,COGS,320\nGross Profit,Operating Profit,290\nGross Profit,R&D,210\nGross Profit,SG&A,180",
  // 9. SaaS income statement P&L
   "sankey-beta\nSubscriptions,Total Revenue,840\nServices,Total Revenue,160\nTotal Revenue,Gross Margin,750\nTotal Revenue,Hosting,150\nTotal Revenue,Support,100\nGross Margin,Net Income,220\nGross Margin,Engineering,280\nGross Margin,Sales,250",
  // 10. Cloud cost allocation across environments
   "sankey-beta\nCompute,Production,420\nCompute,Staging,90\nStorage,Production,180\nStorage,Backups,110\nNetwork,Production,75\nProduction,Checkout,310\nProduction,Search,240\nProduction,Analytics,125",
  // 11. E-commerce checkout funnel with drop-offs
   "sankey-beta\nLanding,Product View,1000\nLanding,Bounce,400\nProduct View,Cart,350\nProduct View,Browse Exit,650\nCart,Checkout,210\nCart,Abandoned,140\nCheckout,Paid,175\nCheckout,Payment Failed,35",
  // 12. Supply chain from raw materials to regional warehouses
   "sankey-beta\nMines,Smelter,500\nRecycled,Smelter,180\nSmelter,Sheet Mill,420\nSmelter,Wire Mill,260\nSheet Mill,North Hub,250\nSheet Mill,South Hub,170\nWire Mill,North Hub,110\nWire Mill,Export,150",
  // 13. Water balance diagram
   "sankey-beta\nRainfall,Reservoir,640\nAquifer,Treatment,210\nReservoir,Treatment,490\nReservoir,Evaporation,150\nTreatment,Municipal,460\nTreatment,Industrial,190\nTreatment,Leakage,50",
  // 14. Battery electric vehicle powertrain losses
   "sankey-beta\nWall Outlet,Charger,100\nCharger,Battery,92\nCharger,Charger Heat,8\nBattery,Inverter,88\nBattery,Internal Resistance,4\nInverter,Motor,84\nInverter,Switching Loss,4\nMotor,Wheels,76\nMotor,Motor Heat,8",
  // 15. Recruiting pipeline
   "sankey-beta\nReferrals,Screen,45\nInbound,Screen,180\nSourced,Screen,75\nScreen,Technical,90\nScreen,Archived,210\nTechnical,Onsite,32\nTechnical,Archived,58\nOnsite,Offer,12\nOnsite,Archived,20\nOffer,Joined,10\nOffer,Declined,2",
  // 16. API gateway routing and status codes
   "sankey-beta\nMobile,Gateway,620\nWeb,Gateway,480\nPartner,Gateway,150\nGateway,Auth Service,1250\nAuth Service,Orders API,700\nAuth Service,Catalog API,510\nAuth Service,401 Denied,40\nOrders API,200 OK,685\nOrders API,500 Error,15\nCatalog API,200 OK,508\nCatalog API,500 Error,2",
  // 17. Skip-column sink pushed to rightmost column (justify)
   "sankey-beta\nA,B,50\nB,C,30\nC,D,30\nA,EarlySink,20",
  // 18. Diamond reconvergence
   "sankey-beta\nSource,Left,60\nSource,Right,40\nLeft,Join,60\nRight,Join,40\nJoin,Out,100",
  // 19. Parallel duplicate links between same pair
   "sankey-beta\nPlant A,Hub,35\nPlant A,Hub,15\nHub,Store,50",
  // 20. Scientific notation and leading-dot decimals
   "sankey-beta\nAlpha,Beta,1.5e2\nAlpha,Gamma,.75\nBeta,Delta,1.5E+2\nGamma,Delta,7.5e-1",
  // 21. Quoted numeric values and spaces inside unquoted names
   "sankey-beta\nNorth Region , Central Hub ,\"125.50\"\nSouth Region , Central Hub ,\"74.50\"\nCentral Hub , Retail Delivery ,\"200\"",
  // 22. Zero-value standby link alongside active flow
   "sankey-beta\nPrimary,Load,100\nFailover,Load,0\nLoad,Output,100",
  // 23. Semicolons and apostrophes in node names
   "sankey-beta\nUnit A;1,Collector's Bus,42\nUnit B;2,Collector's Bus,58",
  // 24. HTML `<br/>` and entities in node names
   "sankey-beta\n\"Raw &amp; Clean<br/>Input\",Processor #35;1,80\nProcessor #35;1,Output,80",
  // 25. Chinese logistics flow
   "sankey-beta\n华东仓,干线运输,320\n华南仓,干线运输,240\n干线运输,同城配送,480\n干线运输,中转损耗,80",
  // 26. Right-to-left Arabic/Hebrew labels
   "sankey-beta\nالمصدر,الشبكة,90\nالشبكة,المنازل,70\nالشبكة,فاقد,20",
  // 27. Deep 6-stage pipeline
   "sankey-beta\nS1,S2,100\nS2,S3,95\nS3,S4,90\nS4,S5,85\nS5,S6,80\nS1,Loss,5\nS2,Loss,5\nS3,Loss,5\nS4,Loss,5\nS5,Loss,5",
  // 28. Wide fan-out (1 source to 14 targets with tiny and large flows)
   "sankey-beta\nBudget,Core,500\nBudget,T1,0.2\nBudget,T2,0.3\nBudget,T3,0.4\nBudget,T4,0.5\nBudget,T5,0.6\nBudget,T6,0.7\nBudget,T7,0.8\nBudget,T8,0.9\nBudget,T9,1.1\nBudget,T10,1.2\nBudget,T11,1.3\nBudget,T12,1.4\nBudget,T13,1.5",
  // 29. Wide fan-in (12 sources to 1 sink)
   "sankey-beta\nM1,Annual,12\nM2,Annual,15\nM3,Annual,18\nM4,Annual,14\nM5,Annual,21\nM6,Annual,25\nM7,Annual,22\nM8,Annual,19\nM9,Annual,24\nM10,Annual,28\nM11,Annual,31\nM12,Annual,35",
  // 30. Large values (billions)
   "sankey-beta\nTax,Treasury,4700000000\nBonds,Treasury,1300000000\nTreasury,Programs,6000000000",
  // 31. Asymmetric unbalanced node (node throughput > incoming or outgoing)
   "sankey-beta\nImport,Pool,40\nPool,Domestic,70\nPool,Export,30",
  // 32. Single link minimal Sankey
   "sankey-beta\nInput,Output,1",
]

///|
test "thirty-two real sankey diagrams lay out without overlapping labels or bars" {
  assert_eq(sankey_real_examples.length(), 32)
  for code in sankey_real_examples {
    check_sankey_layout(code) |> ignore
  }
}

///|
test "sankey reads CSV quotes, places sinks last, and formats flows" {
  let s = sankey_of(
    "sankey-beta\n\n\"Bio, conversion\",Liquid,0.597\n\"Say \"\"hi\"\"\",Losses,26.862\nLiquid,End,0.597",
  )
  assert_eq(s.nodes, [
    "Bio, conversion", "Liquid", "Say \"hi\"", "Losses", "End",
  ])
  assert_eq(s.cols, [0, 1, 0, 2, 2])
  let d = s.diagram(in_english)
  assert_eq(d.said, "Sankey diagram, 5 nodes, 3 links")
  assert_eq(d.texts[0].text, "Bio, conversion 0.6")
  assert_eq(d.texts[0].said, "Bio, conversion → Liquid: 0.6")
  assert_eq(d.texts[3].said, "Losses")
}

///|
test "sankey refuses cycles, malformed CSV, hostile sizes, and out-of-range numbers" {
  for
    bad in [
      "sankey-beta", "sankey-beta extra\nA,B,1", "sankey_other\nA,B,1", "sankey-beta\nA,A,5",
      "sankey-beta\nA,B,5\nB,A,3", "sankey-beta\nS,A,10\nA,B,5\nB,C,4\nC,A,2", "sankey-beta\nA,B,10\nC,D,5\nD,C,5",
      "sankey-beta\nA,B,-1", "sankey-beta\nA,B,0\nB,C,0", "sankey-beta\nA,B,abc",
      "sankey-beta\nA,B,10px", "sankey-beta\nA,B,1e300", "sankey-beta\nA,B", "sankey-beta\nA,B,1,2",
      "sankey-beta\n,B,1", "sankey-beta\nA,,1", "sankey-beta\n\"   \",B,1", "sankey-beta\n\"unclosed,B,1",
      "sankey-beta\nA, \"B\", 1", "sankey-beta\n\"A\" ,B,1",
    ] {
    assert_true(sankey_refused(bad), msg=bad)
  }
  // Hostile 1 MB input refuses immediately without hanging.
  let huge = "sankey-beta\n" + "NodeA,NodeB,1\n".repeat(80000)
  assert_true(huge.length() > 1000000)
  assert_true(sankey_refused(huge))
  // Node, link and label limits.
  let many_nodes = "sankey-beta\n" +
    Array::makei(251, i => "a\{i},b\{i},1").join("\n")
  assert_true(sankey_refused(many_nodes))
  let ok_links = "sankey-beta\n" + Array::makei(500, _ => "A,B,1").join("\n")
  assert_false(sankey_refused(ok_links))
  assert_true(sankey_refused(ok_links + "\nA,B,1"))
  let long_name = "sankey-beta\n" + "x".repeat(1001) + ",B,1"
  assert_true(sankey_refused(long_name))
}
