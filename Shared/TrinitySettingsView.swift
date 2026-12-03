import AppKit

/// Controls for every setting: one slider per `TrinityParameter.all` entry and the frame-rate pop-up.
///
/// Shared by the options window and the preview app's settings drawer. It reports each user edit
/// through `onChange`; setting `configuration` from code updates the controls without reporting.
@MainActor
final class TrinitySettingsView: NSStackView {
	/// How each row arranges its label, slider and value.
	enum Layout {
		/// Label, fixed-width slider and value side by side, for the options window.
		case rows
		/// Label and value above a slider filling the width, for the narrow settings drawer.
		case stacked
	}

	/// The settings shown; assigning it refreshes every control.
	var configuration: TrinityConfiguration {
		didSet { refreshControls() }
	}

	/// Called with the edited configuration after each user change to a control.
	var onChange: ((TrinityConfiguration) -> Void)?

	/// One slider per `TrinityParameter.all` entry, in the same order; each slider's tag is its index.
	private var sliders: [NSSlider] = []
	/// Value labels matching `sliders`.
	private var values: [NSTextField] = []
	/// Frame-rate policy pop-up; item indices are `TrinityFrameRate` raw values.
	private let frameRate = NSPopUpButton()

	/// Builds the controls for `configuration` arranged by `layout`.
	init(configuration: TrinityConfiguration, layout: Layout) {
		self.configuration = configuration
		super.init(frame: .zero)
		orientation = .vertical
		alignment = .leading
		spacing = layout == .rows ? 12 : 14
		buildControls(layout: layout)
		refreshControls()
	}

	/// Not supported: the view is always created in code.
	required init?(coder: NSCoder) { nil }

	/// Adds one row per parameter, then the frame-rate pop-up.
	private func buildControls(layout: Layout) {
		for (index, parameter) in TrinityParameter.all.enumerated() {
			let name = String(localized: parameter.title)
			let label = NSTextField(labelWithString: name)
			let slider = NSSlider()
			slider.cell = TrinityRainSliderCell()
			slider.minValue = parameter.range.lowerBound
			slider.maxValue = parameter.range.upperBound
			slider.target = self
			slider.action = #selector(sliderChanged(_:))
			slider.tag = index
			slider.isContinuous = true
			slider.setAccessibilityLabel(name)
			// Leaves room for the enlarged knob and its glow.
			slider.heightAnchor.constraint(equalToConstant: 24).isActive = true
			let value = NSTextField(labelWithString: "")
			value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
			value.alignment = .right
			value.widthAnchor.constraint(equalToConstant: 58).isActive = true
			switch layout {
				case .rows:
					label.widthAnchor.constraint(equalToConstant: 150).isActive = true
					slider.widthAnchor.constraint(equalToConstant: 430).isActive = true
					let row = NSStackView(views: [label, slider, value])
					row.spacing = 12
					addArrangedSubview(row)

				case .stacked:
					let spacer = NSView()
					spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
					let header = NSStackView(views: [label, spacer, value])
					let group = NSStackView(views: [header, slider])
					group.orientation = .vertical
					group.spacing = 2
					addArrangedSubview(group)
					group.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
					header.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
					slider.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
			}
			sliders.append(slider)
			values.append(value)
		}
		for policy in TrinityFrameRate.allCases { frameRate.addItem(withTitle: policy.title) }
		frameRate.target = self
		frameRate.action = #selector(frameRateChanged)
		let frameRateTitle = String(localized: .optionsFrameRate)
		frameRate.setAccessibilityLabel(frameRateTitle)
		addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: frameRateTitle), frameRate]))
	}

	/// Shows `configuration` in every control and recolors the sliders for its hue.
	private func refreshControls() {
		for (index, parameter) in TrinityParameter.all.enumerated() {
			let number = configuration[keyPath: parameter.keyPath]
			sliders[index].doubleValue = number
			(sliders[index].cell as? TrinityRainSliderCell)?.hue = configuration.hue
			values[index].stringValue = number.formatted(.number.precision(.fractionLength(parameter.decimals)))
		}
		frameRate.selectItem(at: configuration.frameRate.rawValue)
	}

	/// Stores a slider's value, rounding whole-number parameters, and reports the change.
	@objc private func sliderChanged(_ sender: NSSlider) {
		let parameter = TrinityParameter.all[sender.tag]
		configuration[keyPath: parameter.keyPath] = parameter.decimals == 0 ? sender.doubleValue.rounded() : sender.doubleValue
		onChange?(configuration)
	}

	/// Stores the selected frame-rate policy and reports the change.
	@objc private func frameRateChanged() {
		configuration.frameRate = TrinityFrameRate(rawValue: frameRate.indexOfSelectedItem) ?? .display
		onChange?(configuration)
	}
}
