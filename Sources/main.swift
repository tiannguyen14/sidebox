// Sidebox — trình duyệt nhiều tài khoản kiểu Singlebox, native macOS (WKWebView).
// Mỗi dịch vụ có kho cookie riêng => đăng nhập nhiều Gmail cùng lúc.

import Cocoa
import WebKit
import UserNotifications

// MARK: - Model

struct Service: Codable {
    var id: String
    var name: String
    var url: String
    var muted = false     // tắt thông báo (banner) + không tính badge vào Dock
    var quiet: Bool { muted && silent }  // tắt cả 2 => badge xám, không tính vào Dock
    var silent = false    // tắt tiếng: thông báo không kêu + tắt âm thanh trang (video, cuộc gọi...)
    var autoSleep = false
    var zoom = 1.0
    var color: String?    // màu nhận diện (key trong identityColors)
    var account: String?  // tên/email tài khoản đọc được từ trang (để hiện tooltip)

    init(name: String, url: String, autoSleep: Bool) {
        id = UUID().uuidString
        self.name = name
        self.url = url
        self.autoSleep = autoSleep
    }

    enum CodingKeys: String, CodingKey { case id, name, url, muted, silent, autoSleep, zoom, color, account }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(String.self, forKey: .url)
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        silent = try c.decodeIfPresent(Bool.self, forKey: .silent) ?? false
        autoSleep = try c.decodeIfPresent(Bool.self, forKey: .autoSleep) ?? false
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1.0
        color = try c.decodeIfPresent(String.self, forKey: .color)
        account = try c.decodeIfPresent(String.self, forKey: .account)
    }
}

let identityColors: [(key: String, name: String, en: String, color: NSColor)] = [
    ("red", "Đỏ", "Red", .systemRed), ("orange", "Cam", "Orange", .systemOrange), ("yellow", "Vàng", "Yellow", .systemYellow),
    ("green", "Xanh lá", "Green", .systemGreen), ("teal", "Xanh ngọc", "Teal", .systemTeal), ("blue", "Xanh dương", "Blue", .systemBlue),
    ("purple", "Tím", "Purple", .systemPurple), ("pink", "Hồng", "Pink", .systemPink), ("brown", "Nâu", "Brown", .systemBrown),
    ("gray", "Xám", "Gray", .systemGray),
]

// MARK: - Ngôn ngữ (Tiếng Việt / English)

/// "vi" hoặc "en" (mặc định tiếng Việt; đổi trong menu Sidebox → Ngôn ngữ / Language).
var lang: String = UserDefaults.standard.string(forKey: "language") ?? "vi"

func L(_ vi: String, _ en: String) -> String { lang == "en" ? en : vi }

func identityColor(_ key: String?) -> NSColor? { identityColors.first { $0.key == key }?.color }

func swatch(_ c: NSColor?) -> NSImage {
    NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
        let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
        if let c { c.setFill(); p.fill() } else { NSColor.secondaryLabelColor.setStroke(); p.stroke() }
        return true
    }
}

/// (tên, url, tự ngủ mặc định)
let presets: [(String, String, Bool)] = [
    ("Gmail", "https://mail.google.com/mail/u/0/", false),
    ("Google Calendar", "https://calendar.google.com/", false),
    ("Instagram", "https://www.instagram.com/", true),
    ("Threads", "https://www.threads.com/", true),
    ("Messenger", "https://www.messenger.com/", false),
    ("Zalo", "https://chat.zalo.me/", false),
    ("WhatsApp", "https://web.whatsapp.com/", false),
    ("Facebook", "https://www.facebook.com/", true),
    ("Google Drive", "https://drive.google.com/", true),
    ("Slack", "https://app.slack.com/client", false),
    ("Notion", "https://www.notion.so/", true),
]

enum Store {
    static let dir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sidebox", isDirectory: true)
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("icons"), withIntermediateDirectories: true)
        return u
    }()
    static var file: URL { dir.appendingPathComponent("services.json") }
    static func iconURL(_ id: String) -> URL { dir.appendingPathComponent("icons/\(id).png") }
    static func avatarURL(_ id: String) -> URL { dir.appendingPathComponent("icons/\(id)-avatar.png") }

    static func load() -> [Service] {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode([Service].self, from: d) {
            return s
        }
        return [
            Service(name: "Google Calendar", url: "https://calendar.google.com/", autoSleep: false),
            Service(name: "Gmail", url: "https://mail.google.com/mail/u/0/", autoSleep: false),
            Service(name: "Instagram", url: "https://www.instagram.com/", autoSleep: true),
            Service(name: "Threads", url: "https://www.threads.com/", autoSleep: true),
        ]
    }

    static func save(_ s: [Service]) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted]
        if let d = try? e.encode(s) { try? d.write(to: file, options: .atomic) }
    }
}

// MARK: - Helpers

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class ClosureItem: NSMenuItem {
    let handler: () -> Void
    init(_ title: String, key: String = "", mods: NSEvent.ModifierFlags = .command, state: Bool? = nil, _ h: @escaping () -> Void) {
        handler = h
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        keyEquivalentModifierMask = mods
        target = self
        if let state { self.state = state ? .on : .off }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func fire() { handler() }
}

final class PresetHandler: NSObject {
    let onChange: (Int) -> Void
    init(_ f: @escaping (Int) -> Void) { onChange = f }
    @objc func changed(_ sender: NSPopUpButton) { onChange(sender.indexOfSelectedItem) }
}

func placeholderIcon(_ name: String) -> NSImage {
    let letter = String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
    let seed = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    let color = NSColor(hue: CGFloat(seed % 360) / 360, saturation: 0.6, brightness: 0.8, alpha: 1)
    return NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: color,
        ]
        let s = letter as NSString
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: (r.width - sz.width) / 2, y: (r.height - sz.height) / 2), withAttributes: attrs)
        return true
    }
}

func parseBadge(_ title: String) -> Int {
    guard let r = title.range(of: #"\(([\d.,]+)\+?\)"#, options: .regularExpression) else { return 0 }
    return Int(title[r].filter(\.isNumber)) ?? 0
}

func safariVersion() -> String {
    let p = "/Applications/Safari.app/Contents/Info.plist"
    if let d = NSDictionary(contentsOfFile: p), let v = d["CFBundleShortVersionString"] as? String { return v }
    return "26.0"
}

/// Gỡ link chuyển hướng (google.com/url?q=…, l.instagram.com/?u=…) để mở thẳng link thật.
func unwrapRedirect(_ url: URL) -> URL {
    guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), let h = c.host?.lowercased() else { return url }
    var key: String?
    if h.hasSuffix("google.com") && c.path == "/url" { key = "q" }
    if h.hasPrefix("l.") && ["instagram.com", "facebook.com", "messenger.com", "threads.com", "threads.net"].contains(where: { h.hasSuffix($0) }) { key = "u" }
    guard let key else { return url }
    let v = c.queryItems?.first(where: { $0.name == key })?.value ?? c.queryItems?.first(where: { $0.name == "url" })?.value
    if let v, let u = URL(string: v), u.scheme?.hasPrefix("http") == true { return u }
    return url
}

func baseDomain(_ host: String) -> String {
    let p = host.lowercased().split(separator: ".")
    if p.count >= 3, p.last!.count == 2, ["com", "net", "org", "gov", "edu", "co"].contains(String(p[p.count - 2])) {
        return p.suffix(3).joined(separator: ".")
    }
    return p.suffix(2).joined(separator: ".")
}

let authDomains: Set<String> = [
    "google.com", "gstatic.com", "googleusercontent.com", "facebook.com", "instagram.com",
    "threads.com", "threads.net", "apple.com",
]
let authHosts: Set<String> = [
    "accounts.google.com", "accounts.youtube.com", "www.facebook.com", "m.facebook.com",
    "appleid.apple.com", "www.instagram.com", "www.threads.com", "www.threads.net",
]

/// Link họp trực tuyến (Google Meet, Zoom, Teams) => mở thẳng bằng trình duyệt mặc định,
/// vì cần camera/mic, chia sẻ màn hình, tiện ích… chạy tốt hơn trong trình duyệt/app riêng.
func opensInBrowser(_ url: URL) -> Bool {
    guard let h = url.host?.lowercased() else { return false }
    return h == "meet.google.com" || h == "zoom.us" || h.hasSuffix(".zoom.us")
        || h == "teams.microsoft.com" || h == "teams.live.com"
}

/// Messenger tô bong bóng tin nhắn bằng 1 lớp gradient phía sau khung chat; khi macOS hiện thanh cuộn
/// cố định (có cắm chuột), rãnh trong suốt của thanh cuộn để lộ gradient => sọc tím-xanh.
/// Giữ thanh cuộn nhưng tô rãnh bằng màu nền khung chat (sáng/tối theo Messenger) để che gradient.
let messengerCSS = """
(function () {
  const h = location.hostname;
  if (!/(^|\\.)messenger\\.com$/.test(h) && !/(^|\\.)facebook\\.com$/.test(h)) return;
  const bg = 'var(--messenger-card-background, var(--card-background, Canvas))';
  const css = '::-webkit-scrollbar { width: 10px; height: 10px; background-color: ' + bg + ' !important; }'
    + '::-webkit-scrollbar-track { background-color: ' + bg + ' !important; }'
    + '::-webkit-scrollbar-corner { background-color: ' + bg + ' !important; }'
    + '::-webkit-scrollbar-thumb { background-color: rgba(128,128,128,.45); border-radius: 5px; border: 2px solid transparent; background-clip: content-box; }'
    + '::-webkit-scrollbar-thumb:hover { background-color: rgba(128,128,128,.7); }';
  const add = () => {
    const st = document.createElement('style');
    st.textContent = css;
    (document.head || document.documentElement).appendChild(st);
  };
  if (document.documentElement) add(); else document.addEventListener('DOMContentLoaded', add);
  // Messenger giờ dùng scrollbar-width/scrollbar-color (chuẩn mới) => WebKit bỏ qua kiểu ::-webkit-scrollbar ở trên.
  // Khi một khung cuộn (kể cả cuộn tự động lúc mở cuộc trò chuyện), trả nó về kiểu cũ để áp màu rãnh.
  // Khung cố ý ẩn thanh cuộn (scrollbar-width: none) thì giữ nguyên.
  const seen = new WeakSet();
  document.addEventListener('scroll', (e) => {
    const el = e.target;
    if (!(el instanceof Element) || seen.has(el)) return;
    seen.add(el);
    const cs = getComputedStyle(el);
    if (cs.scrollbarWidth === 'none') return;
    let changed = false;
    if (cs.scrollbarWidth !== 'auto') { el.style.setProperty('scrollbar-width', 'auto', 'important'); changed = true; }
    if (cs.scrollbarColor && cs.scrollbarColor !== 'auto') { el.style.setProperty('scrollbar-color', 'auto', 'important'); changed = true; }
    if (!changed) return;
    // WebKit chỉ đổi kiểu thanh cuộn khi tạo lại => bật/tắt overflow một nhịp, giữ nguyên vị trí cuộn
    const top = el.scrollTop, left = el.scrollLeft;
    const ov = el.style.getPropertyValue('overflow'), pr = el.style.getPropertyPriority('overflow');
    el.style.setProperty('overflow', 'hidden', 'important');
    void el.offsetHeight;
    if (ov) el.style.setProperty('overflow', ov, pr); else el.style.removeProperty('overflow');
    el.scrollTop = top; el.scrollLeft = left;
  }, { capture: true, passive: true });
})();
"""

let shimJS = """
(function () {
  const post = (m) => { try { window.webkit.messageHandlers.sidebox.postMessage(m); } catch (e) {} };
  class SBNotification extends EventTarget {
    constructor(title, options) {
      super();
      const o = options || {};
      this.title = String(title || ''); this.body = String(o.body || ''); this.tag = o.tag || '';
      this.icon = o.icon || ''; this.data = o.data;
      this.onclick = null; this.onshow = null; this.onclose = null; this.onerror = null;
      post({ type: 'notify', title: this.title, body: this.body, icon: String(this.icon || '') });
    }
    close() {}
    static get permission() { return 'granted'; }
    static requestPermission(cb) { if (typeof cb === 'function') cb('granted'); return Promise.resolve('granted'); }
  }
  try { Object.defineProperty(window, 'Notification', { value: SBNotification, writable: true, configurable: true }); }
  catch (e) { window.Notification = SBNotification; }
  // Một số trang (Messenger, Facebook…) hiện thông báo qua Service Worker thay vì new Notification()
  if (window.ServiceWorkerRegistration) {
    const P = ServiceWorkerRegistration.prototype;
    P.showNotification = function (title, options) {
      const o = options || {};
      post({ type: 'notify', title: String(title || ''), body: String(o.body || ''), icon: String(o.icon || '') });
      return Promise.resolve();
    };
    P.getNotifications = function () { return Promise.resolve([]); };
  }
  if (navigator.permissions && navigator.permissions.query) {
    const q = navigator.permissions.query.bind(navigator.permissions);
    navigator.permissions.query = (d) => (d && d.name === 'notifications')
      ? Promise.resolve({ state: 'granted', status: 'granted', onchange: null, addEventListener() {}, removeEventListener() {} })
      : q(d);
  }
})();
"""

