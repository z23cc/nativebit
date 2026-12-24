///|
/// One surface owns its catalogs and invalidates only readers of this store.
struct Translations {
  language : () -> String
  epoch : @signal.Signal[Int32]
  schema : Map[String, (Array[String], Bool)]
  catalogs : Map[String, Map[String, Array[Array[(Int32, String)]]]]
}

///|
pub fn Translations::new(
  sc : @signal.Scope,
  language : () -> String,
  messages~ : Array[(String, String, Bool)] = [],
) -> Translations {
  let schema = Map([])
  for (keys, args, plural) in widget_messages() + messages {
    let names = args
      .split(" ")
      .filter(s => !s.is_empty())
      .map(s => s.to_owned())
      .to_array()
    for key in keys.split(" ") {
      schema[key.to_owned()] = (names, plural)
    }
  }
  { language, epoch: sc.signal(0), schema, catalogs: Map([]), }
}

///|
fn pack_tag(locale : String) -> String {
  locale.to_lower().replace_all(old="_", new="-")
}

///|
/// Merge only after validating every entry. Null removes an override.
pub fn Translations::add_translations(
  self : Translations,
  locale : String,
  json : String,
) -> Result[Unit, String] {
  let tag = pack_tag(locale)
  if tag.is_empty() {
    return Err("Missing locale")
  }
  for i, part in tag.split("-").to_array() {
    if !(part.length() >= 1 &&
      part.length() <= 8 &&
      (i > 0 || part.length() is (2 | 3)) &&
      part.iter().all(c => c is ('a'..<='z') || (i > 0 && c is ('0'..<='9')))) {
      return Err("Invalid locale: " + locale)
    }
  }
  let obj = @json.parse(json, reject_duplicate_keys=true) catch {
    e => return Err(tag + ": " + e.to_string())
  }
  guard obj is Object(entries) && !entries.is_empty() else {
    return Err(tag + ": expected a nonempty object")
  }
  let staged = self.catalogs.get(tag).map_or(Map([]), m => m.copy())
  for key, v in entries {
    let path = tag + "." + key
    guard self.schema.get(key) is Some((names, plural)) else {
      return Err(path + ": unknown key")
    }
    if v is Null {
      staged.remove(key)
      continue
    }
    let forms = if plural {
      let rule = pack_rule(tag, 0).0
      if rule.is_empty() {
        return Err(path + ": no plural rule")
      }
      rule.split(" ").map(s => s.to_owned()).to_array()
    } else {
      [""]
    }
    if plural && !(v is Object(m) && m.length() == forms.length()) {
      return Err(path + ": expected " + forms.join(", "))
    }
    let values = []
    for form in forms {
      let at = if plural { path + "." + form } else { path }
      let value = if v is Object(m) && plural {
        m.get(form).unwrap_or(@json.null)
      } else {
        v
      }
      guard value is String(s) &&
        !s.is_empty() &&
        !s.iter().any(c => c.to_int() < 32 && !(c is ('\t' | '\r' | '\n'))) else {
        return Err(at + ": expected text")
      }
      let parts = []
      let seen = Map([])
      for i, part in s.split("{").to_array() {
        let (n, literal) = if i == 0 {
          (-1, part)
        } else {
          guard part.split_once("}") is Some((name, tail)) &&
            names.search(name.to_owned()) is Some(n) else {
            return Err(at + ": invalid placeholder")
          }
          seen[n] = true
          (n, tail)
        }
        if literal.contains("}") {
          return Err(at + ": unexpected }")
        }
        parts.push((n, literal.to_owned()))
      }
      if seen.length() != names.length() {
        return Err(at + ": expected " + names.join(", "))
      }
      values.push(parts)
    }
    staged[key] = values
  }
  self.catalogs[tag] = staged
  self.epoch.update(n => n + 1)
  Ok(())
}

///|
/// Arguments follow the order of names in the schema. Substitute once so
/// braces inside an argument are never interpreted as another placeholder.
pub fn Translations::lookup(
  self : Translations,
  key : String,
  args : Array[String],
) -> String? {
  self.epoch.get() |> ignore
  guard self.schema.get(key) is Some((names, plural)) &&
    args.length() == names.length() else {
    return None
  }
  let mut tag = pack_tag((self.language)())
  while tag != "" {
    if self.catalogs.get(tag) is Some(catalog) &&
      catalog.get(key) is Some(values) {
      let idx = if plural && names.search("count") is Some(n) {
        let count = @string.parse_int(args[n]) catch { _ => return None }
        pack_rule(tag, count).1
      } else {
        0
      }
      let out = StringBuilder()
      for (n, literal) in values[idx] {
        if n >= 0 {
          out.write_string(args[n])
        }
        out.write_string(literal)
      }
      return Some(out.to_string())
    }
    tag = match tag {
      "zh-cn" | "zh-sg" | "zh-my" => "zh-hans"
      "zh-tw" | "zh-hk" | "zh-mo" => "zh-hant"
      _ => tag.rev_before("-").map_or("", s => s.to_owned())
    }
  }
  None
}

///|
fn Translations::locale(self : Translations) -> Locale {
  let tag = pack_tag((self.language)())
  Locale::new(if tag == "fr" { "fr-FR" } else { tag })
}

///|
pub fn Translations::date(self : Translations, day : CalendarDate) -> String {
  self.locale().date(day)
}

///|
pub fn Translations::number(
  self : Translations,
  n : Double,
  precision? : Int32,
) -> String {
  let tag = pack_tag((self.language)())
  if tag == "fr" || tag.has_prefix("fr-") {
    // Both group by three and use the decimal comma. Only the group separator differs.
    Locale::new("de").number(n, precision?).replace_all(old=".", new=" ")
  } else {
    self.locale().number(n, precision?)
  }
}

///|
pub fn Ui::with_translations(self : Ui, packs : Translations) -> Ui {
  let built = words_for_language(packs.language)
  self
  .with_locale(() => packs.locale())
  .with_words((key, en) => {
    if packs.widget(key) is Some(s) {
      s
    } else {
      built(key, en)
    }
  })
}

///|
/// CLDR integer cardinal category used by translated messages.
pub fn cardinal(tag : String, count : Int32) -> String {
  let (forms, i) = pack_rule(pack_tag(tag), count)
  if forms == "" {
    return "other"
  }
  forms.split(" ").to_array()[i].to_owned()
}
