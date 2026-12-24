///|
pub let javascript : Language = language(
  "javascript", "//", "async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public",
)

///|
pub let typescript : Language = language(
  "typescript", "//", "async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public abstract any asserts boolean declare infer is keyof module namespace never number readonly require satisfies string symbol type undefined unique unknown bigint constructor get global out override set using",
)

///|
pub let jsx : Language = language(
  "jsx", "//", "async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public",
)

///|
pub let tsx : Language = language(
  "tsx", "//", "async await break case catch class const continue debugger default delete do else export extends finally for function if import in instanceof let new of return static super switch this throw try typeof var void while with yield as from enum implements interface package private protected public abstract any asserts boolean declare infer is keyof module namespace never number readonly require satisfies string symbol type undefined unique unknown bigint constructor get global out override set using",
)

///|
pub let json : Language = language("json", "", "null true false")

///|
pub let jsonc : Language = language("jsonc", "//", "null true false")

///|
pub let python : Language = language(
  "python", "#", "and as assert async await break class continue def del elif else except False finally for from global if import in is lambda None nonlocal not or pass raise return True try while with yield match case type",
)

///|
pub let rust : Language = language(
  "rust", "//", "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while abstract become box do final macro override priv typeof unsized virtual yield try union gen",
)

///|
pub let go : Language = language(
  "go", "//", "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
)

///|
pub let c : Language = language(
  "c", "//", "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary",
)

///|
pub let cpp : Language = language(
  "cpp", "//", "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary alignas alignof and asm bool catch class constexpr consteval concept co_await co_return co_yield decltype delete dynamic_cast explicit export false friend mutable namespace new noexcept nullptr operator override private protected public reinterpret_cast requires static_assert static_cast template this throw true try typename using virtual wchar_t and_eq bitand bitor char8_t char16_t char32_t compl const_cast constinit not not_eq or or_eq thread_local typeid xor xor_eq",
)

///|
pub let csharp : Language = language(
  "csharp", "//", "abstract as base bool byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe using virtual void volatile while async await var record yield partial where get set init value",
)

///|
pub let java : Language = language(
  "java", "//", "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for goto if implements import instanceof int interface long native new package private protected public return short static strictfp super switch synchronized this throw throws transient try void volatile while record sealed permits",
)

///|
pub let kotlin : Language = language(
  "kotlin", "//", "as break class continue do else false for fun if in interface is null object package return super this throw true try typealias typeof val var when while by catch constructor init private public inline override suspend actual abstract annotation companion const crossinline data enum expect external final import infix inner internal lateinit noinline open operator out protected reified sealed tailrec vararg",
)

///|
pub let swift : Language = language(
  "swift", "//", "associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as is nil self super try throws async await actor any some borrowing consuming nonisolated macro",
)

///|
pub let objective_c : Language = language(
  "objective-c", "//", "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while _Bool _Atomic _Alignas _Alignof _Generic _Noreturn _Static_assert _Thread_local _Complex _Imaginary interface implementation end protocol property synthesize dynamic selector class public private protected optional required import autoreleasepool try catch finally throw self super",
)

///|
pub let ruby : Language = language(
  "ruby", "#", "alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield BEGIN END __FILE__ __LINE__ __ENCODING__",
)

///|
pub let php : Language = language(
  "php", "//", "abstract and array as break callable case catch class clone const continue declare default die do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile eval exit extends final finally fn for foreach function global goto if implements include instanceof interface isset list match namespace new or print private protected public readonly require return static switch throw trait try unset use var while xor yield",
)

///|
pub let dart : Language = language(
  "dart", "//", "abstract as assert async await base break case catch class const continue default deferred do dynamic else enum export extends extension external factory false final finally for get hide if implements import in interface is late library mixin new null on operator part return sealed set show static super switch this throw true try typedef var void while with yield",
)

///|
pub let scala : Language = language(
  "scala", "//", "abstract case catch class def do else extends false final finally for forSome if implicit import lazy match new null object override package private protected return sealed super this throw trait try true type val var while with yield given then export extension opaque using transparent inline open infix derives",
)

///|
pub let html : Language = language("html", "", "doctype script style", embedded=[
  javascript, css,
])

///|
pub let css : Language = language(
  "css", "", "important import media supports keyframes",
)

///|
pub let scss : Language = language(
  "scss", "//", "extend for each include mixin use while function return important import media supports keyframes forward if else content error warn debug at-root",
)

///|
pub let xml : Language = language("xml", "", "CDATA DOCTYPE")

///|
pub let moonbit : Language = language(
  "moonbit", "//", "as async break catch const continue derive else enum extern fn for guard if impl in is let loop match mut priv pub raise return struct suberror test trait try type while with readonly defer letrec noraise",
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
  match lower[start:] {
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
pub let auto : Language = { ..plain, resolve: Some(find), }
