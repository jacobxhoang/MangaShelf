//
//  StandInsPreferences.swift
//  Tachidoku
//
//  AndroidX Preference screens and SharedPreferences, so an extension's settings page builds
//  and its values persist between launches, one store per source.
//

import Foundation

// MARK: - Storage

final class InterpreterPreferenceStore {
    struct Payload: Codable {
        var booleans: [String: Bool] = [:]
        var strings: [String: String] = [:]
        var integers: [String: Int32] = [:]
        var longs: [String: Int64] = [:]
        var stringSets: [String: [String]] = [:]
    }

    static let shared = InterpreterPreferenceStore()

    private let lock = NSLock()
    private var cache: [String: NativePreferences] = [:]
    private let directory: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = base
            .appendingPathComponent("Tachidoku", isDirectory: true)
            .appendingPathComponent("ExtensionPreferences", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for key: String) -> URL {
        let safe = key.map { character -> String in
            if character.isLetter || character.isNumber || character == "_" || character == "-" {
                return String(character)
            }
            return "_"
        }.joined()
        return directory.appendingPathComponent("\(safe).json")
    }

    func preferences(for key: String) -> NativePreferences {
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let preferences = NativePreferences()
        preferences.storageKey = key
        if let data = try? Data(contentsOf: fileURL(for: key)),
           let payload = try? JSONDecoder().decode(Payload.self, from: data) {
            preferences.booleans = payload.booleans
            preferences.strings = payload.strings
            preferences.integers = payload.integers
            preferences.longs = payload.longs
            preferences.stringSets = payload.stringSets
        }
        lock.lock()
        if let existing = cache[key] {
            lock.unlock()
            return existing
        }
        cache[key] = preferences
        lock.unlock()
        return preferences
    }

