// Each header lists the language, line comment markers and keywords, separated by |.

///|
pub let javascript : Language = language(
  "javascript|//|async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public",
  strings=[double, single, Quote("`", true, false, "${")],
  labels=true,
  extras=pattern,
  suffix="n",
  constants="true false null undefined NaN Infinity",
)

///|
pub let typescript : Language = language(
  "typescript|//|async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public abstract any asserts boolean declare infer is keyof module namespace never number readonly require satisfies string symbol type undefined unique unknown bigint constructor get global out override set using",
  strings=[double, single, Quote("`", true, false, "${")],
  labels=true,
  extras=pattern,
  suffix="n",
  constants="true false null undefined NaN Infinity",
  types="string boolean bigint number void never any unknown symbol",
)

///|
fn jsx_tags(x : Cursor, l : Language) -> Bool {
  markup(x, l, true)
}

///|
pub let jsx : Language = { ..javascript, name: "jsx", extras: jsx_tags, }

///|
pub let tsx : Language = { ..typescript, name: "tsx", extras: jsx_tags, }

///|
pub let json : Language = language(
  "json|//|null true false",
  strings=[double],
  extras=json_string,
  separator=0,
)

///|
pub let jsonc : Language = { ..json, name: "jsonc", }

///|
pub let python : Language = language(
  "python|#|and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield match case type",
  types="bool int float complex bytes str tuple list dict set type object range",
  constants="True False None Ellipsis NotImplemented",
  calls="print len abs all any bin chr dir enumerate eval filter format getattr hasattr hash hex id input isinstance issubclass iter map max min next open ord pow repr reversed round sorted sum super vars zip",
  prefixes="@",
  extras=(x, l) => interpolated(x, l, "fFrRbBuU"),
  strings=[
    Quote("\"\"\"", true, false, ""),
    Quote("'''", true, false, ""),
    double,
    single,
  ],
  suffix="j J",
)

///|
pub let rust : Language = language(
  "rust|//|as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while abstract become box do final macro override priv typeof unsized virtual yield try union gen",
  types="bool char str u8 u16 u32 u64 u128 usize i8 i16 i32 i64 i128 isize f32 f64",
  constants="true false",
  nested=true,
  prefixes="#!",
  suffix="u8 u16 u32 u64 u128 usize i8 i16 i32 i64 i128 isize f32 f64",
  strings=[Quote("\"", true, false, ""), single],
  extras=rust_extra,
)

///|
pub let go : Language = language(
  "go|//|break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
  types="any bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr",
  constants="true false nil iota",
  calls="append cap clear close complex copy delete imag len make max min new panic print println real recover",
  strings=[double, single, Quote("`", true, true, "")],
  suffix="i",
  modules="package import",
)

///|
pub let c : Language = language(
  "c|//|auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary",
  types="char int long short double float void signed unsigned bool size_t uint8_t uint16_t uint32_t uint64_t",
  constants="true false NULL nullptr",
  suffix="u U l L ll LL f F ul UL ull ULL",
  extras=include_file,
  separator=0,
)

///|
pub let cpp : Language = language(
  "cpp|//|auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary alignas alignof and asm bool catch class constexpr consteval concept co_await co_return co_yield decltype delete dynamic_cast explicit export false friend mutable namespace new noexcept nullptr operator override private protected public reinterpret_cast requires static_assert static_cast template this throw true try typename using virtual wchar_t and_eq bitand bitor char8_t char16_t char32_t compl const_cast constinit not not_eq or or_eq thread_local typeid xor xor_eq",
  types="char int long short double float void signed unsigned bool size_t uint8_t uint16_t uint32_t uint64_t",
  constants="true false NULL nullptr",
  suffix="u U l L ll LL f F ul UL ull ULL",
  extras=include_file,
  separator=39,
)

///|
pub let csharp : Language = language(
  "csharp|//|abstract as base bool byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe using virtual void volatile while async await var record yield partial where get set init value",
  extras=(x, l) => interpolated(x, l, "@$"),
  prefixes="@",
  types="bool byte char decimal double float int long object sbyte short string uint ulong ushort void",
  modules="using namespace",
  suffix="U u L l F f D d M m UL ul",
  strings=[double, single],
)

///|
pub let java : Language = language(
  "java|//|abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while record sealed permits",
  types="byte char double float int long short boolean void",
  modules="package import",
  prefixes="@",
  strings=[Quote("\"\"\"", true, false, ""), double, single],
  suffix="L l f F d D",
)

///|
let templates : Array[Mode] = [
  Quote("\"\"\"", true, true, "$"),
  Quote("\"", false, false, "$"),
  single,
]

