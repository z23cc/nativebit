///|
let multi_double : Mode = Quote("\"", true, false, "")

///|
let multi_single : Mode = Quote("'", true, false, "")

///|
let raw_single : Mode = Quote("'", true, true, "")

///|
let triple : Mode = Quote("\"\"\"", true, false, "")

///|
let triple_single : Mode = Quote("'''", true, true, "")

///|
let backtick : Mode = Quote("`", true, false, "")

///|
pub let markdown : Language = language(
  "markdown||",
  prepare=(x, l) => markup_line(x, l),
  extras=prose,
)

///|
pub let yaml : Language = language(
  "yaml|#|true false yes no on off null",
  prepare=yaml_line,
  labels=true,
  extras=config_value,
  strings=[multi_double, multi_single],
  constants="true True TRUE false False FALSE null Null NULL yes no on off",
)

///|
pub let toml : Language = language(
  "toml|#|true false inf nan",
  strings=[triple, triple_single, double, raw_single],
  extras=config_value,
)

///|
pub let ini : Language = language(
  "ini|; #|yes no on off true false",
  extras=config_value,
  fold=true,
)

///|
pub let sql : Language = language(
  "sql|--|add all alter and any as asc begin between by case cast check column commit constraint create cross database default delete desc distinct drop else end exists false fetch foreign from full grant group having if in index inner insert into is join key left like limit not null offset on or order outer primary references returning right rollback select set table then true union unique update values view when where with",
  fold=true,
  block=Some(("/*", "*/")),
  strings=[multi_single, multi_double, backtick],
  types="int integer bigint decimal numeric smallint real double float text char varchar boolean timestamp date interval time bytea json jsonb uuid",
  calls="count sum min max avg coalesce cast concat lower upper length",
)

///|
pub let bash : Language = language(
  "bash|#|if then elif else fi case in esac for select while until do done function time coproc declare local export readonly return break continue source",
  strings=[multi_double, raw_single, backtick],
  extras=(x, _) => shell_text(x, hash_in_word=true),
  prefixes="$",
)

///|
pub let powershell : Language = language(
  "powershell|#|begin break catch class continue data do dynamicparam else elseif end enum exit filter finally for foreach from function if in param process return switch throw trap try until using while",
  strings=[multi_double, raw_single],
  block=Some(("<#", "#>")),
  extras=(x, _) => shell_text(x, here_at=true, shift=false),
  fold=true,
  prefixes="$",
)

///|
pub let dockerfile : Language = language(
  "dockerfile|#|add arg cmd copy entrypoint env expose from healthcheck label maintainer onbuild run shell stopsignal user volume workdir",
  fold=true,
  extras=(x, _) => shell_text(x, hash_in_word=true),
  strings=[double, single],
)

///|
pub let makefile : Language = language(
  "makefile|#|define endef ifdef ifndef ifeq ifneq else endif include export unexport override private vpath",
  extras=(x, _) => shell_text(x),
  prefixes="$",
)

///|
pub let cmake : Language = language(
  "cmake|#|project set option include find_package target_link_libraries add_executable add_library function endfunction macro endmacro if else elseif endif foreach endforeach",
  strings=[multi_double],
  extras=bracket_string,
  fold=true,
)

///|
pub let diff : Language = language(
  "diff||diff index new deleted file mode rename from to",
  prepare=(x, l) => {
    paint_line(
      x,
      [
        ("+", Constant),
        ("-", Keyword),
        ("@@", Function),
        ("diff ", TypeName),
        ("index ", TypeName),
      ],
      0,
    )
    l
  },
)

///|
pub let graphql : Language = language(
  "graphql|#|query mutation subscription type extend interface union scalar enum input fragment on implements directive schema",
  strings=[triple, double],
  prefixes="@$",
  labels=true,
  types="Int Float ID String Boolean",
)

///|
pub let protobuf : Language = language(
  "protobuf|//|syntax package import public message enum oneof map optional required repeated service rpc returns reserved option extend extensions",
  types="int32 int64 uint32 uint64 sint32 sint64 double float bool string bytes fixed32 fixed64 sfixed32 sfixed64",
)

///|
pub let lua : Language = language(
  "lua|--|and break do else elseif end false for function goto if in local nil not or repeat return then true until while",
  extras=bracket_string,
  constants="nil true false",
  calls="assert error ipairs pairs next print require select setmetatable tonumber tostring type",
)

///|
pub let perl : Language = language(
  "perl|#|my our local use strict warnings sub if unless elsif else while until for foreach package require return last next redo die print",
  strings=[multi_single, multi_double, backtick],
  prepare=(x, l) => markup_line(x, l, pod=true),
  extras=(x, _) => shell_text(x),
  prefixes="$",
)

///|
pub let r : Language = language(
  "r|#|if else repeat while function for in next break",
  strings=[multi_single, multi_double, backtick],
  constants="TRUE FALSE NULL Inf NaN NA NA_real_ NA_character_ NA_integer_ NA_complex_",
  calls="list print cat c length data matrix library source stop return",
  suffix="L i",
)

