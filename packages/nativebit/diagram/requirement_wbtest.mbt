///|
fn req_of(source : String) -> Graph raise Refused {
  read_requirements(Reader::new(source))
}

///|
fn req_refused(source : String) -> Bool {
  let _ = req_of(source) catch { _ => return true }
  false
}

///|
fn check_req_layout(source : String) -> Unit raise {
  let g = req_of(source) catch { _ => fail("refused: " + source) }
  let d = g.diagram(in_english, kind="req")
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes) catch { _ => fail("place refused: " + source) }
  assert_eq(placed.middles.length(), sizes.length())
  let boxes : Array[(Int32, Box)] = []
  for i, mid in placed.middles {
    let (w, h) = sizes[i]
    guard w > 0.0 && h > 0.0 && d.texts[i].text != "" else { continue }
    let b : Box = { x: mid.0 - w / 2.0, y: mid.1 - h / 2.0, w, h, }
    assert_true(
      b.x >= -0.01 &&
      b.y >= -0.01 &&
      b.x + w <= placed.width + 0.01 &&
      b.y + h <= placed.height + 0.01,
      msg="label outside bounds: " + d.texts[i].text,
    )
    for prev in boxes {
      assert_false(
        prev.1.meets(b),
        msg="labels overlap: '\{d.texts[prev.0].text}' and '\{d.texts[i].text}'",
      )
    }
    boxes.push((i, b))
  }
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    ignore((placed.strokes)(p))
  }
}

///|
let full_mermaid_docs_req : String =
  #|requirementDiagram
  #|
  #|    requirement test_req {
  #|    id: 1
  #|    text: the test text.
  #|    risk: high
  #|    verifymethod: test
  #|    }
  #|
  #|    functionalRequirement test_req2 {
  #|    id: 1.1
  #|    text: the second test text.
  #|    risk: low
  #|    verifymethod: inspection
  #|    }
  #|
  #|    performanceRequirement test_req3 {
  #|    id: 1.2
  #|    text: the third test text.
  #|    risk: medium
  #|    verifymethod: demonstration
  #|    }
  #|
  #|    interfaceRequirement test_req4 {
  #|    id: 1.2.1
  #|    text: the fourth test text.
  #|    risk: medium
  #|    verifymethod: analysis
  #|    }
  #|
  #|    physicalRequirement test_req5 {
  #|    id: 1.2.2
  #|    text: the fifth test text.
  #|    risk: medium
  #|    verifymethod: analysis
  #|    }
  #|
  #|    designConstraint test_req6 {
  #|    id: 1.2.3
  #|    text: the sixth test text.
  #|    risk: medium
  #|    verifymethod: analysis
  #|    }
  #|
  #|    element test_entity {
  #|    type: simulation
  #|    }
  #|
  #|    element test_entity2 {
  #|    type: word doc
  #|    docRef: reqs/test_entity
  #|    }
  #|
  #|    element test_entity3 {
  #|    type: "test suite"
  #|    docRef: github.com/all_the_tests
  #|    }
  #|
  #|    test_entity - satisfies -> test_req2
  #|    test_req - traces -> test_req2
  #|    test_req - contains -> test_req3
  #|    test_req3 - contains -> test_req4
  #|    test_req4 - derives -> test_req5
  #|    test_req5 - refines -> test_req6
  #|    test_entity3 - verifies -> test_req5
  #|    test_req <- copies - test_entity2

