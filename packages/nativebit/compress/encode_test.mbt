///|
test "streaming compression handles partial blocks, exact caps, incompressible history and empty data" {
  let mut seed = 3U
  let noise = Bytes::makei(71001, _ => {
    seed = seed * 1664525U + 1013904223U
    (seed >> 24).to_byte()
  })
  for f in [@compress.Gzip, Zlib, Deflate] {
    for input in [b"", b"hello", noise] {
      let max = 100000
      let packed = f.compress(input, max_output=max).unwrap()
      assert_true(
        f.compress(input, max_output=packed.length() - 1) is Err(Limit),
      )
      assert_true(f.compress(input, max_output=packed.length()) == Ok(packed))
      let e = f.encoder(max_output=max)
      let result = @buffer.Buffer()
      let emit = (v : Bytes) => result.write_bytesview(v)
      for i = 0; i < input.length(); i = i + 7919 {
        assert_eq(e.push(input[i:(i + 7919).min(input.length())], emit), Ok(()))
      }
      assert_eq(e.push(b"", emit, finish=true), Ok(()))
      assert_true(
        f.decompress(result.to_bytes(), max_output=input.length()) == Ok(input),
      )
      assert_true(f.decompress(packed, max_output=input.length()) == Ok(input))
    }
  }
}

///|
test "mutations preserve the bound even when a compressed stream becomes invalid" {
  let src = Bytes::makei(5000, i => (i % 257).to_byte())
  let mut seed = 42U
  for f in [@compress.Gzip, Zlib, Deflate] {
    let b = f.compress(src, max_output=6000).unwrap()
    for _ in 0..<96 {
      seed = seed * 1103515245U + 12345U
      let at = (seed >> 8).reinterpret_as_int() % b.length()
      let changed = Bytes::makei(b.length(), i => {
        if i == at {
          b[i] ^ (1 << (seed % 8U).reinterpret_as_int()).to_byte()
        } else {
          b[i]
        }
      })
      let decoder = f.decoder(max_output=5000)
      let mut seen = 0
      let result = decoder.push(changed, v => seen += v.length(), finish=true)
      assert_true(seen <= 5000)
      if result is Ok(_) && f != Deflate {
        assert_eq(seen, 5000)
      }
    }
  }
}
