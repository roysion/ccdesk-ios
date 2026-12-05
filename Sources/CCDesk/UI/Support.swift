import SwiftUI
import UIKit

/// 小的状态点：在线、可执行、等你处理。
struct StatusDot: View {
    enum Tone { case ok, idle, off, warn }

    let tone: Tone
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(colour)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 0.5))
    }

    private var colour: Color {
        switch tone {
        case .ok: return .green
        case .idle: return .secondary.opacity(0.5)
        case .off: return .secondary.opacity(0.3)
        case .warn: return Theme.warn
        }
    }
}

/// 胶囊标签。
struct Chip: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 9, weight: .semibold))
            }
            Text(text).font(.caption2.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

/// 设置里常见的一行「标题 / 值」。
struct InfoRow: View {
    let title: String
    let value: String
    var mono = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value.isEmpty ? "—" : value)
                .font(mono ? .system(.footnote, design: .monospaced) : .footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// 卡片容器。
struct Card<Content: View>: View {
    private let content: Content
    private let padding: CGFloat

    init(padding: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct EmptyHint: View {
    let title: String
    let detail: String?
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title).font(.headline)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// 系统分享面板。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 品牌小标识：一个圆角方块加提示符，登录页与空状态用。
struct Mark: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.06, green: 0.11, blue: 0.24),
                                 Color(red: 0.18, green: 0.38, blue: 1.0)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            HStack(spacing: size * 0.08) {
                Image(systemName: "chevron.right.2")
                    .font(.system(size: size * 0.34, weight: .bold))
                RoundedRectangle(cornerRadius: size * 0.04)
                    .frame(width: size * 0.22, height: size * 0.08)
                    .offset(y: size * 0.12)
            }
            .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

extension View {
    /// 让一行的点击区域铺满整行。
    func rowTapArea() -> some View {
        contentShape(Rectangle())
    }
}
