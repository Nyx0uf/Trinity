import AppKit

/// Settings drawer shown as the preview window's inspector.
///
/// Every edit applies to the preview immediately. Edits are saved when a slider drag ends, or at once
/// for clicks, keyboard changes and the frame-rate pop-up, so new screensaver instances pick them up.
@MainActor
final class TrinitySettingsDrawerController: NSViewController {
	/// The preview window's renderer, which receives every edit.
	private let metalView: TrinityMetalView
	/// Sliders and frame-rate pop-up, stacked to fit the drawer's width.
	private let settings: TrinitySettingsView

	/// Creates the drawer editing `metalView`'s configuration.
	init(metalView: TrinityMetalView) {
		self.metalView = metalView
		settings = TrinitySettingsView(configuration: metalView.configuration, layout: .stacked)
		super.init(nibName: nil, bundle: nil)
	}

	/// Not supported: the controller is always created in code.
	required init?(coder: NSCoder) { nil }

	/// Builds a scrolling column of the settings and a Restore Defaults button.
	override func loadView() {
		let reset = NSButton(title: String(localized: .optionsRestoreDefaults), target: self, action: #selector(restoreDefaults))
		let column = NSStackView(views: [settings, reset])
		column.orientation = .vertical
		column.alignment = .leading
		column.spacing = 20
		column.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
		column.translatesAutoresizingMaskIntoConstraints = false
		settings.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -32).isActive = true

		let document = TrinityFlippedView()
		document.translatesAutoresizingMaskIntoConstraints = false
		document.addSubview(column)
		let scroll = NSScrollView()
		scroll.hasVerticalScroller = true
		scroll.drawsBackground = false
		scroll.documentView = document
		scroll.setAccessibilityLabel(String(localized: .settingsDrawerTitle))
		NSLayoutConstraint.activate([
			column.leadingAnchor.constraint(equalTo: document.leadingAnchor),
			column.trailingAnchor.constraint(equalTo: document.trailingAnchor),
			column.topAnchor.constraint(equalTo: document.topAnchor),
			column.bottomAnchor.constraint(equalTo: document.bottomAnchor),
			document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
			document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
			document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)
		])
		settings.onChange = { [weak self] configuration in self?.apply(configuration) }
		view = scroll
	}

	/// Applies `configuration` to the preview, saving it unless a slider drag is still in progress.
	private func apply(_ configuration: TrinityConfiguration) {
		let validated = configuration.validated()
		metalView.configuration = validated
		if NSApplication.shared.currentEvent?.type != .leftMouseDragged { validated.save() }
	}

	/// Resets the controls, the preview and the saved settings to the defaults.
	@objc private func restoreDefaults() {
		settings.configuration = .defaults
		apply(.defaults)
	}
}

/// Top-aligned scroll document, so the settings start at the top of the drawer.
private final class TrinityFlippedView: NSView {
	/// Origin at the top-left corner.
	override var isFlipped: Bool { true }
}
