import SwiftUI
import WidgetKit

/// The OwrxRemoteWidgets extension: currently only the Live Activity.
@main
struct OwrxRemoteWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RadioLiveActivity()
    }
}