///|
pub let kotlin : Language = language(
  "kotlin|//|as break class continue do else false for fun if in interface is null object package return super this throw true try typealias typeof val var when while by catch constructor init private public inline override suspend actual abstract annotation companion const crossinline data enum expect external final import infix inner internal lateinit noinline open operator out protected reified sealed tailrec vararg",
  nested=true,
  types="Long Int Char Boolean String Float Double Byte Unit",
  strings=templates,
  extras=(x, _) => {
    x.s[x.i] == 96 &&
    x.take(x.i + 1 + x.s[x.i + 1:].find("`").map(n => n + 1).unwrap_or(0), None)
  },
  prefixes="@",
  suffix="L uL UL u U f F",
  modules="package import",
)

///|
pub let swift : Language = language(
  "swift|//|associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as is nil self super try throws async await actor any some borrowing consuming nonisolated macro",
  nested=true,
  types="Int UInt Float Double String Bool Character",
  constants="true false nil",
  labels=true,
  prefixes="@",
  extras=swift_string,
  strings=[
    Quote("\"\"\"", true, false, "\\("),
    Quote("\"", false, false, "\\("),
  ],
)

///|
pub let objective_c : Language = language(
  "objective-c|//|auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary interface implementation end protocol property synthesize dynamic selector class public private protected optional required import autoreleasepool try catch finally throw self super",
  types="char int long short double float void signed unsigned bool size_t uint8_t uint16_t uint32_t uint64_t",
  constants="nil Nil YES NO NULL true false",
  suffix="u U l L ll LL f F ul UL ull ULL",
  extras=include_file,
  labels=true,
)

///|
pub let ruby : Language = language(
  "ruby|#|alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield BEGIN END __FILE__ __LINE__ __ENCODING__",
  constants="true false nil",
  strings=[
    Quote("\"", true, false, "#{"),
    Quote("'", true, false, ""),
    Quote("`", true, false, "#{"),
  ],
  extras=(x, l) => here(x, l, true),
  suffix="r i ri",
)

///|
pub let php : Language = language(
  "php|// #|abstract and array as break callable case catch class clone const continue declare default die do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile eval exit extends final finally fn for foreach function global goto if implements include instanceof interface isset list match namespace new or print private protected public readonly require return static switch throw trait try unset use var while xor yield",
  prefixes="$",
  extras=(x, l) => here(x, l, false),
  strings=[
    Quote("\"", true, false, "{$"),
    Quote("'", true, false, ""),
    Quote("`", true, false, "{$"),
  ],
)

///|
pub let dart : Language = language(
  "dart|//|abstract as assert async await base break case catch class const continue default deferred do dynamic else enum export extends extension external factory false final finally for get hide if implements import in interface is late library mixin new null on operator part return sealed set show static super switch this throw true try typedef var void while with yield",
  nested=true,
  types="int double num bool String void dynamic",
  strings=[
    Quote("\"\"\"", true, false, ""),
    Quote("'''", true, false, ""),
    Quote("\"", false, false, "$"),
    Quote("'", false, false, "$"),
  ],
  member_kind=None,
  modules="import export library part",
  prefixes="@",
)

///|
pub let scala : Language = language(
  "scala|//|abstract case catch class def do else extends false final finally for forSome if implicit import lazy match new null object override package private protected return sealed super this throw trait try true type val var while with yield given then export extension opaque using transparent inline open infix derives",
  nested=true,
  strings=templates,
  extras=(x, _) => {
    let i = x.i
    if x.s[i] == 34 && !word(at(x.s, i - 1)) {
      let multi = x.has("\"\"\"")
      x.stack.push(if multi { Quote("\"\"\"", true, true, "") } else { double })
      return x.take(i + (if multi { 3 } else { 1 }), Some(Literal))
    }
    x.s[i] == 39 &&
    at(x.s, i + 1) != 92 &&
    at(x.s, i + 2) != 39 &&
    x.take(i + 1, None)
  },
  suffix="L l d D f F",
  modules="package import",
)

///|
pub let html : Language = language(
  "html||doctype script style",
  extras=(x, l) => markup(x, l, false),
  embedded=[javascript, css],
)

///|
pub let css : Language = language(
  "css||important import media supports keyframes",
  block=Some(("/*", "*/")),
  suffix="px em ex ch rem vw vh vmin vmax pt pc mm cm in fr % deg rad turn ms s Hz kHz dpi dppx",
  extras=sheet,
)

