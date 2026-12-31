import AppKit
import PlasmaCore

/// A list line: a day's header, or a row (index into `rows`).
enum ListItem {
    case header(String)
    case clip(Int)

    var isHeader: Bool { if case .header = self { true } else { false } }
}

/// The clip list: rows grouped by day, selection, keyboard moves, picking several clips.
extension PopupController {
    var selectedRow: Row? { row(at: table.selectedRow) }
    var selectedId: UInt64? { selectedRow?.clip.id }

    func row(at line: Int) -> Row? {
        guard line >= 0, line < items.count, case let .clip(i) = items[line] else { return nil }
        return rows[i]
    }

    /// Replaces the list. `keep` is the clip to keep selected; nil selects the newest under any pins.
    func update(rows newRows: [Row], total: Int, keep: UInt64?, hasAny: Bool) {
        rows = newRows
        let old = items
        items = Self.grouped(rows)
        relist(from: old)
        let searching = !field.stringValue.isEmpty
        let n = total.formatted()
        count.stringValue = searching ? "\(n) found" : "\(n) clip\(total == 1 ? "" : "s")"
        empty.isHidden = hasAny
        noMatch.isHidden = !hasAny || !rows.isEmpty
        if !noMatch.isHidden { noMatch.attributedStringValue = nothingMatches(field.stringValue) }
        // With nothing to show, the divider and preview step aside for the message.
        divider.isHidden = !hasAny || rows.isEmpty
        listScroll.isHidden = !hasAny
        previewScroll.isHidden = !hasAny
        meta.isHidden = !hasAny
        guard !rows.isEmpty else {
            table.deselectAll(nil)
            clearPreview()
            return
        }
        let target = keep.flatMap { id in rows.firstIndex { $0.clip.id == id } }
            ?? (searching ? 0 : rows.firstIndex { !$0.clip.pinned } ?? 0)
        let line = items.firstIndex { if case .clip(target) = $0 { true } else { false } } ?? -1
        // The same line selected again posts no change, but it may hold another clip now.
        let unchanged = table.selectedRowIndexes == [line]
        select(line: line)
        if unchanged { showPreview() }
    }

    /// Moves the table from `old` to `items` without rebuilding it: only lines that turn from a
    /// header into a clip (or back) are removed and inserted; the lines on screen are refilled in
    /// place. `reloadData` tore down and rebuilt every visible line, half the cost of a keystroke.
    private func relist(from old: [ListItem]) {
        // A whole new list (opening, or the first letter typed) is rebuilt more cheaply than edited.
        guard !old.isEmpty, !items.isEmpty, abs(old.count - items.count) < 64 else { return table.reloadData() }
        let change = items.map(\.isHeader).difference(from: old.map(\.isHeader))
        guard change.count < 64 else { return table.reloadData() }
        if !change.isEmpty {
            table.beginUpdates()
            table.removeRows(at: IndexSet(change.removals.map(Self.offset)), withAnimation: [])
            table.insertRows(at: IndexSet(change.insertions.map(Self.offset)), withAnimation: [])
            table.endUpdates()
        }
        let lines = table.rows(in: table.preparedContentRect.union(table.visibleRect))
        for line in lines.lowerBound..<min(lines.upperBound, items.count) {
            if let view = table.view(atColumn: 0, row: line, makeIfNecessary: false) { fill(view, line: line) }
        }
    }

    private static func offset(_ c: CollectionDifference<Bool>.Change) -> Int {
        switch c { case let .insert(o, _, _), let .remove(o, _, _): o }
    }

    private func nothingMatches(_ q: String) -> NSAttributedString {
        let m = NSMutableAttributedString()
        m.append("Nothing matches “\(q)”\n", [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.labelColor])
        m.append("Try fewer letters, or a filter like is:image, is:link or from:Safari.",
                 [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.secondaryLabelColor])
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineSpacing = 6
        m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
        return m
    }