    func save(_ preferences: NativePreferences) {
        let key = preferences.storageKey
        guard !key.isEmpty else { return }
        let payload = Payload(
            booleans: preferences.booleans,
            strings: preferences.strings,
            integers: preferences.integers,
            longs: preferences.longs,
            stringSets: preferences.stringSets
        )
        let url = fileURL(for: key)
        lock.lock()
        cache[key] = preferences
        lock.unlock()
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Preference objects

final class NativePreference {
    enum Kind {
        case screen
        case category
        case plain
        case switchPreference
        case checkBox
        case list
        case multiSelect
        case editText
    }

    let kind: Kind
    var key = ""
    var title: String?
    var summary: String?
    var enabled = true
    var visible = true
    var persistent = true
    var defaultValue: UInt32 = 0
    var value: UInt32 = 0
    var text: String?
    var checked: Bool?
    var entries: [String] = []
    var entryValues: [String] = []
    var selectedValues: [String] = []
    var changeListener: UInt32 = 0
    var clickListener: UInt32 = 0
    var sharedPreferences: UInt32 = 0
    var manager: UInt32 = 0
    var children: [UInt32] = []
    var context: UInt32 = 0

    init(kind: Kind) {
        self.kind = kind
    }
}

final class NativePreferenceManager {
    var sharedPreferences: UInt32
    let context: UInt32

    init(sharedPreferences: UInt32, context: UInt32) {
        self.sharedPreferences = sharedPreferences
        self.context = context
    }
}

extension VirtualMachine {
    func installPreferenceStandIns() {
        installPreferenceStorageOverrides()
        installConfigurableSourceDefaults()
        installPreferenceClasses()
    }

    /// The application context and the named preference files an extension reads.
    func sharedPreferences(named name: String) -> UInt32 {
        let key = preferencesNamespace.isEmpty ? name : "\(preferencesNamespace)/\(name)"
        let preferences: NativePreferences
        if let cached = preferencesStore[key] {
            preferences = cached
        } else {
            preferences = InterpreterPreferenceStore.shared.preferences(for: key)
            preferencesStore[key] = preferences
        }
        return allocateForeign("android.content.SharedPreferences", preferences)
    }

    func applicationContext() -> UInt32 {
        if applicationContextHandle != 0 { return applicationContextHandle }
        let handle = allocateForeign("android.app.Application", NSNull())
        applicationContextHandle = handle
        return handle
    }

    /// The shared preferences file a source's settings live in, named after its id.
    func sourcePreferenceKey(_ source: UInt32) -> String {
        var identifier: Int64 = 0
        if let outcome = try? call(method: "getId", descriptor: "()J", on: source) {
            if case .long(let value) = outcome.value {
                identifier = value
            } else if case .int(let value) = outcome.value {
                identifier = Int64(value)
            }
        }
        return "source_\(identifier)"
    }

    private func installPreferenceStorageOverrides() {
        for owner in ["uy.kohesive.injekt.api.InjektScope", "uy.kohesive.injekt.api.InjektFactory"] {
            register("\(owner).getInstance(Ljava/lang/reflect/Type;)Ljava/lang/Object;") { vm, args in
                let name = vm.payload(at: vm.handle(args, 1), as: NativeInjektReference.self)?.name.lowercased() ?? ""
                if name.contains("json") {
                    return .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
                }
                if name.contains("network") {
                    return .object(vm.sourceNetwork(0))
                }
                if name.contains("okhttp") || name.contains("client") {
                    return .object(vm.allocateForeign("okhttp3.OkHttpClient", NativeClient()))
                }
                return .object(vm.applicationContext())
            }
        }
        register("android.content.Context.getApplicationContext()Landroid/content/Context;") { vm, _ in
            .object(vm.applicationContext())
        }
        register("android.content.Context.getSharedPreferences(Ljava/lang/String;I)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.text(args, 1)))
        }
        register("android.content.SharedPreferences$Editor.apply()V") { vm, args in
            if let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self) {
                InterpreterPreferenceStore.shared.save(preferences)
            }
            return .void
        }
        register("android.content.SharedPreferences$Editor.commit()Z") { vm, args in
            if let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self) {
                InterpreterPreferenceStore.shared.save(preferences)
            }
            return .int(1)
        }
        register("android.content.SharedPreferences$Editor.remove(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;") { vm, args in
            if let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self) {
                let key = vm.text(args, 1)
                preferences.strings.removeValue(forKey: key)
                preferences.booleans.removeValue(forKey: key)
                preferences.integers.removeValue(forKey: key)
                preferences.longs.removeValue(forKey: key)
                preferences.stringSets.removeValue(forKey: key)
            }
            return .object(vm.handle(args, 0))
        }
        register("android.content.Context.getSystemService(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            let name = vm.text(args, 1)
            if name.contains("connectivity") || name.contains("wifi") {
                return .object(vm.allocateForeign("android.net.ConnectivityManager", NSNull()))
            }
            return .object(vm.applicationContext())
        }
    }

    private func installConfigurableSourceDefaults() {
        for owner in [
            "eu.kanade.tachiyomi.source.ConfigurableSource",
            "eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource",
        ] {
            register("\(owner).getSourcePreferences()Landroid/content/SharedPreferences;") { vm, args in
                let key = vm.sourcePreferenceKey(vm.handle(args, 0))
                return .object(vm.sharedPreferences(named: key))
            }
            register("\(owner).setupPreferenceScreen(Landroidx/preference/PreferenceScreen;)V") { _, _ in .void }
        }
        register("eu.kanade.tachiyomi.source.ConfigurableSourceKt.preferenceKey(Leu/kanade/tachiyomi/source/ConfigurableSource;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
        register("eu.kanade.tachiyomi.source.ConfigurableSourceKt.sourcePreferences(Leu/kanade/tachiyomi/source/ConfigurableSource;)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
        register("eu.kanade.tachiyomi.source.ConfigurableSourceKt.sourcePreferences(Ljava/lang/String;)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.text(args, 0)))
        }
        register("eu.kanade.tachiyomi.animesource.ConfigurableAnimeSourceKt.preferenceKey(Leu/kanade/tachiyomi/animesource/ConfigurableAnimeSource;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
        register("eu.kanade.tachiyomi.animesource.ConfigurableAnimeSourceKt.sourcePreferences(Leu/kanade/tachiyomi/animesource/ConfigurableAnimeSource;)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
        let preferences = "eu.kanade.tachiyomi.animesource.utils.PreferencesKt"
        register("\(preferences).preferencesKey(J)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle("source_\(vm.long(args, 0))"))
        }
        register("\(preferences).preferencesKey(Leu/kanade/tachiyomi/animesource/AnimeSource;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
        register("\(preferences).sourcePreferences(Ljava/lang/String;)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.text(args, 0)))
        }
        register("\(preferences).sourcePreferences(J)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: "source_\(vm.long(args, 0))"))
        }
        register("\(preferences).sourcePreferences(Leu/kanade/tachiyomi/animesource/AnimeSource;)Landroid/content/SharedPreferences;") { vm, args in
            .object(vm.sharedPreferences(named: vm.sourcePreferenceKey(vm.handle(args, 0))))
        }
    }

    private func installPreferenceClasses() {
        let context = "Landroid/content/Context;"
        let attributeSet = "Landroid/util/AttributeSet;"

        func registerConstructors(_ className: String, _ kind: NativePreference.Kind) {
            for descriptor in [
                "(\(context))V",
                "(\(context)\(attributeSet))V",
                "(\(context)\(attributeSet)I)V",
                "(\(context)\(attributeSet)II)V",
            ] {
                register("\(className).<init>\(descriptor)") { vm, args in
                    guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(className).<init>") }
                    let preference = NativePreference(kind: kind)
                    preference.context = vm.handle(args, 1)
                    vm.foreign[vm.handle(args, 0)] = preference
                    return .void
                }
            }
        }

        let preference = "androidx.preference.Preference"
        registerConstructors(preference, .plain)
        registerConstructors("androidx.preference.PreferenceScreen", .screen)
        registerConstructors("androidx.preference.PreferenceCategory", .category)
        registerConstructors("androidx.preference.TwoStatePreference", .switchPreference)
        registerConstructors("androidx.preference.SwitchPreference", .switchPreference)
        registerConstructors("androidx.preference.SwitchPreferenceCompat", .switchPreference)
        registerConstructors("androidx.preference.CheckBoxPreference", .checkBox)
        registerConstructors("androidx.preference.ListPreference", .list)
        registerConstructors("androidx.preference.MultiSelectListPreference", .multiSelect)
        registerConstructors("androidx.preference.EditTextPreference", .editText)

        func pref(_ vm: VirtualMachine, _ args: [UInt32], _ name: String) -> NativePreference? {
            vm.payload(at: vm.handle(args, 0), as: NativePreference.self)
        }

        for owner in [
            preference,
            "androidx.preference.PreferenceGroup",
            "androidx.preference.PreferenceScreen",
            "androidx.preference.PreferenceCategory",
            "androidx.preference.TwoStatePreference",
            "androidx.preference.SwitchPreference",
            "androidx.preference.SwitchPreferenceCompat",
            "androidx.preference.CheckBoxPreference",
            "androidx.preference.ListPreference",
            "androidx.preference.MultiSelectListPreference",
            "androidx.preference.EditTextPreference",
        ] {
            register("\(owner).setKey(Ljava/lang/String;)V") { vm, args in
                pref(vm, args, "Preference.setKey")?.key = vm.text(args, 1)
                return .void
            }
            register("\(owner).getKey()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(pref(vm, args, "Preference.getKey")?.key ?? ""))
            }
            register("\(owner).setTitle(Ljava/lang/CharSequence;)V") { vm, args in
                pref(vm, args, "Preference.setTitle")?.title = vm.stringValue(of: vm.handle(args, 1))
                return .void
            }
            register("\(owner).getTitle()Ljava/lang/CharSequence;") { vm, args in
                guard let title = pref(vm, args, "Preference.getTitle")?.title else { return .object(0) }
                return .object(vm.stringHandle(title))
            }
            register("\(owner).setSummary(Ljava/lang/CharSequence;)V") { vm, args in
                pref(vm, args, "Preference.setSummary")?.summary = vm.stringValue(of: vm.handle(args, 1))
                return .void
            }
            register("\(owner).getSummary()Ljava/lang/CharSequence;") { vm, args in
                guard let summary = pref(vm, args, "Preference.getSummary")?.summary else { return .object(0) }
                return .object(vm.stringHandle(summary))
            }
            register("\(owner).setEnabled(Z)V") { vm, args in
                pref(vm, args, "Preference.setEnabled")?.enabled = vm.int(args, 1) != 0
                return .void
            }
            register("\(owner).isEnabled()Z") { vm, args in
                .int(pref(vm, args, "Preference.isEnabled")?.enabled == false ? 0 : 1)
            }
            register("\(owner).setVisible(Z)V") { vm, args in
                pref(vm, args, "Preference.setVisible")?.visible = vm.int(args, 1) != 0
                return .void
            }
            register("\(owner).isVisible()Z") { vm, args in
                .int(pref(vm, args, "Preference.isVisible")?.visible == false ? 0 : 1)
            }
            register("\(owner).setPersistent(Z)V") { vm, args in
                pref(vm, args, "Preference.setPersistent")?.persistent = vm.int(args, 1) != 0
                return .void
            }
            register("\(owner).setDefaultValue(Ljava/lang/Object;)V") { vm, args in
                pref(vm, args, "Preference.setDefaultValue")?.defaultValue = vm.handle(args, 1)
                return .void
            }
            register("\(owner).setOnPreferenceChangeListener(Landroidx/preference/Preference$OnPreferenceChangeListener;)V") { vm, args in
                pref(vm, args, "Preference.setOnPreferenceChangeListener")?.changeListener = vm.handle(args, 1)
                return .void
            }
            register("\(owner).setOnPreferenceClickListener(Landroidx/preference/Preference$OnPreferenceClickListener;)V") { vm, args in
                pref(vm, args, "Preference.setOnPreferenceClickListener")?.clickListener = vm.handle(args, 1)
                return .void
            }
            register("\(owner).getSharedPreferences()Landroid/content/SharedPreferences;") { vm, args in
                guard let node = pref(vm, args, "Preference.getSharedPreferences") else { return .object(0) }
                if node.sharedPreferences != 0 { return .object(node.sharedPreferences) }
                if node.manager != 0,
                   let manager = vm.payload(at: node.manager, as: NativePreferenceManager.self) {
                    return .object(manager.sharedPreferences)
                }
                return .object(0)
            }
            register("\(owner).setSharedPreferences(Landroid/content/SharedPreferences;)V") { vm, args in
                pref(vm, args, "Preference.setSharedPreferences")?.sharedPreferences = vm.handle(args, 1)
                return .void
            }
            for noOp in [
                "setIcon(I)V", "setIcon(Landroid/graphics/drawable/Drawable;)V", "setIconSpaceReserved(Z)V",
                "setSingleLineTitle(Z)V", "setSelectable(Z)V", "setOrder(I)V",
                "setDependency(Ljava/lang/String;)V", "setCopyingEnabled(Z)V",
                "setFragment(Ljava/lang/String;)V", "setLayoutResource(I)V",
                "setWidgetLayoutResource(I)V", "setAllowDividerAbove(Z)V",
                "setAllowDividerBelow(Z)V", "setNumeric(I)V", "setMax(I)V",
                "setDialogTitle(Ljava/lang/CharSequence;)V", "setDialogTitle(I)V",
                "setDialogMessage(Ljava/lang/CharSequence;)V", "setDialogMessage(I)V",
                "setPositiveButtonText(Ljava/lang/CharSequence;)V", "setPositiveButtonText(I)V",
                "setNegativeButtonText(Ljava/lang/CharSequence;)V", "setNegativeButtonText(I)V",
                "setOnBindEditTextListener(Landroidx/preference/EditTextPreference$OnBindEditTextListener;)V",
                "setOnPreferenceClickListener(Landroidx/preference/Preference$OnPreferenceClickListener;)V",
            ] {
                register("\(owner).\(noOp)") { _, _ in .void }
            }
            register("\(owner).setIcon(I)V") { _, _ in .void }
        }

        register("androidx.preference.Preference.getContext()Landroid/content/Context;") { vm, args in
            .object(pref(vm, args, "Preference.getContext")?.context ?? vm.applicationContext())
        }
        register("androidx.preference.Preference.getPreferenceManager()Landroidx/preference/PreferenceManager;") { vm, args in
            .object(pref(vm, args, "Preference.getPreferenceManager")?.manager ?? 0)
        }
        register("androidx.preference.Preference.getSharedPreferences()Landroid/content/SharedPreferences;") { vm, args in
            guard let node = pref(vm, args, "Preference.getSharedPreferences") else { return .object(0) }
            if node.sharedPreferences != 0 { return .object(node.sharedPreferences) }
            if node.manager != 0,
               let manager = vm.payload(at: node.manager, as: NativePreferenceManager.self) {
                return .object(manager.sharedPreferences)
            }
            return .object(0)
        }
        register("androidx.preference.PreferenceManager.<init>(Landroid/content/Context;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("PreferenceManager.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativePreferenceManager(
                sharedPreferences: 0,
                context: vm.handle(args, 1)
            )
            return .void
        }
        register("androidx.preference.PreferenceManager.getSharedPreferences()Landroid/content/SharedPreferences;") { vm, args in
            guard let manager = vm.payload(at: vm.handle(args, 0), as: NativePreferenceManager.self) else {
                return .object(0)
            }
            if manager.sharedPreferences != 0 { return .object(manager.sharedPreferences) }
            return .object(vm.sharedPreferences(named: "default_preferences"))
        }
        register("androidx.preference.PreferenceManager.setSharedPreferences(Landroid/content/SharedPreferences;)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativePreferenceManager.self)?.sharedPreferences = vm.handle(args, 1)
            return .void
        }

        for group in ["androidx.preference.PreferenceGroup", "androidx.preference.PreferenceScreen", "androidx.preference.PreferenceCategory"] {
            register("\(group).addPreference(Landroidx/preference/Preference;)Z") { vm, args in
                guard let parent = pref(vm, args, "PreferenceGroup.addPreference") else { return .int(0) }
                let childHandle = vm.handle(args, 1)
                if let child = vm.payload(at: childHandle, as: NativePreference.self) {
                    if child.sharedPreferences == 0 {
                        child.sharedPreferences = parent.sharedPreferences
                    }
                    if child.manager == 0 {
                        child.manager = parent.manager
                    }
                    if child.context == 0 {
                        child.context = parent.context
                    }
                }
                parent.children.append(childHandle)
                return .int(1)
            }
            register("\(group).addPreference(Landroidx/preference/Preference;)V") { vm, args in
                guard let parent = pref(vm, args, "PreferenceGroup.addPreference") else { return .void }
                let childHandle = vm.handle(args, 1)
                if let child = vm.payload(at: childHandle, as: NativePreference.self) {
                    if child.sharedPreferences == 0 {
                        child.sharedPreferences = parent.sharedPreferences
                    }
                    if child.manager == 0 {
                        child.manager = parent.manager
                    }
                    if child.context == 0 {
                        child.context = parent.context
                    }
                }
                parent.children.append(childHandle)
                return .void
            }
            for result in ["Z", "V"] {
                register("\(group).removePreference(Landroidx/preference/Preference;)\(result)") { vm, args in
                    guard let parent = pref(vm, args, "PreferenceGroup.removePreference") else {
                        return result == "Z" ? .int(0) : .void
                    }
                    let before = parent.children.count
                    parent.children.removeAll { $0 == vm.handle(args, 1) }
                    let removed = parent.children.count != before
                    return result == "Z" ? .int(removed ? 1 : 0) : .void
                }
            }
            register("\(group).removeAll()V") { vm, args in
                pref(vm, args, "PreferenceGroup.removeAll")?.children.removeAll()
                return .void
            }
            register("\(group).getPreferenceCount()I") { vm, args in
                .int(Int32(pref(vm, args, "PreferenceGroup.getPreferenceCount")?.children.count ?? 0))
            }
            register("\(group).getPreference(I)Landroidx/preference/Preference;") { vm, args in
                let children = pref(vm, args, "PreferenceGroup.getPreference")?.children ?? []
                let index = Int(vm.int(args, 1))
                return .object(children.indices.contains(index) ? children[index] : 0)
            }
            register("\(group).findPreference(Ljava/lang/CharSequence;)Landroidx/preference/Preference;") { vm, args in
                let key = vm.stringValue(of: vm.handle(args, 1))
                var found: UInt32 = 0
                func search(_ handle: UInt32) {
                    guard found == 0, let node = vm.payload(at: handle, as: NativePreference.self) else { return }
                    if node.key == key { found = handle; return }
                    for child in node.children { search(child) }
                }
                if let root = pref(vm, args, "PreferenceGroup.findPreference") {
                    _ = root
                    search(vm.handle(args, 0))
                }
                return .object(found)
            }
        }
        register("androidx.preference.PreferenceScreen.removeAll()V") { vm, args in
            pref(vm, args, "PreferenceScreen.removeAll")?.children.removeAll()
            return .void
        }
        register("androidx.preference.PreferenceScreen.getSharedPreferences()Landroid/content/SharedPreferences;") { vm, args in
            guard let node = pref(vm, args, "PreferenceScreen.getSharedPreferences") else { return .object(0) }
            if node.sharedPreferences != 0 { return .object(node.sharedPreferences) }
            if node.manager != 0,
               let manager = vm.payload(at: node.manager, as: NativePreferenceManager.self) {
                return .object(manager.sharedPreferences)
            }
            return .object(0)
        }

        for owner in [
            "androidx.preference.TwoStatePreference",
            "androidx.preference.SwitchPreference",
            "androidx.preference.SwitchPreferenceCompat",
            "androidx.preference.CheckBoxPreference",
        ] {
            register("\(owner).setChecked(Z)V") { vm, args in
                pref(vm, args, "TwoStatePreference.setChecked")?.checked = vm.int(args, 1) != 0
                return .void
            }
            register("\(owner).isChecked()Z") { vm, args in
                .int(pref(vm, args, "TwoStatePreference.isChecked")?.checked == true ? 1 : 0)
            }
            register("\(owner).getChecked()Z") { vm, args in
                .int(pref(vm, args, "TwoStatePreference.getChecked")?.checked == true ? 1 : 0)
            }
            for property in ["SummaryOn", "SummaryOff"] {
                register("\(owner).get\(property)()Ljava/lang/CharSequence;") { _, _ in .object(0) }
                register("\(owner).set\(property)(Ljava/lang/CharSequence;)V") { _, _ in .void }
            }
            register("\(owner).getDisableDependentsState()Z") { _, _ in .int(0) }
            register("\(owner).setDisableDependentsState(Z)V") { _, _ in .void }
        }

        func stringArray(_ vm: VirtualMachine, _ handle: UInt32) -> [String] {
            guard case .array(let array)? = vm.object(at: handle) else { return [] }
            return array.words.compactMap { vm.string(at: $0) }
        }
        for owner in ["androidx.preference.ListPreference", "androidx.preference.MultiSelectListPreference"] {
            for descriptor in ["([Ljava/lang/CharSequence;)V", "([Ljava/lang/String;)V"] {
                register("\(owner).setEntries\(descriptor)") { vm, args in
                    pref(vm, args, "ListPreference.setEntries")?.entries = stringArray(vm, vm.handle(args, 1))
                    return .void
                }
                register("\(owner).setEntryValues\(descriptor)") { vm, args in
                    pref(vm, args, "ListPreference.setEntryValues")?.entryValues = stringArray(vm, vm.handle(args, 1))
                    return .void
                }
            }
            register("\(owner).setEntries(I)V") { _, _ in .void }
            register("\(owner).setEntryValues(I)V") { _, _ in .void }
            register("\(owner).getEntries()[Ljava/lang/CharSequence;") { vm, args in
                let entries = pref(vm, args, "ListPreference.getEntries")?.entries ?? []
                let words = entries.map { vm.stringHandle($0) }
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/CharSequence;", words: words))))
            }
            register("\(owner).getEntryValues()[Ljava/lang/CharSequence;") { vm, args in
                let values = pref(vm, args, "ListPreference.getEntryValues")?.entryValues ?? []
                let words = values.map { vm.stringHandle($0) }
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/CharSequence;", words: words))))
            }
        }
        register("androidx.preference.ListPreference.setValue(Ljava/lang/String;)V") { vm, args in
            pref(vm, args, "ListPreference.setValue")?.value = vm.handle(args, 1)
            return .void
        }
        register("androidx.preference.ListPreference.getValue()Ljava/lang/String;") { vm, args in
            .object(pref(vm, args, "ListPreference.getValue")?.value ?? 0)
        }
        register("androidx.preference.ListPreference.setValueIndex(I)V") { vm, args in
            guard let node = pref(vm, args, "ListPreference.setValueIndex") else { return .void }
            let index = Int(vm.int(args, 1))
            if node.entryValues.indices.contains(index) {
                node.value = vm.stringHandle(node.entryValues[index])
            } else {
                node.value = 0
            }
            return .void
        }
        register("androidx.preference.ListPreference.getEntry()Ljava/lang/CharSequence;") { vm, args in
            guard let node = pref(vm, args, "ListPreference.getEntry") else { return .object(0) }
            let selected = vm.string(at: node.value)
            let index = selected.flatMap { node.entryValues.firstIndex(of: $0) }
            if let index, node.entries.indices.contains(index) {
                return .object(vm.stringHandle(node.entries[index]))
            }
            return .object(0)
        }
        register("androidx.preference.ListPreference.findIndexOfValue(Ljava/lang/String;)I") { vm, args in
            guard let node = pref(vm, args, "ListPreference.findIndexOfValue") else { return .int(-1) }
            return .int(Int32(node.entryValues.firstIndex(of: vm.text(args, 1)) ?? -1))
        }
        register("androidx.preference.MultiSelectListPreference.setValues(Ljava/util/Set;)V") { vm, args in
            guard let node = pref(vm, args, "MultiSelectListPreference.setValues") else { return .void }
            node.selectedValues = (vm.elements(of: vm.handle(args, 1)) ?? []).compactMap { vm.string(at: $0) }
            return .void
        }
        register("androidx.preference.MultiSelectListPreference.getValues()Ljava/util/Set;") { vm, args in
            let values = pref(vm, args, "MultiSelectListPreference.getValues")?.selectedValues ?? []
            return .object(vm.listHandle(values.map { vm.stringHandle($0) }, className: "java.util.LinkedHashSet"))
        }
        register("androidx.preference.EditTextPreference.setText(Ljava/lang/String;)V") { vm, args in
            pref(vm, args, "EditTextPreference.setText")?.text = vm.string(at: vm.handle(args, 1))
            return .void
        }
        register("androidx.preference.EditTextPreference.getText()Ljava/lang/String;") { vm, args in
            guard let text = pref(vm, args, "EditTextPreference.getText")?.text else { return .object(0) }
            return .object(vm.stringHandle(text))
        }
        register("androidx.preference.PreferenceManager.getDefaultSharedPreferences(Landroid/content/Context;)Landroid/content/SharedPreferences;") { vm, _ in
            .object(vm.sharedPreferences(named: "default_preferences"))
        }
        register("android.widget.Toast.makeText(Landroid/content/Context;Ljava/lang/CharSequence;I)Landroid/widget/Toast;") { vm, _ in
            .object(vm.allocateForeign("android.widget.Toast", NSNull()))
        }
        register("android.widget.Toast.makeText(Landroid/content/Context;II)Landroid/widget/Toast;") { vm, _ in
            .object(vm.allocateForeign("android.widget.Toast", NSNull()))
        }
        register("android.widget.Toast.show()V") { _, _ in .void }
        register("android.widget.Toast.setGravity(I)V") { _, _ in .void }
        register("android.widget.Toast.setText(Ljava/lang/CharSequence;)V") { _, _ in .void }
    }

    // MARK: - Reading and saving a source's preference screen

    func sourcePreferenceScreen(_ source: UInt32) -> (screen: UInt32, preferences: UInt32)? {
        guard responds(to: "setupPreferenceScreen", descriptor: "(Landroidx/preference/PreferenceScreen;)V", on: source) else {
            return nil
        }
        let screen = allocateForeign("androidx.preference.PreferenceScreen", NativePreference(kind: .screen))
        let screenPayload = payload(at: screen, as: NativePreference.self)
        screenPayload?.context = applicationContext()
        if let outcome = try? call(
            method: "getSourcePreferences",
            descriptor: "()Landroid/content/SharedPreferences;",
            on: source
        ), case .object(let preferences) = outcome.value, preferences != 0 {
            screenPayload?.sharedPreferences = preferences
        } else {
            screenPayload?.sharedPreferences = sharedPreferences(named: sourcePreferenceKey(source))
        }
        let context = applicationContext()
        let manager = allocateForeign(
            "androidx.preference.PreferenceManager",
            NativePreferenceManager(
                sharedPreferences: screenPayload?.sharedPreferences ?? 0,
                context: context
            )
        )
        screenPayload?.manager = manager
        screenPayload?.context = context
        guard let outcome = try? call(
            method: "setupPreferenceScreen",
            descriptor: "(Landroidx/preference/PreferenceScreen;)V",
            on: source,
            arguments: [.object(screen)]
        ) else { return nil }
        _ = outcome
        return (screen, screenPayload?.sharedPreferences ?? 0)
    }

    func readSourcePreferences(_ source: UInt32) -> [SourcePreference] {
        guard let built = sourcePreferenceScreen(source),
              let root = payload(at: built.screen, as: NativePreference.self) else { return [] }
        var rows: [SourcePreference] = []
        func visit(_ handle: UInt32) {
            guard let node = payload(at: handle, as: NativePreference.self) else { return }
            if node.kind == .screen || node.kind == .category || node.kind == .plain {
                for child in node.children { visit(child) }
                return
            }
            guard node.visible, !node.key.isEmpty else { return }
            let preferences = payload(at: node.sharedPreferences, as: NativePreferences.self)
                ?? payload(at: built.preferences, as: NativePreferences.self)
            let title = node.title ?? node.key
            let summary: String?
            switch node.kind {
            case .list:
                let selected = preferences?.strings[node.key]
                    ?? string(at: node.value)
                    ?? string(at: node.defaultValue)
                let label = selected.flatMap { value in
                    node.entryValues.firstIndex(of: value).flatMap { index in
                        node.entries.indices.contains(index) ? node.entries[index] : nil
                    }
                }
                summary = node.summary?.replacingOccurrences(of: "%s", with: label ?? selected ?? "")
                rows.append(SourcePreference(
                    type: "list",
                    key: node.key,
                    title: title,
                    summary: summary,
                    enabled: node.enabled,
                    entries: node.entries,
                    entryValues: node.entryValues,
                    value: selected
                ))
            case .multiSelect:
                let selected = preferences?.stringSets[node.key] ?? node.selectedValues
                rows.append(SourcePreference(
                    type: "multiSelect",
                    key: node.key,
                    title: title,
                    summary: node.summary,
                    enabled: node.enabled,
                    entries: node.entries,
                    entryValues: node.entryValues,
                    values: selected
                ))
            case .switchPreference, .checkBox:
                let value: Bool
                if node.persistent, let stored = preferences?.booleans[node.key] {
                    value = stored
                } else if let checked = node.checked {
                    value = checked
                } else if let box = payload(at: node.defaultValue, as: NativeBox.self) {
                    value = box.bits != 0
                } else if let enumerator = payload(at: node.defaultValue, as: NativeEnum.self) {
                    value = enumerator.name.uppercased() == "TRUE"
                } else {
                    value = false
                }
                rows.append(SourcePreference(
                    type: node.kind == .checkBox ? "checkbox" : "switch",
                    key: node.key,
                    title: title,
                    summary: node.summary,
                    enabled: node.enabled,
                    checked: value
                ))
            case .editText:
                let value = preferences?.strings[node.key]
                    ?? node.text
                    ?? string(at: node.value)
                    ?? string(at: node.defaultValue)
                rows.append(SourcePreference(
                    type: "text",
                    key: node.key,
                    title: title,
                    summary: node.summary,
                    enabled: node.enabled,
                    value: value
                ))
            default:
                break
            }
        }
        for child in root.children { visit(child) }
        return rows
    }

    func writeSourcePreference(_ source: UInt32, key: String, value: String) throws -> [SourcePreference] {
        guard let built = sourcePreferenceScreen(source),
              let root = payload(at: built.screen, as: NativePreference.self) else {
            throw InterpreterError.malformed("The extension has no settings screen.")
        }
        func find(_ handle: UInt32) -> (UInt32, NativePreference)? {
            guard let node = payload(at: handle, as: NativePreference.self) else { return nil }
            if node.key == key { return (handle, node) }
            for child in node.children {
                if let found = find(child) { return found }
            }
            return nil
        }
        let located = find(built.screen)
            ?? root.children.lazy.compactMap({ find($0) }).first
        guard let (preferenceHandle, node) = located else {
            throw InterpreterError.malformed("The extension has no setting '\(key)'.")
        }
        let preferences = payload(at: node.sharedPreferences, as: NativePreferences.self)
            ?? payload(at: built.preferences, as: NativePreferences.self)
        guard let preferences else {
            throw InterpreterError.malformed("The setting has no preference store.")
        }
        if node.enabled, node.changeListener != 0 {
            let newValue: UInt32
            switch node.kind {
            case .switchPreference, .checkBox:
                newValue = boxedBoolean(value == "true")
            case .multiSelect:
                newValue = listHandle(decodedStringList(value).map { stringHandle($0) }, className: "java.util.LinkedHashSet")
            default:
                newValue = stringHandle(value)
            }
            if let listenerResult = try? call(
                method: "onPreferenceChange",
                descriptor: "(Landroidx/preference/Preference;Ljava/lang/Object;)Z",
                on: node.changeListener,
                arguments: [.object(preferenceHandle), .object(newValue)]
            ), case .int(0) = listenerResult.value {
                return readSourcePreferences(source)
            }
        }
        switch node.kind {
        case .switchPreference, .checkBox:
            preferences.booleans[key] = value == "true"
        case .multiSelect:
            preferences.stringSets[key] = decodedStringList(value)
        default:
            preferences.strings[key] = value
        }
        InterpreterPreferenceStore.shared.save(preferences)
        return readSourcePreferences(source)
    }

    private func decodedStringList(_ text: String) -> [String] {
        if let data = text.data(using: .utf8),
           let items = try? JSONDecoder().decode([String].self, from: data) {
            return items
        }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
