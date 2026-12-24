import AppKit
import WebKit

// No window or app activation. Playwright's WebKit can turn off the page cache
// for the entire context, even for the control document.
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 480, height: 360))
let site = CommandLine.arguments[1]
func check(_ js: String) {
    let deadline = Date().addingTimeInterval(8)
    var answer = false
    var message = ""
    while Date() < deadline && !answer {
        var done = false
        view.evaluateJavaScript(js) { value, error in
            answer = value as? Bool ?? false
            message = String(describing: value ?? (error as Any))
            done = true
        }
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
    }
    if !answer {
        print("WebKit failed", js, message, view.url?.absoluteString ?? "")
        exit(1)
    }
}
view.load(URLRequest(url: URL(string: site + "/app/orders/42/details")!))
check("window.app && app.read() === '/orders/42/details' && (app.dirty(true),app.dirty(false),true)")
view.load(URLRequest(url: URL(string: site + "/away.html")!))
check("document.title === 'Away'")
view.goBack()
check("window.restored === true && app.read() === '/orders/42/details'")
print("WKWebView BFCache restored")
