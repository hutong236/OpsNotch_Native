import Foundation

public enum ShelfKind: String, Codable, CaseIterable, Sendable {
    case file
    case folder
    case url
    case application
    case action
    case text

    public init(legacyRawValue: String) {
        switch legacyRawValue {
        case "file": self = .file
        case "folder": self = .folder
        case "url": self = .url
        case "application": self = .application
        case "action": self = .action
        case "ip", "command", "text": self = .text
        default: self = .text
        }
    }
}

public enum StorageMode: String, Codable, CaseIterable, Sendable {
    case reference
    case copy
}

public enum SafeActionKind: String, Codable, CaseIterable, Sendable {
    case openPath = "open_path"
    case openURL = "open_url"
}

public enum DisplayTarget: String, Codable, CaseIterable, Sendable {
    case all
    case mouse
    case primary
    case current
}

/// 外部拖入辅助入口。nearby 为默认零权限鼠标附近目标；sensorOnly 仅保留顶部 Sensor 原生拖放。
public enum DragAssistMode: String, Codable, CaseIterable, Sendable {
    case nearby
    case sensorOnly = "sensor_only"
}

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case zhCN = "zh-CN"
    case enUS = "en-US"
}

/// 用户自定义全局呼出热键。keyCode 为虚拟键码,carbonModifiers 为 Carbon 修饰键位;
/// 与注册后端无关,便于将来替换热键实现而不改持久化格式。
public struct HotkeyShortcut: Codable, Equatable, Sendable {
    var unknownFields: [String: JSONValue] = [:]

    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case keyCode, carbonModifiers }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unknownFields = try UnknownJSONFields.decode(from: decoder, excluding: CodingKeys.self)
        keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        carbonModifiers = try container.decode(UInt32.self, forKey: .carbonModifiers)
    }

    public func encode(to encoder: Encoder) throws {
        try UnknownJSONFields.encode(unknownFields, to: encoder, excluding: CodingKeys.self)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(carbonModifiers, forKey: .carbonModifiers)
    }
}

/// Finder 快速路径。数组中的固定位置就是数字键绑定，动态展示排序不得改变该位置。
public struct FinderQuickPath: Codable, Equatable, Identifiable, Sendable {
    var unknownFields: [String: JSONValue] = [:]

    public var id: UUID
    public var label: String
    public var path: String
    /// 成功打开次数，用于常用程度排序。
    public var useCount: UInt64
    /// 最近一次成功打开时间（Unix seconds）。0 表示从未使用。
    public var lastUsedAt: UInt64

    public init(
        id: UUID = UUID(),
        label: String,
        path: String,
        useCount: UInt64 = 0,
        lastUsedAt: UInt64 = 0
    ) {
        self.id = id
        self.label = label
        self.path = path
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, label, path
        case useCount = "use_count"
        case lastUsedAt = "last_used_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unknownFields = try UnknownJSONFields.decode(from: decoder, excluding: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        label = (try? container.decode(String.self, forKey: .label)) ?? "Folder"
        path = (try? container.decode(String.self, forKey: .path)) ?? "~"
        useCount = try container.decodeIfPresent(UInt64.self, forKey: .useCount) ?? 0
        lastUsedAt = try container.decodeIfPresent(UInt64.self, forKey: .lastUsedAt) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        try UnknownJSONFields.encode(unknownFields, to: encoder, excluding: CodingKeys.self)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(path, forKey: .path)
        try container.encode(useCount, forKey: .useCount)
        try container.encode(lastUsedAt, forKey: .lastUsedAt)
    }
}

/// Presentation order for recent Shelf records and ordinary search results.
public enum ShelfHistorySortOrder: String, Codable, CaseIterable, Sendable {
    case smart
    case newestFirst
    case oldestFirst
}

public struct ShelfSettings: Codable, Equatable, Sendable {
    // Explicitly retired in version 25; other future keys remain preservable.
    static let retiredJSONKeys: Set<String> = [
        "menu_bar_management_enabled", "menu_bar_auto_hide_seconds", "menu_bar_start_collapsed",
        "menu_bar_always_hidden_enabled", "menu_bar_panel_enabled", "menu_bar_animation_enabled",
        "menu_bar_last_state"
    ]
    var unknownFields: [String: JSONValue] = [:]

