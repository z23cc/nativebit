///|
#borrow(path)
extern "C" fn record(path : String, n : Int32) -> Bool = "nb_recent"

///|
#borrow(bytes)
extern "C" fn menu(app : Int64, bytes : FixedArray[Byte], n : Int32) -> Bool = "nb_tasks"

///|
pub fn recents(app : Int64) -> @api.Recents {
  @api.Recents::new(record=path => record(path, path.length()), menu=bytes => {
    menu(app, bytes, bytes.length())
  })
}
