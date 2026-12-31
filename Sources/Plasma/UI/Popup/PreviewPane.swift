import AppKit
import PlasmaCore
import Quartz

/// The preview pane: the selected clip, or what several picked clips will paste.
extension PopupController {
    func clearPreview() {
        preview.string = ""
        meta.stringValue = ""
        sourceBar.isHidden = true
    }

    func showPreview() {
        guard let row = selectedRow else { return clearPreview() }
        sourceBar.show(row)
        let clip = row.clip
        let text = Presentation.preview(clip)
        var info = Presentation.info(clip)
        let width = previewScroll.contentSize.width - 40
        let a: NSMutableAttributedString
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            quickLookItems = urls(of: row, web: false)
            QLPreviewPanel.shared().reloadData()
        }
        if clip.kind == .image {
            a = imagePreview(clip, width: width, info: &info)
        } else if row.flags.contains(.secret) && clip.id != revealed {
            a = PreviewRenderer.hidden(clearsAfterUse: Preferences.secretsMode == .hideThenClear)
        } else {
            a = PreviewRenderer.render(text, row.flags, width: width)
            // Formatted text: the bold, italics and underlines it was copied with.
            if clip.kind == .text, let attachments, attachments.hasRich(for: clip.text) {
                let plainKinds: ClipFlags = [.link, .color, .email, .code]
                if row.flags.isDisjoint(with: plainKinds), let rich = attachments.rich(for: clip.text), rich.format == .rtf {
                    PreviewRenderer.applyFormatting(of: rich.data, to: a)
                }
                sourceBar.setKind("STYLED")
                info += "  ·  ⌥↵ pastes plain"
            }
        }
        let first = PreviewRenderer.mark(field.stringValue, in: a)
        preview.textStorage?.setAttributedString(a)
        if let first { preview.scrollRangeToVisible(first) } else { preview.scroll(.zero) }
        meta.stringValue = info
    }

    /// The image fit to the pane, from a downsampled decode, with its size and the first words read from it.
    private func imagePreview(_ clip: Clip, width: CGFloat, info: inout String) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        let height = previewScroll.contentSize.height - 20
        let name = clip.imageName
        if let img = attachments?.image(named: name, pixels: 2 * max(width, height)) {
            let k = min(1, width / img.size.width, height / img.size.height)
            let at = NSTextAttachment()
            at.image = img
            at.bounds = NSRect(x: 0, y: 0, width: (img.size.width * k).rounded(.down), height: (img.size.height * k).rounded(.down))
            a.append(NSAttributedString(attachment: at))
        } else {
            a.append("This image is no longer on disk.", Style.attrs(.systemFont(ofSize: 14), .secondaryLabelColor, spacing: 4))
        }
        let lines = clip.text.split(separator: "\n", omittingEmptySubsequences: false)
        let dims = lines.first.map { $0.replacingOccurrences(of: "Image ", with: "") } ?? ""
        let size = ByteCountFormatter.string(fromByteCount: Int64(attachments?.fileSize(ofImage: name) ?? 0), countStyle: .file)
        info = info.replacingOccurrences(of: "Image", with: "\(dims)  ·  \(size)")
        if lines.count > 2, !lines[2].isEmpty {
            let words = lines[2].count > 40 ? lines[2].prefix(39) + "…" : lines[2]
            info += "  ·  “\(words)”"
        }
        return a
    }

    /// Several clips picked: what ↵ will paste, top to bottom.
    func showMany() {
        sourceBar.isHidden = true
        let picked = table.selectedRowIndexes.compactMap { row(at: $0) }
        let a = NSMutableAttributedString()
        a.append("\(picked.count) clips\n", Style.attrs(.systemFont(ofSize: 20, weight: .semibold), .labelColor, spacing: 4))
        a.append("↵ pastes their text in this order, one per line. Images and files are left out.\n\n",
                 Style.attrs(.systemFont(ofSize: 13), .secondaryLabelColor, spacing: 4))
        for (n, r) in picked.enumerated() {
            let color: NSColor = r.clip.kind == .text ? .labelColor : .tertiaryLabelColor
            a.append("\(n + 1)   \(Presentation.label(Presentation.title(r.clip, r.flags)))\n",
                     Style.attrs(.systemFont(ofSize: 13.5), color, spacing: 6))
        }
        preview.textStorage?.setAttributedString(a)
        meta.stringValue = "⌘-click to add or remove a clip"
    }
}

extension PopupController: NSTextViewDelegate {
    /// "Show" on a hidden password or key.
    func textView(_ v: NSTextView, clickedOnLink link: Any, at i: Int) -> Bool {
        guard (link as? URL) == NSAttributedString.Key.plasmaReveal, let id = selectedId else { return false }
        revealed = id
        showPreview()
        return true
    }
}
