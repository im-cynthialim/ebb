import SwiftUI

@main
struct dumbphoneApp: App {
  @AppStorage("openedFromWidget") private var openedFromWidget = false
  @Environment(\.scenePhase) private var scenePhase
  @State private var targetURLScheme: String?
  @State private var selectedApps: [AppInfo]
  
  init() {
    // Load selected apps from shared storage
    let savedApps = SharedStorage.loadSelectedApps()
    
    // If there are no saved apps, use the default apps
    if savedApps.isEmpty {
      let defaultApps = [
        AppInfo(name: "spotify", urlScheme: "spotify://"),
        AppInfo(name: "books", urlScheme: "ibooks://"),
        AppInfo(name: "mail", urlScheme: "message://"),
        AppInfo(name: "whatsapp", urlScheme: "whatsapp://"),
        AppInfo(name: "photos", urlScheme: "photos-redirect://"),
        AppInfo(name: "discord", urlScheme: "discord://"),
        
      ]
      selectedApps = defaultApps
      // Save the default apps to shared storage
      SharedStorage.saveSelectedApps(defaultApps)
    } else {
      // If apps exist in storage, use them
      selectedApps = savedApps
    }
    
  }
  
  var body: some Scene {
    
    WindowGroup {
      DecideView(targetURLScheme: $targetURLScheme)
        .onOpenURL{url in
          // when text is clicked, find the right URL scheme to open
          if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
             components.host == "openApp",
             let queryItems = components.queryItems,
             let urlScheme = queryItems.first(where: { $0.name == "urlScheme" })?.value {
            // update vars
            targetURLScheme = urlScheme
            openedFromWidget = true
            // open app using url scheme
            openApp(with: urlScheme)
          }
        }
        // Sync with the relay whenever the app comes forward (ticks from the
        // widget go up, a new plan from Instinct comes down).
        .onChange(of: scenePhase, initial: true) { _, phase in
          if phase == .active { Task { await EbbSync.shared.syncNow() } }
          // Leaving the app: book a background sync for later.
          if phase == .background { EbbSync.scheduleRefresh() }
        }
    }
    // iOS wakes the app now and then (see EbbSync.scheduleRefresh) to sync.
    .backgroundTask(.appRefresh(EbbSync.refreshTaskID)) {
      await EbbSync.shared.backgroundRefresh()
    }
    
    
  }
  
  private func openApp(with urlScheme: String) {
    if let url = URL(string: urlScheme) {
      UIApplication.shared.open(url)
      
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
      targetURLScheme = nil
      openedFromWidget = false
    }
    
  }
}


struct DecideView: View {
  @AppStorage("openedFromWidget") private var openedFromWidget = false
  @Binding var targetURLScheme: String?
  
  var body: some View {
    VStack {
      if openedFromWidget && targetURLScheme != nil {
        BlankView(targetURLScheme: $targetURLScheme)
      } else {
        HomeView()
          .ebbTheme()
      }
    }
  }
}

struct BlankView: View {
  @AppStorage("openedFromWidget") private var openedFromWidget = false
  @Binding var targetURLScheme: String?
  var body: some View {
    Color.clear
      .onAppear {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
          openedFromWidget = false
          targetURLScheme = nil
        }
      }
    
  }
  
}

