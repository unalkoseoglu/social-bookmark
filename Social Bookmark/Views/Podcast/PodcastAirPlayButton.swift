import AVKit
import SwiftUI

/// SwiftUI wrapper for `AVRoutePickerView` to let users select AirPlay or audio output routes.
struct PodcastAirPlayButton: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = .systemIndigo

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.isAccessibilityElement = true
        picker.accessibilityLabel = LanguageManager.shared.localized("podcast.player.airplay")
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
        uiView.accessibilityLabel = LanguageManager.shared.localized("podcast.player.airplay")
    }
}
