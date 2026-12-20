///|
/// Transitional re-export of `@menu_codec` (`host/menu_codec/`) until Step D Phase 4c removes `element/`.
pub using @menu_codec {
  menu_wire_magic,
  menu_wire_version,
  menu_max_items,
  menu_max_title_utf8_bytes,
  menu_max_key_utf8_bytes,
  type MenuItemKind,
  type MenuKeyOwner,
  type MenuRole,
  type MenuShortcut,
  type MenuRow,
  type MenuSnapshot,
  type MenuCodecError,
  encode_menu_snapshot,
  decode_menu_snapshot,
}