///|
let req_real_examples : Array[String] = [
  // 1. Mermaid docs full canonical requirementDiagram example (all 6 requirement types, 3 elements, 7 relationships)
  full_mermaid_docs_req,
  // 2. Corpus blocks.jsonl Chinese login & encryption requirement diagram
   "requirementDiagram\n    requirement \"用户登录\" {\n        id: 1\n        text: \"系统应支持用户登录\"\n        risk: low\n        verifymethod: test\n    }\n    element \"登录页面\" {\n        type: interface\n    }\n    requirement \"数据加密\" {\n        id: 2\n        text: \"密码应加密存储\"\n        risk: high\n        verifymethod: inspection\n    }\n    \"用户登录\" - contains -> \"登录页面\"\n    \"用户登录\" - derives -> \"数据加密\"",
  // 3. Mermaid docs direction LR + classes + styles
   "requirementDiagram\n  direction LR\n  requirement \"Fast start\":::hot {\n    id: REQ-101\n    text: \"Cold start under 200 ms\"\n    risk: HIGH\n    verifyMethod: TEST\n  }\n  element bench {\n    type: benchmark\n    docref: bench/startup.mbt\n  }\n  bench - verifies -> \"Fast start\"\n  classDef hot fill:#fee,stroke:#c00,color:#500",
  // 4. Direction BT
   "requirementDiagram\n  direction BT\n  requirement parent_req {\n    id: 10\n    risk: medium\n  }\n  functionalRequirement child_req {\n    id: 10.1\n    verifymethod: demonstration\n  }\n  parent_req - contains -> child_req",
  // 5. Direction RL
   "requirementDiagram\n  direction RL\n  interfaceRequirement api_contract {\n    id: API-1\n    text: \"JSON-RPC 2.0 over HTTPS\"\n    risk: low\n    verifyMethod: inspection\n  }\n  element schema {\n    type: OpenAPI\n    docRef: api/openapi.yaml\n  }\n  schema - satisfies -> api_contract",
  // 6. Direction TB explicit
   "requirementDiagram\n  direction TB\n  designConstraint no_window {\n    id: DC-1\n    text: \"Headless snapshots never open a desktop window\"\n    risk: high\n    verifymethod: test\n  }\n  element catalog_mac {\n    type: binary\n    docref: apps/catalog_mac\n  }\n  catalog_mac - satisfies -> no_window",
  // 7. Reverse arrow `<-` for all 7 relationships
   "requirementDiagram\n  requirement r1 { id: 1 }\n  requirement r2 { id: 2 }\n  requirement r3 { id: 3 }\n  requirement r4 { id: 4 }\n  element e1 { type: mod }\n  r1 <- contains - r2\n  r2 <- derives - r3\n  r3 <- refines - r4\n  r1 <- satisfies - e1\n  r4 <- verifies - e1\n  r2 <- copies - r4\n  r3 <- traces - r1",
  // 8. Closing brace on the last field line
   "requirementDiagram\n  functionalRequirement \"Compact syntax\" {\n    id: 1.1\n    risk: LOW }\n  element runner { type: test }\n  runner - verifies -> \"Compact syntax\"",
  // 9. Semicolon-separated fields on one line
   "requirementDiagram\n  performanceRequirement throughput { id: P-1; text: \"10k msg/s\"; risk: medium; verifymethod: test }\n  element loadgen { type: tool; docref: tools/load }\n  loadgen - verifies -> throughput",
  // 10. `#` and `%` comments inside and outside blocks
   "requirementDiagram\n  # System safety section\n  % SysML import\n  physicalRequirement thermal {\n    # Max junction temp\n    id: PHY-04\n    text: \"Below 85 C at full load\"\n    risk: high\n    verifymethod: test\n  }",
  // 11. `accTitle`, `accDescr`, `title` and frontmatter
   "---\ntitle: Brake controller\n---\nrequirementDiagram\n  title Brake Controller Spec\n  accTitle: Brake requirements\n  accDescr { Braking latency and redundancy }\n  requirement stopping {\n    id: BRK-1\n    text: \"Engage within 15 ms\"\n    risk: high\n    verifymethod: demonstration\n  }",
  // 12. Multiple targets in `class` and `style` with quoted names
   "requirementDiagram\n  requirement \"Auth Token\" { id: A-1 }\n  requirement \"Refresh Token\" { id: A-2 }\n  element \"JWT Module\" { type: library }\n  \"JWT Module\" - satisfies -> \"Auth Token\"\n  \"JWT Module\" - satisfies -> \"Refresh Token\"\n  classDef sec fill:#eef,stroke:#339\n  class \"Auth Token\", \"Refresh Token\" sec\n  style \"JWT Module\" fill:#efe,stroke:#282",
  // 13. Multiple classes via `:::c1,c2`
   "requirementDiagram\n  requirement r1:::base,urgent {\n    id: U-1\n    risk: high\n  }\n  classDef base fill:#eee,stroke:#666\n  classDef urgent stroke:#d00,stroke-dasharray:4 2",
  // 14. Undeclared node referenced in relationship
   "requirementDiagram\n  requirement r1 {\n    id: 1\n    text: \"Core spec\"\n  }\n  external_suite - verifies -> r1",
  // 15. Empty requirement and empty element bodies
   "requirementDiagram\n  requirement bare_req {}\n  element bare_el {}\n  bare_el - traces -> bare_req",
  // 16. Colons inside quoted text and docRef URLs
   "requirementDiagram\n  requirement tls_req {\n    id: \"SEC:01\"\n    text: \"Allow only https:// and mailto: links\"\n    risk: high\n    verifymethod: test\n  }\n  element parser {\n    type: \"package\"\n    docref: \"https://example.org/specs/tls:v2\"\n  }\n  parser - satisfies -> tls_req",
  // 17. Automotive ISO 26262 ASIL decomposition
   "requirementDiagram\n  requirement SG_01 {\n    id: SG-01\n    text: \"Prevent unintended acceleration\"\n    risk: high\n    verifymethod: analysis\n  }\n  functionalRequirement FSR_01 {\n    id: FSR-01\n    text: \"Monitor pedal plausibility\"\n    risk: high\n    verifymethod: test\n  }\n  functionalRequirement FSR_02 {\n    id: FSR-02\n    text: \"Cut torque on sensor mismatch\"\n    risk: high\n    verifymethod: demonstration\n  }\n  SG_01 - derives -> FSR_01\n  SG_01 - derives -> FSR_02",
  // 18. Medical infusion pump requirements
   "requirementDiagram\n  requirement DoseAccuracy {\n    id: MED-10\n    text: \"Flow accuracy within 2 percent\"\n    risk: high\n    verifymethod: test\n  }\n  physicalRequirement MotorEncoder {\n    id: MED-11\n    text: \"Optical encoder 1024 PPR\"\n    risk: medium\n    verifymethod: inspection\n  }\n  designConstraint BatteryLife {\n    id: MED-12\n    text: \"Operate 8 hours on internal battery\"\n    risk: medium\n    verifymethod: demonstration\n  }\n  DoseAccuracy - contains -> MotorEncoder\n  DoseAccuracy - traces -> BatteryLife",
  // 19. Flight control avionics hierarchy
   "requirementDiagram\n  requirement PitchControl { id: FCS-1; risk: high; verifymethod: analysis }\n  performanceRequirement LoopRate { id: FCS-2; text: \"400 Hz control loop\"; risk: medium; verifymethod: test }\n  interfaceRequirement ArincBus { id: FCS-3; text: \"ARINC 429 RX/TX\"; risk: low; verifymethod: inspection }\n  element FlightComputer { type: LRU; docref: hw/fcc.pdf }\n  PitchControl - contains -> LoopRate\n  PitchControl - contains -> ArincBus\n  FlightComputer - satisfies -> LoopRate\n  FlightComputer - satisfies -> ArincBus",
  // 20. Payment PCI-DSS compliance traceability
   "requirementDiagram\n  designConstraint NoPanLogs {\n    id: PCI-3.2\n    text: \"Never write PAN or CVV to logs\"\n    risk: high\n    verifymethod: inspection\n  }\n  functionalRequirement Redactor {\n    id: PCI-3.2.1\n    text: \"Mask 13-19 digit Luhn sequences\"\n    risk: medium\n    verifymethod: test\n  }\n  element LogFilter { type: middleware; docref: src/log_filter.mbt }\n  element RedactTests { type: unit_test; docref: src/log_filter_test.mbt }\n  NoPanLogs - refines -> Redactor\n  LogFilter - satisfies -> Redactor\n  RedactTests - verifies -> Redactor",
  // 21. Accessibility WCAG 2.2 contrast & keyboard requirements
   "requirementDiagram\n  direction LR\n  requirement TextContrast {\n    id: A11Y-1\n    text: \"Contrast ratio at least 4.5 to 1\"\n    risk: medium\n    verifymethod: test\n  }\n  requirement KeyboardReach {\n    id: A11Y-2\n    text: \"All links reachable with Tab and Return\"\n    risk: medium\n    verifymethod: demonstration\n  }\n  element DiagramView { type: component; docref: packages/nativebit/diagram/view.mbt }\n  DiagramView - satisfies -> TextContrast\n  DiagramView - satisfies -> KeyboardReach",
  // 22. Database ACID storage engine requirements
   "requirementDiagram\n  requirement Durability { id: DB-1; text: \"Committed transactions survive crash\"; risk: high; verifymethod: test }\n  functionalRequirement WalFsync { id: DB-2; text: \"fsync WAL before ack\"; risk: high; verifymethod: inspection }\n  performanceRequirement GroupCommit { id: DB-3; text: \"Batch fsync under 2 ms\"; risk: medium; verifymethod: test }\n  Durability - derives -> WalFsync\n  WalFsync - refines -> GroupCommit",
  // 23. Compiler backend target parity
   "requirementDiagram\n  requirement CrossTarget { id: M-1; text: \"Identical layout across native, wasm-gc and js\"; risk: medium; verifymethod: test }\n  element WasmSuite { type: ci_job; docref: scripts/local_ci.py }\n  element JsRelease { type: ci_job; docref: moon.work }\n  WasmSuite - verifies -> CrossTarget\n  JsRelease - verifies -> CrossTarget",
  // 24. Case-insensitive keywords and header
   "REQUIREMENTDIAGRAM\n  FUNCTIONALREQUIREMENT R_One {\n    ID: 01\n    TEXT: \"Case insensitive grammar\"\n    RISK: Medium\n    VERIFYMETHOD: Analysis\n  }\n  ELEMENT E_One {\n    TYPE: Doc\n    DOCREF: README.md\n  }\n  E_One - SATISFIES -> R_One",
  // 25. Copy & refine chain across product variants
   "requirementDiagram\n  requirement BaseSpec { id: V1-01; text: \"256-bit key\"; risk: low; verifymethod: inspection }\n  requirement GovSpec { id: V2-01; text: \"FIPS module\"; risk: high; verifymethod: analysis }\n  GovSpec - copies -> BaseSpec\n  GovSpec - refines -> BaseSpec",
  // 26. Multi-level tree of 6 contained requirements
   "requirementDiagram\n  requirement Root { id: R0 }\n  requirement SubA { id: R1 }\n  requirement SubB { id: R2 }\n  functionalRequirement LeafA1 { id: R1.1 }\n  functionalRequirement LeafA2 { id: R1.2 }\n  performanceRequirement LeafB1 { id: R2.1 }\n  Root - contains -> SubA\n  Root - contains -> SubB\n  SubA - contains -> LeafA1\n  SubA - contains -> LeafA2\n  SubB - contains -> LeafB1",
  // 27. HTML entities and `<br/>` in requirement text
   "requirementDiagram\n  requirement Bounds {\n    id: B-1\n    text: \"Latency &le; 10 ms<br/>Throughput &ge; 1000/s\"\n    risk: medium\n    verifymethod: test\n  }",
  // 28. Right-to-left Arabic requirement diagram
   "requirementDiagram\n  requirement \"أمان البيانات\" {\n    id: AR-1\n    text: \"تشفير كافة الاتصالات\"\n    risk: high\n    verifymethod: test\n  }\n  element \"وحدة التشفير\" {\n    type: service\n  }\n  \"وحدة التشفير\" - satisfies -> \"أمان البيانات\"",
  // 29. Battery thermal management with 4 elements
   "requirementDiagram\n  physicalRequirement PackLimit { id: BAT-1; text: \"Cell delta < 3 C\"; risk: high; verifymethod: test }\n  element ColdPlate { type: hardware }\n  element PumpCtrl { type: firmware }\n  element ThermalSim { type: model; docref: sim/pack.py }\n  element ChamberTest { type: lab; docref: lab/run42 }\n  ColdPlate - satisfies -> PackLimit\n  PumpCtrl - satisfies -> PackLimit\n  ThermalSim - verifies -> PackLimit\n  ChamberTest - verifies -> PackLimit",
  // 30. Robotics emergency stop chain
   "requirementDiagram\n  direction LR\n  requirement EStop { id: ROB-1; text: \"Halt actuators within 50 ms\"; risk: high; verifymethod: demonstration }\n  interfaceRequirement SafetyRelay { id: ROB-2; text: \"Dual-channel NC relay\"; risk: high; verifymethod: inspection }\n  designConstraint Hardwired { id: ROB-3; text: \"Independent of MCU firmware\"; risk: high; verifymethod: analysis }\n  EStop - contains -> SafetyRelay\n  SafetyRelay - derives -> Hardwired",
  // 31. OTA software update integrity
   "requirementDiagram\n  requirement SignedBundle { id: UPD-1; text: \"Ed25519 signature check before unpack\"; risk: high; verifymethod: test }\n  requirement AtomicSwap { id: UPD-2; text: \"Rollback on startup failure\"; risk: high; verifymethod: test }\n  element Updater { type: package; docref: packages/nativebit/updates }\n  Updater - satisfies -> SignedBundle\n  Updater - satisfies -> AtomicSwap\n  AtomicSwap - traces -> SignedBundle",
  // 32. Minimal single requirement
   "requirementDiagram\n  requirement solo {\n    id: 1\n  }",
]

