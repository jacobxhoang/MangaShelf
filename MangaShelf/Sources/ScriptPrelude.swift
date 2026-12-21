//
//  ScriptPrelude.swift
//  MangaShelf
//
//  The JavaScript that every on-device source runs inside: a fetch bridge, a
//  tolerant HTML parser, and a small CSS selector engine.
//

import Foundation

enum ScriptPrelude {
    static let javaScript = #"""
    // MangaShelf on-device source runtime.

    var __sources = Object.create(null);
    var __fetchCallbacks = Object.create(null);
    var __nextFetchID = 1;

    function __resolveFetch(id, status, body) {
      var callback = __fetchCallbacks[id];
      delete __fetchCallbacks[id];
      if (callback) callback(status, body);
    }

    function log() {
      var parts = [];
      for (var i = 0; i < arguments.length; i++) {
        var value = arguments[i];
        parts.push(typeof value === 'string' ? value : JSON.stringify(value));
      }
      try { __nativeLog(parts.join(' ')); } catch (error) {}
    }

    function fetchText(url, options) {
      options = options || {};
      return new Promise(function (resolve, reject) {
        var id = __nextFetchID++;
        __fetchCallbacks[id] = function (status, body) {
          if (status >= 200 && status < 300) resolve(body);
          else reject(new Error('HTTP ' + status + ' for ' + url));
        };
        try {
          __nativeFetch(String(url), options.method || 'GET', JSON.stringify(options.headers || {}), options.body || '', id);
        } catch (error) {
          delete __fetchCallbacks[id];
          reject(error);
        }
      });
    }

    function fetchJSON(url, options) {
      options = options || {};
      var headers = options.headers || {};
      if (!headers['Accept']) headers['Accept'] = 'application/json';
      return fetchText(url, { method: options.method, body: options.body, headers: headers })
        .then(function (text) { return JSON.parse(text); });
    }

