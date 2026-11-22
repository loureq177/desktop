import ".."
import QtQuick
import QtQuick.Effects

// A soft dark glow for text and icons (layer.effect), readable on any wallpaper. None in the
// light mode: a light glow round dark text only blurs it.
MultiEffect {
	shadowEnabled: true
	shadowColor: Theme.bgMain
	shadowOpacity: Theme.light ? 0 : 1.0
	shadowBlur: 0.6
	blurMax: 8
	shadowHorizontalOffset: 0
	shadowVerticalOffset: 0
}