    public var tempTTLHours: UInt64
    public var addMode: StorageMode
    public var displayTarget: DisplayTarget
    public var dragAssistMode: DragAssistMode
    public var language: AppLanguage
    public var hotkey: HotkeyShortcut?

    /// 早期 Finder Spotlight 方案字段，保留用于配置向前兼容；快捷路径模式不再依赖它。
    public var finderRevealAppName: String
    /// Finder 快速路径启动器的全局快捷键。
    public var finderRevealHotkey: HotkeyShortcut?
    /// 启动器初始选中的默认目录；直接回车即打开。
    public var finderDefaultPath: String
    /// 用户收藏目录；数组位置固定绑定数字键 1...9，展示顺序可独立动态调整。
    public var finderQuickPaths: [FinderQuickPath]
    /// Smart Quick Shelf V2 工作集，仅保存 ShelfItem ID；最多保留 64 项。
    public var workingSetItemIDs: [UUID]
    /// 常驻展开（图钉）模式：开启后 Shelf 不因鼠标移出/失焦等自动路径收起。
    public var shelfKeepOpen: Bool
    public var historySortOrder: ShelfHistorySortOrder


    public init(
        tempTTLHours: UInt64 = 24,
        addMode: StorageMode = .reference,
        displayTarget: DisplayTarget = .all,
        dragAssistMode: DragAssistMode = .nearby,
        language: AppLanguage = .zhCN,
        hotkey: HotkeyShortcut? = nil,
        finderRevealAppName: String = "gf.app",
        finderRevealHotkey: HotkeyShortcut? = nil,
        finderDefaultPath: String = "~",
        finderQuickPaths: [FinderQuickPath] = [],
        workingSetItemIDs: [UUID] = [],
        shelfKeepOpen: Bool = false,
        historySortOrder: ShelfHistorySortOrder = .smart
    ) {
        self.tempTTLHours = tempTTLHours
        self.addMode = addMode
        self.displayTarget = displayTarget
        self.dragAssistMode = dragAssistMode
        self.language = language
        self.hotkey = hotkey
        self.finderRevealAppName = finderRevealAppName
        self.finderRevealHotkey = finderRevealHotkey
        self.finderDefaultPath = finderDefaultPath
        self.finderQuickPaths = Array(finderQuickPaths.prefix(9))
        self.workingSetItemIDs = Self.uniqueIDs(workingSetItemIDs, limit: 64)
        self.shelfKeepOpen = shelfKeepOpen
        self.historySortOrder = historySortOrder
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case tempTTLHours = "temp_ttl_hours"
        case addMode = "add_mode"
        case displayTarget = "display_target"
        case dragAssistMode = "drag_assist_mode"
        case language
        case hotkey
        case finderRevealAppName = "finder_reveal_app_name"
        case finderRevealHotkey = "finder_reveal_hotkey"
        case finderDefaultPath = "finder_default_path"
        case finderQuickPaths = "finder_quick_paths"
        case workingSetItemIDs = "working_set_item_ids"
        case shelfKeepOpen = "shelf_keep_open"
        case historySortOrder = "history_sort_order"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unknownFields = try UnknownJSONFields.decode(from: decoder, excluding: CodingKeys.self, retired: Self.retiredJSONKeys)
        tempTTLHours = try container.decodeIfPresent(UInt64.self, forKey: .tempTTLHours) ?? 24
        addMode = try container.decodeIfPresent(StorageMode.self, forKey: .addMode) ?? .reference
        displayTarget = try container.decodeIfPresent(DisplayTarget.self, forKey: .displayTarget) ?? .all
        dragAssistMode = try container.decodeIfPresent(DragAssistMode.self, forKey: .dragAssistMode) ?? .nearby
        language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhCN
        hotkey = try container.decodeIfPresent(HotkeyShortcut.self, forKey: .hotkey)
        finderRevealAppName = try container.decodeIfPresent(String.self, forKey: .finderRevealAppName) ?? "gf.app"
        finderRevealHotkey = try container.decodeIfPresent(HotkeyShortcut.self, forKey: .finderRevealHotkey)
        finderDefaultPath = try container.decodeIfPresent(String.self, forKey: .finderDefaultPath) ?? "~"
        finderQuickPaths = Array((try container.decodeIfPresent([FinderQuickPath].self, forKey: .finderQuickPaths) ?? []).prefix(9))
        workingSetItemIDs = Self.uniqueIDs(
            try container.decodeIfPresent([UUID].self, forKey: .workingSetItemIDs) ?? [],
            limit: 64
        )
        shelfKeepOpen = try container.decodeIfPresent(Bool.self, forKey: .shelfKeepOpen) ?? false
        historySortOrder = (try? container.decode(ShelfHistorySortOrder.self, forKey: .historySortOrder)) ?? .smart
    }

