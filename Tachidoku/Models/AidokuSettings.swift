//
//  AidokuSettings.swift
//  Tachidoku
//
//  The aidoku settings, kept beside the app's own in Settings. Every option is persisted in
//  the state file and shown in the settings pages under More.
//

import Foundation

enum AppTheme: String, Codable, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }
    var title: String { self == .light ? "Light" : "Dark" }
}

enum AppearanceLayoutOption: String, Codable, CaseIterable, Identifiable {
    case standard
    case compact
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .compact: return "Compact"
        case .custom: return "Custom"
        }
    }
}

enum PinTitlesOption: String, Codable, CaseIterable, Identifiable {
    case none
    case unread
    case started
    case completed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .unread: return "With unread chapters"
        case .started: return "Started"
        case .completed: return "Completed"
        }
    }
}

enum LibraryUpdateInterval: String, Codable, CaseIterable, Identifiable {
    case never
    case twelveHours = "12hours"
    case daily
    case twoDays = "2days"
    case weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .twelveHours: return "Every 12 hours"
        case .daily: return "Daily"
        case .twoDays: return "Every 2 days"
        case .weekly: return "Weekly"
        }
    }
}

enum SkipUpdateRule: String, Codable, CaseIterable, Identifiable {
    case hasUnread
    case completed
    case notStarted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hasUnread: return "With unread chapters"
        case .completed: return "With completed status"
        case .notStarted: return "That haven't been read"
        }
    }
}

enum ReaderOrientationOption: String, Codable, CaseIterable, Identifiable {
    case device
    case portrait
    case landscape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .device: return "Follow Device"
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

enum ReaderTapZoneOption: String, Codable, CaseIterable, Identifiable {
    case automatic = "auto"
    case leftRight = "left-right"
    case lShaped = "l-shaped"
    case kindle = "kindle"
    case edge = "edge"
    case disabled = "disabled"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .leftRight: return "Left / Right"
        case .lShaped: return "L-Shaped"
        case .kindle: return "Kindle"
        case .edge: return "Edge"
        case .disabled: return "Disabled"
        }
    }
}

enum UpscaleQualityOption: String, Codable, CaseIterable, Identifiable {
    case fast
    case best
    case waifu2x
    case waifuXL = "waifuxl"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fast: return "Fast"
        case .best: return "Best"
        case .waifu2x: return "Waifu2x"
        case .waifuXL: return "WaifuXL"
        }
    }
}

enum PagedLayoutOption: String, Codable, CaseIterable, Identifiable {
    case single
    case double
    case automatic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .single: return "Single Page"
        case .double: return "Double Page"
        case .automatic: return "Automatic"
        }
    }
}

enum AutoScrollPositionOption: String, Codable, CaseIterable, Identifiable {
    case left
    case right

    var id: String { rawValue }
    var title: String { self == .left ? "Left" : "Right" }
}

enum PillarboxOrientationOption: String, Codable, CaseIterable, Identifiable {
    case both
    case portrait
    case landscape

    var id: String { rawValue }

    var title: String {
        switch self {
        case .both: return "Both"
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

enum TextReaderStyleOption: String, Codable, CaseIterable, Identifiable {
    case paged
    case scroll

    var id: String { rawValue }
    var title: String { self == .paged ? "Paged" : "Scroll" }
}

enum ReaderTextThemeOption: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case sepia
    case dark
    case black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .sepia: return "Sepia"
        case .dark: return "Dark"
        case .black: return "Black"
        }
    }
}

enum TextThemeAppearanceOption: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum DictionaryLookupGesture: String, Codable, CaseIterable, Identifiable {
    case singleTap = "single-tap"
    case longPress = "long-press"

    var id: String { rawValue }
    var title: String { self == .singleTap ? "Single Tap" : "Long Press" }
}

enum DictionaryDisplayModeOption: String, Codable, CaseIterable, Identifiable {
    case `default`
    case fullWidth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .default: return "Default"
        case .fullWidth: return "Full Width"
        }
    }
}

