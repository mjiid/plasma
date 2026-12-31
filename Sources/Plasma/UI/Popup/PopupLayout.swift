import AppKit

/// Builds the popup's views: header, list, preview, empty states, footer.
extension PopupController {
    func build() {
        let (w, h) = (Self.width, Self.height)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.quickLookSource = self
        panel.onCancel = { [weak self] in self?.hide() }
        panel.onCommandKey = { [weak self] in self?.handleCommandKey($0) ?? false }

        // The frosted, rounded body: system material, so it follows light and dark mode.
        let body = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        body.material = .popover
        body.blendingMode = .behindWindow
        body.state = .active
        let mask = NSImage(size: NSSize(width: 36, height: 36), flipped: false) { r in
            NSBezierPath(roundedRect: r, xRadius: 16, yRadius: 16).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        body.maskImage = mask
        panel.contentView = body

        let tint = NSBox(frame: body.bounds)
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.28) : NSColor(white: 1, alpha: 0.35)
        }
        body.addSubview(tint)

        buildHeader(in: body)
        buildBody(in: body)
        buildFooter(in: body)

        // A faint inner edge keeps the panel crisp on any wallpaper.
        let edge = NSBox(frame: body.bounds)
        edge.boxType = .custom
        edge.fillColor = .clear
        edge.borderColor = NSColor.labelColor.withAlphaComponent(0.12)
        edge.borderWidth = 1
        edge.cornerRadius = 16
        body.addSubview(edge)
    }

    private func buildHeader(in body: NSView) {
        let (w, h) = (Self.width, Self.height)
        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")!)
        glass.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        glass.contentTintColor = .tertiaryLabelColor
        glass.frame = NSRect(x: 20, y: h - Self.head + 16, width: 24, height: 24)
        field.frame = NSRect(x: 54, y: h - Self.head + 14, width: w - 54 - 130, height: 28)
        field.font = .systemFont(ofSize: 20)
        field.placeholderString = "Search, or try is:image  from:Safari"
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        count.alignment = .right
        count.frame = NSRect(x: w - 140, y: h - Self.head + 21, width: 120, height: 16)
        for v in [glass, field, count, Style.hairline(NSRect(x: 0, y: h - Self.head, width: w, height: 1))] { body.addSubview(v) }
    }

    private func buildBody(in body: NSView) {
        let (w, h) = (Self.width, Self.height)
        let mid = h - Self.head - Self.foot - 1

        let column = NSTableColumn(identifier: .init("clip"))
        column.width = Self.listWidth - 20
        table.addTableColumn(column)
        table.headerView = nil
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.style = .inset
        table.floatsGroupRows = false
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.refusesFirstResponder = true
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        // ⌘-click and ⇧↑↓ pick several clips; ↵ pastes them in order.
        table.allowsMultipleSelection = true
        listScroll.frame = NSRect(x: 0, y: Self.foot + 1, width: Self.listWidth, height: mid)
        listScroll.documentView = table
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)

        let px = Self.listWidth + 1, pw = w - Self.listWidth - 1
        sourceBar.frame = NSRect(x: px, y: h - Self.head - 44, width: pw, height: 44)
        previewScroll.frame = NSRect(x: px, y: Self.foot + 31, width: pw, height: mid - 30 - 44)
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        preview.frame = previewScroll.bounds
        preview.isEditable = false
        preview.isSelectable = true
        preview.drawsBackground = false
        preview.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        preview.textColor = .labelColor
        preview.textContainerInset = NSSize(width: 18, height: 6)
        preview.autoresizingMask = .width
        preview.delegate = self
        preview.linkTextAttributes = [.foregroundColor: Style.violet, .cursor: NSCursor.pointingHand]
        previewScroll.documentView = preview
        meta.frame = NSRect(x: px + 18, y: Self.foot + 10, width: pw - 36, height: 16)

        // Empty state, with the two things worth setting up, one click each.
        empty.frame = NSRect(x: 0, y: Self.foot + 1, width: w, height: mid)
        let art = NSImageView(image: NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)!)
        art.symbolConfiguration = .init(pointSize: 40, weight: .light)
        art.contentTintColor = .tertiaryLabelColor
        art.frame = NSRect(x: w / 2 - 30, y: mid / 2 + 8, width: 60, height: 56)
        let title = Style.label("Your clipboard history starts here", 15, weight: .semibold)
        title.alignment = .center
        title.frame = NSRect(x: 0, y: mid / 2 - 22, width: w, height: 20)
        emptyHint.alignment = .center
        emptyHint.frame = NSRect(x: 0, y: mid / 2 - 44, width: w, height: 18)
        allowFirstRun.target = self
        allowFirstRun.action = #selector(allowClicked)
        allowFirstRun.frame = NSRect(x: w / 2 - 150, y: mid / 2 - 90, width: 150, height: 28)
        let setup = NSButton(title: "Settings…", target: self, action: #selector(openSettings))
        setup.frame = NSRect(x: w / 2 + 6, y: mid / 2 - 90, width: 110, height: 28)
        for v in [art, title, emptyHint, allowFirstRun, setup] { empty.addSubview(v) }

        noMatch.alignment = .center
        noMatch.maximumNumberOfLines = 2
        noMatch.cell?.wraps = true
        noMatch.frame = NSRect(x: 0, y: Self.foot + mid / 2 - 20, width: w, height: 40)
        divider.frame = NSRect(x: Self.listWidth, y: Self.foot + 1, width: 1, height: mid)
        for v in [listScroll, divider, sourceBar, previewScroll, meta, empty, noMatch] { body.addSubview(v) }
    }

    private func buildFooter(in body: NSView) {
        let w = Self.width
        body.addSubview(Style.hairline(NSRect(x: 0, y: Self.foot, width: w, height: 1)))
        var x: CGFloat = 16
        (enterHint, x) = Style.hint(in: body, x: x, key: "↵", does: "Paste")
        for (key, does) in [("⌘P", "Pin"), ("⌘⌫", "Delete"), ("esc", "Close")] { x = Style.hint(in: body, x: x, key: key, does: does).1 }
        notice.alignment = .right
        notice.frame = NSRect(x: x, y: 12, width: w - 112 - x, height: 16)
        allow.target = self
        allow.action = #selector(allowClicked)
        allow.isBordered = false
        allow.contentTintColor = Style.violet
        allow.font = .systemFont(ofSize: 11.5, weight: .medium)
        allow.frame = NSRect(x: w - 230, y: 10, width: 116, height: 20)
        let gear = NSButton(title: "Settings", image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!,
                            target: self, action: #selector(openSettings))
        gear.isBordered = false
        gear.imagePosition = .imageLeading
        gear.contentTintColor = .secondaryLabelColor
        gear.font = .systemFont(ofSize: 11.5)
        gear.frame = NSRect(x: w - 100, y: 10, width: 84, height: 20)
        gear.toolTip = "Settings  ⌘,"
        for v in [notice, allow, gear] { body.addSubview(v) }
    }
}

