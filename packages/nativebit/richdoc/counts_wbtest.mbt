///|
/// The counts from the start.
fn counted(document : Document) -> Counts {
  let mut all = no_counts
  let add = (text : Inlines) => {
    let one = Counts::of(text.text)
    all = {
      characters: all.characters + one.characters,
      units: all.units + one.units,
      words: all.words + one.words,
    }
  }
  for block in document.blocks {
    if block.body is Table(table) {
      for row in table.rows {
        for text in row.texts {
          add(text)
        }
      }
    } else if block.body.inlines() is Some(text) {
      add(text)
    }
  }
  all
}

///|
test "words" {
  for
    case in [
      ("", 0),
      ("one two  three", 3),
      ("don't, can’t; 'quoted' l'été", 4),
      ("3.14 1,000,000 12:30 v1.2", 5),
      ("foo_bar foo__bar _x_ __", 3),
      ("well-known a/b", 4),
      ("e\u{301}te\u{301} nai\u{308}ve", 2),
      ("end.Next 3.a a.3", 5),
      ("...  — !? 👍🏽 👩‍👩‍👧 \u{FFFC} ©", 0),
      ("中文字", 3),
      ("我用NativeBit写2个。", 6),
      ("カタカナ・テスト々", 8),
      ("한국어 문장", 2),
      ("Привет мир", 2),
      ("a\nb", 2),
    ] {
    let (text, words) = case
    assert_eq((text, count_words(text)), (text, words))
  }
}

///|
test "characters are those that are seen, and nothing is between two blocks" {
  let html = "<p>e\u{301}👩‍👩‍👧<br>x</p><p></p><hr><table><tr><td>ab</td><td>中</td></tr></table>"
  let editor = Editor::new(read_html(html).document)
  let { characters, units, words, } = editor.counts()
  assert_eq((characters, units, words), (7, 15, 4))
}
