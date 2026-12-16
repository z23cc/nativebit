///|
fn ir_document(templates : String, version~ : String = "1") -> String {
  "{\"version\":\{version},\"contract_version\":\"\{contract_v}\",\"templates\":[\{templates}]}"
}

///|
fn ir_template(
  id : String,
  slots~ : String = "",
  height~ : String = "44",
) -> String {
  "{\"id\":\"\{id}\",\"row_height_pt\":\{height},\"slots\":[\{slots}]}"
}

///|
fn ir_slot(id : String, field~ : String = "title") -> String {
  "{\"slot_id\":\"\{id}\",\"kind\":\"text\",\"field\":\"\{field}\"}"
}

///|
test "RowTemplateIR load rejects malformed shapes, identifiers, nonfinite heights and duplicate keys" {
  let duplicate_slot = ir_slot("same")
  let duplicate_template = ir_template("same")
  let invalid = [
    "{\"version\":1,\"contract_version\":\"\{contract_v}\",\"templates\":[],\"extra\":0}",
    "{\"version\":1,\"version\":1,\"contract_version\":\"\{contract_v}\",\"templates\":[]}",
    "{\"version\":1,\"contract_version\":[],\"templates\":[]}",
    "{\"version\":1,\"contract_version\":\"\{contract_v}\",\"templates\":{}}",
    ir_document("", version="\"1\""),
    ir_document("null"),
    ir_document(
      "{\"id\":\"row\",\"row_height_pt\":44,\"slots\":[],\"extra\":0}",
    ),
    ir_document(
      "{\"id\":\"row\",\"id\":\"row\",\"row_height_pt\":44,\"slots\":[]}",
    ),
    ir_document(
      "{\"id\":\"row\",\"row_height_pt\":44,\"slots\":{},\"style_id\":0}",
    ),
    ir_document(
      "{\"id\":\"row\",\"row_height_pt\":44,\"slots\":[],\"style_id\":\"0\"}",
    ),
    ir_document(ir_template("row", slots="false")),
    ir_document(
      ir_template(
        "row",
        slots="{\"slot_id\":\"label\",\"kind\":\"text\",\"field\":\"title\",\"prefix\":\"bad\"}",
      ),
    ),
    ir_document(
      ir_template(
        "row",
        slots="{\"slot_id\":\"label\",\"kind\":\"badge\",\"field\":\"title\",\"prefix\":false}",
      ),
    ),
    ir_document(
      ir_template(
        "row",
        slots="{\"slot_id\":\"label\",\"kind\":\"bool_badge\",\"field\":\"title\",\"extra\":0}",
      ),
    ),
    ir_document(
      ir_template(
        "row",
        slots="{\"slot_id\":\"label\",\"kind\":\"text\",\"field\":\"title\",\"field\":\"title\"}",
      ),
    ),
    ir_document(
      ir_template(
        "row",
        slots="{\"slot_id\":\"label\",\"kind\":\"text\",\"field\":5}",
      ),
    ),
    ir_document(ir_template("row", slots="\{duplicate_slot},\{duplicate_slot}")),
    ir_document("\{duplicate_template},\{duplicate_template}"),
  ]
  for field in ["title.value", "", "标题"] {
    invalid.push(
      ir_document(ir_template("row", slots=ir_slot("label", field~))),
    )
  }
  for height in ["NaN", "Infinity", "1e999", "-1e999", "-44", "0", "\"44\""] {
    invalid.push(ir_document(ir_template("row", height~)))
  }
  let (host, bundle) = fixture()
  for doc in invalid {
    assert_eq(host.load(bundle, doc), -3, msg=doc)
  }
  for version in ["1.5", "2"] {
    assert_eq(host.load(bundle, ir_document("", version~)), -5)
  }
  let secret_doc = ir_document(
    ir_template("row", slots=ir_slot("note", field="audit_note")),
  )
  assert_eq(host.load(bundle, secret_doc), -4)
  assert_eq(host.bundle_calls(), 0)
  assert_true(host.state() is Created)
  assert_eq(host.load(bundle, task_templates), 0)
}

