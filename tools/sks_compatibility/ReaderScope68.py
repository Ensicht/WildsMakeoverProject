"""Optional guard for BindingIndex131. Accepts its output before or after NamesKeys65."""
import re


def _quoted(text):
    # Use the existing loader's decimal escaping for its embedded helper text.
    return re.sub(r'["\\\n]', lambda m: '\\%03d' % ord(m[0]), text)


def apply(legacy, code: bytes) -> bytes:
    source = code.decode("ascii")
    # Only the startup-index reader gets this closure. Its lexical globals must
    # still be those being checked by the companion when the request is made.
    source = legacy.once(source, "function() return @index ~= nil end, io, json, fs",
                        "function() return @index ~= nil, _ENV end, io, json, fs")
    source = legacy.once(source,
        _quoted("if (bound.scanning and bound.scanning()) or not bound.missing(path) then return false end"),
        _quoted("""if bound.scanning then
        local busy, globals = bound.scanning()
        if busy or not rawequal(globals, _ENV) then return false end
    end
    if not bound.missing(path) then return false end"""))
    # Anchor through register's exact parameter list, so no other native-module
    # predicate or loader feature is changed. This runs only on initial binding.
    suffix = "\nend\n\nfunction M.register(util, scanning, reader_io, reader_json, reader_fs)"
    source = legacy.once(source, _quoted('''local function native(fn)
    local info = type(fn) == "function" and debug and debug.getinfo and debug.getinfo(fn, "S")
    return info and info.what == "C"''' + suffix),
        _quoted('''local function native(fn)
    if type(fn) ~= "function" or type(debug) ~= "table" then return false end
    local query = rawget(debug, "getinfo")
    if type(query) ~= "function" then return false end
    local ok, info = pcall(query, fn, "S")
    return ok and type(info) == "table" and rawget(info, "what") == "C"''' + suffix))
    result = source.encode("ascii")
    legacy.build_sks.check_syntax(result)
    return result
