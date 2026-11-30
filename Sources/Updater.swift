// Tự cập nhật qua GitHub Releases.
// Mỗi bản phát hành (tag vX.Y) đính kèm file Sidebox-X.Y.zip. App kiểm tra lúc mở và mỗi 6 giờ;
// có bản mới thì hỏi người dùng, tải zip, thay app cũ rồi mở lại.
import Cocoa

let updateRepo = "tiannguyen14/sidebox"

final class Updater: NSObject {
    static let shared = Updater()
    private var timer: Timer?
    private var busy = false
    private var panel: NSPanel?

    var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in self.check(manual: false) }
    }

    @objc func checkNow() { check(manual: true) }

    /// a > b theo từng số (1.10 > 1.9)
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func check(manual: Bool) {
        guard !busy, let url = URL(string: "https://api.github.com/repos/\(updateRepo)/releases/latest") else { return }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Sidebox-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, err in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let json, let tag = json["tag_name"] as? String else {
                    if manual { self.info(L("Không kiểm tra được bản cập nhật", "Couldn't check for updates"),
                                          err?.localizedDescription ?? L("Chưa có bản phát hành nào trên GitHub.", "No releases on GitHub yet.")) }
                    return
                }
                let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let assets = json["assets"] as? [[String: Any]] ?? []
                let zip = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
                    .flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
                guard Updater.isNewer(version, than: self.currentVersion), let zip else {
                    if manual { self.info(L("Sidebox đang là bản mới nhất", "Sidebox is up to date"),
                                          L("Phiên bản \(self.currentVersion).", "Version \(self.currentVersion).")) }
                    return
                }
                if !manual && UserDefaults.standard.string(forKey: "skipVersion") == version { return }
                self.offer(version, notes: json["body"] as? String ?? "", zip: zip)
            }
        }.resume()
    }

    private func info(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    private func offer(_ version: String, notes: String, zip: URL) {
        let a = NSAlert()
        a.messageText = L("Đã có Sidebox \(version)", "Sidebox \(version) is available")
        var text = L("Bạn đang dùng bản \(currentVersion).", "You have version \(currentVersion).")
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { text += "\n\n" + (n.count > 700 ? String(n.prefix(700)) + "…" : n) }
        a.informativeText = text
        a.addButton(withTitle: L("Cập nhật và mở lại", "Update and Relaunch"))
        a.addButton(withTitle: L("Để sau", "Later"))
        a.addButton(withTitle: L("Bỏ qua bản này", "Skip This Version"))
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: install(zip, version: version)
        case .alertThirdButtonReturn: UserDefaults.standard.set(version, forKey: "skipVersion")
        default: break
        }
    }

    private func showProgress(_ text: String) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 70), styleMask: [.titled, .hudWindow, .utilityWindow],
                        backing: .buffered, defer: false)
        p.title = "Sidebox"
        let spin = NSProgressIndicator(frame: NSRect(x: 20, y: 25, width: 20, height: 20))
        spin.style = .spinning
        spin.startAnimation(nil)
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 52, y: 26, width: 240, height: 18)
        p.contentView?.addSubview(spin)
        p.contentView?.addSubview(label)
        p.center()
        p.orderFrontRegardless()
        panel = p
    }

    private func fail(_ why: String) {
        busy = false
        panel?.close()
        panel = nil
        info(L("Cập nhật không thành công", "Update failed"), why)
    }

    private func install(_ zip: URL, version: String) {
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            return fail(L("Không ghi được vào \(target.deletingLastPathComponent().path). Hãy tải bản mới trên GitHub và kéo vào Applications.",
                          "Can't write to \(target.deletingLastPathComponent().path). Download the new version from GitHub and drag it to Applications."))
        }
        busy = true
        showProgress(L("Đang tải Sidebox \(version)…", "Downloading Sidebox \(version)…"))
        URLSession.shared.downloadTask(with: zip) { tmp, _, err in
            guard let tmp else {
                return DispatchQueue.main.async { self.fail(err?.localizedDescription ?? "download") }
            }
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("sidebox-update-\(UUID().uuidString)")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let z = dir.appendingPathComponent("Sidebox.zip")
            try? fm.moveItem(at: tmp, to: z)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", z.path, dir.path]
            try? unzip.run()
            unzip.waitUntilExit()
            let newApp = dir.appendingPathComponent("Sidebox.app")
            let id = Bundle(url: newApp)?.bundleIdentifier
            DispatchQueue.main.async {
                guard unzip.terminationStatus == 0, id == Bundle.main.bundleIdentifier else {
                    return self.fail(L("File cập nhật bị lỗi.", "The update file is invalid."))
                }
                // Chờ app cũ thoát hẳn => thay bằng bản mới => mở lại
                let script = """
                    while kill -0 "$1" 2>/dev/null; do sleep 0.3; done
                    rm -rf "$3" && mv "$2" "$3"
                    xattr -dr com.apple.quarantine "$3" 2>/dev/null
                    open "$3"
                    """
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/sh")
                p.arguments = ["-c", script, "sh", "\(ProcessInfo.processInfo.processIdentifier)", newApp.path, target.path]
                do { try p.run() } catch { return self.fail(error.localizedDescription) }
                NSApp.terminate(nil)
            }
        }.resume()
    }
}