    private static func uniqueIDs(_ ids: [UUID], limit: Int) -> [UUID] {
        var seen = Set<UUID>()
        var result: [UUID] = []
        for id in ids where !seen.contains(id) {
            seen.insert(id)
            result.append(id)
            if result.count >= limit { break }
        }
        return result
    }

    public func encode(to encoder: Encoder) throws {
        try UnknownJSONFields.encode(unknownFields, to: encoder, excluding: CodingKeys.self, retired: Self.retiredJSONKeys)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tempTTLHours, forKey: .tempTTLHours)
        try container.encode(addMode, forKey: .addMode)
        try container.encode(displayTarget, forKey: .displayTarget)
        try container.encode(dragAssistMode, forKey: .dragAssistMode)
        try container.encode(language, forKey: .language)
        try container.encodeIfPresent(hotkey, forKey: .hotkey)
        try container.encode(finderRevealAppName, forKey: .finderRevealAppName)
        try container.encodeIfPresent(finderRevealHotkey, forKey: .finderRevealHotkey)
        try container.encode(finderDefaultPath, forKey: .finderDefaultPath)
        try container.encode(finderQuickPaths, forKey: .finderQuickPaths)
        try container.encode(workingSetItemIDs, forKey: .workingSetItemIDs)
        try container.encode(shelfKeepOpen, forKey: .shelfKeepOpen)
        try container.encode(historySortOrder, forKey: .historySortOrder)
    }
}

public struct ShelfItem: Codable, Identifiable, Equatable, Sendable {
    var unknownFields: [String: JSONValue] = [:]

    public var id: UUID
    public var kind: ShelfKind
    public var title: String
    public var content: String
    public var pinned: Bool
    public var createdAt: UInt64
    public var updatedAt: UInt64
    public var storageMode: StorageMode?
    public var actionKind: SafeActionKind?
    public var fileExtension: String?
    /// V2：成功默认取回/使用次数。
    public var useCount: UInt64
    /// V2：最近一次成功使用时间（Unix seconds）。0 表示从未使用。
    public var lastUsedAt: UInt64
    /// 剪贴板捕获时的来源应用名称；手动添加/旧数据为空。
    public var sourceAppName: String?
    /// 该文件是否由图片剪贴板捕获生成；用于恢复图片 pasteboard 语义。
    public var clipboardImage: Bool

