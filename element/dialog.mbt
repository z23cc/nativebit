///|
pub using @host {
  type FileDialogKind,
  type FileDialogSpec,
  dialog_spec_magic,
  dialog_spec_version,
  trait DialogPort,
  type DeterministicDialogPort,
}

///|
pub using @dialog_codec {encode_file_dialog_spec}
