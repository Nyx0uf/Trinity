import AppKit

/// Slider cell drawn like Torukia's neon position bar, in the digital rain's colors: a thin track whose filled
/// part is a glowing gradient from the dark trail color to the bright cursor tint, with a white knob that grows
/// while dragged.
///
/// The gradient spans the whole track and is revealed up to the knob, so each point keeps its color. Colors
/// follow `hue` through the same HSL conversion as the renderer's palette. Increase Contrast removes the glow.
@MainActor
final class TrinityRainSliderCell: NSSliderCell {
	/// Height of the track, in points.
	private static let trackHeight: CGFloat = 4
	/// Diameter of the knob at rest, in points.
	private static let knobSize: CGFloat = 12
	/// Scale of the knob while dragged.
	private static let draggedKnobScale: CGFloat = 1.4
	/// Lightness of the gradient's start, the palette's dark trail stop.
	private static let trailLightness = 0.2
	/// Lightness of the gradient's middle, the palette's bright trail stop.
	private static let glowLightness = 0.7

	/// Palette hue, from 0 to 1, matching `TrinityConfiguration.hue`; redraws the slider when changed.
	var hue = TrinityConfiguration.defaults.hue {
		didSet { controlView?.needsDisplay = true }
	}

	/// Whether the mouse is dragging the knob, which draws it larger.
	private var isDragging = false

	/// Draws the dim track and the glowing gradient up to the knob, ignoring the system bar.
	override func drawBar(inside rect: NSRect, flipped: Bool) {
		let track = NSRect(x: rect.minX, y: rect.midY - Self.trackHeight / 2, width: rect.width, height: Self.trackHeight)
		let radius = Self.trackHeight / 2
		NSColor.labelColor.withAlphaComponent(0.2).setFill()
		NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

		let knobCenter = knobRect(flipped: flipped).midX
		let filled = NSRect(x: track.minX, y: track.minY, width: max(knobCenter - track.minX, Self.trackHeight), height: track.height)
		guard let gradient = NSGradient(colors: [
			color(saturation: 0.9, lightness: Self.trailLightness),
			color(saturation: 0.9, lightness: Self.glowLightness),
			cursorColor
		]) else { return }

		NSGraphicsContext.saveGraphicsState()
		if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
		applyGlow(color(saturation: 0.9, lightness: Self.glowLightness), radius: 3)
		NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
		NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).setClip()
		gradient.draw(in: NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius), angle: 0)
		NSGraphicsContext.current?.cgContext.endTransparencyLayer()
		NSGraphicsContext.restoreGraphicsState()
	}

	/// Draws a white glowing circle centered in the system knob rectangle.
	override func drawKnob(_ knobRect: NSRect) {
		let circle = knobCircle(in: knobRect)
		let path = NSBezierPath(ovalIn: circle)
		NSGraphicsContext.saveGraphicsState()
		if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
		applyGlow(cursorColor, radius: 4)
		NSColor.white.setFill()
		path.fill()
		NSGraphicsContext.restoreGraphicsState()
		// Outlines the knob so it stays visible on a light window background.
		NSColor.separatorColor.setStroke()
		path.lineWidth = 0.5
		path.stroke()
	}

	/// Limits the keyboard focus ring to the knob circle.
	override func drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {
		NSBezierPath(ovalIn: knobCircle(in: knobRect(flipped: controlView.isFlipped))).fill()
	}

	/// Bounds of the focus ring drawn by `drawFocusRingMask(withFrame:in:)`.
	override func focusRingMaskBounds(forFrame cellFrame: NSRect, in controlView: NSView) -> NSRect {
		knobCircle(in: knobRect(flipped: controlView.isFlipped))
	}

	/// Enlarges the knob when a drag starts.
	override func startTracking(at startPoint: NSPoint, in controlView: NSView) -> Bool {
		isDragging = true
		controlView.needsDisplay = true
		return super.startTracking(at: startPoint, in: controlView)
	}

	/// Restores the knob size when the drag ends.
	override func stopTracking(last lastPoint: NSPoint, current stopPoint: NSPoint, in controlView: NSView, mouseIsUp flag: Bool) {
		super.stopTracking(last: lastPoint, current: stopPoint, in: controlView, mouseIsUp: flag)
		isDragging = false
		controlView.needsDisplay = true
	}

	/// The knob's circle, centered in `knobRect` and scaled while dragged.
	private func knobCircle(in knobRect: NSRect) -> NSRect {
		let size = Self.knobSize * (isDragging ? Self.draggedKnobScale : 1)
		return NSRect(x: knobRect.midX - size / 2, y: knobRect.midY - size / 2, width: size, height: size)
	}

	/// The tint the composite shader adds to the leading cursor glyph.
	private var cursorColor: NSColor {
		let shifted = hue - 0.058
		return color(hue: shifted - shifted.rounded(.down), saturation: 1, lightness: 0.73)
	}

	/// sRGB color for `hue` (the palette's by default), `saturation` and `lightness`, each from 0 to 1.
	private func color(hue: Double? = nil, saturation: Double, lightness: Double) -> NSColor {
		let rgb = TrinityRenderer.hsl(hue ?? self.hue, saturation, lightness)
		return NSColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
	}

	/// Sets a neon halo of `color` and `radius` points for the following drawing, unless Increase Contrast is on.
	private func applyGlow(_ color: NSColor, radius: CGFloat) {
		guard !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { return }

		let shadow = NSShadow()
		shadow.shadowColor = color.withAlphaComponent(0.75)
		shadow.shadowBlurRadius = radius
		shadow.shadowOffset = .zero
		shadow.set()
	}
}