///|
test "RowTemplateIR bounds admit 256 templates and 32 slots and reject one more of each" {
  let templates = Array::makei(256, i => ir_template("row_\{i}"))
  let slots = Array::makei(32, i => ir_slot("slot_\{i}"))
  templates[255] = ir_template("last", slots=slots.join(","))
  let table = @runtime_abi.load_templates(
    ir_document(templates.join(",")),
    contract_version=contract_v,
  )
  assert_eq(table.templates.length(), 256)
  assert_eq(table.templates[255].slots.length(), 32)
  let (host, bundle) = fixture()
  templates.push(ir_template("overflow"))
  assert_eq(host.load(bundle, ir_document(templates.join(","))), -3)
  slots.push(ir_slot("overflow"))
  assert_eq(
    host.load(bundle, ir_document(ir_template("row", slots=slots.join(",")))),
    -3,
  )
  assert_eq(host.bundle_calls(), 0)
}

///|
fn meta_document(abi : String, contract : String, sha : String) -> String {
  "{\"abi_version\":\{abi},\"contract_version\":\"\{contract}\",\"contract_sha256\":\{sha},\"platform\":\"headless\"}"
}

///|
test "contract meta distinguishes version or SHA mismatch from malformed shape" {
  let check = (doc : String) => {
    @runtime_abi.validate_contract_meta(
      doc,
      contract_version=contract_v,
      contract_sha256="fixture-sha",
    )
  }
  assert_eq(check(meta_document("1", contract_v, "\"fixture-sha\"")), 0)
  assert_eq(check(meta_document("1", contract_v, "\"\"")), 0)
  for
    doc in [
      meta_document("2", contract_v, "\"fixture-sha\""),
      meta_document("\"1\"", contract_v, "\"fixture-sha\""),
      "{\"abi_version\":1,\"contract_version\":42}",
      "{}",
      meta_document("1", "other@1", "\"fixture-sha\""),
      meta_document("1", contract_v, "\"other-sha\""),
    ] {
    assert_eq(check(doc), -5, msg=doc)
  }
  for
    doc in [
      "[]",
      "not JSON",
      meta_document("1", contract_v, "42"),
      "{\"abi_version\":1,\"contract_version\":\"\{contract_v}\",\"platform\":[]}",
      "{\"abi_version\":1,\"contract_version\":\"\{contract_v}\",\"platform\":\"other\"}",
      "{\"abi_version\":1,\"contract_version\":\"\{contract_v}\",\"extra\":true}",
      "{\"abi_version\":1,\"abi_version\":1,\"contract_version\":\"\{contract_v}\"}",
    ] {
    assert_eq(check(doc), -3, msg=doc)
  }
}

///|
test "malformed rows_json returns -3 without replacing the last valid rows" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let list = host.nb_rt_mount_vlist(
    host.root_scope(),
    host.root_node(),
    9,
    0,
    "task_row",
    200.0,
  )
  assert_eq(host.nb_rt_vlist_set_rows_json(list, "[{\"id\":\"kept\"}]"), 0)
  for
    doc in [
      "{}", "[null]", "[{\"title\":\"missing id\"}]", "[{\"id\":4.5}]", "[{\"id\":\"dup\"},{\"id\":\"dup\"}]",
      "[{\"id\":4},{\"id\":\"4\"}]", "[{\"id\":\"a\",\"id\":\"b\"}]",
    ] {
    assert_eq(host.nb_rt_vlist_set_rows_json(list, doc), -3, msg=doc)
  }
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(_), Some(Accepted)),
  )
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.find_by_key(9UL)).unwrap()
  click_at(host.driver(), r.x + 5.0, r.y + 5.0)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched, [("select_task", "kept", host.generation())])
}
