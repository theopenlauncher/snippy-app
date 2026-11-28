// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign
import SwiftUI
import UniformTypeIdentifiers

struct OutputSettingsView: View {

    @AppStorage(PreferenceKey.saveFolderPath) private var folderPath = PreferenceDefaults.defaultSaveFolder.path
    @AppStorage(PreferenceKey.saveFormat) private var format = ImageFormat.png
    @AppStorage(PreferenceKey.jpegQuality) private var quality = 0.9
    @AppStorage(PreferenceKey.downscaleRetina) private var downscale = false
    @AppStorage(PreferenceKey.filenameTemplate) private var template = FilenameTemplate.defaultPattern

    @State private var showTokens = false

    var body: some View {
        SettingsPane(height: showTokens ? 720 : 450) {
            Section("Screenshots folder") {
                HStack(spacing: SnippySpacing.s) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                        .resizable()
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(displayPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folderURL.path)
                    Spacer()
                    Button("Choose…", action: chooseFolder)
                    Button {
                        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
                    } label: {
                        Image(systemName: "arrow.forward.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                    .accessibilityLabel("Show screenshots folder in Finder")
                }
                if folderURL.standardizedFileURL != PreferenceDefaults.defaultSaveFolder.standardizedFileURL {
                    Button("Use Default (~/Pictures/Snippy)") { folderPath = PreferenceDefaults.defaultSaveFolder.path }
                        .buttonStyle(.link)
                }
            }

            Section("Format") {
                Picker("Format", selection: $format) {
                    ForEach(ImageFormat.allCases) { option in
                        Text(option.isSupportedForWriting ? option.displayName : "\(option.displayName) (not supported on this Mac)")
                            .tag(option)
                            .selectionDisabled(!option.isSupportedForWriting)
                    }
                }
                if format.isLossy {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $quality, in: 0.3...1, step: 0.05)
                            Text("\(Int((quality * 100).rounded()))%")
                                .font(SnippyFont.readout)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: SnippySpacing.xs) {
                    Toggle("Downscale Retina screenshots to 1×", isOn: $downscale)
                    HelpText("Halves the pixel dimensions of captures from Retina displays when saving. Copying keeps full resolution.")
                }
            }

            Section("File name") {
                LabeledContent("Template") {
                    TextField("Template", text: $template, prompt: Text(FilenameTemplate.defaultPattern))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .font(.body.monospaced())
                }
                LabeledContent("Example") {
                    Text(example).foregroundStyle(SnippyColor.textSecondary).textSelection(.enabled)
                }
                DisclosureGroup("Available tokens", isExpanded: $showTokens) {
                    TokenGrid { token in template += token.placeholder }
                }
                if template != FilenameTemplate.defaultPattern {
                    Button("Restore Default Name") { template = FilenameTemplate.defaultPattern }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private var folderURL: URL {
        folderPath.isEmpty ? PreferenceDefaults.defaultSaveFolder
            : URL(fileURLWithPath: (folderPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    private var displayPath: String { (folderURL.path as NSString).abbreviatingWithTildeInPath }

    private var example: String {
        let pattern = template.isEmpty ? FilenameTemplate.defaultPattern : template
        return FilenameTemplate(pattern).render(date: Date(), appName: "Safari") + "." + format.fileExtension
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where Snippy saves screenshots."
        panel.directoryURL = folderURL
        if panel.runModal() == .OK, let url = panel.url {
            folderPath = url.path
        }
    }
}

private struct TokenGrid: View {
    let insert: (FilenameTemplate.Token) -> Void

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: SnippySpacing.m, verticalSpacing: SnippySpacing.xs) {
            ForEach(FilenameTemplate.tokens) { token in
                GridRow {
                    Button(token.placeholder) { insert(token) }
                        .font(.body.monospaced())
                        .buttonStyle(.link)
                        .help("Insert \(token.placeholder)")
                    Text(token.summary)
                        .font(SnippyFont.callout)
                        .foregroundStyle(SnippyColor.textSecondary)
                }
            }
        }
        .padding(.vertical, SnippySpacing.xs)
    }
}
