import AppKit

final class MetalStudyROIContourControls: NSGlassEffectView, NSTextFieldDelegate {
    var depthDidChange: ((Double) -> Void)?
    var roundingDidChange: ((Bool) -> Void)?
    var createHandler: (() -> Void)?
    var cancelHandler: (() -> Void)?
    var removeHandler: (() -> Void)?

    private let depthSlider = NSSlider(value: 20, minValue: 1, maxValue: 400, target: nil, action: nil)
    private let depthField = NSTextField(string: "20.0")
    private let roundButton = NSButton(checkboxWithTitle: NSLocalizedString("Round Ends", comment: ""), target: nil, action: nil)
    private let sectionLabel = NSTextField(labelWithString: "")
    private let createButton = NSButton(title: NSLocalizedString("Create ROI", comment: ""), target: nil, action: nil)
    private let removeButton = NSButton(image: NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove Last Contour")!, target: nil, action: nil)
    private let cancelButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Cancel")!, target: nil, action: nil)
    private let progress = NSProgressIndicator()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        style = .regular
        cornerRadius = 8
        effectIsInteractive = false
        isHidden = true
        let content = NSView()
        content.autoresizingMask = [.width, .height]
        contentView = content
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimum = 1
        formatter.maximum = 500
        depthField.formatter = formatter
        depthField.alignment = .right
        depthField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        depthField.delegate = self
        depthField.target = self
        depthField.action = #selector(depthEdited)
        depthField.toolTip = NSLocalizedString("Total depth in millimeters", comment: "")
        depthSlider.target = self
        depthSlider.action = #selector(depthSlid)
        depthSlider.isContinuous = true
        depthSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        roundButton.target = self
        roundButton.action = #selector(roundingChanged)
        createButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        createButton.imagePosition = .imageLeading
        createButton.bezelStyle = .rounded
        createButton.target = self
        createButton.action = #selector(create)
        removeButton.target = self
        removeButton.action = #selector(remove)
        removeButton.toolTip = NSLocalizedString("Remove Last Contour", comment: "")
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.toolTip = NSLocalizedString("Cancel Contour ROI", comment: "")
        for button in [removeButton, cancelButton] {
            button.bezelStyle = .texturedRounded
            button.imagePosition = .imageOnly
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        }
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.widthAnchor.constraint(equalToConstant: 16).isActive = true
        progress.heightAnchor.constraint(equalToConstant: 16).isActive = true
        depthField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        depthSlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        let rows = [
            NSStackView(views: [NSTextField(labelWithString: NSLocalizedString("Depth", comment: "")), depthSlider, depthField, NSTextField(labelWithString: "mm")]),
            NSStackView(views: [roundButton, NSView(), sectionLabel]),
            NSStackView(views: [progress, NSView(), createButton, removeButton, cancelButton])
        ]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        for row in rows {
            row.spacing = 6
            row.alignment = .centerY
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let compact = bounds.width < 250
        if depthSlider.isHidden != compact {
            depthSlider.isHidden = compact
            sectionLabel.isHidden = compact
            removeButton.isHidden = compact
            progress.isHidden = compact
        }
        let title = compact ? NSLocalizedString("Create", comment: "") : NSLocalizedString("Create ROI", comment: "")
        if createButton.title != title { createButton.title = title }
        if let contentView, contentView.frame != bounds { contentView.frame = bounds }
    }

    func update(draft: MetalStudyROIContourDraft?, busy: Bool, locked: Bool, canCreate: Bool) {
        isHidden = draft == nil
        guard let draft else { return }
        depthSlider.maxValue = max(400, draft.depth)
        depthSlider.doubleValue = draft.depth
        if depthField.currentEditor() == nil { depthField.doubleValue = draft.depth }
        roundButton.state = draft.roundEnds ? .on : .off
        let manualDepth = draft.planeCount == 1
        sectionLabel.stringValue = manualDepth
            ? String(format: NSLocalizedString("Sections: %d", comment: ""), draft.sections.count)
            : String(format: NSLocalizedString("%d of 3 views", comment: ""), draft.planeCount)
        depthSlider.isEnabled = manualDepth && !locked
        depthField.isEnabled = manualDepth && !locked
        roundButton.isEnabled = manualDepth && !locked
        if !manualDepth {
            depthField.objectValue = nil
            depthField.placeholderString = NSLocalizedString("Auto", comment: "")
            roundButton.state = .off
        }
        removeButton.isEnabled = !locked
        createButton.isEnabled = canCreate && !locked
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    func controlTextDidEndEditing(_ obj: Notification) { depthEdited() }
    @objc private func depthSlid() { depthDidChange?(depthSlider.doubleValue) }
    @objc private func depthEdited() { depthDidChange?(depthField.doubleValue) }
    @objc private func roundingChanged() { roundingDidChange?(roundButton.state == .on) }
    @objc private func create() { if window?.makeFirstResponder(nil) != false { createHandler?() } }
    @objc private func remove() { removeHandler?() }
    @objc private func cancel() { cancelHandler?() }
}
