// Renders HTML files to PNGs with WebKit: swift scripts/snapshot-html.swift out-dir width file.html…
// Set SNAPSHOT_APPEARANCE=light or dark to override the system appearance.
import AppKit
import WebKit

let args = Array(CommandLine.arguments.dropFirst())
let out = URL(filePath: args[0], directoryHint: .isDirectory)
let width = CGFloat(Double(args[1]) ?? 1100)
let files = args.dropFirst(2).map { URL(filePath: $0) }
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

@MainActor final class Shooter: NSObject, WKNavigationDelegate {
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 900))
    var queue: [URL]
    init(_ queue: [URL]) {
        self.queue = queue
        super.init()
        web.navigationDelegate = self
        switch ProcessInfo.processInfo.environment["SNAPSHOT_APPEARANCE"] {
        case "light": web.appearance = NSAppearance(named: .aqua)
        case "dark": web.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
    }
    func next() {
        guard let file = queue.first else { NSApp.terminate(nil); return }
        web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            // Offscreen views don't run animations, and vh follows the frame, so pin both before measuring.
            let hero = width < 700 ? 460 : 560
            let freeze = "const s=document.createElement('style');s.textContent='*,*::before,*::after{animation:none!important;transition:none!important}.hn-masthead{min-height:\(hero)px!important}';document.head.appendChild(s);document.querySelectorAll('.hn-reveal').forEach(e=>e.classList.add('in'));document.querySelectorAll('.hn-bar .fill[data-value]').forEach(e=>{const v=e.dataset.value;e.style.width=(v.includes('/')?v.split('/')[0]/v.split('/')[1]*100:parseFloat(v))+'%'});document.querySelectorAll('.hn-chart').forEach(c=>{const b=[...c.querySelectorAll('i[data-value]')];const m=Math.max(...b.map(i=>parseFloat(i.dataset.value)||0),1);b.forEach(i=>i.style.height=Math.max(2,parseFloat(i.dataset.value)/m*100)+'%')})"
            _ = try? await webView.evaluateJavaScript(freeze)
            let height = (try? await webView.evaluateJavaScript("document.documentElement.scrollHeight")) as? CGFloat ?? 900
            webView.frame.size.height = min(height, 4000)
            webView.evaluateJavaScript("document.querySelectorAll('.hn-reveal').forEach(e => e.classList.add('in'))", completionHandler: nil); try? await Task.sleep(for: .milliseconds(1400))
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: width, height: min(height, 4000))
            if let image = try? await webView.takeSnapshot(configuration: config),
               let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                let file = queue.removeFirst()
                try? png.write(to: out.appending(path: file.deletingPathExtension().lastPathComponent + ".png"))
                let top = WKSnapshotConfiguration()
                top.rect = CGRect(x: 0, y: 0, width: width, height: min(height, width < 700 ? 844 : 760))
                if let image = try? await webView.takeSnapshot(configuration: top), let tiff = image.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: out.appending(path: file.deletingPathExtension().lastPathComponent + "-top.png"))
                }
            } else { queue.removeFirst() }
            next()
        }
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let shooter = MainActor.assumeIsolated { Shooter(files) }
MainActor.assumeIsolated { shooter.next() }
app.run()