    /// Rows with a header before each new section: Pinned, Today, Yesterday, This Week, Earlier.
    static func grouped(_ rows: [Row]) -> [ListItem] {
        let cal = Calendar.current
        let today = UInt64(cal.startOfDay(for: Date()).timeIntervalSince1970)
        let yesterday = today - 86_400
        let week = UInt64(Date().timeIntervalSince1970) - 7 * 86_400
        var items: [ListItem] = []
        var last = ""
        for (i, r) in rows.enumerated() {
            let at = r.clip.at
            let section = r.clip.pinned ? "Pinned" : at == 0 ? "Earlier" : at >= today ? "Today"
                : at >= yesterday ? "Yesterday" : at > week ? "This Week" : "Earlier"
            if section != last {
                items.append(.header(section))
                last = section
            }
            items.append(.clip(i))
        }
        return items
    }

    func select(line: Int) {
        guard line >= 0 else { return }
        table.selectRowIndexes([line], byExtendingSelection: false)
        // Keep the section header above the first clip in view too.
        table.scrollRowToVisible(line > 0 && row(at: line - 1) == nil ? line - 1 : line)
    }

    /// Moves the selection `by` clips, skipping headers.
    func move(by: Int) {
        let step = by > 0 ? 1 : -1
        var line = table.selectedRow, moved = 0, last = line
        line += step
        while line >= 0, line < items.count, moved < abs(by) {
            if row(at: line) != nil { last = line; moved += 1 }
            line += step
        }
        select(line: last)
    }

    /// ⇧↑/⇧↓ as in Finder: the selection runs from where it started (anchor) to the moving end
    /// (lead), so going back the other way shrinks it.
    func extend(by step: Int) {
        if selectionAnchor < 0 || row(at: selectionAnchor) == nil { selectionAnchor = table.selectedRow; selectionLead = selectionAnchor }
        guard selectionLead >= 0 else { return }
        var next = selectionLead + step
        while next >= 0, next < items.count, row(at: next) == nil { next += step }
        guard next >= 0, next < items.count else { return }
        selectionLead = next
        let lines = (min(selectionAnchor, next)...max(selectionAnchor, next)).filter { row(at: $0) != nil }
        extendingSelection = true
        table.selectRowIndexes(IndexSet(lines), byExtendingSelection: false)
        extendingSelection = false
        table.scrollRowToVisible(next)
    }

    func chooseSelection() {
        choose(table.selectedRowIndexes.compactMap { row(at: $0)?.clip.id })
    }

    @objc func doubleClicked() {
        if let id = row(at: table.clickedRow)?.clip.id { choose([id]) }
    }
}

extension PopupController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ t: NSTableView, isGroupRow line: Int) -> Bool { row(at: line) == nil }
    func tableView(_ t: NSTableView, shouldSelectRow line: Int) -> Bool { row(at: line) != nil }
    func tableView(_ t: NSTableView, heightOfRow line: Int) -> CGFloat { row(at: line) == nil ? 22 : 44 }
    func tableView(_ t: NSTableView, rowViewForRow line: Int) -> NSTableRowView? {
        t.makeView(withIdentifier: .init("pill"), owner: self) as? PillRowView ?? {
            let r = PillRowView()
            r.identifier = .init("pill")
            return r
        }()
    }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row line: Int) -> NSView? {
        let view: NSView = switch items[line] {
        case .header:
            t.makeView(withIdentifier: .init("head"), owner: self) ?? {
                let h = Style.label("", 11)
                h.identifier = .init("head")
                return h
            }()
        case .clip:
            spareCells.popLast() ?? t.makeView(withIdentifier: .init("clip"), owner: self) as? ClipCell ?? ClipCell()
        }
        fill(view, line: line)
        return view
    }

    /// Puts line `line` into its view: a header's name, or a clip.
    func fill(_ view: NSView, line: Int) {
        switch items[line] {
        case let .header(name): (view as? NSTextField)?.attributedStringValue = Style.caps(name)
        case let .clip(i): (view as? ClipCell)?.show(rows[i], number: i, query: field.stringValue, attachments: attachments)
        }
    }

    func tableView(_ t: NSTableView, didRemove rowView: NSTableRowView, forRow line: Int) {
        if spareCells.count < 32, let cell = rowView.view(atColumn: 0) as? ClipCell { spareCells.append(cell) }
    }

    func tableViewSelectionDidChange(_ n: Notification) {
        // Any other change (a click, ↑↓, a search) starts the next ⇧↑/⇧↓ from the selected row.
        if !extendingSelection { selectionAnchor = -1; selectionLead = -1 }
        if table.numberOfSelectedRows > 1 { return showMany() }
        if selectedId != revealed { revealed = 0 }
        showPreview()
    }
}