/// Đọc nội dung mới nhất để làm preview thông báo: Gmail (thư chưa đọc đầu tiên), Messenger (cuộc trò chuyện chưa đọc trên cùng).
let previewJS = """
(() => {
  const h = location.hostname, clean = (s) => (s || '').replace(/\\s+/g, ' ').trim();
  if (h === 'mail.google.com') {
    const row = document.querySelector('tr.zA.zE');
    if (!row) return null;
    const who = row.querySelector('.yX [email], .yW [email], .zF, .yP');
    const subj = row.querySelector('.bog'), snip = row.querySelector('.y2');
    return { kind: 'mail', sender: clean(who && (who.getAttribute('name') || who.textContent)),
             subject: clean(subj && subj.textContent), snippet: clean(snip && snip.textContent).replace(/^[-–—]\\s*/, '') };
  }
  if (/(^|\\.)messenger\\.com$/.test(h) || /(^|\\.)facebook\\.com$/.test(h)) {
    // chỉ các dòng cuộc trò chuyện (bỏ nút "Đoạn chat", Marketplace, Tin nhắn đang chờ…)
    const rows = [...document.querySelectorAll('[role="row"] a[href*="/t/"]')].filter(a => clean(a.innerText));
    if (!rows.length) return null;
    const unread = (a) => /Tin nhắn chưa đọc|Unread message/i.test(a.innerText) ||
      [...a.querySelectorAll('span')].some(x => !x.children.length && clean(x.textContent) && +getComputedStyle(x).fontWeight >= 600);
    const a = rows.find(unread) || rows[0];
    const skip = /^(Đang hoạt động|Active now|Tin nhắn chưa đọc:?|Unread messages?:?|·)$/i;
    const time = /^·?\\s*(khoảng\\s*)?\\d+\\s*(giây|phút|giờ|ngày|tuần|năm|s|m|h|d|w|y|min|mins|hr|hrs)$/i;
    const lines = a.innerText.split('\\n').map(clean).filter(l => l && !skip.test(l) && !time.test(l));
    const name = lines[0] || '';
    let text = (lines[1] || '').replace(/\\s*·\\s*(khoảng\\s*)?\\d+\\s*\\S+$/, ''), sender = '';
    // nhóm: "Dũng: nội dung" (tên ngắn, viết hoa) — tin của chính mình ("Bạn:") thì bỏ qua
    const m = text.match(/^([^:]{1,30}):\\s+([\\s\\S]+)$/);
    if (m && /^\\p{Lu}/u.test(m[1]) && m[1].split(' ').length <= 4 && !/^(Bạn|You)$/i.test(m[1]) && m[1] !== name) {
      sender = m[1]; text = m[2];
    }
    let img = '', best = 0;
    for (const i of a.querySelectorAll('img, image')) {
      const src = i.getAttribute('src') || i.getAttribute('xlink:href') || i.getAttribute('href') || '';
      const w = i.getBoundingClientRect().width;
      if (/^https?:/.test(src) && w > best) { best = w; img = src; }
    }
    return { kind: 'chat', name, sender, text, img };
  }
  return null;
})()
"""

let iconJS = """
(() => {
  let best = null, bs = -1;
  for (const l of document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="shortcut icon"]')) {
    if (!l.href || l.href.startsWith('data:') || l.href.startsWith('blob:')) continue;
    const s = parseInt(((l.sizes && l.sizes.value) || '').split('x')[0]) || (l.rel.includes('apple') ? 180 : 16);
    if (s > bs) { bs = s; best = l.href; }
  }
  return best || (location.origin + '/favicon.ico');
})()
"""

/// Avatar + tên tài khoản Google (nút tài khoản góc phải trên Gmail/Calendar/Drive…).
let avatarJS = """
(() => {
  // Messenger/Facebook: nút tài khoản ("Tên @user - Cài đặt, trợ giúp…"), ảnh nằm trong <svg><image>
  if (/(^|\\.)(messenger|facebook)\\.com$/.test(location.hostname)) {
    const re = /Cài đặt, trợ giúp|Settings, help|Trang cá nhân của bạn|Your profile/i;
    const b = document.querySelector('[aria-controls="mw-inbox-settings-menu"]')
      || [...document.querySelectorAll('[role="button"][aria-label], [role="link"][aria-label]')].find(e => re.test(e.getAttribute('aria-label')));
    if (!b) return null;
    const i = b.querySelector('image, img');
    const src = i && (i.getAttribute('xlink:href') || i.getAttribute('href') || i.src);
    const al = b.getAttribute('aria-label') || '';
    return { src: src || null, label: /Cài đặt, trợ giúp|Settings, help/i.test(al) ? al.split(/\\s[-–]\\s/)[0].trim() : '' };
  }
  // Chỉ tìm trong thanh đầu trang (tránh dính email trong danh sách thư)
  const root = document.querySelector('header, [role="banner"], #gb') || document;
  const cands = [...root.querySelectorAll('a[href*="accounts.google.com/SignOutOptions"], [aria-label*="@"]')];
  const a = cands.find(e => /\\(.+@.+\\)/.test(e.getAttribute('aria-label') || '')) || cands[0];
  if (!a) return null;
  // Nút có thể chứa: vòng màu Google One, logo công ty (Workspace)... => lấy đúng ảnh đại diện
  const imgs = [...a.querySelectorAll('img')].filter(i => i.src && !/\\.svg|gstatic\\.com|logo|cpanel/i.test(i.src));
  const img = imgs.find(i => /googleusercontent\\.com|\\/ogw\\//.test(i.src)) || imgs[imgs.length - 1];
  return { src: img ? img.src : null, label: a.getAttribute('aria-label') || '' };
})()
"""

/// Messenger: theo dõi mọi âm thanh trang phát (cả <audio> tạo ngầm, AudioContext, khung fbsbx.com)
/// để sau cuộc gọi tắt được chuông còn kẹt mà không cần tải lại trang.
let callAudioJS = """
(() => {
  if (!/(^|\\.)(messenger|facebook)\\.com$|(^|\\.)fbsbx\\.com$/.test(location.hostname) || window.__sbAudio) return;
  const media = new Set(), ctxs = new Set(), held = new Set(), blocked = new Set(), last = new WeakMap();
  let since = 0;
  const incoming = () => window === window.top && [...document.querySelectorAll('[role="dialog"], [role="alertdialog"]')]
    .some(d => /Chấp nhận|Trả lời|Accept|Answer/i.test(d.innerText || ''));
  const P = HTMLMediaElement.prototype, play = P.play;
  P.play = function () {
    media.add(this); last.set(this, Date.now());
    if (!this.srcObject && blocked.has(this.currentSrc || this.src)) {
      // có cuộc gọi đến mới (hộp thoại Chấp nhận/Trả lời) hoặc đã quá 15 phút => cho kêu lại bình thường
      if (Date.now() - since > 900000 || incoming()) api.unblock(); else return Promise.resolve();
    }
    return play.apply(this, arguments);
  };
  const AC = window.AudioContext || window.webkitAudioContext;
  if (AC) {
    const W = class extends AC { constructor(...a) { super(...a); ctxs.add(this); } };
    window.AudioContext = W;
    if (window.webkitAudioContext) window.webkitAudioContext = W;
  }
  const frames = (m) => { for (const f of document.querySelectorAll('iframe')) { try { f.contentWindow.postMessage(m, '*'); } catch (e) {} } };
  const api = window.__sbAudio = {
    silence() {
      const now = since = Date.now();
      for (const m of media) {
        if (m.srcObject) continue;  // luồng gọi thật, không đụng
        if (!m.paused || now - (last.get(m) || 0) < 10000) { blocked.add(m.currentSrc || m.src); try { m.pause(); } catch (e) {} }
      }
      for (const c of ctxs) if (c.state === 'running') { held.add(c); c.suspend().catch(() => {}); }
      frames({ sbAudio: 'silence' });
    },
    unblock() {
      blocked.clear();
      for (const c of held) c.resume().catch(() => {});
      held.clear();
      frames({ sbAudio: 'unblock' });
    }
  };
  window.addEventListener('message', (e) => {
    const k = e.data && e.data.sbAudio;
    if (k === 'silence' || k === 'unblock') api[k]();
  });
})()
"""

// MARK: - Web view

/// Kéo thả file: AppKit tìm đích thả qua _hitTest:dragTypes:, và WKWebView trả về chính nó cả khi đang ẩn.
/// Các ô xếp chồng nhau => file rơi vào ô ẩn nằm trên cùng, ô đang hiện (Gmail, Messenger…) không nhận được gì.
/// Ô ẩn (hoặc nằm trong khung đã ẩn) thì bỏ qua để file tới đúng ô đang hiện.
final class SideboxWebView: WKWebView {
    @objc(_hitTest:dragTypes:) func dragHitTest(_ p: UnsafeMutablePointer<NSPoint>, dragTypes t: NSSet) -> NSView? {
        if isHiddenOrHasHiddenAncestor { return nil }
        let sel = NSSelectorFromString("_hitTest:dragTypes:")
        guard let m = class_getInstanceMethod(WKWebView.self, sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSPoint>, NSSet) -> Unmanaged<NSView>?
        return unsafeBitCast(method_getImplementation(m), to: Fn.self)(self, sel, p, t)?.takeUnretainedValue()
    }
}

// MARK: - Sidebar item