///|
pub let scss : Language = language(
  "scss|//|extend for each include mixin use while function return important import media supports keyframes forward if else content error warn debug at-root",
  block=Some(("/*", "*/")),
  suffix="px em ex ch rem vw vh vmin vmax pt pc mm cm in fr % deg rad turn ms s Hz kHz dpi dppx",
  extras=sheet,
)

///|
pub let xml : Language = language("xml||CDATA DOCTYPE", extras=(x, l) => {
  markup(x, l, false)
})

///|
pub let moonbit : Language = language(
  "moonbit|//|as async break catch const continue derive else enum extern fn for guard if impl in is let loop match mut priv pub raise return struct suberror test trait try type while with readonly defer letrec noraise",
  constants="true false",
  block=None,
  extras=(x, _) => {
    (x.has("b\"") && x.take(x.i + 1, Some(Literal))) ||
    ((x.has("#|") || x.has("$|")) && x.take(x.s.length(), Some(Literal)))
  },
  strings=[Quote("\"", false, false, "\\{"), single],
  suffix="UL L U N F",
)

///|
/// Resolve a language name, extension or path. Unknown names leave text plain.
pub fn find(s : String) -> Language {
  let lower = s.to_lower()
  let mut start = 0
  for i = 0; i < lower.length(); i = i + 1 {
    if lower[i] == 47 || lower[i] == 92 || lower[i] == 46 {
      start = i + 1
    }
  }
  if lower == "cmakelists.txt" ||
    lower.has_suffix("/cmakelists.txt") ||
    lower.has_suffix("\\cmakelists.txt") {
    return cmake
  }
  match lower[start:] {
    "markdown" | "md" | "mdx" => markdown
    "yaml" | "yml" => yaml
    "toml" => toml
    "ini" | "cfg" | "conf" | "properties" => ini
    "sql" | "ddl" | "dml" => sql
    "bash"
    | "sh"
    | "shell"
    | "shellscript"
    | "zsh"
    | "bashrc"
    | "bash_profile" => bash
    "powershell" | "ps1" | "psm1" | "pwsh" | "psd1" => powershell
    "dockerfile" | "containerfile" | "docker" => dockerfile
    "makefile" | "make" | "mk" | "gnumakefile" => makefile
    "cmake" => cmake
    "diff" | "patch" => diff
    "graphql" | "gql" => graphql
    "protobuf" | "proto" => protobuf
    "lua" => lua
    "perl" | "pl" | "pm" => perl
    "r" | "rscript" => r
    "julia" | "jl" => julia
    "haskell" | "hs" => haskell
    "ocaml" | "ml" | "mli" => ocaml
    "fsharp" | "fs" | "fsx" | "f#" | "fsi" => fsharp
    "elixir" | "ex" | "exs" => elixir
    "erlang" | "erl" | "hrl" | "escript" => erlang
    "clojure" | "clj" | "cljs" | "cljc" | "edn" => clojure
    "zig" => zig
    "nix" => nix
    "terraform" | "tf" | "tfvars" | "hcl" => terraform
    "glsl" | "vert" | "frag" => glsl
    "wgsl" => wgsl
    "hlsl" | "fx" | "hlsli" => hlsl
    "latex" | "tex" | "sty" => latex
    "javascript" | "js" | "cjs" | "mjs" | "es6" => javascript
    "typescript" | "ts" | "cts" | "mts" => typescript
    "jsx" => jsx
    "tsx" => tsx
    "json" => json
    "jsonc" => jsonc
    "python" | "py" | "pyw" | "pyi" | "python3" => python
    "rust" | "rs" => rust
    "go" | "golang" => go
    "c" | "h" => c
    "cpp" | "c++" | "cc" | "cxx" | "hh" | "hxx" | "hpp" => cpp
    "csharp" | "cs" | "c#" => csharp
    "java" => java
    "kotlin" | "kt" | "kts" => kotlin
    "swift" => swift
    "objective-c" | "objc" | "m" | "mm" => objective_c
    "ruby" | "rb" | "rake" | "gemfile" | "rakefile" => ruby
    "php" | "phtml" | "php8" => php
    "dart" => dart
    "scala" | "sc" => scala
    "html" | "htm" => html
    "css" => css
    "scss" => scss
    "xml" | "svg" | "xhtml" | "xsl" => xml
    "moonbit" | "mbt" | "mbti" => moonbit
    _ => plain
  }
}

///|
/// Use the fence label or diff path to choose the grammar.
pub let auto : Language = {
  ..plain,
  resolve: Some(path => {
    let l = find(path)
    { ..l, resolve: Some(find), }
  }),
}
