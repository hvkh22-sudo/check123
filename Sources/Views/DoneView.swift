import SwiftUI

/// Screen 7 — done / next steps. Honest self-check of the things we can't verify + official link.
struct DoneView: View {
    /// Findings the review screen flagged and the user exported past anyway.
    ///
    /// This screen used to open with a green tick and "Your photo is ready" for every export —
    /// including one the review screen had just called "Not ready yet" and the export screen
    /// "It may be rejected". The last thing the user saw before leaving the app contradicted
    /// the two screens before it.
    var flagged: [String] = []
    /// Machine checks that could not run on this photo. The review screen said so ("one
    /// couldn't run — confirm it yourself"); this screen used to forget it and list only the
    /// four questions the phone never tries to answer. They join the self-check list.
    var unchecked: [String] = []
    var onRestart: () -> Void

    private var tint: Color { flagged.isEmpty ? Brand.pass : Brand.attention }
    /// A plain `String`, so `Button` takes its `StringProtocol` initialiser unambiguously.
    private var restartTitle: String { flagged.isEmpty ? "Make another" : "Take a new photo — free" }

    /// Which rows are ticked, by index into `items`. A set rather than a fixed-length array so
    /// the list can grow by the unchecked machine rules without the indices going stale.
    @State private var checked: Set<Int> = []
    private static let alwaysManual = [
        "Glasses were off",
        "Taken in the last 6 months",
        "No filter / beauty / HDR",
        "Neutral expression"
    ]
    private var items: [String] { unchecked + Self.alwaysManual }

    var body: some View {
        // Scrolls. This used to be a fixed stack sized to fit an iPhone SE at the default
        // text size; the flagged card was added after that promise was made, and at larger
        // text sizes every variant overflowed — SwiftUI centres and clips an overfull stack,
        // so the one button on the screen was the first thing to leave it.
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    let size: CGFloat = flagged.isEmpty ? 96 : 72
                    Circle().fill(tint.opacity(0.12)).frame(width: size, height: size)
                    Image(systemName: flagged.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: flagged.isEmpty ? 52 : 38))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                .padding(.top, 8)
                // The app has no photo-library code at all — `ShareLink` is the only delivery
                // path in the project and it reports no outcome — so it cannot know whether
                // anything was saved. It used to say so anyway, under a green tick, even when the
                // share sheet had never been opened. It states what it actually knows now.
                Text(flagged.isEmpty ? "Your photo is ready" : "Exported — but it may be rejected")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)

                if !flagged.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(flagged, id: \.self) { finding in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(Brand.attention)
                                    .accessibilityHidden(true)
                                Text(finding).font(.subheadline)
                            }
                        }
                        // True by construction: this screen is only reached from the unlocked
                        // branch of ExportView, and the purchase is a non-consumable.
                        Text("Export is already unlocked, so a new photo against a plain, light wall costs nothing.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .card()
                }
                Text(unchecked.isEmpty
                     ? "Before you submit, confirm the things we can't check:"
                     : "Before you submit, confirm the things we couldn't check:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(items.indices, id: \.self) { i in
                        let isChecked = checked.contains(i)
                        Button {
                            if isChecked { checked.remove(i) } else { checked.insert(i) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(isChecked ? Brand.pass : Color.secondary)
                                    .accessibilityHidden(true)
                                Text(items[i])
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                            }
                        }
                        .accessibilityAddTraits(isChecked ? .isSelected : [])
                    }
                }
                .card()

                Link("Open official renewal guidance",
                     destination: URL(string: "https://travel.state.gov/content/travel/en/passports/how-apply/photos.html")!)
                    .font(.subheadline)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) {
            Button(restartTitle, action: onRestart)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(.bar)
        }
        .navigationTitle("Done")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Clean") {
    NavigationStack { DoneView(onRestart: {}) }
}

#Preview("Exported past a flag") {
    NavigationStack {
        DoneView(flagged: ["Background isn't plain — something is behind you, or a shadow is on the wall."],
                 onRestart: {})
    }
}

#Preview("One check could not run") {
    NavigationStack {
        DoneView(unchecked: ["Is the background a plain, light, shadow-free wall?"],
                 onRestart: {})
    }
}
