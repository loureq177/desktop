import ".."
import QtQuick
import QtQuick.Effects

// Lifts a floating card off the windows, as dark as it is: follows the card's place, scale and fade.
RectangularShadow {
	required property Item card

	x: card.x
	y: card.y
	width: card.width
	height: card.height
	transformOrigin: card.transformOrigin
	scale: card.scale
	opacity: card.opacity
	visible: card.visible
	radius: Theme.roundingShown
	offset.y: 8
	blur: 32
	color: Theme.alpha(Theme.shadow, 0.45)
}
