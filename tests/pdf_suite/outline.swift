// Sample the original paths of three installed fonts, in em, y downward.
import Foundation
import CoreText
let fonts = [("ArialMT","Arial",400,"AgQ"), ("HiraginoSansGB-W3","Hiragino Sans GB",400,"中文山"), ("HelveticaNeue-UltraLight","Helvetica Neue",100,"HOS")]
var tests = [[String:Any]]()
for (postscript, name, weight, text) in fonts {
    let font = CTFontCreateWithName(postscript as CFString, 1000, nil)
    precondition(CTFontCopyPostScriptName(font) as String == postscript)
    for ch in text.utf16 {
        var input = ch, glyph: CGGlyph = 0
        precondition(CTFontGetGlyphsForCharacters(font,&input,&glyph,1))
        var commands = [Double]()
        CTFontCreatePathForGlyph(font,glyph,nil)!.applyWithBlock { element in
            let e = element.pointee, op = Int(e.type.rawValue)
            commands.append(Double(op))
            for i in 0..<[1,1,2,3,0][op] {
                commands.append(e.points[i].x / 1000)
                commands.append(-e.points[i].y / 1000)
            }
        }
        tests.append(["char":String(UnicodeScalar(ch)!),"family":name,"weight":weight,"path":commands])
    }
}
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:tests))
