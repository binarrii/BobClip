import Foundation

/// Pure Swift string literals containing clean-room JavaScriptCore environment shims
/// (avoiding `Bundle.module` for static library compatibility).
enum JSShimScripts {
    static let bootstrapScript: String = #"""
(function(global) {
    'use strict';

    // 1. Global aliases
    global.window = global;
    global.self = global;
    global.global = global;

    // 2. Console routed to ActionHostProviding.logMessage
    global.console = {
        log: function() { __bobclip_log("info", Array.prototype.slice.call(arguments).map(formatLogArg).join(" ")); },
        info: function() { __bobclip_log("info", Array.prototype.slice.call(arguments).map(formatLogArg).join(" ")); },
        warn: function() { __bobclip_log("warn", Array.prototype.slice.call(arguments).map(formatLogArg).join(" ")); },
        error: function() { __bobclip_log("error", Array.prototype.slice.call(arguments).map(formatLogArg).join(" ")); },
        debug: function() { __bobclip_log("debug", Array.prototype.slice.call(arguments).map(formatLogArg).join(" ")); }
    };

    function formatLogArg(arg) {
        if (typeof arg === "string") return arg;
        if (arg === null) return "null";
        if (arg === undefined) return "undefined";
        if (arg instanceof Error) return arg.stack || (arg.name + ": " + arg.message);
        if (typeof arg === "object") {
            try { return JSON.stringify(arg); } catch (_) { return String(arg); }
        }
        return String(arg);
    }

    // 3. Timers & Microtasks
    var _nextTimerId = 1;
    var _activeTimers = Object.create(null);

    global.setTimeout = function(fn, delay) {
        var id = _nextTimerId++;
        var args = Array.prototype.slice.call(arguments, 2);
        var ms = Math.max(0, Number(delay) || 0);
        _activeTimers[id] = true;
        __bobclip_scheduleTimer(id, ms, false, function() {
            if (!_activeTimers[id]) return;
            delete _activeTimers[id];
            if (typeof fn === "function") {
                fn.apply(undefined, args);
            }
        });
        return id;
    };

    global.clearTimeout = function(id) {
        delete _activeTimers[id];
        __bobclip_cancelTimer(Number(id) || 0);
    };

    global.setInterval = function(fn, delay) {
        var id = _nextTimerId++;
        var args = Array.prototype.slice.call(arguments, 2);
        var ms = Math.max(10, Number(delay) || 10);
        _activeTimers[id] = true;
        __bobclip_scheduleTimer(id, ms, true, function() {
            if (!_activeTimers[id]) return;
            if (typeof fn === "function") {
                fn.apply(undefined, args);
            }
        });
        return id;
    };

    global.clearInterval = function(id) {
        delete _activeTimers[id];
        __bobclip_cancelTimer(Number(id) || 0);
    };

    global.queueMicrotask = function(fn) {
        Promise.resolve().then(fn);
    };

    global.sleep = function(ms) {
        return new Promise(function(resolve) {
            global.setTimeout(resolve, Math.max(0, Number(ms) || 0));
        });
    };

    // 4. btoa & atob (Latin1 Base64)
    var _b64Chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    global.btoa = function(str) {
        var input = String(str);
        for (var i = 0; i < input.length; i++) {
            if (input.charCodeAt(i) > 0xFF) {
                throw new Error("InvalidCharacterError: String contains characters outside Latin1 range.");
            }
        }
        var out = "";
        for (var i = 0; i < input.length; i += 3) {
            var b1 = input.charCodeAt(i);
            var hasB2 = (i + 1) < input.length;
            var hasB3 = (i + 2) < input.length;
            var b2 = hasB2 ? input.charCodeAt(i + 1) : 0;
            var b3 = hasB3 ? input.charCodeAt(i + 2) : 0;
            var triplet = (b1 << 16) | (b2 << 8) | b3;
            out += _b64Chars.charAt((triplet >> 18) & 0x3F);
            out += _b64Chars.charAt((triplet >> 12) & 0x3F);
            out += hasB2 ? _b64Chars.charAt((triplet >> 6) & 0x3F) : "=";
            out += hasB3 ? _b64Chars.charAt(triplet & 0x3F) : "=";
        }
        return out;
    };

    global.atob = function(b64) {
        var clean = String(b64).replace(/[\t\n\f\r ]+/g, "");
        if (clean.length % 4 === 1) {
            throw new Error("InvalidCharacterError: The string to be decoded is not correctly encoded.");
        }
        if (clean.length % 4 !== 0) {
            while (clean.length % 4 !== 0) clean += "=";
        }
        var out = "";
        for (var i = 0; i < clean.length; i += 4) {
            var c1 = _b64Chars.indexOf(clean.charAt(i));
            var c2 = _b64Chars.indexOf(clean.charAt(i + 1));
            var ch3 = clean.charAt(i + 2);
            var ch4 = clean.charAt(i + 3);
            var c3 = ch3 === "=" ? 0 : _b64Chars.indexOf(ch3);
            var c4 = ch4 === "=" ? 0 : _b64Chars.indexOf(ch4);
            if (c1 < 0 || c2 < 0 || (ch3 !== "=" && c3 < 0) || (ch4 !== "=" && c4 < 0)) {
                throw new Error("InvalidCharacterError: Invalid base64 character.");
            }
            var triplet = (c1 << 18) | (c2 << 12) | (c3 << 6) | c4;
            out += String.fromCharCode((triplet >> 16) & 0xFF);
            if (ch3 !== "=") out += String.fromCharCode((triplet >> 8) & 0xFF);
            if (ch4 !== "=") out += String.fromCharCode(triplet & 0xFF);
        }
        return out;
    };

    // 5. TextEncoder & TextDecoder
    function encodeUTF8(str) {
        var bytes = [];
        for (var i = 0; i < str.length; i++) {
            var code = str.charCodeAt(i);
            if (code < 0x80) {
                bytes.push(code);
            } else if (code < 0x800) {
                bytes.push(0xC0 | (code >> 6), 0x80 | (code & 0x3F));
            } else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < str.length) {
                var next = str.charCodeAt(i + 1);
                if (next >= 0xDC00 && next <= 0xDFFF) {
                    var cp = 0x10000 + (((code - 0xD800) << 10) | (next - 0xDC00));
                    bytes.push(
                        0xF0 | (cp >> 18),
                        0x80 | ((cp >> 12) & 0x3F),
                        0x80 | ((cp >> 6) & 0x3F),
                        0x80 | (cp & 0x3F)
                    );
                    i++;
                } else {
                    bytes.push(0xEF, 0xBF, 0xBD);
                }
            } else {
                bytes.push(0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
            }
        }
        return new Uint8Array(bytes);
    }

    function decodeUTF8(bytes, fatal) {
        var out = "";
        var i = 0;
        while (i < bytes.length) {
            var b1 = bytes[i];
            if (b1 < 0x80) {
                out += String.fromCharCode(b1);
                i++;
            } else if ((b1 & 0xE0) === 0xC0 && i + 1 < bytes.length) {
                var b2 = bytes[i + 1];
                if ((b2 & 0xC0) !== 0x80) {
                    if (fatal) throw new TypeError("Invalid UTF-8 sequence");
                    out += "\uFFFD"; i++; continue;
                }
                var cp = ((b1 & 0x1F) << 6) | (b2 & 0x3F);
                out += String.fromCharCode(cp);
                i += 2;
            } else if ((b1 & 0xF0) === 0xE0 && i + 2 < bytes.length) {
                var b2 = bytes[i + 1], b3 = bytes[i + 2];
                if ((b2 & 0xC0) !== 0x80 || (b3 & 0xC0) !== 0x80) {
                    if (fatal) throw new TypeError("Invalid UTF-8 sequence");
                    out += "\uFFFD"; i++; continue;
                }
                var cp = ((b1 & 0x0F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F);
                out += String.fromCharCode(cp);
                i += 3;
            } else if ((b1 & 0xF8) === 0xF0 && i + 3 < bytes.length) {
                var b2 = bytes[i + 1], b3 = bytes[i + 2], b4 = bytes[i + 3];
                if ((b2 & 0xC0) !== 0x80 || (b3 & 0xC0) !== 0x80 || (b4 & 0xC0) !== 0x80) {
                    if (fatal) throw new TypeError("Invalid UTF-8 sequence");
                    out += "\uFFFD"; i++; continue;
                }
                var cp = ((b1 & 0x07) << 18) | ((b2 & 0x3F) << 12) | ((b3 & 0x3F) << 6) | (b4 & 0x3F);
                cp -= 0x10000;
                out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
                i += 4;
            } else {
                if (fatal) throw new TypeError("Invalid UTF-8 sequence");
                out += "\uFFFD";
                i++;
            }
        }
        return out;
    }

    function toUint8Array(input) {
        if (!input) return new Uint8Array(0);
        if (input instanceof Uint8Array) return input;
        if (input instanceof ArrayBuffer) return new Uint8Array(input);
        if (ArrayBuffer.isView(input)) return new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
        return new Uint8Array(0);
    }

    class TextEncoder {
        get encoding() { return "utf-8"; }
        encode(input) {
            return encodeUTF8(input === undefined ? "" : String(input));
        }
        encodeInto(source, destination) {
            var encoded = this.encode(source);
            var len = Math.min(encoded.length, destination.length);
            destination.set(encoded.subarray(0, len));
            var decodedRead = decodeUTF8(encoded.subarray(0, len), false).length;
            return { read: decodedRead, written: len };
        }
    }

    class TextDecoder {
        constructor(label, options) {
            var norm = String(label || "utf-8").trim().toLowerCase();
            if (norm === "utf8") norm = "utf-8";
            if (norm === "latin1" || norm === "iso8859-1" || norm === "iso-8859-1" || norm === "windows-1252") norm = "iso-8859-1";
            this.encoding = norm;
            this.fatal = Boolean(options && options.fatal);
            this.ignoreBOM = Boolean(options && options.ignoreBOM);
        }
        decode(input) {
            var bytes = toUint8Array(input);
            if (this.encoding === "utf-8") {
                if (!this.ignoreBOM && bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
                    bytes = bytes.subarray(3);
                }
                return decodeUTF8(bytes, this.fatal);
            }
            if (this.encoding === "iso-8859-1" || this.encoding === "ascii") {
                var s = "";
                for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
                return s;
            }
            if (this.encoding === "utf-16le" || this.encoding === "utf-16") {
                var s = "";
                for (var i = 0; i + 1 < bytes.length; i += 2) {
                    s += String.fromCharCode(bytes[i] | (bytes[i + 1] << 8));
                }
                return s;
            }
            if (this.encoding === "utf-16be") {
                var s = "";
                for (var i = 0; i + 1 < bytes.length; i += 2) {
                    s += String.fromCharCode((bytes[i] << 8) | bytes[i + 1]);
                }
                return s;
            }
            return decodeUTF8(bytes, this.fatal);
        }
    }

    global.TextEncoder = TextEncoder;
    global.TextDecoder = TextDecoder;

    // 6. Buffer (utf8, hex, base64, base64url, ascii, latin1)
    function normalizeEncoding(enc) {
        var e = String(enc || "utf8").toLowerCase().replace(/[-_]/g, "");
        if (e === "utf8") return "utf8";
        if (e === "hex") return "hex";
        if (e === "base64") return "base64";
        if (e === "base64url") return "base64url";
        if (e === "ascii") return "ascii";
        if (e === "latin1" || e === "binary") return "latin1";
        throw new TypeError("Unknown encoding: " + enc);
    }

    function bytesFromString(str, encoding) {
        var enc = normalizeEncoding(encoding);
        if (enc === "utf8") {
            return encodeUTF8(str);
        }
        if (enc === "ascii" || enc === "latin1") {
            var arr = new Uint8Array(str.length);
            for (var i = 0; i < str.length; i++) arr[i] = str.charCodeAt(i) & 0xFF;
            return arr;
        }
        if (enc === "hex") {
            var clean = str.replace(/\s+/g, "");
            var len = Math.floor(clean.length / 2);
            var arr = new Uint8Array(len);
            for (var i = 0; i < len; i++) {
                var v = parseInt(clean.substr(i * 2, 2), 16);
                arr[i] = isNaN(v) ? 0 : v;
            }
            return arr;
        }
        if (enc === "base64" || enc === "base64url") {
            var b64 = str;
            if (enc === "base64url") {
                b64 = b64.replace(/-/g, "+").replace(/_/g, "/");
            }
            var bin = global.atob(b64);
            var arr = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i) & 0xFF;
            return arr;
        }
        return encodeUTF8(str);
    }

    function bytesToString(bytes, encoding) {
        var enc = normalizeEncoding(encoding);
        if (enc === "utf8") {
            return decodeUTF8(bytes, false);
        }
        if (enc === "ascii") {
            var out = "";
            for (var i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i] & 0x7F);
            return out;
        }
        if (enc === "latin1") {
            var out = "";
            for (var i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
            return out;
        }
        if (enc === "hex") {
            var out = "";
            for (var i = 0; i < bytes.length; i++) {
                var h = bytes[i].toString(16);
                out += (h.length === 1 ? "0" + h : h);
            }
            return out;
        }
        if (enc === "base64" || enc === "base64url") {
            var bin = "";
            for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
            var b64 = global.btoa(bin);
            if (enc === "base64url") {
                b64 = b64.replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
            }
            return b64;
        }
        return decodeUTF8(bytes, false);
    }

    class Buffer extends Uint8Array {
        static from(value, encodingOrOffset, length) {
            if (typeof value === "string") {
                var bytes = bytesFromString(value, encodingOrOffset || "utf8");
                return new Buffer(bytes);
            }
            if (value instanceof ArrayBuffer) {
                var offset = Number(encodingOrOffset) || 0;
                var len = length !== undefined ? Number(length) : (value.byteLength - offset);
                return new Buffer(new Uint8Array(value, offset, len));
            }
            if (ArrayBuffer.isView(value)) {
                return new Buffer(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
            }
            if (Array.isArray(value)) {
                return new Buffer(value);
            }
            if (value && value.type === "Buffer" && Array.isArray(value.data)) {
                return new Buffer(value.data);
            }
            throw new TypeError("First argument to Buffer.from must be a string, Buffer, ArrayBuffer, Array, or TypedArray.");
        }

        static alloc(size, fill, encoding) {
            var buf = new Buffer(Math.max(0, Number(size) || 0));
            if (fill !== undefined && buf.length > 0) {
                if (typeof fill === "number") {
                    buf.fill(fill & 0xFF);
                } else {
                    var fillBytes = typeof fill === "string" ? bytesFromString(fill, encoding || "utf8") : toUint8Array(fill);
                    if (fillBytes.length > 0) {
                        for (var i = 0; i < buf.length; i++) {
                            buf[i] = fillBytes[i % fillBytes.length];
                        }
                    }
                }
            }
            return buf;
        }

        static allocUnsafe(size) {
            return new Buffer(Math.max(0, Number(size) || 0));
        }

        static isBuffer(obj) {
            return obj instanceof Buffer;
        }

        static isEncoding(enc) {
            try { normalizeEncoding(enc); return true; } catch (_) { return false; }
        }

        static byteLength(str, encoding) {
            if (typeof str !== "string") {
                return toUint8Array(str).byteLength;
            }
            return bytesFromString(str, encoding || "utf8").length;
        }

        static concat(list, totalLength) {
            var arrays = list.map(function(item) { return toUint8Array(item); });
            var len = totalLength !== undefined ? Number(totalLength) : arrays.reduce(function(acc, a) { return acc + a.length; }, 0);
            var out = new Buffer(len);
            var offset = 0;
            for (var i = 0; i < arrays.length && offset < len; i++) {
                var chunk = arrays[i];
                var copyLen = Math.min(chunk.length, len - offset);
                out.set(chunk.subarray(0, copyLen), offset);
                offset += copyLen;
            }
            return out;
        }

        toString(encoding, start, end) {
            var s = start !== undefined ? Math.max(0, Number(start)) : 0;
            var e = end !== undefined ? Math.min(this.length, Number(end)) : this.length;
            if (e <= s) return "";
            return bytesToString(this.subarray(s, e), encoding || "utf8");
        }

        toJSON() {
            return { type: "Buffer", data: Array.prototype.slice.call(this) };
        }

        slice(start, end) {
            return new Buffer(super.subarray(start, end));
        }

        subarray(start, end) {
            return new Buffer(super.subarray(start, end));
        }

        equals(other) {
            var b = toUint8Array(other);
            if (b.length !== this.length) return false;
            for (var i = 0; i < this.length; i++) {
                if (this[i] !== b[i]) return false;
            }
            return true;
        }

        compare(other) {
            var b = toUint8Array(other);
            var len = Math.min(this.length, b.length);
            for (var i = 0; i < len; i++) {
                if (this[i] < b[i]) return -1;
                if (this[i] > b[i]) return 1;
            }
            if (this.length < b.length) return -1;
            if (this.length > b.length) return 1;
            return 0;
        }

        copy(target, targetStart, sourceStart, sourceEnd) {
            var ts = Number(targetStart) || 0;
            var ss = Number(sourceStart) || 0;
            var se = sourceEnd !== undefined ? Number(sourceEnd) : this.length;
            var chunk = this.subarray(ss, se);
            var copyLen = Math.min(chunk.length, Math.max(0, target.length - ts));
            target.set(chunk.subarray(0, copyLen), ts);
            return copyLen;
        }

        write(str, offset, length, encoding) {
            var off = 0;
            var len = this.length;
            var enc = "utf8";
            if (typeof offset === "string") {
                enc = offset;
            } else {
                off = Number(offset) || 0;
                if (typeof length === "string") {
                    enc = length;
                } else {
                    if (length !== undefined) len = Number(length);
                    if (encoding) enc = encoding;
                }
            }
            var bytes = bytesFromString(str, enc);
            var n = Math.min(bytes.length, len, Math.max(0, this.length - off));
            this.set(bytes.subarray(0, n), off);
            return n;
        }
    }

    global.Buffer = Buffer;

    // 7. Blob
    class Blob {
        constructor(blobParts, options) {
            var chunks = [];
            var total = 0;
            if (blobParts && typeof blobParts[Symbol.iterator] === "function") {
                for (var part of blobParts) {
                    var bytes;
                    if (part instanceof Blob) {
                        bytes = part._bytes;
                    } else if (part instanceof ArrayBuffer) {
                        bytes = new Uint8Array(part);
                    } else if (ArrayBuffer.isView(part)) {
                        bytes = new Uint8Array(part.buffer, part.byteOffset, part.byteLength);
                    } else {
                        bytes = encodeUTF8(String(part));
                    }
                    chunks.push(bytes);
                    total += bytes.length;
                }
            }
            var merged = new Uint8Array(total);
            var pos = 0;
            for (var i = 0; i < chunks.length; i++) {
                merged.set(chunks[i], pos);
                pos += chunks[i].length;
            }
            this._bytes = merged;
            this.type = options && options.type ? String(options.type).toLowerCase() : "";
        }

        get size() { return this._bytes.length; }

        slice(start, end, contentType) {
            var sliced = this._bytes.slice(start, end);
            return new Blob([sliced], { type: contentType || "" });
        }

        text() {
            return Promise.resolve(decodeUTF8(this._bytes, false));
        }

        arrayBuffer() {
            var copy = new Uint8Array(this._bytes);
            return Promise.resolve(copy.buffer);
        }

        bytes() {
            return Promise.resolve(new Uint8Array(this._bytes));
        }
    }

    global.Blob = Blob;

    // 8. URLSearchParams & URL
    function encodeFormComponent(str) {
        return encodeURIComponent(String(str))
            .replace(/%20/g, "+")
            .replace(/[!'()*]/g, function(c) {
                return "%" + c.charCodeAt(0).toString(16).toUpperCase();
            });
    }

    function decodeFormComponent(str) {
        return decodeURIComponent(String(str).replace(/\+/g, " "));
    }

    class URLSearchParams {
        constructor(init, onChange) {
            this._entries = [];
            this._onChange = typeof onChange === "function" ? onChange : null;
            if (init) {
                if (typeof init === "string") {
                    this._parseString(init);
                } else if (init instanceof URLSearchParams) {
                    for (var pair of init._entries) this._entries.push([pair[0], pair[1]]);
                } else if (Array.isArray(init)) {
                    for (var pair of init) {
                        if (!Array.isArray(pair) || pair.length !== 2) {
                            throw new TypeError("URLSearchParams array init must contain [key, value] pairs.");
                        }
                        this._entries.push([String(pair[0]), String(pair[1])]);
                    }
                } else if (typeof init === "object") {
                    var keys = Object.keys(init);
                    for (var i = 0; i < keys.length; i++) {
                        this._entries.push([keys[i], String(init[keys[i]])]);
                    }
                }
            }
        }

        _parseString(raw) {
            this._entries = [];
            var s = String(raw || "");
            if (s.charAt(0) === "?") s = s.slice(1);
            if (!s) return;
            var parts = s.split("&");
            for (var i = 0; i < parts.length; i++) {
                var part = parts[i];
                if (part === "") continue;
                var eq = part.indexOf("=");
                if (eq === -1) {
                    this._entries.push([decodeFormComponent(part), ""]);
                } else {
                    this._entries.push([decodeFormComponent(part.slice(0, eq)), decodeFormComponent(part.slice(eq + 1))]);
                }
            }
        }

        _notify() {
            if (this._onChange) this._onChange(this.toString());
        }

        get size() { return this._entries.length; }

        append(name, value) {
            this._entries.push([String(name), String(value)]);
            this._notify();
        }

        delete(name, value) {
            var k = String(name);
            var hasVal = value !== undefined;
            var v = hasVal ? String(value) : "";
            this._entries = this._entries.filter(function(pair) {
                if (pair[0] !== k) return true;
                return hasVal ? pair[1] !== v : false;
            });
            this._notify();
        }

        get(name) {
            var k = String(name);
            for (var i = 0; i < this._entries.length; i++) {
                if (this._entries[i][0] === k) return this._entries[i][1];
            }
            return null;
        }

        getAll(name) {
            var k = String(name);
            return this._entries.filter(function(pair) { return pair[0] === k; }).map(function(pair) { return pair[1]; });
        }

        has(name, value) {
            var k = String(name);
            var hasVal = value !== undefined;
            var v = hasVal ? String(value) : "";
            return this._entries.some(function(pair) {
                return pair[0] === k && (!hasVal || pair[1] === v);
            });
        }

        set(name, value) {
            var k = String(name);
            var v = String(value);
            var replaced = false;
            var next = [];
            for (var i = 0; i < this._entries.length; i++) {
                if (this._entries[i][0] === k) {
                    if (!replaced) {
                        next.push([k, v]);
                        replaced = true;
                    }
                } else {
                    next.push(this._entries[i]);
                }
            }
            if (!replaced) next.push([k, v]);
            this._entries = next;
            this._notify();
        }

        sort() {
            this._entries.sort(function(a, b) {
                return a[0] < b[0] ? -1 : (a[0] > b[0] ? 1 : 0);
            });
            this._notify();
        }

        keys() { return this._entries.map(function(p) { return p[0]; })[Symbol.iterator](); }
        values() { return this._entries.map(function(p) { return p[1]; })[Symbol.iterator](); }
        entries() { return this._entries.map(function(p) { return [p[0], p[1]]; })[Symbol.iterator](); }
        [Symbol.iterator]() { return this.entries(); }

        forEach(callback, thisArg) {
            for (var i = 0; i < this._entries.length; i++) {
                callback.call(thisArg, this._entries[i][1], this._entries[i][0], this);
            }
        }

        toString() {
            return this._entries.map(function(p) {
                return encodeFormComponent(p[0]) + "=" + encodeFormComponent(p[1]);
            }).join("&");
        }
    }

    class URL {
        constructor(url, base) {
            var parsed = __bobclip_parseURL(String(url), base !== undefined ? String(base) : null);
            if (!parsed || parsed.error) {
                throw new TypeError("Invalid URL: " + url);
            }
            this._parts = parsed;
            var selfUrl = this;
            this._searchParams = new URLSearchParams(parsed.search, function(serialized) {
                selfUrl._parts.search = serialized ? ("?" + serialized) : "";
                selfUrl._recomputeHref();
            });
        }

        static canParse(url, base) {
            var parsed = __bobclip_parseURL(String(url), base !== undefined ? String(base) : null);
            return Boolean(parsed && !parsed.error);
        }

        _recomputeHref() {
            var rebuilt = __bobclip_formatURL(this._parts);
            if (rebuilt) this._parts.href = rebuilt;
        }

        get href() { return this._parts.href; }
        set href(val) {
            var parsed = __bobclip_parseURL(String(val), null);
            if (!parsed || parsed.error) throw new TypeError("Invalid URL: " + val);
            this._parts = parsed;
            this._searchParams._parseString(parsed.search);
        }

        get protocol() { return this._parts.protocol; }
        set protocol(val) { this._parts.protocol = String(val).replace(/:$/, "") + ":"; this._recomputeHref(); }

        get username() { return this._parts.username; }
        set username(val) { this._parts.username = String(val); this._recomputeHref(); }

        get password() { return this._parts.password; }
        set password(val) { this._parts.password = String(val); this._recomputeHref(); }

        get host() { return this._parts.port ? (this._parts.hostname + ":" + this._parts.port) : this._parts.hostname; }
        set host(val) {
            var s = String(val);
            var idx = s.lastIndexOf(":");
            if (idx > 0 && !s.endsWith("]")) {
                this._parts.hostname = s.slice(0, idx);
                this._parts.port = s.slice(idx + 1);
            } else {
                this._parts.hostname = s;
                this._parts.port = "";
            }
            this._recomputeHref();
        }

        get hostname() { return this._parts.hostname; }
        set hostname(val) { this._parts.hostname = String(val); this._recomputeHref(); }

        get port() { return this._parts.port; }
        set port(val) { this._parts.port = String(val); this._recomputeHref(); }

        get origin() { return this._parts.origin; }

        get pathname() { return this._parts.pathname; }
        set pathname(val) {
            var p = String(val);
            this._parts.pathname = p.startsWith("/") ? p : ("/" + p);
            this._recomputeHref();
        }

        get search() { return this._parts.search; }
        set search(val) {
            var s = String(val);
            this._parts.search = (!s || s === "?") ? "" : (s.startsWith("?") ? s : ("?" + s));
            this._searchParams._parseString(this._parts.search);
            this._recomputeHref();
        }

        get searchParams() { return this._searchParams; }

        get hash() { return this._parts.hash; }
        set hash(val) {
            var h = String(val);
            this._parts.hash = (!h || h === "#") ? "" : (h.startsWith("#") ? h : ("#" + h));
            this._recomputeHref();
        }

        toString() { return this.href; }
        toJSON() { return this.href; }
    }

    global.URL = URL;
    global.URLSearchParams = URLSearchParams;

    // 9. structuredClone
    function cloneValue(val, seen) {
        if (val === null || (typeof val !== "object" && typeof val !== "function")) {
            return val;
        }
        if (seen.has(val)) {
            return seen.get(val);
        }
        if (val instanceof Date) {
            return new Date(val.getTime());
        }
        if (val instanceof RegExp) {
            return new RegExp(val.source, val.flags);
        }
        if (val instanceof URL) {
            return new URL(val.href);
        }
        if (val instanceof ArrayBuffer) {
            return val.slice(0);
        }
        if (val instanceof Buffer) {
            return new Buffer(val);
        }
        if (ArrayBuffer.isView(val)) {
            var TypedCtor = val.constructor;
            return new TypedCtor(val.buffer.slice(val.byteOffset, val.byteOffset + val.byteLength));
        }
        if (val instanceof Map) {
            var m = new Map();
            seen.set(val, m);
            val.forEach(function(v, k) {
                m.set(cloneValue(k, seen), cloneValue(v, seen));
            });
            return m;
        }
        if (val instanceof Set) {
            var s = new Set();
            seen.set(val, s);
            val.forEach(function(v) {
                s.add(cloneValue(v, seen));
            });
            return s;
        }
        if (val instanceof Error) {
            var err = new val.constructor(val.message);
            err.name = val.name;
            if (val.stack) err.stack = val.stack;
            return err;
        }
        if (Array.isArray(val)) {
            var arr = new Array(val.length);
            seen.set(val, arr);
            for (var i = 0; i < val.length; i++) {
                arr[i] = cloneValue(val[i], seen);
            }
            return arr;
        }
        var obj = {};
        seen.set(val, obj);
        var keys = Object.keys(val);
        for (var i = 0; i < keys.length; i++) {
            obj[keys[i]] = cloneValue(val[keys[i]], seen);
        }
        return obj;
    }

    global.structuredClone = function(value) {
        return cloneValue(value, new Map());
    };

    // 10. Headers, Request, Response, fetch, XMLHttpRequest
    class Headers {
        constructor(init) {
            this._map = Object.create(null);
            if (init) {
                if (init instanceof Headers) {
                    var k = Object.keys(init._map);
                    for (var i = 0; i < k.length; i++) this._map[k[i]] = init._map[k[i]];
                } else if (Array.isArray(init)) {
                    for (var i = 0; i < init.length; i++) this.append(init[i][0], init[i][1]);
                } else if (typeof init === "object") {
                    var keys = Object.keys(init);
                    for (var i = 0; i < keys.length; i++) this.set(keys[i], init[keys[i]]);
                }
            }
        }
        append(name, value) {
            var key = String(name).toLowerCase();
            this._map[key] = this._map[key] ? (this._map[key] + ", " + String(value)) : String(value);
        }
        set(name, value) { this._map[String(name).toLowerCase()] = String(value); }
        get(name) {
            var key = String(name).toLowerCase();
            return Object.prototype.hasOwnProperty.call(this._map, key) ? this._map[key] : null;
        }
        has(name) { return Object.prototype.hasOwnProperty.call(this._map, String(name).toLowerCase()); }
        delete(name) { delete this._map[String(name).toLowerCase()]; }
        entries() {
            var pairs = Object.keys(this._map).map(function(k) { return [k, this._map[k]]; }, this);
            return pairs[Symbol.iterator]();
        }
        keys() { return Object.keys(this._map)[Symbol.iterator](); }
        values() { return Object.keys(this._map).map(function(k) { return this._map[k]; }, this)[Symbol.iterator](); }
        [Symbol.iterator]() { return this.entries(); }
        forEach(cb, thisArg) {
            var keys = Object.keys(this._map);
            for (var i = 0; i < keys.length; i++) cb.call(thisArg, this._map[keys[i]], keys[i], this);
        }
        toPlainObject() {
            var out = {};
            var keys = Object.keys(this._map);
            for (var i = 0; i < keys.length; i++) out[keys[i]] = this._map[keys[i]];
            return out;
        }
    }

    class Response {
        constructor(bodyBytes, init) {
            this._bytes = bodyBytes instanceof Uint8Array ? bodyBytes : encodeUTF8(String(bodyBytes || ""));
            this.status = init && init.status !== undefined ? Number(init.status) : 200;
            this.statusText = (init && init.statusText) || "";
            this.ok = this.status >= 200 && this.status < 300;
            this.url = (init && init.url) || "";
            this.headers = new Headers(init && init.headers);
            this.bodyUsed = false;
        }
        text() {
            this.bodyUsed = true;
            return Promise.resolve(decodeUTF8(this._bytes, false));
        }
        json() {
            this.bodyUsed = true;
            return Promise.resolve(JSON.parse(decodeUTF8(this._bytes, false)));
        }
        arrayBuffer() {
            this.bodyUsed = true;
            return Promise.resolve(new Uint8Array(this._bytes).buffer);
        }
        bytes() {
            this.bodyUsed = true;
            return Promise.resolve(new Uint8Array(this._bytes));
        }
        clone() {
            return new Response(new Uint8Array(this._bytes), {
                status: this.status,
                statusText: this.statusText,
                url: this.url,
                headers: this.headers
            });
        }
    }

    function encodeRequestBody(body, headersObj) {
        if (body === undefined || body === null) return null;
        if (typeof body === "string") {
            return bytesToString(encodeUTF8(body), "base64");
        }
        if (body instanceof URLSearchParams) {
            if (!headersObj.has("content-type")) {
                headersObj.set("content-type", "application/x-www-form-urlencoded;charset=UTF-8");
            }
            return bytesToString(encodeUTF8(body.toString()), "base64");
        }
        if (body instanceof Blob) {
            if (body.type && !headersObj.has("content-type")) headersObj.set("content-type", body.type);
            return bytesToString(body._bytes, "base64");
        }
        if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) {
            return bytesToString(toUint8Array(body), "base64");
        }
        return bytesToString(encodeUTF8(String(body)), "base64");
    }

    global.Headers = Headers;
    global.Response = Response;

    global.fetch = function(input, init) {
        if (!__bobclip_hasNetworkEntitlement()) {
            return Promise.reject(new Error("EntitlementError: Extension lacks 'network' entitlement."));
        }
        var urlStr = (input && typeof input === "object" && input.url) ? String(input.url) : String(input);
        var opts = init || {};
        var method = String(opts.method || (input && input.method) || "GET").toUpperCase();
        var headers = new Headers(opts.headers || (input && input.headers));
        var bodyB64 = encodeRequestBody(opts.body, headers);
        var timeoutSec = opts.timeout !== undefined ? Number(opts.timeout) : 20.0;

        return new Promise(function(resolve, reject) {
            __bobclip_httpAsync(urlStr, method, headers.toPlainObject(), bodyB64, timeoutSec, function(errorMessage, result) {
                if (errorMessage) {
                    reject(new Error(errorMessage));
                    return;
                }
                var bodyBytes = result.bodyBase64 ? bytesFromString(result.bodyBase64, "base64") : new Uint8Array(0);
                resolve(new Response(bodyBytes, {
                    status: result.statusCode,
                    statusText: "",
                    url: urlStr,
                    headers: result.headers || {}
                }));
            });
        });
    };

    class XMLHttpRequest {
        constructor() {
            this.readyState = 0;
            this.status = 0;
            this.statusText = "";
            this.response = null;
            this.responseText = "";
            this.responseURL = "";
            this.responseType = "";
            this.timeout = 0;
            this._method = "GET";
            this._url = "";
            this._async = true;
            this._requestHeaders = {};
            this._responseHeaders = {};
            this._listeners = {};
            this.onreadystatechange = null;
            this.onload = null;
            this.onerror = null;
            this.onabort = null;
            this.ontimeout = null;
        }

        addEventListener(type, fn) {
            if (!this._listeners[type]) this._listeners[type] = [];
            this._listeners[type].push(fn);
        }

        removeEventListener(type, fn) {
            if (!this._listeners[type]) return;
            this._listeners[type] = this._listeners[type].filter(function(f) { return f !== fn; });
        }

        _dispatch(type, event) {
            var prop = this["on" + type];
            if (typeof prop === "function") prop.call(this, event || { target: this });
            var list = this._listeners[type] || [];
            for (var i = 0; i < list.length; i++) {
                list[i].call(this, event || { target: this });
            }
        }

        open(method, url, asyncFlag) {
            this._method = String(method || "GET").toUpperCase();
            this._url = String(url || "");
            this._async = asyncFlag === undefined ? true : Boolean(asyncFlag);
            this._requestHeaders = {};
            this.readyState = 1;
            this._dispatch("readystatechange");
        }

        setRequestHeader(name, value) {
            this._requestHeaders[String(name)] = String(value);
        }

        getResponseHeader(name) {
            var lower = String(name).toLowerCase();
            var keys = Object.keys(this._responseHeaders);
            for (var i = 0; i < keys.length; i++) {
                if (keys[i].toLowerCase() === lower) return this._responseHeaders[keys[i]];
            }
            return null;
        }

        getAllResponseHeaders() {
            return Object.keys(this._responseHeaders).map(function(k) {
                return k + ": " + this._responseHeaders[k];
            }, this).join("\r\n");
        }

        abort() {
            this.readyState = 0;
            this._dispatch("abort");
        }

        send(body) {
            if (!__bobclip_hasNetworkEntitlement()) {
                throw new Error("EntitlementError: Extension lacks 'network' entitlement.");
            }
            var hdrs = new Headers(this._requestHeaders);
            var bodyB64 = encodeRequestBody(body, hdrs);
            var timeoutSec = this.timeout > 0 ? (this.timeout / 1000.0) : 20.0;
            var self = this;

            function applyResult(result) {
                self.status = result.statusCode;
                self.statusText = String(result.statusCode);
                self.responseURL = self._url;
                self._responseHeaders = result.headers || {};
                var bytes = result.bodyBase64 ? bytesFromString(result.bodyBase64, "base64") : new Uint8Array(0);
                var text = decodeUTF8(bytes, false);
                self.responseText = text;
                if (self.responseType === "json") {
                    try { self.response = JSON.parse(text); } catch (_) { self.response = null; }
                } else if (self.responseType === "arraybuffer") {
                    self.response = new Uint8Array(bytes).buffer;
                } else {
                    self.response = text;
                }
                self.readyState = 4;
                self._dispatch("readystatechange");
                self._dispatch("load");
            }

            if (!this._async) {
                var syncRes = __bobclip_httpSync(this._url, this._method, hdrs.toPlainObject(), bodyB64, timeoutSec);
                if (syncRes && syncRes.error) {
                    this.readyState = 4;
                    this._dispatch("error", new Error(syncRes.error));
                    throw new Error(syncRes.error);
                }
                applyResult(syncRes);
            } else {
                __bobclip_httpAsync(this._url, this._method, hdrs.toPlainObject(), bodyB64, timeoutSec, function(errMsg, res) {
                    if (errMsg) {
                        self.readyState = 4;
                        self._dispatch("readystatechange");
                        self._dispatch("error", new Error(errMsg));
                        return;
                    }
                    applyResult(res);
                });
            }
        }
    }

    global.XMLHttpRequest = XMLHttpRequest;

    // 11. util namespace
    global.util = {
        sleep: global.sleep,
        cleanHtml: function(html) { return __bobclip_cleanHtml(String(html || "")); },
        htmlToMarkdown: function(html) { return __bobclip_htmlToMarkdown(String(html || "")); },
        markdownOfPlainText: function(text) { return __bobclip_markdownOfPlainText(String(text || "")); },
        hasDictionaryDefinition: function(word) { return Boolean(__bobclip_hasDictionaryDefinition(String(word || ""))); },
        getDictionaryDefinition: function(word) { return __bobclip_getDictionaryDefinition(String(word || "")); },
        spellCheck: function(text, language) { return __bobclip_spellCheck(String(text || ""), language ? String(language) : null); }
    };

    // 12. defineExtension & host API wrapper
    global.defineExtension = function(ext) {
        global.__bobclipDefinedExtension = ext;
        return ext;
    };

    function promisifyHostMethod(fnName, argList) {
        return new Promise(function(resolve, reject) {
            __bobclip_invokeAsync(fnName, argList, function(errMsg, value) {
                if (errMsg) {
                    reject(new Error(errMsg));
                } else {
                    resolve(value);
                }
            });
        });
    }

    var hostAPI = {
        input: __bobclip_initialInput(),
        context: __bobclip_initialContext(),
        modifiers: __bobclip_initialModifiers(),
        options: __bobclip_initialOptions(),

        pasteText: function(text, options) {
            var plain = Boolean(options && options.plain);
            return promisifyHostMethod("pasteText", [String(text !== undefined ? text : ""), plain]);
        },
        copyText: function(text, options) {
            return promisifyHostMethod("copyText", [String(text !== undefined ? text : "")]);
        },
        showText: function(text, options) {
            var opts = options || {};
            return promisifyHostMethod("showText", [String(text !== undefined ? text : ""), Boolean(opts.preview), opts.title ? String(opts.title) : null]);
        },
        pasteItems: function(items) {
            return promisifyHostMethod("pasteItems", [Array.isArray(items) ? items : [items]]);
        },
        copyItems: function(items) {
            return promisifyHostMethod("copyItems", [Array.isArray(items) ? items : [items]]);
        },
        showItems: function(items) {
            return promisifyHostMethod("showItems", [Array.isArray(items) ? items : [items]]);
        },
        performCommand: function(command) {
            return promisifyHostMethod("performCommand", [String(command || "")]);
        },
        performPaste: function(options) {
            var plain = Boolean(options && options.plain);
            return promisifyHostMethod("performPaste", [plain]);
        },
        openUrl: function(url, options) {
            var opts = options || {};
            return promisifyHostMethod("openUrl", [String(url || ""), opts.app ? String(opts.app) : null, Boolean(opts.background)]);
        },
        pressKey: function(keyCombo) {
            return promisifyHostMethod("pressKey", [keyCombo]);
        },
        runAppleScript: function(source, args) {
            if (!__bobclip_hasScriptEntitlement()) {
                return Promise.reject(new Error("EntitlementError: Extension lacks 'script' entitlement."));
            }
            return promisifyHostMethod("runAppleScript", [String(source || ""), Array.isArray(args) ? args.map(String) : []]);
        },
        runShellScript: function(script, options) {
            if (!__bobclip_hasScriptEntitlement()) {
                return Promise.reject(new Error("EntitlementError: Extension lacks 'script' entitlement."));
            }
            return promisifyHostMethod("runShellScript", [String(script || ""), options || {}]);
        },
        runShortcut: function(name, input) {
            if (!__bobclip_hasScriptEntitlement()) {
                return Promise.reject(new Error("EntitlementError: Extension lacks 'script' entitlement."));
            }
            return promisifyHostMethod("runShortcut", [String(name || ""), input !== undefined && input !== null ? String(input) : null]);
        },
        performService: function(name, input) {
            return promisifyHostMethod("performService", [String(name || ""), input !== undefined && input !== null ? String(input) : null]);
        },
        revealFile: function(path) {
            return promisifyHostMethod("revealFile", [String(path || "")]);
        },
        share: function(items) {
            var list = Array.isArray(items) ? items : [items];
            return promisifyHostMethod("share", [list.map(String)]);
        },
        showSuccess: function() {
            return promisifyHostMethod("showSuccess", []);
        },
        showFailure: function(message) {
            return promisifyHostMethod("showFailure", [message ? String(message) : null]);
        },
        showSettings: function() {
            return promisifyHostMethod("showSettings", []);
        },
        signInRequiredError: function(message) {
            var err = new Error(message || "Sign in required");
            err.name = "SignInRequiredError";
            err.code = "SignInRequired";
            throw err;
        },
        settingsRequiredError: function(message) {
            var err = new Error(message || "Settings configuration required");
            err.name = "SettingsRequiredError";
            err.code = "SettingsRequired";
            throw err;
        },
        getCredential: function(key) {
            return promisifyHostMethod("getCredential", [key ? String(key) : "auth"]);
        },
        setCredential: function(value, key) {
            return promisifyHostMethod("setCredential", [value !== undefined && value !== null ? String(value) : null, key ? String(key) : "auth"]);
        }
    };
    global.bobclip = hostAPI;
    global.popclip = hostAPI;
})(globalThis);
"""#
}
