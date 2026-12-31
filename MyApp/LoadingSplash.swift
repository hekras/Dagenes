import SwiftUI

/// Shown over the window while the diary folder is read for the first time, with how far it has come.
struct LoadingSplash: View {
    /// How many of the folder's Markdown files have been read, and how many there are (0 while still counting).
    let done: Int
    let total: Int

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "book.closed")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.tint)
            Text("Dagenes")
                .font(.largeTitle.bold())

            VStack(spacing: 8) {
                if total > 0 {
                    ProgressView(value: Double(min(done, total)), total: Double(total))
                    Text("Reading the diary… \(done) of \(total) files")
                        .monospacedDigit()
                } else {
                    ProgressView()
                    Text("Opening the diary…")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 280)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Reading") {
    LoadingSplash(done: 1234, total: 3107)
}

#Preview("Counting") {
    LoadingSplash(done: 0, total: 0)
}
