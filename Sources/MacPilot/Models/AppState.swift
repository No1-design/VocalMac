import SwiftUI

enum AppScreen {
    case welcome
    case auth
    case onboarding
    case dashboard
}

final class AppState: ObservableObject {
    @Published var currentScreen: AppScreen
    @Published var preferredUserName: String {
        didSet {
            UserDefaults.standard.set(preferredUserName, forKey: "MacPilot.PreferredUserName")
        }
    }
    @Published var isGuestMode: Bool {
        didSet {
            UserDefaults.standard.set(isGuestMode, forKey: "MacPilot.IsGuestMode")
        }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedOnboarding, forKey: "MacPilot.HasCompletedOnboarding")
        }
    }

    init() {
        let savedName = UserDefaults.standard.string(forKey: "MacPilot.PreferredUserName") ?? ""
        let savedGuest = UserDefaults.standard.bool(forKey: "MacPilot.IsGuestMode")
        let completed = UserDefaults.standard.bool(forKey: "MacPilot.HasCompletedOnboarding")
        self.preferredUserName = savedName
        self.isGuestMode = savedGuest
        self.hasCompletedOnboarding = completed
        self.currentScreen = completed ? .dashboard : .welcome
    }
}
