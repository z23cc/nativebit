///|
fn open() -> Int32 = "host" "sound_open"

///|
fn cmd(h : Int32, op : Int32, arg : Int32) -> Int32 = "host" "sound_cmd"

///|
fn alloc(h : Int32, id : Int32, n : Int32, c : Int32, hz : Int32) -> Int32 = "host" "sound_alloc"

///|
fn chunk(h : Int32, id : Int32, frame : Int32, data : String) -> Int32 = "host" "sound_chunk"

///|
fn decode(h : Int32, id : Int32, n : Int32, data : String) -> Int32 = "host" "sound_decode"

///|
fn play(
  h : Int32,
  slot : Int32,
  id : Int32,
  gain : Double,
  rate : Double,
  pan : Double,
  looping : Int32,
) -> Int32 = "host" "sound_play"

///|
fn output(h : Int32) -> @api.Output {
  match cmd(h, 0, 0) {
    0 => Cold
    1 => Warming
    2 => Ready
    3 => Resting
    5 => Locked
    _ => NoDevice
  }
}

///|
fn clips() -> @api.ClipPort {
  let h = open()
  {
    output: () => output(h),
    enable: () => cmd(h, 1, 0) |> ignore,
    active: i => cmd(h, 2, i) != 0,
    stop: i => cmd(h, 3, i) |> ignore,
    drop: id => cmd(h, 4, id) |> ignore,
    track: on => cmd(h, 5, if on { 1 } else { 0 }) |> ignore,
    close: () => cmd(h, 6, 0) |> ignore,
    unplug: () => false,
    decoded: () => @api.clip_metadata(cmd(h, 8, 0), cmd(h, 9, 0)),
    load: (id, b, off, n, c, hz) => {
      if off < 0 {
        return decode(h, id, n, @web.pack_bytes_view_u16(b[:])) != 0
      }
      guard alloc(h, id, n, c, hz) != 0 else { return false }
      let stride = 2 * c
      for i = 0; i < n; i = i + 8192 {
        let data = @web.pack_bytes_view_u16(
          b[off + i * stride:off + (i + 8192).min(n) * stride],
        )
        if chunk(h, id, i, data) == 0 {
          ignore(cmd(h, 4, id))
          return false
        }
      }
      true
    },
    play: (i, id, m) => {
      play(h, i, id, m.volume, m.rate, m.pan, if m.looping { 1 } else { 0 }) !=
      0
    },
    gain: (i, v) => play(h, i, 0, v, 1, 0, 0) |> ignore,
  }
}

///|
/// Install connectSound in setup. The Web has no system alert sound.
pub fn web_sound() -> @api.Port {
  @api.Port::new(() => Err(Unsupported), clips~, decoder~, max_bytes=16777216)
}

///|
fn pcm_open(data : String, n : Int32) -> Int32 = "host" "pcm_open"

///|
fn pcm_info(h : Int32, op : Int32) -> Int32 = "host" "pcm_info"

///|
fn pcm_read(h : Int32) -> String = "host" "pcm_read"

///|
fn decoder(bytes : Bytes) -> @api.PcmSource? {
  let h = pcm_open(@web.pack_bytes_view_u16(bytes[:]), bytes.length())
  guard h != 0 else { return None }
  Some(
    @api.PcmSource::new(op => pcm_info(h, op).to_int64(), _ => {
      let data = pcm_read(h)
      Bytes::makei(data.length() * 2, i => {
        (data[i / 2].to_int() >> (8 * (i % 2))).to_byte()
      })
    }),
  )
}
