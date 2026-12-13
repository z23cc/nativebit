///|
test "p51b3 AxRole meta_bits preserves every state combination with or without hidden" {
  let roles : Array[AxRole] = [
    CheckBox(false),
    CheckBox(true),
    RadioButton(false),
    RadioButton(true),
    Switch(false),
    Switch(true),
    Tab(false),
    Tab(true),
    ComboBox(false),
    ComboBox(true),
    ListOption(false, false),
    ListOption(false, true),
    ListOption(true, false),
    ListOption(true, true),
  ]
  for role in roles {
    let role_flags = role.meta_bits()
    let visible : AxMeta = { role_flags, label: "", }
    let hidden : AxMeta = {
      role_flags: role_flags | ax_flag_hidden,
      label: "",
    }
    assert_eq(visible.role(), role)
    assert_eq(hidden.role(), role)
  }
}
