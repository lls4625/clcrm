import SwiftUI

@main struct ClCrmApp: App {
    @StateObject private var store = CRMStore()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            AppRoot().environmentObject(store)
                .preferredColorScheme(store.theme)
                .environment(\.locale, Locale(identifier: store.language))
                .modifier(FontPreference(system: store.preferences["font_system"] != "false", size: store.textSize))
                .task { await store.start() }
                .onChange(of: phase) { value in if value == .active { Task { await store.refresh() } } }
        }
    }
}

struct FontPreference: ViewModifier {
    let system: Bool
    let size: DynamicTypeSize
    @ViewBuilder func body(content: Content) -> some View {
        if system { content } else { content.dynamicTypeSize(size) }
    }
}

struct NotificationRoute: Identifiable { let id: String }
struct AppRoot: View {
    @EnvironmentObject var store: CRMStore
    @State private var route: NotificationRoute?
    var body: some View {
        Group {
            if store.ready {
                TabView {
                    NavigationView { WorkbenchView() }.tabItem { Label(store.t("nav.workbench"), systemImage: "square.grid.2x2") }
                    NavigationView { RecordListView(query: RecordQuery(table: "customers")) }.tabItem { Label(store.t("nav.customers"), systemImage: "person.2") }
                    NavigationView { RecordListView(query: RecordQuery(table: "opportunities")) }.tabItem { Label(store.t("nav.opportunities"), systemImage: "chart.bar.xaxis") }
                    NavigationView { StatisticsView() }.tabItem { Label(store.t("nav.statistics"), systemImage: "chart.pie") }
                    NavigationView { SettingsView() }.tabItem { Label(store.t("nav.settings"), systemImage: "gearshape") }
                }.navigationViewStyle(.stack).tint(.blue)
            } else {
                VStack(spacing: 16) { Image(systemName: "person.2.crop.square.stack").font(.largeTitle).foregroundColor(.blue); Text("ClCrm").font(.title); if store.opening { ProgressView("正在打开资料库") } else { Button("重新打开") { Task { await store.start() } } } }
            }
        }
        .alert("ClCrm", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("确定", role: .cancel) { store.error = nil } } message: { Text(store.error ?? "") }
        .onChange(of: store.notificationTask) { id in if let id { route = NotificationRoute(id: id); store.notificationTask = nil } }
        .sheet(item: $route) { item in NavigationView { RecordDetailView(table: "tasks", id: item.id) }.navigationViewStyle(.stack) }
    }
}
