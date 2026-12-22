import Foundation
import WebKit

/// The scripts extensions' web views put in pages for Android's WebView support library: message
/// bridges (`WebViewCompat.addWebMessageListener`), scripts limited to some origins, and request
/// headers for some origins (`Profile.addCustomHeader`). Origin rules are Android's: `*`, or a
/// scheme, a host (`*.` for its subdomains) and a port. Nothing here adds globals to the page.
nonisolated enum HostPageScripts {
    /// A script world: `""` is the page's own.
    @MainActor
    static func world(_ name: String) -> WKContentWorld {
        name.isEmpty ? .page : .world(name: name)
    }

    /// `window.<name>` in one world: `postMessage` goes to the app (`nobuMessage`), replies come
    /// back through `__nobuReceive` as `message` events.
    static func bridge(name: String, rules: [String]) -> String {
        bridgeTemplate + "(\(originRules), \(decode), \(json(name)), \(json(rules)));"
    }

    /// A document script that runs only where its origin rules allow.
    static func guarded(_ source: String, rules: [String]) -> String {
        if rules.isEmpty || rules.contains("*") { return source }
        return "if (\(originRules)(\(json(rules)), location.href)) {\n" + source + "\n}"
    }

    /// Adds headers to the page's fetch and XMLHttpRequest calls to matching origins.
    static func headers(_ headers: [[String: Any]]) -> String {
        headerTemplate + "(\(originRules), \(json(headers)));"
    }

    /// Runs a reply in a bridge's frame and world.
    static func reply(object: String, type: Int, data: String) -> String {
        """
        (function () {
            var bridge = window[\(json(object))];
            if (bridge && bridge.__nobuReceive) bridge.__nobuReceive(\(type), \(json(data)));
        })();
        void 0;
        """
    }

    /// WebViewCompat.postWebMessage: a `message` event on the main frame's window.
    static func postMessage(type: Int, data: String, targetOrigin: String) -> String {
        """
        (function (decode, type, data, target) {
            if (target.slice(-1) === '/') target = target.slice(0, -1);
            if (target !== '*' && target !== '' && target !== location.origin) return;
            window.dispatchEvent(new MessageEvent('message', { data: decode(type, data), origin: '' }));
        })(\(decode), \(type), \(json(data)), \(json(targetOrigin)));
        void 0;
        """
    }

    /// Whether an address is allowed by Android origin rules, as `originRules` decides in pages.
    static func originAllowed(_ rules: [String], _ url: URL) -> Bool {
        if rules.isEmpty || rules.contains("*") { return true }
        guard let scheme = url.scheme?.lowercased() else { return false }
        let defaults = ["http": 80, "https": 443, "ws": 80, "wss": 443]
        let port = url.port ?? defaults[scheme]
        let host = url.host()?.lowercased() ?? ""
        return rules.contains { rule in
            guard let separator = rule.range(of: "://"), rule[..<separator.lowerBound].lowercased() == scheme else { return false }
            var rest = String(rule[separator.upperBound...])
            if rest.hasSuffix("/") { rest.removeLast() }
            if rest.isEmpty { return true }
            let subdomains = rest.hasPrefix("*.")
            if subdomains { rest.removeFirst(2) }
            var ruleHost = rest
            var rulePort = defaults[scheme]
            if let colon = rest.lastIndex(of: ":"), let number = Int(rest[rest.index(after: colon)...]) {
                ruleHost = String(rest[..<colon])
                rulePort = number
            }
            guard rulePort == port else { return false }
            ruleHost = ruleHost.lowercased()
            return subdomains ? host.hasSuffix("." + ruleHost) : host == ruleHost
        }
    }

    /// JSON text for a script: a string, an array or an object.
    static func json(_ value: Any) -> String {
        // Wrapped in an array so any value is checked first (JSONSerialization throws Objective-C
        // exceptions for what it can't write), then unwrapped.
        let wrapped: [Any] = [value]
        guard JSONSerialization.isValidJSONObject(wrapped),
              let data = try? JSONSerialization.data(withJSONObject: wrapped),
              let text = String(bytes: data, encoding: .utf8) else { return "null" }
        return String(text.dropFirst().dropLast())
    }

    // MARK: - Page code

    /// `function (rules, address)`: whether the rules allow the address.
    private static let originRules = #"""
    (function (rules, address) {
        if (!rules.length || rules.indexOf('*') >= 0) return true;
        var url;
        try { url = new URL(address); } catch (e) { return false; }
        var scheme = url.protocol.slice(0, -1).toLowerCase();
        var defaults = { http: '80', https: '443', ws: '80', wss: '443' };
        var port = url.port || defaults[scheme] || '';
        var host = url.hostname.toLowerCase();
        return rules.some(function (rule) {
            var match = /^([a-z][a-z0-9+.-]*):\/\/(\*\.)?([^\/:]*)(?::(\d+))?\/?$/i.exec(rule);
            if (!match || match[1].toLowerCase() !== scheme) return false;
            if (!match[3]) return !match[2];
            if ((match[4] || defaults[scheme] || '') !== port) return false;
            var ruleHost = match[3].toLowerCase();
            return match[2] ? host.slice(-(ruleHost.length + 1)) === '.' + ruleHost : host === ruleHost;
        });
    })
    """#

    /// `function (type, data)`: a message's data, with binary (type 1) from Base64 to an ArrayBuffer.
    private static let decode = #"""
    (function (type, data) {
        if (type !== 1) return data;
        var text = atob(data), bytes = new Uint8Array(text.length);
        for (var i = 0; i < text.length; i++) bytes[i] = text.charCodeAt(i);
        return bytes.buffer;
    })
    """#

    private static let bridgeTemplate = #"""
    (function (allowed, decode, name, rules) {
        if (!allowed(rules, location.href)) return;
        var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nobuMessage;
        if (!handler) return;
        var listeners = [];
        function encode(buffer) {
            var bytes = new Uint8Array(buffer), text = '';
            for (var i = 0; i < bytes.length; i += 0x8000) {
                text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
            }
            return btoa(text);
        }
        var bridge = {
            onmessage: null,
            postMessage: function (message) {
                if (message instanceof ArrayBuffer) {
                    handler.postMessage({ object: name, type: 1, data: encode(message) });
                } else {
                    handler.postMessage({ object: name, type: 0, data: String(message) });
                }
            },
            addEventListener: function (type, listener) {
                if (type === 'message' && typeof listener === 'function' && listeners.indexOf(listener) < 0) listeners.push(listener);
            },
            removeEventListener: function (type, listener) {
                var index = listeners.indexOf(listener);
                if (type === 'message' && index >= 0) listeners.splice(index, 1);
            }
        };
        Object.defineProperty(bridge, '__nobuReceive', {
            value: function (type, data) {
                var event = new MessageEvent('message', { data: decode(type, data) });
                listeners.slice().forEach(function (listener) {
                    try { listener.call(bridge, event); } catch (e) { console.error(e); }
                });
                if (typeof bridge.onmessage === 'function') {
                    try { bridge.onmessage(event); } catch (e) { console.error(e); }
                }
            }
        });
        window[name] = bridge;
    })
    """#

    private static let headerTemplate = #"""
    (function (allowed, headers) {
        function extra(address) {
            var url;
            try { url = new URL(address, document.baseURI).href; } catch (e) { return []; }
            return headers.filter(function (header) { return allowed(header.rules, url); });
        }
        var originalFetch = window.fetch;
        if (originalFetch) {
            window.fetch = function (input, options) {
                try {
                    var request = new Request(input, options);
                    var add = extra(request.url);
                    if (add.length) {
                        add.forEach(function (header) {
                            if (!request.headers.has(header.name)) request.headers.set(header.name, header.value);
                        });
                        return originalFetch.call(this, request);
                    }
                } catch (e) {}
                return originalFetch.apply(this, arguments);
            };
        }
        var open = XMLHttpRequest.prototype.open;
        var send = XMLHttpRequest.prototype.send;
        var setHeader = XMLHttpRequest.prototype.setRequestHeader;
        XMLHttpRequest.prototype.open = function (method, address) {
            this.__nobuHeaders = { url: address, names: {} };
            return open.apply(this, arguments);
        };
        XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
            if (this.__nobuHeaders) this.__nobuHeaders.names[String(name).toLowerCase()] = true;
            return setHeader.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function () {
            var state = this.__nobuHeaders, request = this;
            if (state) {
                extra(state.url).forEach(function (header) {
                    if (!state.names[header.name.toLowerCase()]) {
                        try { setHeader.call(request, header.name, header.value); } catch (e) {}
                    }
                });
            }
            return send.apply(this, arguments);
        };
    })
    """#
}
