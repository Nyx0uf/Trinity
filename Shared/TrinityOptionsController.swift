import AppKit

/// Options window editing a draft configuration with its own live preview.
///
/// Used as the screensaver's configure sheet. Apply passes the validated draft
/// to the completion, Cancel passes nil, and Restore Defaults only resets the draft. The owner saves.
@MainActor
final class TrinityOptionsController: NSWindowController {
	/// The settings being edited; applied to the preview immediately, saved only on Apply.
	private var draft: TrinityConfiguration
	/// Live preview of `draft`, running from creation until the window closes.
	private let preview: TrinityMetalView
	/// Sliders and frame-rate pop-up editing `draft`.
	private let settings: TrinitySettingsView
	/// Called once when the window closes; released afterwards so it cannot run twice.
	private var completion: ((TrinityConfiguration?) -> Void)?

	/// Builds the window around `configuration` and starts its preview in `context`.
	/// `completion` receives the validated settings on Apply, or nil on Cancel.
	init(
		configuration: TrinityConfiguration,
		context: TrinityPresentationContext = .application,
		completion: @escaping (TrinityConfiguration?) -> Void
	) {
		draft = configuration
		preview = TrinityMetalView(frame: .zero, configuration: configuration, context: context)
		settings = TrinitySettingsView(configuration: configuration, layout: .rows)
		self.completion = completion
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
			styleMask: [.titled],
			backing: .buffered,
			defer: false
		)
		window.title = String(localized: .optionsWindowTitle)
		super.init(window: window)
		buildContent()
		settings.onChange = { [weak self] configuration in
			self?.draft = configuration
			self?.preview.configuration = configuration
		}
		preview.start()
	}

	/// Not supported: the controller is always created in code.
	required init?(coder: NSCoder) { nil }

	/// Lays out the heading, preview, settings controls and buttons.
	private func buildContent() {
		guard let content = window?.contentView else { return }

		let outer = NSStackView()
		outer.orientation = .vertical
		outer.spacing = 12
		outer.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
		outer.translatesAutoresizingMaskIntoConstraints = false
		content.addSubview(outer)
		NSLayoutConstraint.activate([
			outer.leadingAnchor.constraint(equalTo: content.leadingAnchor),
			outer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
			outer.topAnchor.constraint(equalTo: content.topAnchor),
			outer.bottomAnchor.constraint(equalTo: content.bottomAnchor)
		])
		let title = NSTextField(labelWithString: String(localized: .optionsHeading))
		title.font = .systemFont(ofSize: 22, weight: .semibold)
		outer.addArrangedSubview(title)
		preview.translatesAutoresizingMaskIntoConstraints = false
		outer.addArrangedSubview(preview)
		preview.heightAnchor.constraint(equalToConstant: 160).isActive = true
		preview.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -48).isActive = true
		outer.addArrangedSubview(settings)
		let reset = NSButton(title: String(localized: .optionsRestoreDefaults), target: self, action: #selector(restoreDefaults))
		let cancel = NSButton(title: String(localized: .optionsCancel), target: self, action: #selector(cancel))
		cancel.keyEquivalent = "\u{1b}"
		let apply = NSButton(title: String(localized: .optionsApply), target: self, action: #selector(apply))
		apply.keyEquivalent = "\r"
		let spacer = NSView()
		spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
		let buttons = NSStackView(views: [reset, spacer, cancel, apply])
		outer.addArrangedSubview(buttons)
		buttons.widthAnchor.constraint(equalTo: preview.widthAnchor).isActive = true
	}

	/// Resets the draft, not the saved settings, to the defaults.
	@objc private func restoreDefaults() {
		draft = .defaults
		settings.configuration = draft
		preview.configuration = draft
	}

	/// Closes the window with the validated draft.
	@objc private func apply() { finish(draft.validated()) }

	/// Closes the window without a result.
	@objc private func cancel() { finish(nil) }

	/// Stops the preview, closes the sheet or window, and calls the completion once.
	private func finish(_ result: TrinityConfiguration?) {
		preview.stop()
		if let window, let parent = window.sheetParent { parent.endSheet(window) }
		else { window?.orderOut(nil) }
		let callback = completion
		completion = nil
		callback?(result)
	}
}