    public init(
        id: UUID = UUID(),
        kind: ShelfKind,
        title: String,
        content: String,
        pinned: Bool = false,
        createdAt: UInt64 = ShelfClock.now(),
        updatedAt: UInt64 = ShelfClock.now(),
        storageMode: StorageMode? = nil,
        actionKind: SafeActionKind? = nil,
        fileExtension: String? = nil,
        useCount: UInt64 = 0,
        lastUsedAt: UInt64 = 0,
        sourceAppName: String? = nil,
        clipboardImage: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.content = content
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.storageMode = storageMode
        self.actionKind = actionKind
        self.fileExtension = fileExtension
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
        self.sourceAppName = sourceAppName
        self.clipboardImage = clipboardImage
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, kind, title, content, pinned
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case storageMode = "storage_mode"
        case actionKind = "action_kind"
        case fileExtension = "extension"
        case useCount = "use_count"
        case lastUsedAt = "last_used_at"
        case sourceAppName = "source_app_name"
        case clipboardImage = "clipboard_image"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unknownFields = try UnknownJSONFields.decode(from: decoder, excluding: CodingKeys.self)
        if let uuid = try? container.decode(UUID.self, forKey: .id) {
            id = uuid
        } else if let raw = try? container.decode(String.self, forKey: .id), let uuid = UUID(uuidString: raw) {
            id = uuid
        } else {
            id = UUID()
        }

        let rawKind = (try? container.decode(String.self, forKey: .kind)) ?? "text"
        kind = ShelfKind(legacyRawValue: rawKind)
        title = (try? container.decode(String.self, forKey: .title)) ?? "Untitled"
        content = (try? container.decode(String.self, forKey: .content)) ?? ""
        pinned = (try? container.decode(Bool.self, forKey: .pinned)) ?? false
        createdAt = Self.decodeTimestamp(container, key: .createdAt) ?? ShelfClock.now()
        updatedAt = Self.decodeTimestamp(container, key: .updatedAt) ?? createdAt
        storageMode = try? container.decode(StorageMode.self, forKey: .storageMode)
        actionKind = try? container.decode(SafeActionKind.self, forKey: .actionKind)
        fileExtension = try? container.decode(String.self, forKey: .fileExtension)
        useCount = (try? container.decode(UInt64.self, forKey: .useCount)) ?? 0
        lastUsedAt = Self.decodeTimestamp(container, key: .lastUsedAt) ?? 0
        sourceAppName = try? container.decode(String.self, forKey: .sourceAppName)
        clipboardImage = (try? container.decode(Bool.self, forKey: .clipboardImage)) ?? false
    }

    private static func decodeTimestamp(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> UInt64? {
        if let value = try? container.decode(UInt64.self, forKey: key) { return value }
        if let value = try? container.decode(Int64.self, forKey: key), value >= 0 { return UInt64(value) }
        if let value = try? container.decode(Double.self, forKey: key), value >= 0 { return UInt64(value) }
        return nil
    }

    public func encode(to encoder: Encoder) throws {
        try UnknownJSONFields.encode(unknownFields, to: encoder, excluding: CodingKeys.self)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(title, forKey: .title)
        try container.encode(content, forKey: .content)
        try container.encode(pinned, forKey: .pinned)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(storageMode, forKey: .storageMode)
        try container.encodeIfPresent(actionKind, forKey: .actionKind)
        try container.encodeIfPresent(fileExtension, forKey: .fileExtension)
        try container.encode(useCount, forKey: .useCount)
        try container.encode(lastUsedAt, forKey: .lastUsedAt)
        try container.encodeIfPresent(sourceAppName, forKey: .sourceAppName)
        try container.encode(clipboardImage, forKey: .clipboardImage)
    }
}

public struct ShelfStore: Codable, Equatable, Sendable {
    var unknownFields: [String: JSONValue] = [:]

    public static let currentVersion = 25

    public var version: Int
    public var items: [ShelfItem]
    public var settings: ShelfSettings

    public init(version: Int = currentVersion, items: [ShelfItem] = [], settings: ShelfSettings = .init()) {
        self.version = version
        self.items = items
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case version, items, settings }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        unknownFields = try UnknownJSONFields.decode(from: decoder, excluding: CodingKeys.self)
        version = (try? container.decode(Int.self, forKey: .version)) ?? 1
        items = try UnknownJSONFields.preservingMetadataErrors({
            try container.decode([ShelfItem].self, forKey: .items)
        }, fallback: { [] })
        settings = try UnknownJSONFields.preservingMetadataErrors({
            try container.decode(ShelfSettings.self, forKey: .settings)
        }, fallback: { .init() })
    }

    public func encode(to encoder: Encoder) throws {
        try UnknownJSONFields.encode(unknownFields, to: encoder, excluding: CodingKeys.self)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(items, forKey: .items)
        try container.encode(settings, forKey: .settings)
    }
}

public enum ShelfClock {
    public static func now() -> UInt64 {
        UInt64(Date().timeIntervalSince1970)
    }
}