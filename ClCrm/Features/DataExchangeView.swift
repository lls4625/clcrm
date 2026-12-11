import SwiftUI
import UniformTypeIdentifiers

struct CRMDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, UTType(filenameExtension: "xlsx") ?? .data] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { guard let data = configuration.file.regularFileContents else { throw CRMError("文件不能读取") }; bytes = data }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct SheetPreviewRoute: Identifiable { let id = UUID(); let title: String; let rows: [[String]] }
struct DataExchangeView: View {
    @EnvironmentObject var store: CRMStore
    var backupOnly = false
    @State private var language = "zh-Hans"
    @State private var busy = false
    @State private var importer = false
    @State private var exporter = false
    @State private var operation = "backup"
    @State private var document: CRMDocument?
    @State private var contentType: UTType = .json
    @State private var fileName = "ClCrm"
    @State private var restore: RestorePreview?
    @State private var exchange: ExchangePreview?
    @State private var inputBytes: Data?
    @State private var reuseReferences = false
    @State private var duplicates = false
    @State private var confirm = false
    @State private var message = ""
    @State private var sheet: SheetPreviewRoute?
    var body: some View {
        List {
            Section("完整备份") {
                Text("包含21张资料表与设置。文件未加密；恢复会覆盖当前资料。可通过系统“文件”存放到 iCloud Drive。").font(.footnote).foregroundColor(.secondary)
                Button("导出完整JSON备份") { Task { await export("backup") } }.disabled(busy)
                Button("选择JSON备份并预览") { operation = "restore"; importer = true }.disabled(busy)
            }
            if !backupOnly {
                Section("Excel 数据交换") {
                    ChoiceField(label: "表头语言", value: $language, options: CRMValue.languages)
                    Button("导出完整查看表格") { Task { await export("all") } }.disabled(busy)
                    Button("导出9表实体资料包") { Task { await export("entity") } }.disabled(busy)
                    Button("导出空白模板") { Task { await export("template") } }.disabled(busy)
                    Button("选择Excel并预览") { operation = "exchange"; importer = true }.disabled(busy)
                    Toggle("允许复用仅时间/版本不同的相同引用资料", isOn: $reuseReferences).disabled(busy)
                    Text("实体导入不覆盖已有资料；购买只支持完整快照。含任务、联系或续期历史的文件应使用JSON完整恢复。").font(.footnote).foregroundColor(.secondary)
                }
            }
            if busy { ProgressView("处理文件") }
            if !message.isEmpty { Text(message).foregroundColor(.secondary) }
            if let restore {
                Section("完整恢复预览") {
                    LabeledValue(title: "备份时间", value: CRMTime.display(restore.snapshot.created)); Text("来源 schema \(restore.snapshot.sourceVersion)，共 \(restore.snapshot.count) 行（含本次恢复记录）")
                    ForEach(CRMDatabase.tables, id: \.self) { table in HStack { Text(DisplayText.tables[table] ?? table); Spacer(); Text(String(restore.snapshot.tables[table]?.count ?? 0)) } }
                    Button("覆盖恢复本机全部资料", role: .destructive) { confirm = true }.disabled(busy)
                }
            }
            if let exchange {
                Section("实体导入预览") {
                    Text("新增 \(exchange.counts.values.reduce(0, +)) 条；完全相同跳过 \(exchange.skipped) 条；引用复用 \(exchange.reused) 条")
                    ForEach(exchange.counts.keys.sorted(), id: \.self) { table in Text("\(DisplayText.tables[table] ?? table)：\(exchange.counts[table] ?? 0)") }
                    ForEach(Array(exchange.issues.enumerated()), id: \.offset) { _, issue in Text(issue).foregroundColor(.red) }
                    if exchange.duplicates { Toggle("已核对同名客户，确认独立建档", isOn: $duplicates) }
                    Button("确认整批导入") { confirm = true }.disabled(busy || !exchange.issues.isEmpty || (exchange.duplicates && !duplicates) || exchange.counts.values.reduce(0, +) == 0)
                }
                Section("查看工作表") { ForEach(Array(exchange.sheets.enumerated()), id: \.offset) { _, item in Button(item.0 + "（\(max(0, item.1.count - 1))行）") { sheet = SheetPreviewRoute(title: item.0, rows: item.1) } } }
            }
        }.navigationTitle(backupOnly ? "完整备份与恢复" : "表格与数据")
        .fileImporter(isPresented: $importer, allowedContentTypes: operation == "restore" ? [.json] : [UTType(filenameExtension: "xlsx") ?? .data], allowsMultipleSelection: false) { result in
            switch result { case .success(let urls): if let url = urls.first { Task { await read(url) } }; case .failure(let error): store.error = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporter, document: document, contentType: contentType, defaultFilename: fileName) { result in
            switch result { case .success: message = "文件已交给系统保存；云端上传状态由文件提供方管理。"; case .failure(let error): store.error = error.localizedDescription }
        }
        .confirmationDialog(restore != nil ? "这会覆盖当前全部资料，确认已保存需要保留的备份？" : "确认按预览结果整批新增？", isPresented: $confirm, titleVisibility: .visible) {
            Button(restore != nil ? "确认覆盖恢复" : "确认导入", role: restore != nil ? .destructive : nil) { Task { await apply() } }; Button("取消", role: .cancel) { }
        }
        .sheet(item: $sheet) { item in NavigationView { WorkbookSheetView(title: item.title, rows: item.rows) }.navigationViewStyle(.stack) }
        .onChange(of: reuseReferences) { _ in if let inputBytes, exchange != nil { Task { await prepareExchange(inputBytes) } } }
    }
    @MainActor private func export(_ mode: String) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            let bytes = mode == "backup" ? try await store.database.backupBytes() : try await store.database.exchangeBytes(language: language, template: mode == "template", entityOnly: mode == "entity")
            document = CRMDocument(bytes: bytes); contentType = mode == "backup" ? .json : UTType(filenameExtension: "xlsx") ?? .data
            fileName = "ClCrm_\(mode)_\(CRMTime.day())"; exporter = true
        } catch { store.error = error.localizedDescription }
    }
    @MainActor private func read(_ url: URL) async {
        guard !busy else { return }; busy = true; restore = nil; exchange = nil; message = ""; duplicates = false
        defer { busy = false }
        do {
            let limit = operation == "restore" ? BackupCodec.maxBytes : 10 * 1024 * 1024
            let bytes = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }; var bytes = Data()
                while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
                    guard bytes.count + chunk.count <= limit else { throw CRMError("文件超过大小限制") }; bytes.append(chunk)
                }; return bytes
            }.value
            if operation == "restore" { restore = try await store.database.restorePreview(bytes) }
            else { inputBytes = bytes; exchange = try await store.database.exchangePreview(bytes, reuseReferences: reuseReferences) }
        } catch { store.error = error.localizedDescription }
    }
    @MainActor private func prepareExchange(_ bytes: Data) async {
        busy = true; defer { busy = false }; do { exchange = try await store.database.exchangePreview(bytes, reuseReferences: reuseReferences) } catch { store.error = error.localizedDescription }
    }
    @MainActor private func apply() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        let success = await store.perform {
            if let restore { try await store.database.restore(restore) }
            else if let exchange { try await store.database.importExchange(exchange, acknowledgeDuplicates: duplicates) }
        }
        if success { restore = nil; exchange = nil; inputBytes = nil; message = "资料已保存。" }
    }
}

struct WorkbookSheetView: View {
    let title: String
    let rows: [[String]]
    @State private var visible = 50
    var body: some View {
        List {
            let header = rows.first ?? []
            ForEach(Array(rows.dropFirst().prefix(visible).enumerated()), id: \.offset) { index, row in
                DisclosureGroup("第 \(index + 2) 行") { ForEach(Array(row.enumerated()), id: \.offset) { column, value in LabeledValue(title: column < header.count ? header[column] : "列\(column + 1)", value: value) } }
            }
            if visible < rows.count - 1 { Button("加载更多") { visible += 50 } }
        }.navigationTitle(title)
    }
}
