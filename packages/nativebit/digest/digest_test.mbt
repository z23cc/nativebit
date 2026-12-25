///|
test "FIPS 180-4 SHA-2 abc and RFC 4231 HMAC case 1" {
  let k = Bytes::make(20, 0x0b)
  assert_eq(
    @hex.encode(@digest.Sha256.hash(b"abc")),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @hex.encode(@digest.Sha512.hash(b"abc")),
    "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f",
  )
  assert_eq(
    @hex.encode(@digest.Sha256.hmac(k, b"Hi There")),
    "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
  )
  assert_eq(
    @hex.encode(@digest.Sha512.hmac(k, b"Hi There")),
    "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854",
  )
}

///|
test "RFC 4231 case 6 covers keys larger than both block sizes" {
  let key = Bytes::make(131, 0xaa)
  let data = b"Test Using Larger Than Block-Size Key - Hash Key First"
  assert_eq(
    @hex.encode(@digest.Sha256.hmac(key, data)),
    "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54",
  )
  assert_eq(
    @hex.encode(@digest.Sha512.hmac(key, data)),
    "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f3526b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598",
  )
}

///|
test "comparison checks first, middle and last byte and public length" {
  let a = b"abcdef"
  assert_true(@digest.constant_time_equal(a, a))
  assert_true(@digest.constant_time_equal(b"", b""))
  for b in [b"abcde", b"abcdeg", b"Abcdef", b"abcDef"] {
    assert_false(@digest.constant_time_equal(a, b))
  }
}

///|
test "SHA padding boundaries and non-zero view offset against Python hashlib" {
  let data = Bytes::makei(132, i => i.to_byte())
  for
    (n, s, t) in [
      (
        0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
      ),
      (
        55, "e87b25305254cd03a1ab3d2ce92986a903c4fbc0c76db2e52a26f88b0a97ce10", "e405210a6ce73262f092c7168784fa7f7d5f90a0b3a4ec83b8ccd3c6ed9a21b26caf0a381bf1786e1a6ab831e863a408ccc88397c488d0ecd59b8b786b0cbdd3",
      ),
      (
        56, "f0ece3bff9d99a790383a7141cff604926d83a7d1d8336f29afa4523079378a5", "d2a65848a9650609314d2e301e2615e6fdfaa0e363235c07557436803540493e13dfcd1eb2aec68ed6aa804650ca23f2332b9020cd4cbb00e956f56ceee60833",
      ),
      (
        63, "7018ebfc63acba9d5c72a3d468176cf6944d46c60d15bfbc925a5cecb2e36cf8", "2104e5ea2ecdf6c15fc8cc499b478e6c54bc29409beba419c822e5b8421d7e1406c14c37b834280be10594fc10c8c9a9d3c03989e63444cfbd3767f75b1745a8",
      ),
      (
        64, "20a7ec84684f7fe124cb3727d049734ab0b7da2f52fcafbcef989ecfd91e870b", "de3859b4eda9c3006e060bfcfba2f6743490d03af1adef875102543ff2fa1f74b0f054f246069213d2061a66570be1ab562bfccfdebe6f3b1a46f112ffd33226",
      ),
      (
        111, "0be9af0a7c2a2f271e7b16482c3c7116f6e86bc6675e3e0309a63c74644eb3b7",
        "cb15e2f811f35cd9d38a88bcf6cb9690c079267fbc2ea9eb933f35215cfdf1cb1d8d5561aa2c58d7bdda1549fddc33185071a0c9988e4db2341b3f23b448dd4d",
      ),
      (
        112, "d284646693625d805846fc226167c4a6b92ada3a697ef88e731d1eb6b598fa1d",
        "73449ac9c851c9d7989c1453ebe8ce278b14a11e3de65cca35cf3d42a15c0b28b43a555611ea2f17c202427a4f88557202c2a39647e25077436d14e51aa8984d",
      ),
      (
        127, "2270f8b0f17a3ace93d442d504b0abb324e6e5e8c26b3ee5d9be69f33b77e863",
        "25d69c02ca2f51e4b00b723fe49e86cec9a992a4890e1fa23fcf7d70e519b90ab03cdf2149122aa53d6619ac796ad964326bb76956524b844cb522319a554ccf",
      ),
      (
        128, "bafa52e3c9b5c87242b6bb2ecb23976625fe469ac15670d22fb09b5be1111115",
        "191aba2aab49306295fb13197d37565e19b92143fa829686a1263becbf9be9a7f8c5cb98d2006a441908260061019d6ac497f48c6297a07e037eefca9c5d15f8",
      ),
      (
        129, "b5baf29ea8ef57ade36b68a46f56642328e9712477b58c4b5ba42521081680d8",
        "8e2c1d01016359a755e3e53caf0a33e384b557f4da5e63d3987d2b812f0d6ce77e63367423c7b57c689ce67c2c8d13e168426f2139dd3125aba1bb3e23e48806",
      ),
    ] {
    assert_eq(@hex.encode(@digest.Sha256.hash(data[1:n + 1])), s)
    assert_eq(@hex.encode(@digest.Sha512.hash(data[1:n + 1])), t)
  }
}

///|
test "SHA-384: FIPS 180-4 abc, RFC 4231 cases 1 and 6, padding boundaries" {
  assert_eq(
    @hex.encode(@digest.sha384(b"abc")),
    "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
  )
  assert_eq(
    @hex.encode(@digest.hmac_sha384(Bytes::make(20, 0x0b), b"Hi There")),
    "afd03944d84895626b0825f4ab46907f15f9dadbe4101ec682aa034c7cebc59cfaea9ea9076ede7f4af152e8b2fa9cb6",
  )
  assert_eq(
    @hex.encode(
      @digest.hmac_sha384(
        Bytes::make(131, 0xaa),
        b"Test Using Larger Than Block-Size Key - Hash Key First",
      ),
    ),
    "4ece084485813e9088d2c63a041bc5b44f9ef1012a2b588f3cd11f05033ac4c60c2ef6ab4030fe8296248df163f44952",
  )
  let data = Bytes::makei(132, i => i.to_byte())
  for
    (n, expected) in [
      (
        0, "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b",
      ),
      (
        111, "bb32e8f47087ef51b75c33cf6b49bfc43720d0425d691d1455e12393603a64c106401de479d32d20777cb43396d26f03",
      ),
      (
        112, "9fc093c2b984e328cdc4737bc88f7d28a7a239822a31621ea668878272e9fc08a209de1d67bcc73f9f469b6bb7fa3ca6",
      ),
      (
        127, "0fc1025c9960115d2c1178eccef1a9e65abf04e1fe92cfb0272046394459e2a309e14536b63f9ab52556dc47fd949ff0",
      ),
      (
        128, "a9108b7b4ee1cd8ae45e1cb0b75780806f203c668c3a2b692bb4f92f88157b16ba66587ae04e3bf2ff7fa876cb5c0f7e",
      ),
      (
        129, "d828f7ecb02c2e88936ec00ccd3e11b0c2c36368b6a8b4d4fd0da79c3da3250442c17b89a9ca8b0b11e1c83ffd387727",
      ),
    ] {
    assert_eq(@hex.encode(@digest.sha384(data[1:n + 1])), expected)
  }
}
