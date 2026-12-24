import PDFKit
import Foundation

let doc = PDFDocument(url: URL(fileURLWithPath: "_build/sample.pdf"))!
let page = doc.page(at: 0)!
precondition(doc.pageCount == 2 && doc.page(at: 1)!.string == "Next")
precondition(page.string == "Office report 123 中文", "\(page.string ?? "-")")
precondition(page.annotations.first?.url?.absoluteString == "https://example.org/a(b)?q=2")
let ctx = CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8, bytesPerRow: 1280,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
ctx.setFillColor(gray: 1, alpha: 1)
ctx.fill(CGRect(x:0,y:0,width:320,height:160))
ctx.drawPDFPage(page.pageRef!)
try Data(bytes: ctx.data!, count: 320*160*4).write(to: URL(fileURLWithPath: "_build/pdfkit.bgra"))
print("PDFKit text, link and pages OK")
precondition(PDFDocument(url: URL(fileURLWithPath:"_build/numbers.pdf"))!.page(at:0)!.string!.contains("Alive"))
let report = PDFDocument(url: URL(fileURLWithPath:"_build/report.pdf"))!
precondition(report.page(at:0)!.string!.contains("Invoice"))
for n in 1..<report.pageCount {
    let text = report.page(at:n)!.string!
    precondition(text.contains("Product") && text.contains("\(n)/\(report.pageCount-1)"),text)
}
