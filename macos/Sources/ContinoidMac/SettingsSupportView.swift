import SwiftUI

struct SettingsSupportView: View {
    let openURL: (URL) -> Void
    @Environment(\.brand) private var c

    var body: some View {
        VStack(spacing: 30) {
            introduction
            githubCard
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }

    private var introduction: some View {
        VStack(spacing: 0) {
            heartMedallion

            Text(L10n.text("settings.support.heading", fallback: "Help Continoid grow"))
                .font(BrandFont.heading(28))
                .foregroundStyle(c.on)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)

            Text(L10n.text("settings.support.detail", fallback: "Continoid is free and open source. If it makes working across devices easier, you can help fund its development."))
                .font(BrandFont.body(14))
                .foregroundStyle(c.on2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
                .padding(.top, 8)

            Button {
                openURL(SettingsLinks.buyMeACoffee)
            } label: {
                Label(L10n.text("settings.support.coffee", fallback: "Buy Me a Coffee"), systemImage: "cup.and.saucer")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(PillButtonStyle(kind: .accent, height: 38))
            .tint(.blue)
            .padding(.top, 20)
        }
        .multilineTextAlignment(.center)
    }

    private var heartMedallion: some View {
        ZStack {
            Circle()
                .strokeBorder(c.tbi.opacity(0.20), lineWidth: 1)
                .frame(width: 104, height: 104)
            Circle()
                .fill(c.panel)
                .overlay {
                    Circle().fill(LinearGradient(colors: [c.tb, c.panel], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay { Circle().strokeBorder(c.tbi.opacity(0.38), lineWidth: 1) }
                .frame(width: 86, height: 86)
            Image(systemName: "heart.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(c.tbi)
        }
        .background {
            if !c.reduceTransparency {
                Circle()
                    .fill(RadialGradient(colors: [c.tb, .clear], center: .center, startRadius: 38, endRadius: 112))
                    .frame(width: 224, height: 224)
            }
        }
        .accessibilityHidden(true)
    }

    private var githubCard: some View {
        SettingsGroupBox {
            HStack(spacing: 14) {
                IconTile(symbol: "star.fill", tint: .blue, size: 42, corner: 13)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("settings.support.github.heading", fallback: "Give Continoid a star"))
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text("settings.support.github.detail", fallback: "A star costs nothing and helps more people discover the project."))
                        .font(BrandFont.body(13))
                        .foregroundStyle(c.on2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    openURL(SettingsLinks.repository)
                } label: {
                    HStack(spacing: 6) {
                        Text(L10n.text("settings.support.github", fallback: "View on GitHub"))
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .tonal))
                .tint(.blue)
                .fixedSize()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
        }
    }
}
