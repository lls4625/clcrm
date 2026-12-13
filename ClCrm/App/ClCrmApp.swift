import SwiftUI
import UIKit

@main struct ClCrmApp: App {
    @StateObject private var store = CRMStore()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            AppRoot().environmentObject(store)
                .preferredColorScheme(store.theme)
                .environment(\.locale, Locale(identifier: store.language))
                .modifier(FamilyTextEnvironment(step: store.interfaceFontStep))
                .task { await store.start() }
                .onChange(of: phase) { value in if value == .active { Task { await store.refresh() } } }
        }
    }
}

struct NotificationRoute: Identifiable { let id: String }
struct AppRoot: View {
    @EnvironmentObject var store: CRMStore
    @State private var route: NotificationRoute?
    @State private var selection = 0
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            if store.ready {
                TabView(selection: $selection) {
                    NavigationView { WorkbenchView() }.tabItem { BottomTabLabel(title: Text(verbatim: store.t("nav.workbench")), symbol: "square.grid.2x2") }.tag(0)
                    NavigationView {
                        RecordListView(query: RecordQuery(table: "customers"), title: store.t("nav.customers"))
                            .navigationBarTitleDisplayMode(.inline)
                    }.tabItem { BottomTabLabel(title: Text(verbatim: store.t("nav.customers")), symbol: "person.2") }.tag(1)
                    NavigationView {
                        RecordListView(query: RecordQuery(table: "opportunities"), title: store.t("nav.opportunities"))
                            .navigationBarTitleDisplayMode(.inline)
                    }.tabItem { BottomTabLabel(title: Text(verbatim: store.t("nav.opportunities")), symbol: "chart.bar.xaxis") }.tag(2)
                    NavigationView {
                        StatisticsView(isTabRoot: true)
                            .navigationBarTitleDisplayMode(.inline)
                    }.tabItem { BottomTabLabel(title: Text(verbatim: store.t("nav.statistics")), symbol: "chart.pie") }.tag(3)
                    NavigationView { SettingsView() }.tabItem { BottomTabLabel(title: Text(verbatim: store.t("nav.settings")), symbol: "gearshape") }.tag(4)
                }
                .navigationViewStyle(.stack)
                .tint(Color(uiColor: .systemBlue))
                .background {
                    RootTabBarIconRepair(selectedTab: selection, symbols: ["square.grid.2x2", "person.2", "chart.bar.xaxis", "chart.pie", "gearshape"], scenePhase: scenePhase)
                        .frame(width: 0, height: 0)
                }
            } else {
                VStack(spacing: 16) { Image(systemName: "person.2.crop.square.stack").font(.largeTitle).foregroundColor(.blue); Text("ClCrm").font(.title); if store.opening { ProgressView("正在打开资料库") } else { Button("重新打开") { Task { await store.start() } } } }
            }
        }
        .alert("ClCrm", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("确定", role: .cancel) { store.error = nil } } message: { Text(store.error ?? "") }
        .onChange(of: store.notificationTask) { id in if let id { route = NotificationRoute(id: id); store.notificationTask = nil } }
        .sheet(item: $route) { item in NavigationView { RecordDetailView(table: "tasks", id: item.id) }.navigationViewStyle(.stack) }
    }
}



private struct FamilyTextEnvironment: ViewModifier {
    let step: Int
    @Environment(\.dynamicTypeSize) private var systemSize

    func body(content: Content) -> some View {
        content
            .environment(\.familySystemTextSize, systemSize)
            .transformEnvironment(\.dynamicTypeSize) { size in
                if let manual = FamilyTextSize.size(step) { size = manual }
            }
    }
}

private struct FamilySystemTextSizeKey: EnvironmentKey {
    static let defaultValue: DynamicTypeSize = .large
}
extension EnvironmentValues {
    var familySystemTextSize: DynamicTypeSize {
        get { self[FamilySystemTextSizeKey.self] }
        set { self[FamilySystemTextSizeKey.self] = newValue }
    }
}

private struct BottomTabLabel: View {
    let title: Text
    let symbol: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast

    var body: some View {
        Label {
            title
        } icon: {
            if let image = UIImage(systemName: symbol) {
                Image(uiImage: image.withTintColor(iconColor, renderingMode: .alwaysOriginal))
                    .renderingMode(.original)
            }
        }
    }

    private var iconColor: UIColor {
        rootTabNormalIconColor(colorScheme: colorScheme, colorContrast: colorContrast)
    }
}

private func rootTabNormalIconColor(colorScheme: ColorScheme, colorContrast: ColorSchemeContrast) -> UIColor {
    if colorScheme == .dark {
        return UIColor(red: 0.78, green: 0.80, blue: 0.84, alpha: 1)
    }
    return colorContrast == .increased
        ? UIColor(red: 0.27, green: 0.29, blue: 0.32, alpha: 1)
        : UIColor(red: 0.36, green: 0.38, blue: 0.41, alpha: 1)
}

private struct RootTabBarIconRepair: UIViewRepresentable {
    let selectedTab: Int
    let symbols: [String]
    let scenePhase: ScenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorContrast

    func makeUIView(context: Context) -> RootTabBarIconRepairView {
        let view = RootTabBarIconRepairView()
        view.symbols = symbols
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: RootTabBarIconRepairView, context: Context) {
        uiView.update(
            normalIconColor: rootTabNormalIconColor(colorScheme: colorScheme, colorContrast: colorContrast),
            selectedIconColor: .systemBlue,
            selectedTab: selectedTab,
            scenePhase: scenePhase
        )
    }
}

private final class RootTabBarIconRepairView: UIView {
    var symbols: [String] = []
    private var normalIconColor = UIColor(red: 0.36, green: 0.38, blue: 0.41, alpha: 1)
    private var selectedIconColor = UIColor.systemBlue
    private var refreshRevision = 0

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    func update(
        normalIconColor: UIColor,
        selectedIconColor: UIColor,
        selectedTab: Int,
        scenePhase: ScenePhase
    ) {
        self.normalIconColor = normalIconColor
        self.selectedIconColor = selectedIconColor
        _ = selectedTab
        _ = scenePhase
        refresh()
    }

    private func refresh() {
        refreshRevision += 1
        let revision = refreshRevision
        for delay in [0.0, 0.05, 0.2, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.refreshRevision == revision else { return }
                self.applyIconImages()
            }
        }
    }

    private func applyIconImages() {
        guard let window,
              let tabBar = findTabBar(in: window),
              let items = tabBar.items,
              items.count == symbols.count else { return }

        for (item, symbol) in zip(items, symbols) {
            guard let image = UIImage(systemName: symbol) else { continue }
            item.image = image.withTintColor(normalIconColor, renderingMode: .alwaysOriginal)
            item.selectedImage = image.withTintColor(selectedIconColor, renderingMode: .alwaysOriginal)
        }
    }

    private func findTabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar {
            return tabBar
        }
        for subview in view.subviews {
            if let tabBar = findTabBar(in: subview) {
                return tabBar
            }
        }
        return nil
    }
}

