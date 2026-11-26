import ".."
import QtQuick
import QtQuick.Effects

// Lifts a floating card off the windows, as dark as it is: follows the card's place, scale and fade.
RectangularShadow {
	required property Item card

	x: card.x
	y: card.y
	width: card.width
	// Pulled up from a card near the bottom, so it fades out by there, not cut off.
	readonly property real spill: Math.max(0, card.y + card.height + offset.y + blur - parent.height)
	height: card.height - spill
	transformOrigin: card.transformOrigin
	scale: card.scale
	opacity: card.opacity
	visible: card.visible
	radius: Theme.roundingShown
	offset.y: 8
	blur: 32
	color: Theme.alpha(Theme.shadow, 0.45)
}
