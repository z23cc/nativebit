///|
fn open_url(url : String) -> Int32 = "host" "link_open"

///|
pub fn links(pump : @services.Pump, post : (() -> Unit) -> Unit) -> @api.Links {
  let open_url_op : @services.Op[@api.Url, @api.Receipt] = {
    status: () => Available,
    call: (q, done) => {
      pump.submit(
        id => pump.finish(id, open_url(q.value), post~),
        code => if code == 0 { Ok(@api.Submitted) } else { Err(Blocked) },
        done,
      )
    },
  }
  { ..@api.Links::absent(), open_url: @api.Url::checked(open_url_op), }
}
