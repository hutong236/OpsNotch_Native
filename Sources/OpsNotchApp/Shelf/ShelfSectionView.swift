#if os(macOS)
import SwiftUI
import OpsNotchCore

/// Section heading shared by all source groups; grouping changes belong to the snapshot layer.
struct ShelfSectionView: View {
    let kind: ShelfSectionKind
    let language: AppLanguage
    let count: Int
    var action: String? = nil
    var onAction: (() -> Void)? = nil

    private var title: String {
        let key: String
        switch kind {
        case .context: key = "shelfSectionContext"
        case .now: key = "shelfSectionNow"
        case .favorites: key = "shelfSectionFavorites"
        case .recent: key = "shelfSectionRecent"
        case .results: key = "shelfSectionResults"
        }
        return L10n.text(key, language)
    }

    var body: some View {
        HStack(spacing: OpsSpacing.small) {
            Text(title).font(OpsTypography.secondaryStrong).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text("\(count)")
                .font(OpsTypography.metadata.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, OpsSpacing.xSmall)
                .padding(.vertical, OpsSpacing.micro)
                .background(OpsSurface.hover, in: Capsule())
            Spacer()
            if let action, let onAction {
                Button(action, action: onAction).buttonStyle(.borderless).font(OpsTypography.metadata)
            }
        }
        .padding(.horizontal, OpsSpacing.small)
        .padding(.top, OpsSpacing.small)
        .padding(.bottom, OpsSpacing.micro)
    }
}
#endif
