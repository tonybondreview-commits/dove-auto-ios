import SwiftUI
import Security

extension Color {
    static let brandRed = Color(red: 0.882, green: 0.145, blue: 0.106)
    static let brandRedLight = Color(red: 1.0, green: 0.42, blue: 0.38)
    static let panel = Color(red: 0.09, green: 0.09, blue: 0.10)
    static let card = Color(red: 0.055, green: 0.055, blue: 0.063)
    static let line = Color(white: 0.17)
}

extension Date {
    var ms: Double { timeIntervalSince1970 * 1000 }
    var ms64: Int64 { Int64(timeIntervalSince1970 * 1000) }
}

enum Fmt {
    static func time(_ ms: Double?) -> String {
        guard let ms, ms > 0 else { return "–" }
        let d = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "d MMM HH:mm"
        return f.string(from: d)
    }

    static func ago(_ ms: Double) -> String {
        let s = max(0, (Date().ms - ms) / 1000)
        if s < 60 { return "adesso" }
        if s < 3600 { return "\(Int((s / 60).rounded())) min fa" }
        if s < 86_400 { return "\(Int((s / 3600).rounded())) h fa" }
        return "\(Int((s / 86_400).rounded())) g fa"
    }

    /// "24 min" oppure "1 h 05 min"
    static func duration(_ sec: Double) -> String {
        let m = Int((sec / 60).rounded())
        if m < 60 { return "\(max(m, 1)) min" }
        return String(format: "%d h %02d min", m / 60, m % 60)
    }

    static func km(_ km: Double) -> String {
        String(format: km < 100 ? "%.1f km" : "%.0f km", km).replacingOccurrences(of: ".", with: ",")
    }

    static func hm(_ ms: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    /// "alle 18:40", "ieri alle 18:40" oppure "il 12 dic alle 18:40"
    static func dayTime(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "alle \(hm(ms))" }
        if cal.isDateInYesterday(d) { return "ieri alle \(hm(ms))" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "d MMM"
        return "il \(f.string(from: d)) alle \(hm(ms))"
    }

    static func distance(_ m: Double) -> String {
        if m >= 1000 { return String(format: "%.1f km", m / 1000).replacingOccurrences(of: ".", with: ",") }
        return "\(Int(m.rounded())) m"
    }
}

/// Il token GitHub resta nel portachiavi dell'iPhone.
enum Keychain {
    private static let service = "com.tonybond.doveauto"

    private static func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    static func get(_ key: String) -> String? {
        var q = base(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, for key: String) {
        SecItemDelete(base(key) as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base(key)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - Componenti grafici comuni

struct PanelLabel: ViewModifier {
    var primary = false
    var height: CGFloat = 46
    func body(content: Content) -> some View {
        content
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background(primary ? Color.brandRed : Color(white: 0.14), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(primary ? Color.brandRed : Color.line))
    }
}

extension View {
    func panelLabel(primary: Bool = false, height: CGFloat = 46) -> some View {
        modifier(PanelLabel(primary: primary, height: height))
    }
}

struct StatBox: View {
    var title: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .medium)).tracking(0.5)
                .foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
    }
}

struct CircleIconButton: View {
    var system: String
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.line))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct CarMarker: View {
    var heading: Double?
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(Color.brandRed.opacity(0.25))
                .frame(width: 34, height: 34)
                .scaleEffect(pulse ? 1.8 : 0.6)
                .opacity(pulse ? 0 : 1)
            if let heading {
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .offset(y: -19)
                    .rotationEffect(.degrees(heading))
            }
            Circle().fill(Color.brandRed)
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.6), radius: 4, y: 2)
        }
        .frame(width: 44, height: 44)
        .onAppear {
            withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityLabel("La mia auto")
    }
}

/// Miniatura di una foto scattata dalla radio
struct RemotePhoto: View {
    @Environment(AppModel.self) private var model
    var path: String
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: 0.13)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                ProgressView()
            }
        }
        .task(id: path) { image = await model.photo(path) }
    }
}
