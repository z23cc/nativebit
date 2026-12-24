///|
#derive(Eq, Debug, Hash)
pub(all) enum PictureInput {
  Content
  Backdrop
  Previous
  From
  To
}

///|
fn PictureInput::unit(self : PictureInput) -> Int32 {
  match self {
    Content | To => 0
    Backdrop => 1
    Previous => 2
    From => 3
  }
}

///|
/// Normalized coordinates, origin at the top left of the group. Reads straight sRGB.
pub fn Point::sample(self : Point, source : PictureInput, uv : V2) -> V4 {
  let t = self.trace
  t.samples += 1
  if t.samples > 16 {
    wrong("more than 16 picture samples") |> ignore
  }
  t.pictures = t.pictures | (1 << source.unit())
  let part = k => node(Sample(source, k), uv.x, b=uv.y)
  { r: part(0), g: part(1), b: part(2), a: part(3), }
}

///|
pub fn Point::progress(self : Point) -> F {
  self.trace.pictures = self.trace.pictures | 16
  input(-3)
}

///|
pub fn Effect::picture_mask(self : Effect) -> Int32 {
  self.pictures
}

///|
/// The same bilinear, premultiplied interpolation on all hosts. A missing
/// previous frame is clear. An initial transition has the incoming page at both ends.
let picture_head =
  #|//nb-picture
  #|float pEncode(float x) {return x>0.0031308?1.055*pow(x,1.0/2.4)-0.055:x*12.92;}
  #|float4 encoded(float4 c) {
  #|  float4 v=clamp(c/max(c.a,0.000001),0.0,1.0);
  #|  return float4(pEncode(v.r),pEncode(v.g),pEncode(v.b),1.0)*c.a;
  #|}
  #|float pDecode(float x) {return x>0.04045?pow((x+0.055)/1.055,2.4):x/12.92;}
  #|float4 linearColor(float4 c) {
  #|  c=clamp(c,0.0,1.0);
  #|  return float4(pDecode(c.r),pDecode(c.g),pDecode(c.b),1.0)*c.a;
  #|}
  #|float4 tap(PICTURE_INPUTS float u, float v) {
  #|float2 q=clamp(float2(u,v),0.0,1.0)*i[16].zw-0.5;
  #|float4 c=float4(0.0,0.0,0.0,0.0);
  #|for (int j=0;j<4;++j) {
  #|  float2 a=floor(q)+float2(float(j&1),float(j>>1)), w=1.0-abs(q-a);
  #|  a=clamp(i[16].xy+clamp(a,float2(0.0,0.0),i[16].zw-1.0),float2(0.0,0.0),i[17].xy-1.0);
  #|  float4 t=READ_IMAGE(a);
  #|  c+=t*w.x*w.y;
  #|}
  #|return float4(clamp(c.rgb/max(c.a,0.000001),0.0,1.0),c.a);
  #|}
  #|

///|
fn sample_rgba(
  image : FixedArray[Byte]?,
  w : Int32,
  h : Int32,
  u : Float,
  v : Float,
) -> FixedArray[Float] {
  let c = FixedArray::make(4, 0.0F)
  guard image is Some(bytes) && bytes.length() == 4 * w * h else { return c }
  let x = u.clamp(min=0, max=1).to_double() * w.to_double() - 0.5
  let y = v.clamp(min=0, max=1).to_double() * h.to_double() - 0.5
  for i in 0..<4 {
    let a = x.floor().to_int() + i % 2
    let b = y.floor().to_int() + i / 2
    let at = 4 * (a.clamp(min=0, max=w - 1) + b.clamp(min=0, max=h - 1) * w)
    let alpha = Float::from_double(
      (1 - (x - a.to_double()).abs()) *
      (1 - (y - b.to_double()).abs()) *
      bytes[at + 3].to_int().to_double() /
      255,
    )
    c[3] += alpha
    for j in 0..<3 {
      c[j] += alpha * Float::from_int(bytes[at + j].to_int()) / 255
    }
  }
  for j in 0..<3 {
    c[j] = (c[j] / c[3].max(0.000001)).clamp(min=0, max=1)
  }
  c
}