///|
pub let julia : Language = language(
  "julia|#|abstract baremodule begin break catch const continue do else elseif end export finally for function global if import let local macro module mutable primitive quote return struct try type using where while",
  strings=[triple, multi_double, single, backtick],
  nested=true,
  block=Some(("#=", "=#")),
  extras=apostrophe,
  types="Int String Float32 Float64 Bool Char Nothing Tuple Array Vector Matrix",
  constants="true false nothing missing",
)

///|
pub let haskell : Language = language(
  "haskell|--|case class data default deriving do else foreign if import in infix infixl infixr instance let module newtype of then type where qualified as hiding",
  block=Some(("{-", "-}")),
  nested=true,
  extras=apostrophe,
  types="Int Double Float Integer Bool String Char Maybe Either IO",
  constants="True False Nothing",
)

///|
pub let ocaml : Language = language(
  "ocaml||and as assert begin class constraint do done downto else end exception external false for fun function functor if in include inherit initializer lazy let match method module mutable new object of open or private rec sig struct then to true try type val virtual when while with",
  block=Some(("(*", "*)")),
  nested=true,
  strings=[multi_double, single],
  extras=apostrophe,
  types="int float char string bool unit list option array",
)

///|
pub let fsharp : Language = language(
  "fsharp|//|abstract and as assert base begin class default do done downcast elif else end exception extern false finally for fun function if in inherit inline interface internal lazy let match member module mutable namespace new null of open or override private public rec return static struct then to true try type use val when while with yield",
  block=Some(("(*", "*)")),
  nested=true,
  strings=[triple, multi_double, single],
  extras=apostrophe,
  types="int float char string bool unit list option array decimal",
  constants="true false null None",
)

///|
pub let elixir : Language = language(
  "elixir|#|after alias and case catch cond def defmodule defp do else end fn for if import in not or quote receive require rescue try unless unquote use when with defmacro defprotocol defimpl defstruct",
  strings=[
    Quote("\"\"\"", true, false, "#{"),
    triple_single,
    Quote("\"", true, false, "#{"),
    multi_single,
  ],
  labels=true,
  constants="true false nil",
)

///|
pub let erlang : Language = language(
  "erlang|%|after begin case try cond catch andalso orelse end fun if let of receive when bnot not div rem band and bor bxor bsl bsr or xor",
  strings=[multi_double, multi_single],
  constants="true false undefined ok error",
)

///|
pub let clojure : Language = language(
  "clojure|;|def defn defmacro ns require import fn let loop recur if do when cond and or quote var throw try catch finally new set!",
  strings=[multi_double],
  extras=(x, _) => escaped(x),
  constants="true false nil",
)

///|
pub let zig : Language = language(
  "zig|//|addrspace align allowzero and anyframe anytype asm async break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline noalias nosuspend opaque or orelse packed pub resume return linksection struct suspend switch test threadlocal try union unreachable var volatile while",
  extras=config_value,
  types="bool usize isize u8 u16 u32 u64 i8 i16 i32 i64 f32 f64 void type anyerror comptime_int comptime_float",
  prefixes="@",
  constants="true false null undefined",
)

///|
pub let nix : Language = language(
  "nix|#|if then else assert with let in rec inherit or import",
  block=Some(("/*", "*/")),
  strings=[Quote("''", true, true, "${"), Quote("\"", true, false, "${")],
  extras=config_value,
)

///|
pub let terraform : Language = language(
  "terraform|# //|variable resource provider module output locals data terraform for in if dynamic",
  block=Some(("/*", "*/")),
  strings=[Quote("\"", false, false, "${")],
  extras=(x, _) => shell_text(x),
)

///|
pub let glsl : Language = language(
  "glsl|//|attribute const uniform varying buffer shared coherent volatile restrict readonly writeonly layout flat smooth in out inout float int void bool vec2 vec3 vec4 mat4 sampler2D",
  types="void int uint float bool vec2 vec3 vec4 mat2 mat3 mat4 sampler2D",
  calls="texture normalize dot mix clamp sin cos smoothstep",
  extras=include_file,
)

///|
pub let wgsl : Language = language(
  "wgsl|//|alias break case const const_assert continue continuing default diagnostic discard else enable false fn for if let loop override requires return struct switch true var while",
  nested=true,
  strings=[double],
  prefixes="@",
  types="bool i32 u32 f32 f16 vec2 vec3 vec4 vec2f vec3f vec4f mat4x4 array sampler texture_2d",
  calls="textureSample normalize dot mix clamp sin cos smoothstep",
)

///|
pub let hlsl : Language = language(
  "hlsl|//|cbuffer class compile const discard do else export extern false float float2 float3 float4 for groupshared if in inline inout int interface matrix out register return sampler static struct switch texture true typedef uint uniform vector void while",
  types="void bool int uint float float2 float3 float4 float4x4 half half4 Texture2D SamplerState",
  calls="mul normalize dot lerp clamp sin cos saturate",
  extras=include_file,
)

///|
pub let latex : Language = language(
  "latex|%|begin end section subsection documentclass usepackage newcommand item label ref cite",
  prepare=(x, l) => markup_line(x, l),
  extras=prose,
)
