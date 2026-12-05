import SwiftUI

/// Plain-language overview, shown from the sidebar's About button and from
/// the app menu.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.large) {
            HStack(spacing: Spacing.medium) {
                Image(systemName: "text.below.photo")
                    .font(.system(size: IconSize.large))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    SheetTitle(AppInfo.displayName)
                    Text("Version \(AppInfo.version)")
                        .font(.appSmall)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Text("Story Stamper adds text to a vertical video in the style of an Instagram Story, then burns it permanently into a new MP4. It can also crop a horizontal video to vertical, with or without text.")

            Text("It exists for one workflow: stamping a video with text before you schedule it from Meta Business Suite. That way you never have to move the clip onto a phone just to add text and save it back.")

            Text("Everything runs locally on your Mac. Nothing is uploaded, no account is needed, and the original video is never modified.")

            if let url = AppInfo.repositoryURL, let label = AppInfo.repositoryLabel {
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Full details are in the README:")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Link(label, destination: url)
                }
                .font(.appRegular)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .sheetChrome(width: Metrics.sheetWidth)
    }
}
