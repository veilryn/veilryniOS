import SwiftUI

/// Full-page notice over the web view: a failed load, or waiting offline.
struct PageNoticeView: View {
    var systemImage: String
    var title: String
    var host: String?
    var message: String
    var buttonTitle: String
    var action: () -> Void
    @Environment(\.veilAccent) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: systemImage)
                    .font(.title)
                    .foregroundStyle(accent.strong)
                    .frame(width: 64, height: 64)
                    .background(Veil.bgPanel, in: ChamferedRectangle(cut: 10))
                    .overlay { ChamferedRectangle(cut: 10).strokeBorder(LineColor.of(contrast), lineWidth: 1) }
                    .accessibilityHidden(true)

                Text(title)
                    .veilFont(22, .medium, relativeTo: .title2)
                    .foregroundStyle(Veil.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                if let host {
                    Text(host)
                        .veilFont(14, .medium, relativeTo: .subheadline)
                        .foregroundStyle(accent.strong)
                }

                Text(message)
                    .veilFont(15, .regular, relativeTo: .body)
                    .foregroundStyle(Veil.textSecondary)

                Button(action: action) {
                    Text(buttonTitle.uppercased())
                        .veilFont(13, .semibold, relativeTo: .callout)
                        .tracking(2)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 44)
                        .foregroundStyle(Veil.textPrimary)
                        .background(Veil.bgElevated, in: ChamferedRectangle())
                        .overlay { ChamferedRectangle().strokeBorder(accent.base, lineWidth: 1) }
                }
                .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        }
        .background(Veil.bgPrimary)
    }
}