extension PopupController: NSTextFieldDelegate {
    func controlTextDidChange(_ n: Notification) { delegate?.popupQueryChanged(field.stringValue) }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy cmd: Selector) -> Bool {
        switch cmd {
        case #selector(NSResponder.moveUp(_:)): move(by: -1)
        case #selector(NSResponder.moveDown(_:)): move(by: 1)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): move(by: -8)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): move(by: 8)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): extend(by: 1)
        case #selector(NSResponder.moveUpAndModifySelection(_:)): extend(by: -1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): chooseSelection()
        case #selector(NSResponder.cancelOperation(_:)): hide()
        default: return false
        }
        return true
    }
}

/// The selection: a soft neutral pill, the same while typing in the search field.
final class PillRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}

/// One clip in the list: icon, label (with the search in bold), app and time, ⌘-number.
@MainActor
final class ClipCell: NSTableCellView {
    private let icon = NSImageView()
    private let text = Style.label("", 13)
    private let sub = Style.label("", 11, .secondaryLabelColor)
    private let key = Style.label("", 11, .tertiaryLabelColor)
    private static let ago: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f
    }()

    init() {
        let w = PopupController.listWidth - 20
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: 44))
        identifier = .init("clip")
        icon.frame = NSRect(x: 6, y: 10, width: 24, height: 24)
        icon.imageScaling = .scaleProportionallyUpOrDown
        text.frame = NSRect(x: 38, y: 22, width: w - 74, height: 17)
        text.autoresizingMask = .width
        sub.frame = NSRect(x: 38, y: 6, width: w - 74, height: 14)
        sub.autoresizingMask = .width
        key.alignment = .right
        key.frame = NSRect(x: w - 36, y: 14, width: 28, height: 16)
        key.autoresizingMask = .minXMargin
        for v in [icon, text, sub, key] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ row: Row, number: Int, query: String, attachments: Attachments?) {
        let f = row.flags, clip = row.clip
        let label = Presentation.label(Presentation.title(clip, f))
        var image: NSImage?
        if f.contains(.secret) {
            image = nil
        } else if f.contains(.color), let c = Style.color(from: label) {
            image = Style.swatch(c, NSSize(width: 22, height: 22), radius: 6)
        } else if f.contains(.image) {
            image = attachments?.thumbnail(named: clip.imageName)
        } else if f.contains(.files) {
            image = Style.appIcon(Presentation.firstLine(clip.text))
        } else {
            image = Style.appIcon(clip.app)
        }
        var tint: NSColor?
        if image == nil {
            let name = f.contains(.secret) ? "key.fill" : f.contains(.image) ? "photo" : f.contains(.link) ? "link" : f.contains(.email) ? "envelope"
                : f.contains(.code) ? "chevron.left.forwardslash.chevron.right" : f.contains(.lines) ? "text.alignleft" : "text.quote"
            image = Style.symbolImage(name)
            tint = .secondaryLabelColor
        }
        // Only what changed: each assignment costs a layout and redraw, even of the same value.
        if icon.image !== image { icon.image = image }
        if icon.contentTintColor != tint { icon.contentTintColor = tint }
        let title = Self.highlighted(label, query)
        if !text.attributedStringValue.isEqual(to: title) { text.attributedStringValue = title }
        let app = Style.appName(clip.app)
        let when = clip.at == 0 ? "" : Date().timeIntervalSince1970 - Double(clip.at) < 60 ? "Just now"
            : Self.ago.localizedString(for: Date(timeIntervalSince1970: TimeInterval(clip.at)), relativeTo: Date())
        let detail = [app, when].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        if sub.stringValue != detail { sub.stringValue = detail }
        let shortcut = number < 9 ? "⌘\(number + 1)" : ""
        if key.stringValue != shortcut { key.stringValue = shortcut }
    }

    /// The label with the part matching the search in bold.
    private static func highlighted(_ text: String, _ query: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let s = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: p])
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            let r = (text as NSString).range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
            if r.location != NSNotFound { s.addAttribute(.font, value: NSFont.systemFont(ofSize: 13, weight: .bold), range: r) }
        }
        return s
    }
}
