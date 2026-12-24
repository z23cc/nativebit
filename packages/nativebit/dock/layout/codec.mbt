///|
fn DockNode::encode(self : DockNode) -> Json {
  match self {
    Split(id, axis, ratio, first, second) => {
      let axis = match axis {
        Horizontal => "horizontal"
        Vertical => "vertical"
      }
      {
        "kind": "split",
        "id": Json::string(id),
        "axis": Json::string(axis),
        "ratio": Json::number(ratio),
        "first": first.encode(),
        "second": second.encode(),
      }
    }
    Tabs(id, tabs, active) =>
      {
        "kind": "tabs",
        "id": Json::string(id),
        "tabs": Json::array(tabs.map(fn(tab) { Json::string(tab) })),
        "active": match active {
          Some(tab) => Json::string(tab)
          None => null
        },
      }
  }
}

///|
pub fn DockLayout::to_json(self : DockLayout) -> Json {
  let edge = (k : Edge) => {
    match self.edges.get(k) {
      Some(v) =>
        (
          {
            "root": v.root.encode(),
            "size": Json::number(v.size),
            "open": Json::boolean(v.open),
          } : Json)
      None => Json::null()
    }
  }
  {
    "version": 2,
    "root": self.tree.encode(),
    "left": edge(Left),
    "right": edge(Right),
    "bottom": edge(Bottom),
  }
}

///|
fn decode_tabs(tabs : Array[Json]) -> Array[String] raise DockError {
  let decoded = []
  for tab in tabs {
    guard tab is String(id) else { raise InvalidLayout("expected tab ID") }
    decoded.push(id)
  }
  decoded
}

///|
fn DockNode::decode(json : Json, depth : Int32) -> DockNode raise DockError {
  guard depth <= depth_limit else { raise InvalidLayout("tree is too deep") }
  match json {
    {
      "kind": String("split"),
      "id": String(id),
      "axis": String(axis),
      "ratio": Number(ratio, ..),
      "first": first,
      "second": second,
      ..
    } => {
      let axis = match axis {
        "horizontal" => Horizontal
        "vertical" => Vertical
        _ => raise InvalidLayout("invalid split axis")
      }
      Split(
        id,
        axis,
        ratio,
        DockNode::decode(first, depth + 1),
        DockNode::decode(second, depth + 1),
      )
    }
    {
      "kind": String("tabs"),
      "id": String(id),
      "tabs": Array(tabs),
      "active": active,
      ..
    } => {
      let active = match active {
        Null => None
        String(tab) => Some(tab)
        _ => raise InvalidLayout("invalid active tab")
      }
      Tabs(id, decode_tabs(tabs), active)
    }
    _ => raise InvalidLayout("invalid dock node")
  }
}

///|
pub fn DockLayout::from_json(json : Json) -> DockLayout raise DockError {
  match json {
    { "version": Number(1.0, ..), "root": root, .. } =>
      DockLayout::new(DockNode::decode(root, 1))
    {
      "version": Number(2.0, ..),
      "root": root,
      "left": left,
      "right": right,
      "bottom": bottom,
      ..
    } => {
      let edges : Map[Edge, EdgeDock] = Map([])
      for (k, item) in [(Left, left), (Right, right), (Bottom, bottom)] {
        match item {
          Null => ()
          { "root": node, "size": Number(size, ..), "open": True | False, .. } =>
            edges[k] = {
              root: DockNode::decode(node, 1),
              size,
              open: item is { "open": true, .. },
            }
          _ => raise InvalidLayout("invalid edge")
        }
      }
      validate(DockNode::decode(root, 1), edges)
    }
    _ => raise InvalidLayout("invalid dock snapshot")
  }
}