///|
test "thirty-two real requirementDiagram examples lay out without overlapping labels" {
  assert_eq(req_real_examples.length(), 32)
  for code in req_real_examples {
    check_req_layout(code)
  }
}

///|
test "requirementDiagram formats stereotypes, fields, directions, and reverse arrows" {
  let g = req_of(
    "requirementDiagram\n  direction LR\n  requirement test_req {\n    id: 1\n    text: the test text.\n    risk: high\n    verifymethod: test\n  }\n  element test_entity {\n    type: simulation\n    docref: reqs/test\n  }\n  test_entity - satisfies -> test_req\n  test_req <- copies - backup",
  )
  assert_true(g.flow is Right)
  assert_eq(g.nodes.length(), 3)
  assert_eq(g.nodes[0].label, "«Requirement»\ntest_req")
  assert_eq(g.tables[0].fields, [
    ["ID: 1"],
    ["Text: the test text."],
    ["Risk: High"],
    ["Verification: Test"],
  ])
  assert_eq(g.nodes[1].label, "«Element»\ntest_entity")
  assert_eq(g.tables[1].fields, [["Type: simulation"], ["Doc Ref: reqs/test"]])
  assert_eq(g.edges[0].from, 1)
  assert_eq(g.edges[0].to, 0)
  assert_eq(g.edges[0].label, "«satisfies»")
  assert_eq(g.edges[1].from, 2)
  assert_eq(g.edges[1].to, 0)
  assert_eq(g.edges[1].label, "«copies»")
  let d = g.diagram(in_english, kind="req")
  assert_eq(d.said, "Requirement diagram, 3 items, 2 relations")
}

///|
test "requirementDiagram refuses invalid risk, unknown relations, member overflow, and 1 MB input" {
  for
    bad in [
      "requirementDiagram", "requirementDiagram\n  direction LR", "requirementDiagram extra\n  requirement r { id: 1 }",
      "requirementDiagram\n  requirement r {\n    id: 1", "requirementDiagram\n  requirement r {\n    risk: extreme\n  }",
      "requirementDiagram\n  requirement r {\n    verifymethod: magic\n  }", "requirementDiagram\n  requirement r {\n    docref: wrong_kind\n  }",
      "requirementDiagram\n  element e {\n    risk: low\n  }", "requirementDiagram\n  a - likes -> b",
      "requirementDiagram\n  a -> b", "requirementDiagram\n  direction sideways\n  requirement r { id: 1 }",
    ] {
    assert_true(req_refused(bad), msg=bad)
  }
  let over_fields = "requirementDiagram\n  requirement r {\n" +
    "    id: 1\n".repeat(1001) +
    "  }"
  assert_true(req_refused(over_fields))
  let huge = "requirementDiagram\n" +
    "requirement r { id: 1; text: \"hello\" }\n".repeat(28000)
  assert_true(huge.length() > 1000000)
  assert_true(req_refused(huge))
}
