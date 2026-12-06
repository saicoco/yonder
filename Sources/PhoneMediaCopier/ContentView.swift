import AppKit
import SwiftUI
import PhoneMediaCore

struct ContentView: View {
    @State private var store = MediaLibraryStore()
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            SourceDestinationBar(store: store)
            Divider()
            MediaFilterBar(store: store)
            Divider()
            MediaTableView(store: store, searchText: $searchText)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TransferBar(store: store)
        }
        .searchable(
            text: $searchText,
            prompt: "搜索文件名"
        )
        .task(id: searchText) {
            await applySearch(searchText)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.chooseDestinationFolder()
                } label: {
                    Label("更改目标文件夹", systemImage: "folder.badge.plus")
                }
                .help("更改 iPhone 媒体的保存位置")
                .disabled(store.isTransferring)

                Button {
                    store.revealDestinationFolder()
                } label: {
                    Label("显示目标文件夹", systemImage: "folder")
                }
                .help("在 Finder 中显示目标文件夹")
                .disabled(store.destinationFolder == nil)

                TransferOptionsMenu(store: store)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(
            "操作失败",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("好") {
                store.errorMessage = nil
            }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    @MainActor
    private func applySearch(_ value: String) async {
        if !value.isEmpty {
            try? await Task.sleep(for: .milliseconds(180))
        }
        guard !Task.isCancelled else { return }
        store.searchText = value
    }
}

private struct SourceDestinationBar: View {
    let store: MediaLibraryStore

    var body: some View {
        HStack(spacing: 16) {
            deviceSection
                .frame(maxWidth: 260, alignment: .leading)

            Divider()
                .frame(height: 28)

            destinationSection
                .frame(maxWidth: 390, alignment: .leading)

            Spacer(minLength: 8)
            ConnectionStatusView(store: store)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("设备")
                .font(.caption)
                .foregroundStyle(.secondary)

            if store.devices.isEmpty {
                Label("等待连接", systemImage: "iphone")
                    .font(.callout)
            } else {
                Picker(
                    "设备",
                    selection: Binding(
                        get: { store.selectedDeviceID ?? "" },
                        set: { store.selectDevice($0) }
                    )
                ) {
                    ForEach(store.devices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel("选择 iPhone")
            }
        }
    }

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("目标文件夹")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text(destinationDisplayName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(store.destinationFolder?.path ?? "尚未选择目标文件夹")
                    .accessibilityLabel("目标文件夹")
                    .accessibilityValue(
                        store.destinationFolder?.path ?? "尚未选择"
                    )
            }
        }
    }

    private var destinationDisplayName: String {
        guard let folder = store.destinationFolder else {
            return "尚未选择"
        }
        return folder.lastPathComponent.isEmpty
            ? folder.path
            : folder.lastPathComponent
    }
}

private struct ConnectionStatusView: View {
    let store: MediaLibraryStore

