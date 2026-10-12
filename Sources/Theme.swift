import SwiftUI

/// One place for the app's look, so every screen shares the same palette, spacing, and
/// controls instead of ad-hoc system styles. Colours are chosen to match the app icon
/// (deep navy frame + green check) and to keep a clean semantic split:
/// navy = the thing to tap, green = passed, orange = check this, red = fix this.
enum Brand {
    /// Primary action / brand colour — deep navy-teal, matches the icon frame.
    ///
    /// Dynamic: the navy is applied as the global tint, so every plain button and `Link` —
    /// "Restore purchase", the Privacy Policy and Support links, the advisory "Export anyway"
    /// footnote — is drawn in it. On a black background that navy is 2.2:1, near invisible.
    /// In dark mode the tint lightens to a mid blue of the same hue — 6:1 against black for
    /// links, and still 3.5:1 under the white label of a `.borderedProminent` button, which
    /// is what a bordered-prominent control also gets as its fill. The app's own filled
    /// primary button keeps the navy either way, where white-on-navy is 9.7:1.
    static let primary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.33, green: 0.55, blue: 0.80, alpha: 1)
            : UIColor(red: 0.10, green: 0.28, blue: 0.42, alpha: 1)
    })
    /// The navy itself, for fills that carry their own white text.
    static let primaryFill = Color(red: 0.10, green: 0.28, blue: 0.42)
    /// Success / verified.
    static let pass = Color(red: 0.15, green: 0.62, blue: 0.42)
    /// Needs attention.
    static let attention = Color(red: 0.85, green: 0.56, blue: 0.15)
    /// A soft tint of the primary for chips and backgrounds.
    static let primarySoft = Color(red: 0.10, green: 0.28, blue: 0.42).opacity(0.10)
}

/// The one call-to-action button used on every screen.
struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(enabled ? Brand.primaryFill : Color.secondary.opacity(0.3),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

extension View {
    /// Groups content on a rounded surface, the app's standard "card".
    func card() -> some View {
        self
            .padding(16)
            .background(Color(.secondarySystemBackground),
                       in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