/// Nhãn không bắt chuột => kéo/double-click thanh tiêu đề vẫn hoạt động như thường.
final class PassthroughLabel: NSTextField {
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

final class SidebarItem: NSView {
    let highlight = NSView()
    let tile = NSView()
    let iconView = NSImageView()
    let badgeBg = NSView()
    let badgeLabel = NSTextField(labelWithString: "")
    let muteView = NSImageView()
    let avatarView = NSImageView()
    let nameLabel = NSTextField(labelWithString: "")
    lazy var widthC = widthAnchor.constraint(equalToConstant: 72)
    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu)?
    var onDrag: ((NSEvent) -> Void)?     // đang kéo (để sắp xếp lại)
    var onDragEnd: (() -> Void)?
    private var downAt: NSPoint?
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        for v in [highlight, tile, iconView, badgeBg, badgeLabel, muteView, avatarView, nameLabel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 10
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tile.layer?.backgroundColor = NSColor.white.cgColor
        tile.layer?.borderWidth = 0.5
        tile.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
        iconView.imageScaling = .scaleProportionallyUpOrDown
        badgeBg.wantsLayer = true
        badgeBg.layer?.cornerRadius = 8
        badgeLabel.font = .systemFont(ofSize: 10, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.alignment = .center
        muteView.image = NSImage(systemSymbolName: "bell.slash.fill", accessibilityDescription: L("Đã tắt tiếng", "Sound off"))
        muteView.contentTintColor = .systemGray
        avatarView.imageScaling = .scaleProportionallyUpOrDown
        avatarView.wantsLayer = true
        avatarView.layer?.cornerRadius = 10
        avatarView.layer?.masksToBounds = true
        avatarView.layer?.borderWidth = 1.5
        avatarView.layer?.borderColor = NSColor.white.cgColor
        nameLabel.font = .systemFont(ofSize: 10, weight: .medium)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1

        addSubview(highlight)
        addSubview(tile)
        tile.addSubview(iconView)
        addSubview(nameLabel)
        addSubview(muteView)
        addSubview(avatarView)
        addSubview(badgeBg)
        badgeBg.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            widthC,
            heightAnchor.constraint(equalToConstant: 62),
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            highlight.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            highlight.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            highlight.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            tile.widthAnchor.constraint(equalToConstant: 36),
            tile.heightAnchor.constraint(equalToConstant: 36),
            tile.centerXAnchor.constraint(equalTo: centerXAnchor),
            tile.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            iconView.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
            nameLabel.topAnchor.constraint(equalTo: tile.bottomAnchor, constant: 3),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            muteView.widthAnchor.constraint(equalToConstant: 12),
            muteView.heightAnchor.constraint(equalToConstant: 12),
            muteView.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 5),
            muteView.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: 3),
            avatarView.widthAnchor.constraint(equalToConstant: 20),
            avatarView.heightAnchor.constraint(equalToConstant: 20),
            avatarView.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: -6),
            avatarView.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: 5),
            badgeBg.heightAnchor.constraint(equalToConstant: 16),
            badgeBg.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),
            badgeBg.centerXAnchor.constraint(equalTo: tile.trailingAnchor, constant: -1),
            badgeBg.centerYAnchor.constraint(equalTo: tile.topAnchor, constant: 1),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeBg.leadingAnchor, constant: 4),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeBg.trailingAnchor, constant: -4),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeBg.centerYAnchor),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var muted = false
    private var silent = false
    private var ring: NSColor?
    private var selected = false

    func update(name: String, icon: NSImage, avatar: NSImage?, color: NSColor?, account: String?,
                badge: Int, muted: Bool, silent: Bool, loaded: Bool, selected: Bool, index: Int)
    {
        self.muted = muted
        self.silent = silent
        self.selected = selected
        ring = color
        nameLabel.stringValue = name
        iconView.image = icon
        avatarView.image = avatar
        avatarView.isHidden = avatar == nil
        var tip = index < 9 ? "\(name)  —  ⌘\(index + 1)" : name
        if let account, !account.isEmpty { tip += "\n\(account)" }
        toolTip = tip
        badgeBg.isHidden = badge == 0
        badgeLabel.stringValue = badge > 999 ? "999+" : "\(badge)"
        muteView.isHidden = !muted && !silent
        muteView.image = NSImage(systemSymbolName: muted ? "bell.slash.fill" : "speaker.slash.fill",
                                 accessibilityDescription: muted ? L("Đã tắt thông báo", "Notifications off") : L("Đã tắt tiếng", "Sound off"))
        muteView.contentTintColor = muted && silent ? .systemGray : .systemOrange
        tile.alphaValue = loaded ? 1 : 0.4
        highlight.isHidden = !selected
        nameLabel.textColor = selected ? .labelColor : .secondaryLabelColor
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            highlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
            // tắt cả thông báo lẫn âm thanh => xám; còn lại => đỏ
            let badge: NSColor = muted && silent ? .systemGray : .systemRed
            badgeBg.layer?.backgroundColor = badge.cgColor
            if let ring {
                tile.layer?.borderWidth = 2.5
                tile.layer?.borderColor = ring.cgColor
                if !selected { nameLabel.textColor = ring }
            } else {
                tile.layer?.borderWidth = 0.5
                tile.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func mouseDown(with e: NSEvent) {
        downAt = e.locationInWindow
        dragging = false
        onClick?()
    }
    override func mouseDragged(with e: NSEvent) {
        guard let d = downAt else { return }
        if !dragging, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) > 4 {
            dragging = true
            alphaValue = 0.55
            NSCursor.closedHand.push()
        }
        if dragging { onDrag?(e) }
    }
    override func mouseUp(with e: NSEvent) {
        downAt = nil
        guard dragging else { return }
        dragging = false
        alphaValue = 1
        NSCursor.pop()
        onDragEnd?()
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

// MARK: - Tab / Popup

final class Tab {
    var service: Service
    var webView: WKWebView?
    var titleObs: NSKeyValueObservation?
    var navObs: [NSKeyValueObservation] = []
    var badge = 0
    var lastActive = Date()
    var icon: NSImage?
    var iconFetched = false
    var avatar: NSImage?
    var avatarFetched = false
    let item = SidebarItem()
    // tự tạo thông báo khi số chưa đọc tăng (trang web không phải lúc nào cũng gọi Notification)
    var loadedAt = Date()
    var notifiedBadge = 0            // mức đã báo; chỉ báo khi vượt mức này
    var zeroSince: Date?
    var lastPageNotify = Date.distantPast
    var callEndedAt: Date?           // cửa sổ cuộc gọi vừa đóng => dọn chuông còn sót
    var altTitle: (text: String, at: Date)?  // vd Messenger: "Mỹ Bùi đã nhắn tin cho bạn"

    init(_ s: Service) {
        service = s
        icon = NSImage(contentsOf: Store.iconURL(s.id))
        avatar = NSImage(contentsOf: Store.avatarURL(s.id))
    }
}

/// Trang mở thêm từ một ô: cửa sổ riêng (popup đăng nhập…) hoặc khung xem phủ lên ô (file đính kèm…).
final class Popup {
    let window: NSWindow?
    let overlay: NSView?
    let tab: Tab
    let webView: WKWebView
    var obs: [NSKeyValueObservation] = []
    var closed = false
    var shown = false
    var titleLabel: NSTextField?
    var downloadBtn: NSButton?
    var file: (url: URL, name: String)?   // file đã tải tạm để xem trước (PDF/ảnh từ Messenger…)
    var isFile = false                    // trang đang hiện là file (PDF/ảnh), không phải trang web
    init(window: NSWindow?, overlay: NSView? = nil, tab: Tab, webView: WKWebView) {
        self.window = window
        self.overlay = overlay
        self.tab = tab
        self.webView = webView
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler, WKDownloadDelegate, UNUserNotificationCenterDelegate
{
    var window: NSWindow!
    let sidebarStack = NSStackView()
    let titleLabel = PassthroughLabel(labelWithString: "Sidebox")
    var sideWidth: NSLayoutConstraint!
    let container = NSView()
    var tabs: [Tab] = []
    var current: Tab?
    var popups: [ObjectIdentifier: Popup] = [:]
    var downloads: [ObjectIdentifier: URL] = [:]
    let servicesMenu = NSMenu(title: "Services")
    let uaSuffix = "Version/\(safariVersion()) Safari/605.1.15"
    var idleTimer: Timer?
    let urlField = NSTextField()
    let barTint = NSView()
    let sideTint = NSView()
    let topTint = NSView()
    var sideView: NSVisualEffectView!
    var barView: NSView!
    var backBtn: NSButton!
    var fwdBtn: NSButton!
    var reloadBtn: NSButton!
    var muteBtn: NSButton!

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ n: Notification) {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, err in
            NSLog("Sidebox notif auth ok=%d err=%@", ok ? 1 : 0, String(describing: err))
        }
        buildMenu()
        // Nút back/forward bên hông chuột (nút số 3/4) — WKWebView không tự xử lý
        NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] e in
            switch e.buttonNumber {
            case 3: self?.goBack(); return nil
            case 4: self?.goForward(); return nil
            default: return e
            }
        }
        buildWindow()
        tabs = Store.load().map { Tab($0) }
        save()
        rebuildSidebar()

        let last = UserDefaults.standard.string(forKey: "lastTab")
        select(tabs.first { $0.service.id == last } ?? tabs.first)

        // Ô "luôn chạy" được tải dần ở nền để nhận badge/thông báo, cách nhau để máy không bị giật.
        var delay = 2.0
        for t in tabs where !t.service.autoSleep && t.webView == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.load(t) }
            delay += 2.0
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.sleepIdle() }
        }
        Updater.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationDockMenu(_ s: NSApplication) -> NSMenu? {
        let m = NSMenu()
        for t in tabs {
            let title = t.badge > 0 && !t.service.quiet ? "\(t.service.name)  (\(t.badge))" : t.service.name
            m.addItem(ClosureItem(title) { [weak self] in self?.showWindow(); self?.select(t) })
        }
        return m
    }

    func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func save() { Store.save(tabs.map(\.service)) }

    // MARK: window & menu

    func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 600, height: 400)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "Sidebox"
        // Tiêu đề hệ thống luôn nằm cạnh nút đỏ/vàng/xanh => đè lên sidebar. Ẩn đi, dùng nhãn riêng.
        window.titleVisibility = .hidden

        let root = NSView()
        window.contentView = root

        let side = NSVisualEffectView()
        sideWidth = side.widthAnchor.constraint(equalToConstant: 72)
        side.material = .sidebar
        side.blendingMode = .behindWindow
        side.state = .followsWindowActiveState
        side.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(side)
        sideView = side
        // lớp màu theme (theo màu nhận diện của ô đang chọn), nằm dưới mọi thứ trong sidebar
        for v in [sideTint, topTint] {
            v.wantsLayer = true
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        side.addSubview(sideTint)

        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        root.addSubview(container)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        sidebarStack.orientation = .vertical
        sidebarStack.alignment = .centerX
        sidebarStack.spacing = 2
        sidebarStack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(sidebarStack)
        scroll.documentView = doc
        side.addSubview(scroll)

        addBtn = NSButton(
            image: NSImage(systemSymbolName: "plus", accessibilityDescription: L("Thêm dịch vụ", "Add service"))!,
            target: self, action: #selector(addService))
        addBtn.isBordered = false
        addBtn.contentTintColor = .secondaryLabelColor
        addBtn.toolTip = L("Thêm dịch vụ (⌘N)", "Add service (⌘N)")
        addBtn.translatesAutoresizingMaskIntoConstraints = false
        side.addSubview(addBtn)

        let bar = buildAddressBar()
        root.addSubview(bar)
        barView = bar
        root.addSubview(topTint)  // dải thanh tiêu đề phía trên thanh địa chỉ

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        root.addSubview(titleLabel)

        let clip = scroll.contentView
        let guide = window.contentLayoutGuide as! NSLayoutGuide
        NSLayoutConstraint.activate([
            sideTint.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            sideTint.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            sideTint.topAnchor.constraint(equalTo: side.topAnchor),
            sideTint.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            topTint.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            topTint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topTint.topAnchor.constraint(equalTo: root.topAnchor),
            topTint.bottomAnchor.constraint(equalTo: bar.topAnchor),
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sideWidth,

            scroll.topAnchor.constraint(equalTo: side.topAnchor, constant: 38),
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: addBtn.topAnchor, constant: -6),

            doc.topAnchor.constraint(equalTo: clip.topAnchor),
            doc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            doc.widthAnchor.constraint(equalTo: clip.widthAnchor),
            sidebarStack.topAnchor.constraint(equalTo: doc.topAnchor),
            sidebarStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            sidebarStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            sidebarStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),

            addBtn.centerXAnchor.constraint(equalTo: side.centerXAnchor),
            addBtn.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -12),
            addBtn.widthAnchor.constraint(equalToConstant: 30),
            addBtn.heightAnchor.constraint(equalToConstant: 30),

            container.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: side.trailingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -14),
            titleLabel.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            bar.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.topAnchor.constraint(equalTo: guide.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: 40),
            container.topAnchor.constraint(equalTo: bar.bottomAnchor),
        ])

        window.center()
        window.setFrameAutosaveName("SideboxMain")
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: address bar

    var barTips: [(NSButton, String, String)] = []
    var addBtn: NSButton!
    func barButton(_ symbol: String, _ vi: String, _ en: String, _ sel: Selector) -> NSButton {
        let tip = L(vi, en)
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: sel)
        barTips.append((b, vi, en))
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.toolTip = tip
        b.contentTintColor = .secondaryLabelColor
        b.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 28).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    func buildAddressBar() -> NSView {
        let bar = NSVisualEffectView()
        bar.material = .headerView
        bar.blendingMode = .withinWindow
        bar.translatesAutoresizingMaskIntoConstraints = false

        barTint.wantsLayer = true
        barTint.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(barTint)

        backBtn = barButton("chevron.left", "Quay lại (⌘[)", "Back (⌘[)", #selector(goBack))
        fwdBtn = barButton("chevron.right", "Tiến tới (⌘])", "Forward (⌘])", #selector(goForward))
        reloadBtn = barButton("arrow.clockwise", "Tải lại (⌘R)", "Reload (⌘R)", #selector(reloadPage))
        let home = barButton("house", "Về trang chủ của ô", "Go to service home", #selector(goHome))
        let copy = barButton("link", "Sao chép link (⌥⌘C)", "Copy link (⌥⌘C)", #selector(copyLink))
        let open = barButton("safari", "Mở bằng trình duyệt (⌥⌘O)", "Open in browser (⌥⌘O)", #selector(openInBrowser))
        muteBtn = barButton("bell", "Tắt/bật thông báo ô này", "Toggle notifications for this service", #selector(toggleMuteCurrent))

        urlField.bezelStyle = .roundedBezel
        urlField.font = .systemFont(ofSize: 12.5)
        urlField.lineBreakMode = .byTruncatingTail
        urlField.cell?.isScrollable = true
        urlField.placeholderString = L("Nhập link rồi Enter", "Type a link and press Enter")
        urlField.target = self
        urlField.action = #selector(urlEntered)
        urlField.translatesAutoresizingMaskIntoConstraints = false

        let left = NSStackView(views: [backBtn, fwdBtn, reloadBtn, home])
        let right = NSStackView(views: [copy, open, muteBtn])
        for s in [left, right] {
            s.spacing = 2
            s.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(s)
        }
        bar.addSubview(urlField)

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(line)

        NSLayoutConstraint.activate([
            barTint.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            barTint.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            barTint.topAnchor.constraint(equalTo: bar.topAnchor),
            barTint.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            left.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
            left.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            urlField.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: 8),
            urlField.trailingAnchor.constraint(equalTo: right.leadingAnchor, constant: -8),
            urlField.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            right.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])
        return bar
    }

    /// Cập nhật thanh địa chỉ + tiêu đề cửa sổ theo ô đang xem.
    func updateBar() {
        let wv = overlay(of: current)?.webView ?? current?.webView
        backBtn.isEnabled = wv?.canGoBack ?? false
        fwdBtn.isEnabled = wv?.canGoForward ?? false
        reloadBtn.image = NSImage(
            systemSymbolName: wv?.isLoading == true ? "xmark" : "arrow.clockwise", accessibilityDescription: L("Tải lại", "Reload"))
        let editing = window.firstResponder is NSTextView && (window.firstResponder as? NSTextView)?.delegate === urlField
        if !editing { urlField.stringValue = wv?.url?.absoluteString ?? current?.service.url ?? "" }
        let muted = current?.service.muted ?? false
        muteBtn.image = NSImage(systemSymbolName: muted ? "bell.slash" : "bell", accessibilityDescription: L("Thông báo", "Notifications"))
        muteBtn.contentTintColor = muted ? .systemOrange : .secondaryLabelColor
        applyTheme()
        updateTitle()
    }

    /// Như Singlebox: sidebar + thanh tiêu đề + thanh địa chỉ đổi theo màu nhận diện của ô đang chọn.
    /// Có màu => nền đặc, chữ/nút trắng (giao diện tối); không màu => giao diện macOS mặc định.
    var themeKey: String??
    func applyTheme() {
        let key = current?.service.color
        guard themeKey != .some(key) else { return }
        themeKey = .some(key)
        var color: NSColor? = nil
        if let c = identityColor(key)?.usingColorSpace(.sRGB) {
            // đậm hơn một chút để chữ trắng dễ đọc (vàng cần đậm nhiều hơn)
            color = c.blended(withFraction: key == "yellow" ? 0.4 : 0.22, of: .black)
        }
        let cg = color?.cgColor ?? NSColor.clear.cgColor
        let dark = color == nil ? nil : NSAppearance(named: .darkAqua)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.allowsImplicitAnimation = true
            for v in [sideTint, topTint, barTint] { v.layer?.backgroundColor = cg }
        }
        sideView.appearance = dark
        barView.appearance = dark
        titleLabel.appearance = dark
        tabs.forEach { refreshItem($0) }
    }

    @objc func urlEntered() {
        var s = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let t = current else { return }
        if !s.contains("://") {
            if s.contains(".") && !s.contains(" ") {
                s = "https://" + s
            } else {
                var c = URLComponents(string: "https://www.google.com/search")!
                c.queryItems = [URLQueryItem(name: "q", value: s)]
                s = c.url!.absoluteString
            }
        }
        guard let u = URL(string: s) else { return }
        if t.webView == nil { load(t) }
        t.webView?.load(URLRequest(url: u))
        if let wv = t.webView { window.makeFirstResponder(wv) }
    }

    @objc func goHome() {
        guard let t = current, let u = URL(string: t.service.url) else { return }
        if let wv = t.webView { wv.load(URLRequest(url: u)) } else { load(t) }
    }

    @objc func toggleMuteCurrent() {
        guard let t = current else { return }
        t.service.muted.toggle()
        save()
        refreshItem(t)
        updateDock()
        updateBar()
    }

    func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String) -> NSMenu {
            let i = NSMenuItem()
            let m = NSMenu(title: title)
            i.submenu = m
            main.addItem(i)
            return m
        }
        func add(_ m: NSMenu, _ title: String, _ sel: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = target
            m.addItem(i)
        }

        let app = sub("Sidebox")
        add(app, L("Giới thiệu Sidebox", "About Sidebox"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "")
        add(app, L("Kiểm tra cập nhật…", "Check for Updates…"), #selector(Updater.checkNow), "", target: Updater.shared)
        app.addItem(.separator())
        add(app, L("Thử thông báo…", "Test notifications…"), #selector(testNotification), "", target: self)
        let langItem = NSMenuItem(title: "Ngôn ngữ / Language", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for (code, name) in [("vi", "Tiếng Việt"), ("en", "English")] {
            langMenu.addItem(ClosureItem(name, key: "", mods: [], state: lang == code) { [weak self] in
                self?.setLanguage(code)
            })
        }
        langItem.submenu = langMenu
        app.addItem(langItem)
        app.addItem(.separator())
        add(app, L("Ẩn Sidebox", "Hide Sidebox"), #selector(NSApplication.hide(_:)), "h")
        add(app, L("Ẩn ứng dụng khác", "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        add(app, L("Thoát Sidebox", "Quit Sidebox"), #selector(NSApplication.terminate(_:)), "q")

        let edit = sub(L("Sửa", "Edit"))
        add(edit, L("Hoàn tác", "Undo"), Selector(("undo:")), "z")
        add(edit, L("Làm lại", "Redo"), Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, L("Cắt", "Cut"), #selector(NSText.cut(_:)), "x")
        add(edit, L("Sao chép", "Copy"), #selector(NSText.copy(_:)), "c")
        add(edit, L("Dán", "Paste"), #selector(NSText.paste(_:)), "v")
        add(edit, L("Dán không định dạng", "Paste and Match Style"), #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(edit, L("Chọn tất cả", "Select All"), #selector(NSText.selectAll(_:)), "a")

        let view = sub(L("Xem", "View"))
        add(view, L("Tải lại trang", "Reload Page"), #selector(reloadPage), "r", target: self)
        add(view, L("Quay lại", "Back"), #selector(goBack), "[", target: self)
        add(view, L("Tiến tới", "Forward"), #selector(goForward), "]", target: self)
        view.addItem(.separator())
        add(view, L("Phóng to", "Zoom In"), #selector(zoomIn), "=", target: self)
        add(view, L("Thu nhỏ", "Zoom Out"), #selector(zoomOut), "-", target: self)
        add(view, L("Cỡ thật", "Actual Size"), #selector(zoomReset), "0", target: self)
        view.addItem(.separator())
        add(view, L("Sao chép link trang", "Copy Page Link"), #selector(copyLink), "c", [.command, .option], target: self)
        add(view, L("Mở trong trình duyệt", "Open in Browser"), #selector(openInBrowser), "o", [.command, .option], target: self)
        view.addItem(.separator())
        add(view, L("Toàn màn hình", "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let svcItem = NSMenuItem()
        servicesMenu.title = L("Dịch vụ", "Services")
        svcItem.submenu = servicesMenu
        main.addItem(svcItem)

        let win = sub(L("Cửa sổ", "Window"))
        add(win, L("Thu nhỏ", "Zoom Out"), #selector(NSWindow.performMiniaturize(_:)), "m")
        add(win, L("Phóng to cửa sổ", "Zoom"), #selector(NSWindow.performZoom(_:)), "")
        add(win, L("Đóng", "Close"), #selector(NSWindow.performClose(_:)), "w")
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }

    /// Đổi ngôn ngữ: áp dụng ngay (menu, tooltip, ô địa chỉ). Menu chuột phải & hộp thoại tự theo khi mở.
    func setLanguage(_ code: String) {
        lang = code
        UserDefaults.standard.set(code, forKey: "language")
        // tách menu Dịch vụ khỏi menu cũ trước khi gắn vào menu mới (AppKit không cho 1 menu có 2 cha)
        NSApp.mainMenu?.items.forEach { if $0.submenu === servicesMenu { $0.submenu = nil } }
        buildMenu()
        rebuildServicesMenu()
        for (b, vi, en) in barTips { b.toolTip = L(vi, en) }
        addBtn?.toolTip = L("Thêm dịch vụ (⌘N)", "Add service (⌘N)")
        urlField.placeholderString = L("Nhập link rồi Enter", "Type a link and press Enter")
        updateBar()
    }

    func rebuildServicesMenu() {
        servicesMenu.removeAllItems()
        servicesMenu.addItem(ClosureItem(L("Thêm dịch vụ…", "Add Service…"), key: "n") { [weak self] in self?.addService() })
        servicesMenu.addItem(ClosureItem(L("Dịch vụ tiếp theo", "Next Service"), key: "\t", mods: .control) { [weak self] in self?.cycle(1) })
        servicesMenu.addItem(ClosureItem(L("Dịch vụ trước", "Previous Service"), key: "\t", mods: [.control, .shift]) { [weak self] in self?.cycle(-1) })
        servicesMenu.addItem(.separator())
        for (i, t) in tabs.enumerated() {
            servicesMenu.addItem(ClosureItem(t.service.name, key: i < 9 ? "\(i + 1)" : "") { [weak self] in
                self?.showWindow()
                self?.select(t)
            })
        }
    }

    // MARK: sidebar

    func rebuildSidebar() {
        sidebarStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for t in tabs {
            t.item.onClick = { [weak self, weak t] in self?.select(t) }
            t.item.onDrag = { [weak self, weak t] e in
                guard let self, let t else { return }
                self.dragMoved(t.item, e)
            }
            t.item.onDragEnd = { [weak self] in self?.dragEnded() }
            t.item.menuProvider = { [weak self, weak t] in
                guard let self, let t else { return NSMenu() }
                return self.contextMenu(for: t)
            }
            sidebarStack.addArrangedSubview(t.item)
            refreshItem(t)
        }
        fitSidebarWidth()
        rebuildServicesMenu()
    }

    func refreshItem(_ t: Tab) {
        let i = tabs.firstIndex { $0 === t } ?? 99
        t.item.update(
            name: t.service.name, icon: t.icon ?? placeholderIcon(t.service.name), avatar: t.avatar,
            color: identityColor(t.service.color), account: t.service.account, badge: t.badge,
            muted: t.service.muted, silent: t.service.silent, loaded: t.webView != nil, selected: t === current, index: i)
        if t === current && backBtn != nil { updateBar() }
    }

    func updateDock() {
        let total = tabs.filter { !$0.service.quiet }.reduce(0) { $0 + $1.badge }
        NSApp.dockTile.badgeLabel = total > 0 ? "\(total)" : nil
    }

    func updateTitle() {
        let page = current?.webView?.title ?? ""
        window.title = page.isEmpty ? (current?.service.name ?? "Sidebox") : page
        titleLabel.stringValue = window.title
        window.subtitle = ""
    }

    func contextMenu(for t: Tab) -> NSMenu {
        let m = NSMenu()
        m.addItem(ClosureItem(L("Tải lại", "Reload"), key: "", mods: []) { [weak self] in self?.reload(t) })
        m.addItem(ClosureItem(L("Sửa…", "Edit…"), key: "", mods: []) { [weak self] in self?.edit(t) })

        let colorItem = NSMenuItem(title: L("Màu nhận diện", "Identity Color"), action: nil, keyEquivalent: "")
        colorItem.image = swatch(identityColor(t.service.color))
        let colorMenu = NSMenu()
        let none = ClosureItem(L("Không màu", "No Color"), key: "", mods: [], state: t.service.color == nil) { [weak self] in
            t.service.color = nil
            self?.save()
            self?.refreshItem(t)
        }
        none.image = swatch(nil)
        colorMenu.addItem(none)
        for c in identityColors {
            let i = ClosureItem(L(c.name, c.en), key: "", mods: [], state: t.service.color == c.key) { [weak self] in
                t.service.color = c.key
                self?.save()
                self?.refreshItem(t)
            }
            i.image = swatch(c.color)
            colorMenu.addItem(i)
        }
        colorItem.submenu = colorMenu
        m.addItem(colorItem)

        let showAvatar = ClosureItem(L("Hiện avatar tài khoản", "Show Account Avatar"), key: "", mods: [], state: t.avatar != nil) { [weak self] in
            if t.avatar != nil {
                t.avatar = nil
                t.avatarFetched = true  // tắt trong phiên này; mở lại app sẽ lấy lại
                try? FileManager.default.removeItem(at: Store.avatarURL(t.service.id))
                self?.refreshItem(t)
            } else {
                t.avatarFetched = false
                if let wv = t.webView { self?.fetchAvatar(t, wv: wv, attempt: 0) }
            }
        }
        m.addItem(showAvatar)
        m.addItem(.separator())
        m.addItem(ClosureItem(L("Thông báo", "Notifications"), key: "", mods: [], state: !t.service.muted) { [weak self] in
            t.service.muted.toggle()
            self?.save()
            self?.refreshItem(t)
            self?.updateDock()
            self?.updateBar()
        })
        m.addItem(ClosureItem(L("Âm thanh", "Sound"), key: "", mods: [], state: !t.service.silent) { [weak self] in
            t.service.silent.toggle()
            self?.save()
            self?.applySound(t)
            self?.refreshItem(t)
        })
        m.addItem(ClosureItem(L("Tự ngủ sau 10 phút không dùng", "Sleep After 10 Minutes Idle"), key: "", mods: [], state: t.service.autoSleep) { [weak self] in
            t.service.autoSleep.toggle()
            self?.save()
        })
        if t.webView != nil {
            m.addItem(ClosureItem(L("Cho ngủ ngay (giải phóng RAM)", "Sleep Now (Free Memory)"), key: "", mods: []) { [weak self] in self?.sleep(t) })
        } else {
            m.addItem(ClosureItem(L("Đánh thức", "Wake Up"), key: "", mods: []) { [weak self] in self?.load(t) })
        }
        m.addItem(.separator())
        m.addItem(ClosureItem(L("Xoá…", "Delete…"), key: "", mods: []) { [weak self] in self?.remove(t) })
        return m
    }

    // MARK: tabs

    func makeWebView(for t: Tab) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        if let uuid = UUID(uuidString: t.service.id) {
            cfg.websiteDataStore = WKWebsiteDataStore(forIdentifier: uuid)
        }
        cfg.applicationNameForUserAgent = uaSuffix
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.preferences.isElementFullscreenEnabled = true
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: shimJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.addUserScript(WKUserScript(source: callAudioJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: messengerCSS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        ucc.add(self, name: "sidebox")
        cfg.userContentController = ucc

        let wv = SideboxWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.pageZoom = t.service.zoom
        wv.isInspectable = true
        setPageMuted(wv, t.service.silent)
        return wv
    }

    func applySound(_ t: Tab) {
        if let wv = t.webView { setPageMuted(wv, t.service.silent) }
    }

    /// Tắt/bật toàn bộ âm thanh của trang. WebKit chưa có API công khai cho việc này,
    /// nên gọi _setPageMuted: (Safari cũng dùng); không có thì bỏ qua.
    func setPageMuted(_ wv: WKWebView, _ on: Bool) {
        let sel = NSSelectorFromString("_setPageMuted:")
        guard wv.responds(to: sel), let m = class_getInstanceMethod(type(of: wv), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(wv, sel, on ? 1 : 0)  // 1 = audio muted
    }

    func load(_ t: Tab) {
        guard t.webView == nil, tabs.contains(where: { $0 === t }) else { return }
        let wv = makeWebView(for: t)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isHidden = t !== current
        container.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            wv.topAnchor.constraint(equalTo: container.topAnchor),
            wv.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        t.webView = wv
        t.loadedAt = Date()
        t.notifiedBadge = 0
        t.titleObs = wv.observe(\.title, options: [.new]) { [weak self, weak t] _, _ in
            DispatchQueue.main.async {
                guard let self, let t else { return }
                self.titleChanged(t)
            }
        }
        let onNav: (WKWebView) -> Void = { [weak self, weak t] _ in
            DispatchQueue.main.async {
                guard let self, let t, t === self.current else { return }
                self.updateBar()
            }
        }
        t.navObs = [
            wv.observe(\.url) { w, _ in onNav(w) },
            wv.observe(\.canGoBack) { w, _ in onNav(w) },
            wv.observe(\.canGoForward) { w, _ in onNav(w) },
            wv.observe(\.isLoading) { w, _ in onNav(w) },
        ]
        if let u = URL(string: t.service.url) { wv.load(URLRequest(url: u)) }
        refreshItem(t)
    }

    func sleep(_ t: Tab) {
        guard let wv = t.webView else { return }
        for p in popups.values where p.tab === t { closePopup(p) }
        t.titleObs = nil
        t.navObs = []
        wv.stopLoading()
        wv.configuration.userContentController.removeAllScriptMessageHandlers()
        wv.removeFromSuperview()
        t.webView = nil
        t.badge = 0
        refreshItem(t)
        updateDock()
        if t === current { updateTitle() }
    }

    func sleepIdle() {
        let now = Date()
        for t in tabs where t.service.autoSleep && t !== current && t.webView != nil
            && now.timeIntervalSince(t.lastActive) > 600 && !popups.values.contains(where: { $0.tab === t })
        {
            sleep(t)
        }
    }

    func select(_ t: Tab?) {
        guard let t else {
            current = nil
            updateTitle()
            return
        }
        let prev = current
        prev?.lastActive = Date()
        current = t
        t.lastActive = Date()
        t.notifiedBadge = t.badge  // đã xem ô này
        if t.webView == nil { load(t) } else if !t.avatarFetched, let wv = t.webView { fetchAvatar(t, wv: wv, attempt: 0) }
        if let prev, prev !== t { stopStrayAudio(prev) }
        stopStrayAudio(t)
        for x in tabs { x.webView?.isHidden = x !== t }
        for p in popups.values { p.overlay?.isHidden = !(p.shown && p.tab === t) }
        if let prev { refreshItem(prev) }
        refreshItem(t)
        updateBar()
        if let wv = overlay(of: t)?.webView ?? t.webView { window.makeFirstResponder(wv) }
        UserDefaults.standard.set(t.service.id, forKey: "lastTab")
    }

    func cycle(_ d: Int) {
        guard !tabs.isEmpty else { return }
        let i = tabs.firstIndex { $0 === current } ?? 0
        select(tabs[(i + d + tabs.count) % tabs.count])
    }

    func reload(_ t: Tab) {
        if let wv = t.webView { wv.reload() } else { load(t) }
    }

    /// Kéo ô trong sidebar: rê qua ô nào thì đổi chỗ với ô đó (có hiệu ứng trượt).
    func dragMoved(_ item: SidebarItem, _ e: NSEvent) {
        sidebarStack.autoscroll(with: e)
        let views = sidebarStack.arrangedSubviews
        guard let from = views.firstIndex(of: item) else { return }
        let p = sidebarStack.convert(e.locationInWindow, from: nil)
        // vị trí mới = số ô khác có tâm nằm phía trên con trỏ
        let flipped = sidebarStack.isFlipped
        let to = views.filter { $0 !== item && (flipped ? $0.frame.midY < p.y : $0.frame.midY > p.y) }.count
        guard to != from else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            ctx.allowsImplicitAnimation = true
            sidebarStack.removeArrangedSubview(item)
            sidebarStack.insertArrangedSubview(item, at: to)
            sidebarStack.layoutSubtreeIfNeeded()
        }
    }

    /// Sidebar vừa khít tên dài nhất; tối thiểu 72pt (chừa chỗ nút đỏ/vàng/xanh và badge).
    func fitSidebarWidth() {
        let font = NSFont.systemFont(ofSize: 10, weight: .medium)
        let longest = tabs.map { ($0.service.name as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let w = max(72, ceil(longest) + 14)
        sideWidth?.constant = w
        tabs.forEach { $0.item.widthC.constant = w }
    }

    func dragEnded() {
        let order = sidebarStack.arrangedSubviews
        let sorted = tabs.sorted { a, b in
            (order.firstIndex(of: a.item) ?? 0) < (order.firstIndex(of: b.item) ?? 0)
        }
        guard sorted.map({ $0.service.id }) != tabs.map({ $0.service.id }) else { return }
        tabs = sorted
        save()
        rebuildSidebar()  // cập nhật lại phím tắt ⌘1–9
    }

    func titleChanged(_ t: Tab) {
        let title = t.webView?.title ?? ""
        let new = parseBadge(title)
        if new == 0, !title.isEmpty { t.altTitle = (title, Date()) }
        t.badge = new
        trackBadge(t, new)
        refreshItem(t)
        updateDock()
        if t === current { updateTitle() }
    }

    func isViewing(_ t: Tab) -> Bool { NSApp.isActive && window.isKeyWindow && t === current }

    /// Số chưa đọc tăng => báo (nếu trang không tự báo). Messenger nhấp nháy tiêu đề "(1)" <-> "X đã nhắn tin…"
    /// nên chỉ hạ mức đã báo về 0 khi số chưa đọc = 0 liên tục ≥ 10 giây.
    func trackBadge(_ t: Tab, _ new: Int) {
        if isViewing(t) { t.notifiedBadge = new; return }
        if new > t.notifiedBadge {
            let from = t.notifiedBadge
            t.notifiedBadge = new
            t.zeroSince = nil
            // vừa mở ô: số chưa đọc cũ hiện lên => không báo
            guard Date().timeIntervalSince(t.loadedAt) > 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !t.service.muted, t.badge > from, !self.isViewing(t),
                      Date().timeIntervalSince(t.lastPageNotify) > 8 else { return }
                var body = L("\(t.badge - from) tin mới", "\(t.badge - from) new")
                if let alt = t.altTitle, Date().timeIntervalSince(alt.at) < 6,
                   alt.text.lowercased() != t.service.name.lowercased() {
                    body = alt.text
                }
                // Thứ tự: tên ô (Messenger/Gmail) • ai nhắn ở đâu • nội dung
                guard let wv = t.webView else { return self.notify(title: t.service.name, body: body, tab: t) }
                wv.evaluateJavaScript(previewJS) { res, _ in
                    guard let p = self.describePreview(res as? [String: Any]) else {
                        return self.notify(title: t.service.name, body: body, tab: t)
                    }
                    self.fetchImage(p.img, wv: wv) { face in
                        self.notify(title: t.service.name, subtitle: p.subtitle, body: p.body.isEmpty ? body : p.body, tab: t, face: face)
                    }
                }
            }
        } else if new == 0 {
            let since = Date()
            t.zeroSince = since
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if t.zeroSince == since, t.badge == 0 { t.notifiedBadge = 0 }
            }
        } else if new < t.notifiedBadge {
            t.notifiedBadge = new  // đã đọc bớt (vd trên điện thoại)
            t.zeroSince = nil
        }
    }

    // MARK: add / edit / remove

    func serviceDialog(title: String, initial: Service?) -> (name: String, url: String, autoSleep: Bool)? {
        let a = NSAlert()
        a.messageText = title
        a.addButton(withTitle: initial == nil ? L("Thêm", "Add") : L("Lưu", "Save"))
        a.addButton(withTitle: L("Huỷ", "Cancel"))

        let preset = NSPopUpButton()
        preset.addItems(withTitles: [L("Chọn mẫu có sẵn…", "Choose a preset…")] + presets.map(\.0))
        let nameF = NSTextField(string: initial?.name ?? "")
        nameF.placeholderString = L("Tên hiển thị (vd: Gmail công ty)", "Display name (e.g. Work Gmail)")
        let urlF = NSTextField(string: initial?.url ?? "")
        urlF.placeholderString = "https://…"
        let sleepB = NSButton(checkboxWithTitle: L("Tự ngủ khi không dùng (nhẹ máy, nhưng lúc ngủ không báo)", "Sleep when idle (lighter, but no notifications while asleep)"), target: nil, action: nil)
        sleepB.state = (initial?.autoSleep ?? true) ? .on : .off

        let handler = PresetHandler { idx in
            guard idx > 0 else { return }
            let p = presets[idx - 1]
            nameF.stringValue = p.0
            urlF.stringValue = p.1
            sleepB.state = p.2 ? .on : .off
        }
        preset.target = handler
        preset.action = #selector(PresetHandler.changed(_:))

        var rows: [NSView] = []
        if initial == nil { rows.append(preset) }
        rows += [nameF, urlF, sleepB]
        let w: CGFloat = 380, rowH: CGFloat = 32
        let h = CGFloat(rows.count) * rowH
        let v = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        for (i, r) in rows.enumerated() {
            r.frame = NSRect(x: 0, y: h - CGFloat(i + 1) * rowH + 4, width: w, height: 24)
            v.addSubview(r)
        }
        a.accessoryView = v
        a.window.initialFirstResponder = initial == nil ? preset : nameF

        let r = a.runModal()
        withExtendedLifetime(handler) {}
        guard r == .alertFirstButtonReturn else { return nil }

        var url = urlF.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty && !url.contains("://") { url = "https://" + url }
        guard let host = URL(string: url)?.host else { return nil }
        var name = nameF.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = host }
        return (name, url, sleepB.state == .on)
    }

    @objc func addService() {
        showWindow()
        guard let r = serviceDialog(title: L("Thêm dịch vụ", "Add service"), initial: nil) else { return }
        let t = Tab(Service(name: r.name, url: r.url, autoSleep: r.autoSleep))
        tabs.append(t)
        save()
        rebuildSidebar()
        select(t)
    }

    func edit(_ t: Tab) {
        guard let r = serviceDialog(title: L("Sửa “\(t.service.name)”", "Edit “\(t.service.name)”"), initial: t.service) else { return }
        let urlChanged = r.url != t.service.url
        t.service.name = r.name
        t.service.url = r.url
        t.service.autoSleep = r.autoSleep
        save()
        rebuildSidebar()
        if urlChanged, let wv = t.webView, let u = URL(string: r.url) { wv.load(URLRequest(url: u)) }
        if t === current { updateTitle() }
    }

    func remove(_ t: Tab) {
        let a = NSAlert()
        a.messageText = L("Xoá “\(t.service.name)”?", "Delete “\(t.service.name)”?")
        a.informativeText = L("Đăng nhập và dữ liệu của ô này sẽ bị xoá vĩnh viễn khỏi Sidebox.", "This service's login and data will be permanently removed from Sidebox.")
        a.alertStyle = .warning
        a.addButton(withTitle: L("Xoá", "Delete"))
        a.addButton(withTitle: L("Huỷ", "Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        sleep(t)
        tabs.removeAll { $0 === t }
        t.item.removeFromSuperview()
        save()
        rebuildSidebar()
        if current === t {
            current = nil
            select(tabs.first)
        }
        try? FileManager.default.removeItem(at: Store.iconURL(t.service.id))
        try? FileManager.default.removeItem(at: Store.avatarURL(t.service.id))
        if let uuid = UUID(uuidString: t.service.id) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                WKWebsiteDataStore.remove(forIdentifier: uuid) { _ in }
            }
        }
    }

    // MARK: menu actions

    func activeWebView() -> WKWebView? {
        if let w = NSApp.keyWindow, w !== window, let wv = w.contentView as? WKWebView { return wv }
        return overlay(of: current)?.webView ?? current?.webView
    }

    @objc func reloadPage() {
        if let wv = activeWebView() { if wv.isLoading { wv.stopLoading() } else { wv.reload() } } else if let t = current { load(t) }
    }
    @objc func goBack() { activeWebView()?.goBack() }
    @objc func goForward() { activeWebView()?.goForward() }
    @objc func zoomIn() { setZoom(0.1) }
    @objc func zoomOut() { setZoom(-0.1) }
    @objc func zoomReset() { setZoom(nil) }

    func setZoom(_ d: Double?) {
        guard let t = current else { return }
        let z = d.map { min(3, max(0.5, (t.service.zoom + $0) * 10).rounded() / 10) } ?? 1.0
        t.service.zoom = z
        t.webView?.pageZoom = z
        save()
    }

    @objc func copyLink() {
        guard let u = activeWebView()?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.absoluteString, forType: .string)
    }

    @objc func openInBrowser() {
        if let u = activeWebView()?.url { NSWorkspace.shared.open(u) }
    }

    // MARK: window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window {
            window.orderOut(nil)  // giữ app chạy nền để vẫn nhận thông báo
            return false
        }
        return true
    }

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow, w !== window,
            let (k, p) = popups.first(where: { $0.value.window === w })
        else { return }
        p.closed = true
        p.obs = []
        teardown(p.webView)
        popups[k] = nil
        p.tab.callEndedAt = Date()
        stopStrayAudio(p.tab)
        for d in [1.5, 4.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { self.stopStrayAudio(p.tab) }
        }
    }

    /// Đóng hẳn trang trong cửa sổ phụ (cuộc gọi Messenger…): tắt mic/camera, dừng âm thanh, bỏ trang.
    /// Chỉ stopLoading thì trang gọi vẫn sống và tiếp tục phát chuông.
    func teardown(_ wv: WKWebView) {
        wv.stopLoading()
        wv.setMicrophoneCaptureState(.none, completionHandler: nil)
        wv.setCameraCaptureState(.none, completionHandler: nil)
        wv.pauseAllMediaPlayback(completionHandler: nil)
        wv.loadHTMLString("", baseURL: nil)
    }

    /// Chuông Messenger lặp lại (audio loop) đôi khi không được trang tắt sau cuộc gọi, nhất là khi ô đang ẩn.
    /// Chỉ trong 15 phút sau khi cửa sổ gọi đóng, không còn cửa sổ gọi nào, và trang không đang báo cuộc gọi đến.
    func stopStrayAudio(_ t: Tab) {
        guard let end = t.callEndedAt, Date().timeIntervalSince(end) < 900, let wv = t.webView, let h = wv.url?.host?.lowercased(),
            h.hasSuffix("messenger.com") || h.hasSuffix("facebook.com"),
            !popups.values.contains(where: { $0.tab === t && $0.window != nil && !$0.closed })
        else { return }
        wv.evaluateJavaScript("""
            (() => {
              const incoming = [...document.querySelectorAll('[role="dialog"], [role="alertdialog"]')]
                .some(d => /Chấp nhận|Trả lời|Accept|Answer/i.test(d.innerText || '') || d.querySelector('[aria-label*="Chấp nhận"], [aria-label*="Accept"], [aria-label*="Answer"]'));
              if (incoming) return;
              if (window.__sbAudio) window.__sbAudio.silence();
              document.querySelectorAll('audio, video').forEach(m => { if (!m.srcObject && !m.paused) m.pause(); });
            })()
            """, completionHandler: nil)
    }

    // MARK: popups & links

    func tab(for wv: WKWebView) -> Tab? {
        tabs.first { $0.webView === wv } ?? popups[ObjectIdentifier(wv)]?.tab
    }

    func serviceHost(_ t: Tab) -> String { URL(string: t.service.url)?.host?.lowercased() ?? "" }

    /// Link được phép mở *trong* ô (cùng site, hoặc trang đăng nhập).
    func isRelated(_ url: URL, to t: Tab) -> Bool {
        guard let h = url.host else { return true }
        let b = baseDomain(h)
        return b == baseDomain(serviceHost(t)) || authDomains.contains(b)
    }

    func closePopup(_ p: Popup) {
        guard !p.closed else { return }
        p.closed = true
        if let w = p.window { w.close(); return }
        // khung xem trong ô
        p.obs = []
        p.webView.stopLoading()
        p.overlay?.removeFromSuperview()
        if let f = p.file { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()) }
        popups[ObjectIdentifier(p.webView)] = nil
        if p.tab === current {
            updateBar()
            if let wv = p.tab.webView { window.makeFirstResponder(wv) }
        }
    }

    /// Khung xem file đính kèm đang mở trong ô (nếu có).
    func overlay(of t: Tab?) -> Popup? {
        guard let t else { return nil }
        return popups.values.first { $0.tab === t && $0.overlay != nil && !$0.closed }
    }

    @objc func closeOverlay() { if let p = overlay(of: current) { closePopup(p) } }

    /// Link ngoài (không thuộc site của ô, không phải trang đăng nhập), hoặc link trong nội dung thư
    /// (Gmail bọc qua google.com/url?q=…) => mở bằng trình duyệt.
    func isExternal(_ url: URL, for t: Tab) -> Bool {
        let real = unwrapRedirect(url)
        if real != url { return true }
        if isAuthURL(real) { return false }
        guard let h = real.host?.lowercased() else { return false }
        let b = baseDomain(h), mine = baseDomain(serviceHost(t))
        return b != mine && !(siteFamilies[mine]?.contains(b) ?? false)
    }

    /// Tên miền phụ chứa file/ảnh của chính dịch vụ (file đính kèm Gmail, ảnh/tệp Messenger…) => vẫn xem trong app.
    let siteFamilies: [String: Set<String>] = [
        "google.com": ["googleusercontent.com", "gstatic.com"],
        "messenger.com": ["fbcdn.net", "fbsbx.com"],
        "facebook.com": ["fbcdn.net", "fbsbx.com"],
        "instagram.com": ["cdninstagram.com", "fbcdn.net"],
        "threads.com": ["cdninstagram.com", "fbcdn.net", "threads.net"],
        "threads.net": ["cdninstagram.com", "fbcdn.net", "threads.com"],
    ]

    /// Trang đăng nhập/xác minh => luôn ở lại app (để đăng nhập ngay trong ô).
    func isAuthURL(_ u: URL) -> Bool {
        guard let h = u.host?.lowercased() else { return false }
        if ["accounts.google.com", "accounts.youtube.com", "appleid.apple.com", "idmsa.apple.com"].contains(h) { return true }
        guard ["facebook.com", "instagram.com", "threads.com", "threads.net", "messenger.com"].contains(baseDomain(h)) else { return false }
        let p = u.path.lowercased()
        return ["/login", "/checkpoint", "/recover", "/two_step_verification", "/accounts/", "/challenge", "/auth"]
            .contains(where: { p.hasPrefix($0) }) || p.contains("/dialog/oauth")
    }

    func closeIfBlank(_ wv: WKWebView) {
        guard let p = popups[ObjectIdentifier(wv)] else { return }
        if wv.url == nil || wv.url?.absoluteString == "about:blank" || wv.url?.absoluteString == "" {
            closePopup(p)
        }
    }

    func webView(_ wv: WKWebView, createWebViewWith cfg: WKWebViewConfiguration, for a: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView?
    {
        guard let t = tab(for: wv) else { return nil }
        if let url = a.request.url, url.scheme?.hasPrefix("http") == true {
            let real = unwrapRedirect(url)
            // ⌘-click, link họp (Meet/Zoom/Teams), link ngoài => mở bằng trình duyệt mặc định
            if a.modifierFlags.contains(.command) || opensInBrowser(real)
                || isExternal(url, for: t)
            {
                NSWorkspace.shared.open(real)
                return nil
            }
            // Nút "Đăng nhập" trên trang giới thiệu Gmail/Calendar mở tab mới => đăng nhập ngay trong ô
            if windowFeatures.width == nil, isAuthURL(real),
                tabs.contains(where: { $0.webView === wv })
            {
                wv.load(URLRequest(url: real))
                return nil
            }
        }
        // Cửa sổ có kích thước định sẵn (đăng nhập, chia sẻ…) => cửa sổ riêng như trang yêu cầu.
        // Còn lại (xem file đính kèm, mở thư ở "cửa sổ mới"…) => hiện ngay trong ô, không bật cửa sổ nhỏ.
        if windowFeatures.width != nil || windowFeatures.height != nil {
            return makePopup(cfg, for: t, width: windowFeatures.width?.doubleValue, height: windowFeatures.height?.doubleValue)
        }
        return makeOverlay(cfg, for: t)
    }

    func makeOverlay(_ cfg: WKWebViewConfiguration, for t: Tab) -> WKWebView {
        if let old = overlay(of: t) { closePopup(old) }
        let p = SideboxWebView(frame: .zero, configuration: cfg)
        p.navigationDelegate = self
        p.uiDelegate = self
        p.pageZoom = t.service.zoom
        p.isInspectable = true
        setPageMuted(p, t.service.silent)

        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        box.isHidden = true
        let strip = NSView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: L("Đang mở…", "Opening…"))
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let close = NSButton(title: L("Đóng", "Close"), image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!,
                             target: self, action: #selector(closeOverlay))
        close.imagePosition = .imageLeading
        close.bezelStyle = .push
        close.controlSize = .small
        close.keyEquivalent = "\u{1b}"  // Esc để đóng
        close.translatesAutoresizingMaskIntoConstraints = false
        let dl = NSButton(title: L("Tải về", "Download"), image: NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)!,
                          target: self, action: #selector(downloadOverlay))
        dl.imagePosition = .imageLeading
        dl.bezelStyle = .push
        dl.controlSize = .small
        dl.isHidden = true
        dl.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        p.translatesAutoresizingMaskIntoConstraints = false
        for v in [title, dl, close] { strip.addSubview(v) }
        for v in [strip, line, p] { box.addSubview(v) }
        container.addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            box.topAnchor.constraint(equalTo: container.topAnchor),
            box.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            strip.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            strip.topAnchor.constraint(equalTo: box.topAnchor),
            strip.heightAnchor.constraint(equalToConstant: 30),
            title.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 12),
            title.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: dl.leadingAnchor, constant: -8),
            dl.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -6),
            dl.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -8),
            close.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            line.topAnchor.constraint(equalTo: strip.bottomAnchor),
            p.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            p.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            p.topAnchor.constraint(equalTo: line.bottomAnchor),
            p.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])

        let popup = Popup(window: nil, overlay: box, tab: t, webView: p)
        popup.titleLabel = title
        popup.downloadBtn = dl
        let onChange: (WKWebView) -> Void = { [weak self, weak popup] wv in
            DispatchQueue.main.async {
                guard let self, let popup, !popup.closed else { return }
                if let s = wv.title, !s.isEmpty { popup.titleLabel?.stringValue = s }
                else if let u = wv.url, u.absoluteString != "about:blank" { popup.titleLabel?.stringValue = u.lastPathComponent }
                if popup.tab === self.current { self.updateBar() }
            }
        }
        popup.obs = [
            p.observe(\.title) { w, _ in onChange(w) },
            p.observe(\.url) { w, _ in onChange(w) },
            p.observe(\.canGoBack) { w, _ in onChange(w) },
            p.observe(\.isLoading) { w, _ in onChange(w) },
        ]
        popups[ObjectIdentifier(p)] = popup
        // Hiện trễ một chút: nếu trang chỉ để mở link ngoài / tải file thì tự đóng, không bị chớp.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !popup.closed else { return }
            popup.shown = true
            box.isHidden = popup.tab !== self.current
            if popup.tab === self.current { self.window.makeFirstResponder(p); self.updateBar() }
        }
        return p
    }

    func makePopup(_ cfg: WKWebViewConfiguration, for t: Tab, width w0: Double?, height h0: Double?) -> WKWebView {
        let width = w0 ?? 1100
        let height = h0 ?? 800
        let p = SideboxWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: cfg)
        p.navigationDelegate = self
        p.uiDelegate = self
        p.pageZoom = t.service.zoom
        p.isInspectable = true
        setPageMuted(p, t.service.silent)
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = p
        w.title = t.service.name
        w.delegate = self
        w.center()
        let popup = Popup(window: w, tab: t, webView: p)
        popup.obs = [p.observe(\.title, options: [.new]) { [weak w] wv, _ in
            DispatchQueue.main.async {
                if let s = wv.title, !s.isEmpty { w?.title = s }
                w?.subtitle = "\(t.service.name) · \(wv.url?.host ?? "")"
            }
        }]
        let btn = NSButton(title: L("Mở bằng trình duyệt", "Open in Browser"), target: self, action: #selector(openInBrowser))
        btn.bezelStyle = .push
        btn.controlSize = .small
        btn.sizeToFit()
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: btn.frame.width + 12, height: 28))
        btn.frame.origin = NSPoint(x: 0, y: (28 - btn.frame.height) / 2)
        holder.addSubview(btn)
        let acc = NSTitlebarAccessoryViewController()
        acc.view = holder
        acc.layoutAttribute = .trailing
        w.addTitlebarAccessoryViewController(acc)
        popups[ObjectIdentifier(p)] = popup
        t.webView?.evaluateJavaScript("window.__sbAudio && window.__sbAudio.unblock()", completionHandler: nil)
        // Hiện cửa sổ trễ một chút: popup chỉ để mở link ngoài / tải file sẽ tự đóng, không bị chớp.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if !popup.closed { w.makeKeyAndOrderFront(nil) }
        }
        return p
    }

    func webViewDidClose(_ wv: WKWebView) {
        if let p = popups[ObjectIdentifier(wv)] { closePopup(p) }
    }

    func webView(_ wv: WKWebView, decidePolicyFor a: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
    {
        guard let url = a.request.url, let t = tab(for: wv) else { return decisionHandler(.allow) }
        let scheme = url.scheme?.lowercased() ?? ""
        let isMain = a.targetFrame?.isMainFrame ?? true
        // Không bao giờ để trang web tự mở Chrome
        if ["googlechrome", "googlechromes", "chrome", "chrome-extension"].contains(scheme) {
            return decisionHandler(.cancel)
        }
        if !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            // mailto:, tel:, zoommtg:… chỉ mở app ngoài khi là trang chính, không cho iframe ẩn tự mở
            if isMain {
                NSWorkspace.shared.open(url)
                closeIfBlank(wv)
            }
            return decisionHandler(.cancel)
        }
        if a.shouldPerformDownload {
            // link "tải về" của PDF/ảnh => xem trước trong app trước
            if isMain, scheme.hasPrefix("http"), previewMIME("", url.lastPathComponent) != nil {
                decisionHandler(.cancel)
                return showPreview(url, name: url.lastPathComponent, mime: "", tab: t, from: wv)
            }
            return decisionHandler(.download)
        }

        // Link họp (Meet/Zoom/Teams) => trình duyệt, kể cả khi trang mở bằng script; đóng cửa sổ trống nếu có
        if isMain && scheme.hasPrefix("http") && opensInBrowser(unwrapRedirect(url)) {
            NSWorkspace.shared.open(unwrapRedirect(url))
            closeIfBlank(wv)
            return decisionHandler(.cancel)
        }

        // Khung xem trong ô: trang đi ra site ngoài (link trong thư mở qua tab trống…) => trình duyệt
        if isMain && scheme.hasPrefix("http"), let p = popups[ObjectIdentifier(wv)], p.overlay != nil,
            isExternal(url, for: t)
        {
            NSWorkspace.shared.open(unwrapRedirect(url))
            if wv.url == nil || wv.url?.absoluteString == "about:blank" || wv.url?.absoluteString == "" { closePopup(p) }
            return decisionHandler(.cancel)
        }

        // Chỉ xử lý khi NGƯỜI DÙNG bấm link; chuyển hướng tự động (đăng nhập…) luôn ở lại Sidebox
        if isMain && scheme.hasPrefix("http") && a.navigationType == .linkActivated {
            let real = unwrapRedirect(url)
            if a.modifierFlags.contains(.command) || isExternal(url, for: t) {
                NSWorkspace.shared.open(real)
                return decisionHandler(.cancel)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ wv: WKWebView, decidePolicyFor r: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void)
    {
        let attach = ((r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? "")
            .lowercased().hasPrefix("attachment")
        let mime = r.response.mimeType?.lowercased() ?? ""
        let name = r.response.suggestedFilename ?? r.response.url?.lastPathComponent ?? "file"
        if r.isForMainFrame, let p = popups[ObjectIdentifier(wv)], p.overlay != nil {
            p.isFile = !mime.contains("html") && !mime.isEmpty
            if r.response.url?.isFileURL != true { p.file = nil }
            p.downloadBtn?.isHidden = !p.isFile
        }
        // PDF/ảnh mà trang bắt tải về (file đính kèm Messenger…) => xem trước trong app, muốn lưu thì bấm "Tải về"
        if r.isForMainFrame, attach || !r.canShowMIMEType, let kind = previewMIME(mime, name),
            let u = r.response.url, let t = tab(for: wv)
        {
            decisionHandler(.cancel)
            return showPreview(u, name: name, mime: kind, tab: t, from: wv)
        }
        if attach { return decisionHandler(.download) }
        decisionHandler(r.canShowMIMEType ? .allow : .download)
    }

    /// Loại file xem trước được ngay trong app (nil = không xem được, tải về như thường).
    func previewMIME(_ mime: String, _ name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if mime == "application/pdf" || ext == "pdf" { return "application/pdf" }
        let imgs = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
                    "webp": "image/webp", "heic": "image/heic"]
        if let m = imgs[ext] { return m }
        if mime.hasPrefix("image/") && !mime.contains("svg") { return mime }
        return nil
    }

    /// Tải file về thư mục tạm (bằng đăng nhập của ô) rồi hiện trong khung xem của ô.
    func showPreview(_ u: URL, name n: String, mime: String, tab t: Tab, from wv: WKWebView) {
        var name = n.isEmpty ? "file" : n
        if mime == "application/pdf" && (name as NSString).pathExtension.lowercased() != "pdf" { name += ".pdf" }
        let target = popups[ObjectIdentifier(wv)].flatMap { $0.overlay != nil ? $0 : nil }
        let pv = target?.webView ?? makeOverlay(wv.configuration, for: t)
        guard let p = popups[ObjectIdentifier(pv)] else { return }
        p.titleLabel?.stringValue = name
        p.downloadBtn?.isHidden = true
        wv.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let cfg = URLSessionConfiguration.ephemeral
            cookies.forEach { cfg.httpCookieStorage?.setCookie($0) }
            let session = URLSession(configuration: cfg)
            session.dataTask(with: u) { data, _, _ in
                session.finishTasksAndInvalidate()
                DispatchQueue.main.async {
                    guard !p.closed else { return }
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidebox-preview/\(UUID().uuidString)")
                    let file = dir.appendingPathComponent(name)
                    guard let data, (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
                          (try? data.write(to: file)) != nil
                    else {
                        // không xem được => tải về như cũ
                        pv.startDownload(using: URLRequest(url: u)) { $0.delegate = self }
                        return self.closePopup(p)
                    }
                    p.file = (file, name)
                    pv.loadFileURL(file, allowingReadAccessTo: dir)
                    p.titleLabel?.stringValue = name
                    p.isFile = true
                    p.downloadBtn?.isHidden = false
                }
            }.resume()
        }
    }

    /// Nút "Tải về" trên khung xem: lưu file đang xem vào thư mục Tải về.
    @objc func downloadOverlay() {
        guard let p = overlay(of: current) else { return }
        if let f = p.file {
            let dest = uniqueDownload(f.name)
            do {
                try FileManager.default.copyItem(at: f.url, to: dest)
                DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: dest.path)
                notify(title: L("Đã tải xong", "Download complete"), body: dest.lastPathComponent, tab: nil, file: dest)
            } catch {
                notify(title: L("Tải file lỗi", "Download failed"), body: f.name, tab: nil)
            }
        } else if let u = p.webView.url {
            p.webView.startDownload(using: URLRequest(url: u)) { $0.delegate = self }
        }
    }

    func uniqueDownload(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var dest = dir.appendingPathComponent(name)
        var i = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)")
            i += 1
        }
        return dest
    }

    func webView(_ wv: WKWebView, didFinish nav: WKNavigation!) {
        guard let t = tabs.first(where: { $0.webView === wv }) else { return }
        if !t.avatarFetched { fetchAvatar(t, wv: wv, attempt: 0) }
        guard !t.iconFetched else { return }
        t.iconFetched = true
        wv.evaluateJavaScript(iconJS) { [weak self] res, _ in
            guard let s = res as? String, let u = URL(string: s) else { return }
            self?.download(u) { img in self?.setIcon(img, for: t) }
        }
    }

    func download(_ u: URL, then f: @escaping (NSImage) -> Void) {
        URLSession.shared.dataTask(with: u) { data, _, _ in
            guard let data, let img = NSImage(data: data), img.isValid else { return }
            DispatchQueue.main.async { f(img) }
        }.resume()
    }

    /// Tải ảnh bằng cookie đăng nhập của chính ô đó (ảnh đại diện Workspace cần đăng nhập).
    func download(_ u: URL, cookiesFrom wv: WKWebView, then f: @escaping (NSImage) -> Void) {
        wv.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let cfg = URLSessionConfiguration.ephemeral
            cookies.forEach { cfg.httpCookieStorage?.setCookie($0) }
            let session = URLSession(configuration: cfg)
            session.dataTask(with: u) { data, _, _ in
                session.finishTasksAndInvalidate()
                guard let data, let img = NSImage(data: data), img.isValid else { return }
                DispatchQueue.main.async { f(img) }
            }.resume()
        }
    }

    /// Gmail/Calendar là app 1 trang, nút tài khoản hiện ra trễ => thử lại vài lần.
    func fetchAvatar(_ t: Tab, wv: WKWebView, attempt: Int) {
        guard !t.avatarFetched, t.webView === wv, attempt < 12 else { return }
        wv.evaluateJavaScript(avatarJS) { [weak self] res, _ in
            guard let self else { return }
            guard let d = res as? [String: Any] else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.fetchAvatar(t, wv: wv, attempt: attempt + 1) }
                return
            }
            if let raw = d["label"] as? String, !raw.isEmpty {
                // "Tài khoản Google: Tên (email), Gói thành viên…" -> "Tên — email"
                var label = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if let r = label.range(of: #"[^:]*:\s*(.*?)\s*\(([^)]+@[^)]+)\)"#, options: .regularExpression) {
                    let m = String(label[r])
                    let body = m.split(separator: ":", maxSplits: 1).last.map(String.init) ?? m
                    if let p = body.range(of: "(") {
                        let name = body[..<p.lowerBound].trimmingCharacters(in: .whitespaces)
                        let email = body[p.upperBound...].replacingOccurrences(of: ")", with: "")
                        label = name.isEmpty ? email : "\(name) — \(email)"
                    }
                }
                if label != t.service.account {
                    t.service.account = label
                    self.save()
                    self.refreshItem(t)
                }
            }
            guard var src = d["src"] as? String, src.hasPrefix("https://") else {
                // nút tài khoản có rồi nhưng ảnh chưa tải => thử lại
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.fetchAvatar(t, wv: wv, attempt: attempt + 1) }
                return
            }
            t.avatarFetched = true
            // xin ảnh nét hơn (Google avatar: …=s32-c)
            if let r = src.range(of: #"=s\d+(-[a-z]+)*$"#, options: .regularExpression) {
                src.replaceSubrange(r, with: "=s96-c")
            }
            guard let u = URL(string: src) else { return }
            self.download(u, cookiesFrom: wv) { img in
                guard let out = self.renderPNG(img, to: Store.avatarURL(t.service.id)) else { return }
                t.avatar = out
                self.refreshItem(t)
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        wv.reload()  // tab bị crash / bị hệ thống thu hồi RAM => tải lại
    }

    func setIcon(_ img: NSImage, for t: Tab) {
        guard let out = renderPNG(img, to: Store.iconURL(t.service.id)) else { return }
        t.icon = out
        refreshItem(t)
    }

    /// Thu ảnh về 64px, lưu PNG vào cache, trả về NSImage dùng ngay.
    func renderPNG(_ img: NSImage, to file: URL) -> NSImage? {
        let px = 64
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        if let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: file) }
        let out = NSImage(size: NSSize(width: 32, height: 32))
        out.addRepresentation(rep)
        return out
    }

    // MARK: JS dialogs, file upload, camera

    func webView(_ wv: WKWebView, runJavaScriptAlertPanelWithMessage msg: String,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void)
    {
        let a = NSAlert()
        a.messageText = msg
        a.runModal()
        completionHandler()
    }

    func webView(_ wv: WKWebView, runJavaScriptConfirmPanelWithMessage msg: String,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void)
    {
        let a = NSAlert()
        a.messageText = msg
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: L("Huỷ", "Cancel"))
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ wv: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void)
    {
        let a = NSAlert()
        a.messageText = prompt
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: L("Huỷ", "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        a.accessoryView = field
        completionHandler(a.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
    }

    func webView(_ wv: WKWebView, runOpenPanelWith p: WKOpenPanelParameters,
                 initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void)
    {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = p.allowsMultipleSelection
        o.canChooseDirectories = p.allowsDirectories
        o.canChooseFiles = true
        o.beginSheetModal(for: wv.window ?? window) { r in completionHandler(r == .OK ? o.urls : nil) }
    }

    func webView(_ wv: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void)
    {
        // Hỏi 1 lần cho mỗi site (messenger.com, google.com…), bấm "Luôn cho phép" thì lần sau tự cho phép
        let site = baseDomain(origin.host.lowercased())
        var granted = UserDefaults.standard.stringArray(forKey: "mediaGrants") ?? []
        if granted.contains(site) { return decisionHandler(.grant) }
        let what: String
        switch type {
        case .camera: what = L("camera", "camera")
        case .microphone: what = L("micro", "microphone")
        default: what = L("micro và camera", "microphone and camera")
        }
        let a = NSAlert()
        a.messageText = L("\(site) muốn dùng \(what)", "\(site) wants to use your \(what)")
        a.informativeText = L("Chọn \"Luôn cho phép\" để các cuộc gọi sau không phải hỏi lại.",
                              "Choose \"Always Allow\" so future calls won't ask again.")
        a.addButton(withTitle: L("Luôn cho phép", "Always Allow"))
        a.addButton(withTitle: L("Không cho phép", "Don't Allow"))
        a.beginSheetModal(for: wv.window ?? window) { r in
            if r == .alertFirstButtonReturn {
                granted.append(site)
                UserDefaults.standard.set(granted, forKey: "mediaGrants")
                decisionHandler(.grant)
            } else {
                decisionHandler(.deny)
            }
        }
    }

    // MARK: downloads

    func webView(_ wv: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) {
        d.delegate = self
        closeIfBlank(wv)
    }

    func webView(_ wv: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) {
        d.delegate = self
        closeIfBlank(wv)
    }

    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String,
                  completionHandler: @escaping (URL?) -> Void)
    {
        let dest = uniqueDownload(name)
        downloads[ObjectIdentifier(d)] = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ d: WKDownload) {
        guard let dest = downloads.removeValue(forKey: ObjectIdentifier(d)) else { return }
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: dest.path)
        notify(title: L("Đã tải xong", "Download complete"), body: dest.lastPathComponent, tab: nil, file: dest)
    }

    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        let dest = downloads.removeValue(forKey: ObjectIdentifier(d))
        notify(title: L("Tải file lỗi", "Download failed"), body: dest?.lastPathComponent ?? e.localizedDescription, tab: nil)
    }

    // MARK: notifications

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let wv = m.webView, let t = tab(for: wv), let d = m.body as? [String: Any],
            d["type"] as? String == "notify"
        else { return }
        t.lastPageNotify = Date()
        guard !t.service.muted else { return }
        let who = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var body = d["body"] as? String ?? "", sub = who
        // Messenger: tiêu đề = tên người/nhóm, nội dung nhóm dạng "Dũng: …"
        if let h = wv.url?.host?.lowercased(), h.hasSuffix("messenger.com") || h.hasSuffix("facebook.com"), !who.isEmpty {
            if let r = body.range(of: ": "), body.distance(from: body.startIndex, to: r.lowerBound) <= 30,
               body[body.startIndex].isUppercase, body[..<r.lowerBound] != who {
                sub = L("\(body[..<r.lowerBound]) đã nhắn tin \(who)", "\(body[..<r.lowerBound]) messaged \(who)")
                body = String(body[r.upperBound...])
            } else {
                sub = L("\(who) đã nhắn tin cho bạn", "\(who) messaged you")
            }
        }
        fetchImage(d["icon"] as? String, wv: wv) { face in
            self.notify(title: t.service.name, subtitle: sub == t.service.name ? "" : sub, body: body, tab: t, face: face)
        }
    }

    /// Tải ảnh (avatar người gửi…) bằng cookie của ô; lỗi/quá 4 giây => nil. Luôn gọi lại đúng 1 lần.
    func fetchImage(_ s: String?, wv: WKWebView, then f: @escaping (NSImage?) -> Void) {
        guard let s, let u = URL(string: s, relativeTo: wv.url)?.absoluteURL, u.scheme?.hasPrefix("http") == true
        else { return f(nil) }
        var done = false
        let finish: (NSImage?) -> Void = { img in
            DispatchQueue.main.async { if !done { done = true; f(img) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { finish(nil) }
        wv.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
            let cfg = URLSessionConfiguration.ephemeral
            cookies.forEach { cfg.httpCookieStorage?.setCookie($0) }
            let session = URLSession(configuration: cfg)
            session.dataTask(with: u) { data, _, _ in
                session.finishTasksAndInvalidate()
                finish(data.flatMap { NSImage(data: $0) }.flatMap { $0.isValid ? $0 : nil })
            }.resume()
        }
    }

    /// Ảnh kèm thông báo: avatar (người gửi, hoặc tài khoản Gmail) tròn + icon app nhỏ ở góc,
    /// để nhìn là biết thông báo từ ô nào (icon bên trái luôn là Sidebox, macOS không cho đổi).
    func notificationImage(_ t: Tab, face: NSImage?) -> URL? {
        let icon = t.icon ?? placeholderIcon(t.service.name)
        let main = face ?? t.avatar
        let px: CGFloat = 256
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        func draw(_ img: NSImage, in r: NSRect, round: Bool) {
            NSGraphicsContext.saveGraphicsState()
            (round ? NSBezierPath(ovalIn: r) : NSBezierPath(roundedRect: r, xRadius: r.width * 0.22, yRadius: r.width * 0.22)).addClip()
            NSColor.white.setFill(); r.fill()
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        if let main {
            draw(main, in: NSRect(x: 0, y: 0, width: px, height: px), round: true)
            let b = NSRect(x: px * 0.58, y: 0, width: px * 0.42, height: px * 0.42)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: b, xRadius: b.width * 0.26, yRadius: b.width * 0.26).fill()
            draw(icon, in: b.insetBy(dx: px * 0.025, dy: px * 0.025), round: false)
        } else {
            draw(icon, in: NSRect(x: 0, y: 0, width: px, height: px).insetBy(dx: px * 0.06, dy: px * 0.06), round: false)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sidebox-notif-\(UUID().uuidString).png")
        return (try? png.write(to: url)) != nil ? url : nil
    }

    /// Kiểm tra quyền thông báo của macOS; chưa bật thì hướng dẫn mở Cài đặt, bật rồi thì gửi thử.
    @objc func testNotification() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            center.getNotificationSettings { st in
                DispatchQueue.main.async {
                    let ok = st.authorizationStatus == .authorized && st.alertSetting == .enabled
                    if ok {
                        self.notify(title: "Sidebox", body: L("Thông báo đang hoạt động ✓", "Notifications are working ✓"), tab: nil)
                        // gửi lúc app đang mở => vẫn hiện banner (willPresent cho phép vì không gắn ô nào)
                        return
                    }
                    let a = NSAlert()
                    a.messageText = L("Thông báo của Sidebox đang tắt", "Sidebox notifications are off")
                    a.informativeText = st.authorizationStatus == .denied
                        ? L("Mở Cài đặt hệ thống → Thông báo → Sidebox, bật \"Cho phép thông báo\" và chọn kiểu \"Biểu ngữ\" hoặc \"Cảnh báo\".", "Open System Settings → Notifications → Sidebox, turn on \"Allow notifications\" and choose \"Banners\" or \"Alerts\".")
                        : L("Đã bật quyền nhưng kiểu hiển thị đang tắt. Mở Cài đặt hệ thống → Thông báo → Sidebox để bật.", "Permission is on but the alert style is off. Open System Settings → Notifications → Sidebox to turn it on.")
                    a.addButton(withTitle: L("Mở Cài đặt", "Open Settings"))
                    a.addButton(withTitle: L("Để sau", "Later"))
                    if a.runModal() == .alertFirstButtonReturn,
                       let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=local.sidebox.app") {
                        NSWorkspace.shared.open(u)
                    }
                }
            }
        }
    }

    /// Preview => (dòng "ai nhắn ở đâu", nội dung, ảnh).
    func describePreview(_ d: [String: Any]?) -> (subtitle: String, body: String, img: String?)? {
        guard let d else { return nil }
        let str = { (k: String) in (d[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        switch d["kind"] as? String {
        case "chat":
            let name = str("name"), sender = str("sender")
            guard !name.isEmpty else { return nil }
            let sub = sender.isEmpty ? L("\(name) đã nhắn tin cho bạn", "\(name) messaged you")
                                     : L("\(sender) đã nhắn tin \(name)", "\(sender) messaged \(name)")
            return (sub, str("text"), d["img"] as? String)
        case "mail":
            let sender = str("sender")
            guard !sender.isEmpty else { return nil }
            let body = [str("subject"), str("snippet")].filter { !$0.isEmpty }.joined(separator: " — ")
            return (L("\(sender) đã gửi thư cho bạn", "\(sender) sent you an email"), body, nil)
        default: return nil
        }
    }

    /// Nội dung dài => cắt gọn, thêm "…"
    func shortPreview(_ s: String, _ n: Int = 110) -> String {
        let t = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard t.count > n else { return t }
        var cut = String(t.prefix(n))
        if let sp = cut.lastIndex(of: " "), cut.distance(from: sp, to: cut.endIndex) < 20 { cut = String(cut[..<sp]) }
        return cut.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    func notify(title: String, subtitle: String = "", body: String, tab t: Tab?, file: URL? = nil, face: NSImage? = nil) {
        let c = UNMutableNotificationContent()
        c.title = title.isEmpty ? (t?.service.name ?? "Sidebox") : title
        c.subtitle = subtitle
        c.body = shortPreview(body)
        c.sound = t?.service.silent == true ? nil : .default
        if let t {
            c.userInfo["tab"] = t.service.id
            if let img = notificationImage(t, face: face),
               let a = try? UNNotificationAttachment(identifier: "icon", url: img, options: nil) {
                c.attachments = [a]
            }
        }
        if let file { c.userInfo["file"] = file.path }
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler h: @escaping (UNNotificationPresentationOptions) -> Void)
    {
        let id = n.request.content.userInfo["tab"] as? String
        DispatchQueue.main.async {
            let looking = NSApp.isActive && self.window.isKeyWindow && id != nil && id == self.current?.service.id
            h(looking ? [] : [.banner, .sound, .list])
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                withCompletionHandler h: @escaping () -> Void)
    {
        let info = r.notification.request.content.userInfo
        let id = info["tab"] as? String
        let file = info["file"] as? String
        DispatchQueue.main.async {
            if let id, let t = self.tabs.first(where: { $0.service.id == id }) {
                self.showWindow()
                self.select(t)
            }
            if let file { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
            h()
        }
    }
}

// MARK: - Entry

let nsApp = NSApplication.shared
let appDelegate = App()
nsApp.delegate = appDelegate
nsApp.setActivationPolicy(.regular)
nsApp.run()
