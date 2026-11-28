// SPDX-License-Identifier: GPL-3.0-or-later
//
// Reusable SwiftUI components (DESIGN.md §6).

import AppKit
import SwiftUI

// MARK: - Status badge

public enum StatusKind: Sendable {
    case good, attention, bad, neutral

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .bad: "xmark.circle.fill"
        case .neutral: "circle.dashed"
        }
    }

    var tint: Color {
        switch self {
        case .good: SnippyColor.success
        case .attention: SnippyColor.warning
        case .bad: SnippyColor.danger
        case .neutral: SnippyColor.textSecondary
        }
    }
}

/// Symbol + word, tinted. Never colour alone (DESIGN.md §2.3).
public struct StatusBadge: View {
    let kind: StatusKind
    let label: String

    public init(_ kind: StatusKind, _ label: String) {
        self.kind = kind
        self.label = label
    }

    public var body: some View {
        Label(label, systemImage: kind.symbol)
            .labelStyle(.titleAndIcon)
            .font(SnippyFont.callout.weight(.medium))
            .foregroundStyle(kind.tint)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Keycaps

public struct KeycapView: View {
    let glyph: String

    public init(_ glyph: String) { self.glyph = glyph }

    public var body: some View {
        Text(glyph)
            .font(SnippyFont.keycap)
            .foregroundStyle(SnippyColor.textPrimary)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(
                RoundedRectangle(cornerRadius: SnippyRadius.small, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: SnippyRadius.small, style: .continuous)
                    .strokeBorder(SnippyColor.separator, lineWidth: 1)
            )
    }
}

/// A row of keycaps for a shortcut, e.g. ⇧ ⌘ 1.
public struct KeyComboView: View {
    let parts: [String]

    public init(parts: [String]) { self.parts = parts }

    public var body: some View {
        HStack(spacing: SnippySpacing.xs) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                KeycapView(part)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: " "))
    }
}

// MARK: - Readout

/// Two-line stat block: monospaced value over a caption (DESIGN.md §6.3).
public struct ReadoutView: View {
    let value: String
    let caption: String

    public init(value: String, caption: String) {
        self.value = value
        self.caption = caption
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(SnippyFont.readout).foregroundStyle(SnippyColor.textPrimary)
            Text(caption).font(SnippyFont.caption).foregroundStyle(SnippyColor.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption): \(value)")
    }
}

// MARK: - HUD material

/// `NSVisualEffectView` with the HUD material, used behind toasts and overlay badges.
public struct HUDMaterial: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Toast

/// Content of a confirmation toast (DESIGN.md §6.4).
public struct ToastContent: Sendable, Equatable {
    public var symbol: String
    public var title: String
    public var detail: String?
    public var actionTitle: String?

    public init(symbol: String, title: String, detail: String? = nil, actionTitle: String? = nil) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.actionTitle = actionTitle
    }
}

public struct ToastView: View {
    let content: ToastContent
    let onAction: (() -> Void)?

    public init(content: ToastContent, onAction: (() -> Void)? = nil) {
        self.content = content
        self.onAction = onAction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: SnippySpacing.m) {
            Image(systemName: content.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(SnippyColor.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SnippySpacing.xxs) {
                Text(content.title)
                    .font(SnippyFont.headline)
                    .foregroundStyle(.white)
                if let detail = content.detail {
                    Text(detail)
                        .font(SnippyFont.callout)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
            if let actionTitle = content.actionTitle, let onAction {
                Spacer(minLength: SnippySpacing.s)
                Button(actionTitle, action: onAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
            }
        }
        .padding(.horizontal, SnippySpacing.l)
        .padding(.vertical, SnippySpacing.m)
        .frame(minWidth: 220, maxWidth: 420, alignment: .leading)
        .background(HUDMaterial())
        .background(Color.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: SnippyRadius.hud, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SnippyRadius.hud, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Settings helpers

/// Secondary helper text shown under a setting (DESIGN.md §6.7).
public struct HelpText: View {
    let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(SnippyFont.callout)
            .foregroundStyle(SnippyColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
