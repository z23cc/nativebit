///|
fn field(idx : Int32, gen : UInt32, on : Bool) = "host" "spell_field"

///|
/// Allow the browser to check this ordinary field. The browser never exposes
/// its suggestions to the canvas. For canvas marks use the app port below.
pub fn enable(ui : @widgets.Ui, node : @signal.NodeHandle) -> Bool {
  guard ui.driver.spelling_field(node) is Some(_) else { return false }
  let id = node.id()
  field(id.idx, id.gen, true)
  node.scope().on_cleanup(() => field(id.idx, id.gen, false))
  true
}

///|
fn request(
  suggestions : Bool,
  text : String,
  language : String,
  reply : FuncRef[(Int32, String) -> Unit],
) -> Int32 = "host" "spell_request"

///|
fn cancel(id : Int32) = "host" "spell_cancel"

///|
fn learn(word : String, language : String) = "host" "spell_learn"

///|
let pending : Map[Int32, (String) -> Unit] = Map([])

///|
fn ask(
  scope : @signal.Scope,
  suggestions : Bool,
  text : String,
  language : String,
  done : (String) -> Unit,
) -> Unit {
  guard !scope.is_disposed() else { return }
  let job = scope.child()
  let id = request(suggestions, text, language, fn(id, reply) {
    if pending.get(id) is Some(send) {
      send(reply)
    }
  })
  pending[id] = reply => {
    job.dispose()
    done(reply)
  }
  job.on_cleanup(() => {
    pending.remove(id)
    cancel(id)
  })
}

///|
/// The dictionary belongs to the application supplying connectSpelling.
pub fn dictionary() -> @widgets.SpellPort {
  {
    check: (scope, text, language, done) => {
      ask(scope, false, text, language, reply => {
        done(
          Array::makei(reply.length() / 2, i => {
            (
              reply.code_unit_at(i * 2).to_int(),
              reply.code_unit_at(i * 2 + 1).to_int(),
            )
          }),
        )
      })
    },
    suggest: (scope, word, language, done) => {
      ask(scope, true, word, language, reply => {
        done(
          if reply == "" {
            []
          } else {
            reply.split("\n").map(s => s.to_owned()).to_array()
          },
        )
      })
    },
    learn,
  }
}