enum DictionaryUpdateInterval: String, Codable, CaseIterable, Identifiable {
    case never
    case daily
    case weekly
    case monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Never"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }
}

/// A named library filter saved to the library's settings.
struct LibraryFilterGroup: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var sort: LibrarySort
    var filter: LibraryFilter
    var display: LibraryDisplayMode
}

struct AidokuSettings: Codable, Hashable {
    // Appearance
    var useSystemAppearance = true
    var appAppearance: AppTheme = .light
    var appearanceLayout: AppearanceLayoutOption = .standard
    var customPortraitRows = 3
    var customLandscapeRows = 5

    // Library
    var opensReaderView = false
    var resumeLastOpenedChapter = false
    var continueReadingOnReselect = true
    var unreadChapterBadges = true
    var downloadedChapterBadges = true
    var pinTitles: PinTitlesOption = .none
    var lockLibrary = false
    var lockHistoryTab = false
    var defaultCategory = ""
    var lockedCategories: [String] = []
    var showUncategorizedCategory = false
    var updateInterval: LibraryUpdateInterval = .daily
    var skipTitles: [String] = ["hasUnread", "completed", "notStarted"]
    var excludedUpdateCategories: [String] = []
    var backgroundRefresh = true
    var updateOnlyOnWifi = true
    var refreshMetadata = false
    var notifyNewChapters = false
    var filterGroups: [LibraryFilterGroup] = []

    // Reader
    var skipDuplicateChapters = false
    var markDuplicateChapters = false
    var downsampleImages = true
    var cropBorders = false
    var disableQuickActions = false
    var disableDoubleTap = false
    var liveText = true
    var hideBarsOnSwipe = false
    var readerOrientation: ReaderOrientationOption = .device
    var tapZone: ReaderTapZoneOption = .automatic
    var invertTapZones = false
    var animatePageTransitions = false
    var upscaleImages = false
    var upscaleMaxHeight = 1000
    var upscaleQuality: UpscaleQualityOption = .fast
    var pagesToPreload = 6
    var pagedPageLayout: PagedLayoutOption = .single
    var pagedPageOffset = false
    var splitWideImages = false
    var reverseSplitOrder = false
    var verticalInfiniteScroll = true
    var autoScroll = true
    var autoScrollSpeed = 5
    var autoScrollPosition: AutoScrollPositionOption = .right
    var pillarbox = false
    var pillarboxAmount = 10
    var pillarboxOrientation: PillarboxOrientationOption = .both
    var textReaderStyle: TextReaderStyleOption = .paged
    var textFontFamily = "System"
    var textFontSize = 16
    var textLineSpacing = 4
    var textHorizontalPadding = 16
    var textTheme: ReaderTextThemeOption = .system
    var textThemeAppearance: TextThemeAppearanceOption = .system

    // Dictionary
    var dictionaryEnabled = true
    var lookupGesture: DictionaryLookupGesture = .singleTap
    var dictionaryUpdateInterval: DictionaryUpdateInterval = .never
    var textOverlayMode = false
    var restrictOCRLanguages = false
    var restrictedOCRLanguages: [String] = []
    var overlayPadding = 5.0
    var overlayTextScaleMultiplier = 1.0
    var dictionaryDisplayMode: DictionaryDisplayModeOption = .default
    var popupWidth = 320.0
    var popupHeight = 350.0

    // Downloads
    var downloadOnlyOnWifi = false
    var deleteDownloadAfterReading = false
    var compressDownloads = true
    var backgroundDownloading = true

    // Automatic backups
    var autoBackupLibraryEntries = true
    var autoBackupChapters = true
    var autoBackupTracking = true
    var autoBackupHistory = true
    var autoBackupCategories = true
    var autoBackupReadingSessions = true
    var autoBackupVocabulary = true
    var autoBackupUpdates = false
    var autoBackupSettings = true
    var autoBackupSourceLists = true
    var autoBackupSensitiveSettings = false

    // Advanced
    var logServer = ""
}