/// The line above the preview: which app a clip came from, when, and what kind it is.
@MainActor
final class SourceBar: NSView {
    private let icon = NSImageView()
    private let name = Style.label("", 12, weight: .semibold)
    private let time = Style.label("", 12, .secondaryLabelColor)
    private let kind = Style.label("", 9.5, .secondaryLabelColor)
    private let chip = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.frame = NSRect(x: 18, y: 12, width: 20, height: 20)
        name.frame = NSRect(x: 44, y: 14, width: 150, height: 16)
        // The kind badge: a small outlined capsule.
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 9
        chip.layer?.borderWidth = 1
        kind.frame = NSRect(x: 0, y: 2.5, width: 56, height: 13)
        chip.addSubview(kind)
        for v in [icon, name, time, chip] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        chip.frame = NSRect(x: bounds.width - 18 - 56, y: 13, width: 56, height: 18)
        chip.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
    }

    func show(_ row: Row?) {
        guard let row, !row.clip.app.isEmpty || row.clip.at > 0 else { isHidden = true; return }
        isHidden = false
        let path = row.clip.app
        icon.image = Style.appIcon(path) ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        name.stringValue = path.isEmpty ? "Copied" : Style.appName(path)
        name.sizeToFit()
        let when = Self.when(row.clip.at)
        time.stringValue = when.isEmpty ? "" : "·  " + when
        time.frame = NSRect(x: name.frame.maxX + 6, y: 14, width: bounds.width - name.frame.maxX - 90, height: 16)
        let f = row.flags
        setKind(f.contains(.secret) ? "HIDDEN" : f.contains(.image) ? "IMAGE" : f.contains(.files) ? "FILES"
            : f.contains(.color) ? "COLOR" : f.contains(.link) ? "LINK" : f.contains(.email) ? "EMAIL" : f.contains(.code) ? "CODE" : "TEXT")
    }

    func setKind(_ s: String) {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        kind.attributedStringValue = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .kern: 1, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p,
        ])
    }

    private static let relative: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()
    /// One formatter per pattern: building a pattern from a template is slow (ms), using one isn't.
    private static func templated(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let weekday = templated("EEEEjmm"), thisYear = templated("dMMMjmm"), older = templated("dMMMy")

    /// "Today at 21:43", "Monday at 21:33", "18 Dec at 21:33", "18 Dec 2025".
    static func when(_ at: UInt64) -> String {
        guard at > 0 else { return "" }
        let d = Date(timeIntervalSince1970: TimeInterval(at))
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
        if days < 2 { return relative.string(from: d) }
        let f = days < 7 ? weekday : cal.isDate(d, equalTo: Date(), toGranularity: .year) ? thisYear : older
        return f.string(from: d)
    }

    /// Sets up the date formatters before the popup first needs them (the first takes ~5 ms).
    static func prewarm() {
        let now = UInt64(Date().timeIntervalSince1970)
        for daysAgo: UInt64 in [0, 3, 400] { _ = when(now - daysAgo * 86_400) }
    }
}
