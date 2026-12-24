//
//  WebPageBridge.swift
//  Yomu
//
//  A page an extension opened, run for real: its scripts execute in the app's own browser
//  view, its Java interfaces hear what the page sends them, and the interpreter reads the
//  answers. This is what a source that signs its requests with the site's own JavaScript
//  needs — MangaFire's keys are only ever in that script.
//

import Foundation

/// What a page sent to one of the Java interfaces it was given.
struct WebPageEvent {
    /// The name the extension registered the interface under.
    var interface: String
    /// The method the page called on it.
    var method: String
    /// The call's arguments as JSON text, an array: `["{…}"]`.
    var arguments: String

    /// The one argument a page hands a listener, as the JSON text of the value itself: a script
    /// that calls `bridge.postMessage(JSON.stringify({…}))` gives the listener that text.
    func argumentsText(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let first = items.first
        else { return json }
        if let text = first as? String { return text }
        guard JSONSerialization.isValidJSONObject(first),
              let encoded = try? JSONSerialization.data(withJSONObject: first, options: [.fragmentsAllowed]),
              let text = String(data: encoded, encoding: .utf8)
        else { return "null" }
        return text
    }
}

/// A live page, as the app's browser view runs one.
protocol LiveWebPage: AnyObject {
    /// Loads markup the extension built, based at an address, with the interfaces it wants.
    func loadHTML(_ html: String, base: String, userAgent: String, interfaces: [String])
    /// Loads an address for real.
    func loadAddress(_ address: String, userAgent: String, interfaces: [String])
    /// Runs a script in the page and answers as Android's evaluateJavascript does: the value
    /// as JSON text, `null` when it threw.
    func evaluate(_ script: String) -> String
    /// The page's title and markup, for the reads extensions do after a load.
    func title() -> String
    func html() -> String
    /// The events the page has sent since the last call, oldest first.
    func drainEvents() -> [WebPageEvent]
    /// Waits for the page to settle: loading done and quiet, or the time is up.
    func settle(timeout: TimeInterval)
    func stop()
}