    function decodeEntities(value) {
      return String(value)
        .replace(/&#x([0-9a-f]+);/gi, function (_, hex) { return String.fromCharCode(parseInt(hex, 16)); })
        .replace(/&#([0-9]+);/g, function (_, dec) { return String.fromCharCode(parseInt(dec, 10)); })
        .replace(/&nbsp;/g, ' ')
        .replace(/&amp;/g, '&')
        .replace(/&lt;/g, '<')
        .replace(/&gt;/g, '>')
        .replace(/&quot;/g, '"')
        .replace(/&#39;|&apos;/g, "'");
    }

    function absolute(base, href) {
      if (!href) return '';
      var value = String(href).trim();
      if (/^https?:\/\//i.test(value) || value.indexOf('data:') === 0) return value;
      if (value.indexOf('//') === 0) {
        var scheme = /^([a-z]+:)/i.exec(base || '');
        return (scheme ? scheme[1] : 'https:') + value;
      }
      if (!base) return value;
      var match = /^([a-z]+:\/\/[^\/]+)(\/.*)?$/i.exec(base);
      var origin = match ? match[1] : '';
      var path = match ? (match[2] || '/') : '/';
      path = path.split('?')[0].split('#')[0];
      if (value.charAt(0) === '/') return origin + value;
      if (value.charAt(0) === '?') return origin + path + value;
      if (value.charAt(0) === '#') return origin + path + value;
      return origin + path.slice(0, path.lastIndexOf('/') + 1) + value;
    }

    var VOID_TAGS = { area: 1, base: 1, br: 1, col: 1, embed: 1, hr: 1, img: 1, input: 1, link: 1, meta: 1, param: 1, source: 1, track: 1, wbr: 1 };

    function Element(tag, attributes, parent) {
      this.tag = tag;
      this.attributes = attributes || {};
      this.parent = parent || null;
      this.children = [];
      this.textValue = null;
    }

    Element.prototype.text = function () {
      if (this.textValue !== null) return decodeEntities(this.textValue).replace(/\s+/g, ' ').trim();
      var out = '';
      for (var i = 0; i < this.children.length; i++) out += this.children[i].text();
      return out.replace(/\s+/g, ' ').trim();
    };

    Element.prototype.attr = function (name) {
      var value = this.attributes[String(name).toLowerCase()];
      return value === undefined ? null : decodeEntities(value);
    };

    Element.prototype.select = function (selector) { return selectWithin(this, selector); };

    Element.prototype.selectOne = function (selector) {
      var found = this.select(selector);
      return found.length ? found[0] : null;
    };

    function parseAttrs(text) {
      var attrs = {};
      var pattern = /([a-zA-Z0-9_:@.-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?/g;
      var match;
      while ((match = pattern.exec(text)) !== null) {
        var name = match[1].toLowerCase();
        var value = match[2] !== undefined ? match[2] : match[3] !== undefined ? match[3] : match[4] !== undefined ? match[4] : '';
        attrs[name] = value;
      }
      return attrs;
    }

    function parse(html) {
      html = String(html == null ? '' : html);
      var root = new Element('#root', {}, null);
      var current = root;
      var index = 0;

      function pushText(text) {
        if (!text) return;
        var node = new Element('#text', {}, current);
        node.textValue = text;
        current.children.push(node);
      }

      while (index < html.length) {
        var lt = html.indexOf('<', index);
        if (lt === -1) { pushText(html.slice(index)); break; }
        if (lt > index) pushText(html.slice(index, lt));

        if (html.substr(lt, 4) === '<!--') {
          var commentEnd = html.indexOf('-->', lt + 4);
          index = commentEnd === -1 ? html.length : commentEnd + 3;
          continue;
        }
        if (html.charAt(lt + 1) === '!' || html.charAt(lt + 1) === '?') {
          var declarationEnd = html.indexOf('>', lt);
          index = declarationEnd === -1 ? html.length : declarationEnd + 1;
          continue;
        }

        var gt = html.indexOf('>', lt);
        if (gt === -1) { pushText(html.slice(lt)); break; }

        var raw = html.slice(lt + 1, gt);

        if (raw.charAt(0) === '/') {
          var closeName = raw.slice(1).replace(/\s+/g, '').toLowerCase();
          var node = current;
          while (node && node.tag !== closeName) node = node.parent;
          if (node && node.parent) current = node.parent;
          index = gt + 1;
          continue;
        }

        var selfClosing = raw.charAt(raw.length - 1) === '/';
        if (selfClosing) raw = raw.slice(0, -1);

        var tagMatch = /^([a-zA-Z0-9:-]+)/.exec(raw);
        if (!tagMatch) { pushText(html.slice(lt, gt + 1)); index = gt + 1; continue; }

        var tag = tagMatch[1].toLowerCase();
        var element = new Element(tag, parseAttrs(raw.slice(tagMatch[1].length)), current);
        current.children.push(element);

        if (!selfClosing && !VOID_TAGS[tag]) {
          if (tag === 'script' || tag === 'style') {
            var closeAt = html.toLowerCase().indexOf('</' + tag, gt + 1);
            var stop = closeAt === -1 ? html.length : closeAt;
            if (stop > gt + 1) {
              var inner = new Element('#text', {}, element);
              inner.textValue = html.slice(gt + 1, stop);
              element.children.push(inner);
            }
            var afterClose = html.indexOf('>', stop);
            index = afterClose === -1 ? html.length : afterClose + 1;
            continue;
          }
          current = element;
        }

        index = gt + 1;
      }

      return root;
    }

    function hasClass(element, name) {
      var classes = (element.attributes['class'] || '').split(/\s+/);
      return classes.indexOf(name) !== -1;
    }

    function parseCompound(text) {
      var compound = { tag: null, id: null, classes: [], attrs: [] };
      var rest = text;

      var tagMatch = /^([a-zA-Z0-9_-]+|\*)/.exec(rest);
      if (tagMatch) {
        compound.tag = tagMatch[1].toLowerCase();
        rest = rest.slice(tagMatch[1].length);
      }

      while (rest.length) {
        if (rest.charAt(0) === '.') {
          var cls = /^\.([a-zA-Z0-9_-]+)/.exec(rest);
          if (!cls) break;
          compound.classes.push(cls[1]);
          rest = rest.slice(cls[0].length);
        } else if (rest.charAt(0) === '#') {
          var idMatch = /^#([a-zA-Z0-9_-]+)/.exec(rest);
          if (!idMatch) break;
          compound.id = idMatch[1];
          rest = rest.slice(idMatch[0].length);
        } else if (rest.charAt(0) === '[') {
          var end = rest.indexOf(']');
          if (end === -1) break;
          var body = rest.slice(1, end);
          var equals = body.indexOf('=');
          if (equals === -1) {
            compound.attrs.push({ name: body.trim().toLowerCase() });
          } else {
            compound.attrs.push({
              name: body.slice(0, equals).trim().toLowerCase(),
              value: body.slice(equals + 1).trim().replace(/^["']|["']$/g, '')
            });
          }
          rest = rest.slice(end + 1);
        } else {
          break;
        }
      }

      return compound;
    }

    function parseGroup(text) {
      var parts = [];
      var combinator = ' ';
      var buffer = '';

      for (var i = 0; i < text.length; i++) {
        var ch = text.charAt(i);
        if (ch === '>') {
          if (buffer.trim()) parts.push({ compound: parseCompound(buffer.trim()), combinator: combinator });
          buffer = '';
          combinator = '>';
          continue;
        }
        if (/\s/.test(ch)) {
          if (buffer.trim()) {
            parts.push({ compound: parseCompound(buffer.trim()), combinator: combinator });
            buffer = '';
            combinator = ' ';
          }
          continue;
        }
        buffer += ch;
      }

      if (buffer.trim()) parts.push({ compound: parseCompound(buffer.trim()), combinator: combinator });
      return parts;
    }

    function matchesCompound(element, compound) {
      if (!element || element.tag === '#text' || element.tag === '#root') return false;
      if (compound.tag && compound.tag !== '*' && element.tag !== compound.tag) return false;
      if (compound.id && element.attributes['id'] !== compound.id) return false;
      for (var i = 0; i < compound.classes.length; i++) {
        if (!hasClass(element, compound.classes[i])) return false;
      }
      for (var j = 0; j < compound.attrs.length; j++) {
        var want = compound.attrs[j];
        var value = element.attributes[want.name];
        if (value === undefined) return false;
        if (want.value !== undefined && value !== want.value) return false;
      }
      return true;
    }

    function matchesChain(element, parts, index) {
      if (index === 0) return true;
      if (parts[index].combinator === '>') {
        var parent = element.parent;
        return !!parent && matchesCompound(parent, parts[index - 1].compound) && matchesChain(parent, parts, index - 1);
      }
      var ancestor = element.parent;
      while (ancestor) {
        if (matchesCompound(ancestor, parts[index - 1].compound) && matchesChain(ancestor, parts, index - 1)) return true;
        ancestor = ancestor.parent;
      }
      return false;
    }

    function descendants(element, out) {
      out = out || [];
      for (var i = 0; i < element.children.length; i++) {
        var child = element.children[i];
        if (child.tag !== '#text') {
          out.push(child);
          descendants(child, out);
        }
      }
      return out;
    }

    function selectWithin(root, selector) {
      var groups = String(selector).split(',');
      var results = [];
      var pool = descendants(root);

      for (var g = 0; g < groups.length; g++) {
        var group = groups[g].trim();
        if (!group) continue;
        var parts = parseGroup(group);
        if (!parts.length) continue;
        var last = parts.length - 1;
        for (var i = 0; i < pool.length; i++) {
          var element = pool[i];
          if (matchesCompound(element, parts[last].compound) && matchesChain(element, parts, last)) {
            if (results.indexOf(element) === -1) results.push(element);
          }
        }
      }

      return results;
    }

    function __invoke(id, functionName, argsJSON, requestID) {
      var finish = function (ok, payload) {
        try { __nativeDone(requestID, ok, payload); } catch (error) {}
      };

      var src = __sources[id];
      if (!src) { finish(false, 'Unknown source "' + id + '".'); return; }

      var fn = src[functionName];
      if (typeof fn !== 'function') { finish(false, 'The source has no ' + functionName + '() function.'); return; }

      var args = [];
      try { args = JSON.parse(argsJSON || '[]'); } catch (error) {}

      Promise.resolve()
        .then(function () { return fn.apply(src, args); })
        .then(function (value) {
          try { finish(true, JSON.stringify(value === undefined ? null : value)); }
          catch (error) { finish(false, 'The result could not be encoded as JSON.'); }
        })
        .catch(function (error) {
          finish(false, String((error && error.message) || error));
        });
    }
    """#
}
