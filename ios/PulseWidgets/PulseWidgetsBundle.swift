import SwiftUI
import WidgetKit

@main
struct PulseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        #if !NO_APP_GROUP
        PulseWidget()
        GTGWidget()
        FoodWidget()
        #endif
        PulseLiveActivity()
    }
}