    var body: some View {
        Group {
            if store.isCataloging {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在读取 \(store.catalogProgress)%")
                }
                .foregroundStyle(.secondary)
            } else if store.devices.isEmpty {
                Label("连接并解锁 iPhone", systemImage: "cable.connector")
                    .foregroundStyle(.secondary)
            } else if store.resumableItemCount > 0 {
                Label(
                    "\(store.resumableItemCount) 项可继续",
                    systemImage: "pause.circle"
                )
                .foregroundStyle(.orange)
            } else {
                Label("已就绪", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct MediaFilterBar: View {
    @Bindable var store: MediaLibraryStore

    var body: some View {
        HStack(spacing: 12) {
            Picker("媒体类型", selection: $store.mediaFilter) {
                ForEach(MediaFilter.allCases) { filter in
                    Text(filter.displayName).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .accessibilityLabel("筛选媒体类型")

            HStack(spacing: 4) {
                Text("\(store.visibleItems.count) 项")
                if store.visibleBytes > 0 {
                    Text("·")
                    Text(formattedFileSize(store.visibleBytes))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()

            Spacer()

            if store.resumableItemCount > 0 {
                Button {
                    store.selectResumableItems()
                } label: {
                    Label("选择可继续", systemImage: "pause.circle")
                }
                .buttonStyle(.borderless)
                .disabled(store.isTransferring)
            }

            Menu {
                Button("全选当前结果") {
                    store.selectAllVisible()
                }
                Button("选择可继续项") {
                    store.selectResumableItems()
                }
                .disabled(store.resumableItemCount == 0)
                Divider()
                Button("取消选择") {
                    store.clearSelection()
                }
                .disabled(store.selectedIDs.isEmpty)
            } label: {
                Label("选择操作", systemImage: "checkmark.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(store.visibleItems.isEmpty || store.isTransferring)
            .help("全选、选择可继续项或取消选择")

            Menu {
                Picker("排序方式", selection: $store.sortKey) {
                    ForEach(MediaSortKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }
                Divider()
                Button(store.sortAscending ? "改为降序" : "改为升序") {
                    store.toggleSortDirection()
                }
            } label: {
                Label(
                    "\(store.sortKey.displayName)，\(store.sortAscending ? "升序" : "降序")",
                    systemImage: "arrow.up.arrow.down"
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("排序")
            .accessibilityValue(
                "\(store.sortKey.displayName)，\(store.sortAscending ? "升序" : "降序")"
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct MediaTableView: View {
    @Bindable var store: MediaLibraryStore
    @Binding var searchText: String

    var body: some View {
        Group {
            if store.devices.isEmpty {
                ContentUnavailableView {
                    Label("连接 iPhone", systemImage: "iphone")
                } description: {
                    Text("使用数据线连接并解锁 iPhone，然后在手机上点“信任”。")
                }
            } else if store.isCataloging {
                ContentUnavailableView {
                    Label("正在读取媒体", systemImage: "photo.stack")
                } description: {
                    Text(store.connectionMessage)
                } actions: {
                    ProgressView(
                        value: Double(store.catalogProgress),
                        total: 100
                    )
                    .frame(width: 200)
                }
            } else if store.visibleItems.isEmpty {
                ContentUnavailableView {
                    Label(
                        store.items.isEmpty ? "没有媒体" : "没有匹配项",
                        systemImage: store.items.isEmpty
                            ? "photo.on.rectangle.angled"
                            : "line.3.horizontal.decrease.circle"
                    )
                } description: {
                    Text(
                        store.items.isEmpty
                            ? "这台 iPhone 上没有可读取的照片或视频。"
                            : "调整媒体类型筛选或搜索条件后再试。"
                    )
                } actions: {
                    if !store.items.isEmpty {
                        Button("清除筛选与搜索") {
                            store.mediaFilter = .all
                            store.searchText = ""
                            searchText = ""
                        }
                    }
                }
            } else {
                mediaTable
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mediaTable: some View {
        Table(store.visibleItems, selection: $store.selectedIDs) {
            TableColumn("预览") { item in
                MediaThumbnail(item: item, store: store)
                    .frame(width: 54, height: 38)
            }
            .width(min: 54, ideal: 58, max: 64)

            TableColumn("名称") { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .lineLimit(1)
                    if let dimensions = item.dimensionsText {
                        Text(dimensions)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .width(min: 180, ideal: 300)

            TableColumn("类型") { item in
                Label(item.kind.displayName, systemImage: item.kind.systemImage)
            }
            .width(min: 72, ideal: 80, max: 100)

            TableColumn("拍摄日期") { item in
                Text(
                    item.creationDate?.formatted(
                        date: .abbreviated,
                        time: .shortened
                    ) ?? "—"
                )
                .foregroundStyle(.secondary)
            }
            .width(min: 130, ideal: 160, max: 210)

            TableColumn("时长") { item in
                Text(item.durationText ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 58, ideal: 64, max: 80)

            TableColumn("大小") { item in
                Text(formattedFileSize(item.fileSize))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 78, ideal: 90, max: 110)

            TableColumn("状态") { item in
                TransferStatusView(item: item)
            }
            .width(min: 88, ideal: 110, max: 180)
        }
        .tableStyle(.inset)
        .accessibilityIdentifier("media-table")
        .onChange(of: store.isTransferring) { _, isTransferring in
            guard !isTransferring else { return }
            for item in store.visibleItems.prefix(20) {
                store.requestThumbnail(for: item)
            }
        }
    }
}

private struct MediaThumbnail: View {
    let item: PhoneMediaItem
    let store: MediaLibraryStore

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(0.06))

            if let thumbnail = store.thumbnail(for: item) {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .clipShape(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
            } else {
                Image(systemName: item.kind.systemImage)
                    .foregroundStyle(.secondary)
            }

            if item.kind == .video {
                Image(systemName: "play.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.55), in: Circle())
            }
        }
        .onAppear {
            store.requestThumbnail(for: item)
        }
        .accessibilityHidden(true)
    }
}

private struct TransferStatusView: View {
    let item: PhoneMediaItem

    var body: some View {
        Group {
            switch item.transferState {
            case .ready:
                Text("未拷贝")
                    .foregroundStyle(.tertiary)
            case .queued:
                Label("等待中", systemImage: "clock")
                    .foregroundStyle(.secondary)
            case .downloading:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(Int(item.progress * 100))%")
                        .monospacedDigit()
                }
            case .completed:
                Label("已完成", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .skipped:
                Label("已存在", systemImage: "checkmark.circle")
                    .foregroundStyle(.blue)
            case let .paused(message):
                Label("可继续", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
                    .help(message)
            case let .failed(message):
                Label("失败", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .help(message)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("传输状态")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        switch item.transferState {
        case .ready:
            "未拷贝"
        case .queued:
            "等待传输"
        case .downloading:
            "正在传输，\(Int(item.progress * 100))%"
        case .completed:
            "已完成"
        case .skipped:
            "目标文件夹中已存在"
        case let .paused(message):
            "已暂停，可以继续。\(message)"
        case let .failed(message):
            "传输失败。\(message)"
        }
    }
}

private struct TransferBar: View {
    @Bindable var store: MediaLibraryStore

    var body: some View {
        HStack(spacing: 12) {
            transferStatus
                .frame(maxWidth: .infinity, alignment: .leading)

            if !store.selectedItems.isEmpty {
                Text(
                    "已选择 \(store.selectedItems.count) 项 · \(formattedFileSize(store.selectedBytes))"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityLabel(
                    "已选择 \(store.selectedItems.count) 项，共 \(formattedFileSize(store.selectedBytes))"
                )
            }

            if store.isTransferring {
                Button("停止") {
                    store.cancelTransfer()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
            } else {
                if !store.selectedIDs.isEmpty {
                    Button("取消选择") {
                        store.clearSelection()
                    }
                    .buttonStyle(.borderless)
                }

                Button {
                    store.startTransfer()
                } label: {
                    Label(
                        copyButtonTitle,
                        systemImage: "square.and.arrow.down.fill"
                    )
                    .frame(minWidth: 96)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!store.canTransfer)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    @ViewBuilder
    private var transferStatus: some View {
        if store.isTransferring {
            VStack(alignment: .leading, spacing: 5) {
                Text(store.transferMessage ?? "正在拷贝…")
                    .font(.callout)
                    .lineLimit(1)

                ProgressView(value: store.transferFraction)
                    .frame(maxWidth: 420)
                    .accessibilityLabel("传输进度")
                    .accessibilityValue(
                        "\(Int(store.transferFraction * 100))%"
                    )

                Text(transferDetail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.transferMessage ?? "选择要拷贝的照片或视频")
                    .font(.callout)
                    .lineLimit(1)
                Text("同名同大小文件会自动跳过，中断后可以继续。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var copyButtonTitle: String {
        let count = store.selectedItems.count
        return count == 0 ? "拷贝" : "拷贝 \(count) 项"
    }

    private var transferDetail: String {
        let speed = formattedFileSize(
            Int64(store.transferBytesPerSecond)
        ) + "/s"
        let progress =
            "\(formattedFileSize(store.transferCurrentBytes)) / \(formattedFileSize(store.transferTotalBytes))"

        guard let remaining = store.remainingTransferSeconds else {
            return "\(speed) · \(progress)"
        }
        return "\(speed) · 预计剩余 \(formattedDuration(remaining)) · \(progress)"
    }
}

private struct TransferOptionsMenu: View {
    @Bindable var store: MediaLibraryStore

    var body: some View {
        Menu {
            Toggle(
                "同时下载附属文件",
                isOn: $store.includeSidecarFiles
            )
            Divider()
            Text("附属文件模式使用系统下载接口，不支持断点续传。")
        } label: {
            Label("传输选项", systemImage: "ellipsis.circle")
        }
        .help("传输选项")
    }
}

private func formattedFileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(
        fromByteCount: max(bytes, 0),
        countStyle: .file
    )
}

private func formattedDuration(_ seconds: TimeInterval) -> String {
    let totalSeconds = max(Int(seconds.rounded()), 0)
    if totalSeconds >= 3600 {
        return "\(totalSeconds / 3600) 小时 \((totalSeconds % 3600) / 60) 分"
    }
    if totalSeconds >= 60 {
        return "\(totalSeconds / 60) 分 \(totalSeconds % 60) 秒"
    }
    return "\(totalSeconds) 秒"
}
