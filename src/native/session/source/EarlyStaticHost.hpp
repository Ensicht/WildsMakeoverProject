#pragma once

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <limits>
#include <memory>
#include <regex>
#include <stdexcept>
#include <utility>
#include <vector>

namespace wmp::early_static {
namespace fs = std::filesystem;
using Json = nlohmann::json;
inline uint32_t public_type_crc(const REFrameworkSDKData& sdk, REFrameworkTypeDefinitionHandle type) {
    // Matches REF's live get_crc_hash branch when the native type descriptor exists.
    // A missing native descriptor supplies no CRC to the planner.
    const auto info = sdk.type_definition->get_type_info(type);
    return info ? sdk.type_info->get_crc(info) : 0;
}

struct Host {
    fs::path root;
    fs::path data;
    fs::path modules;
    const REFrameworkSDKData* sdk;
};

inline const Host& host(lua_State* state) {
    return *static_cast<const Host*>(lua_touserdata(state, lua_upvalueindex(1)));
}

inline void bind(lua_State* state, const char* name, lua_CFunction fn, const Host& context) {
    lua_pushlightuserdata(state, const_cast<Host*>(&context));
    lua_pushcclosure(state, fn, 1);
    lua_setfield(state, -2, name);
}

inline fs::path scoped_child(const fs::path& base, const fs::path& relative) {
    if (relative.empty() || relative.has_root_path()) return {};
    for (const auto& part : relative) {
        if (part == L".." || part == L".") return {};
    }
    const auto path = fs::weakly_canonical(base / relative);
    const auto [base_end, path_end] = std::mismatch(base.begin(), base.end(), path.begin(), path.end());
    if (base_end != base.end() || path_end == path.end()) return {};
    return path;
}

inline bool valid_relative_text(std::string_view name) {
    return !name.empty() && name.find_first_of(std::string_view{"\0:", 2}) == std::string_view::npos;
}

inline fs::path data_path(const Host& context, std::string_view relative) {
    if (!valid_relative_text(relative)) return {};
    return scoped_child(context.data, fs::path{relative});
}

inline fs::path skeleton_path(const Host& context, std::string_view name) {
    // Match NpcSkeletonFeatures.path. No other native resource or write access is needed.
    constexpr std::string_view prefix = "$natives/STM/BoneSystem/";
    if (!name.starts_with(prefix) || !name.ends_with(".fbxskel.7")) return {};
    name.remove_prefix(prefix.size());
    if (!valid_relative_text(name)) return {};
    const auto directory = scoped_child(context.root, L"natives/STM/BoneSystem");
    return directory.empty() ? fs::path{} : scoped_child(directory, fs::path{name});
}

inline bool writable_config(std::string_view name) {
    return name == "WildsMakeoverProject/Settings.json"
        || name == "WildsMakeoverProject/Settings.json.schema1.bak"
        || name == "WildsMakeoverProject/Settings.json.schema2.bak";
}

inline void push_json(lua_State* state, const Json& value) {
    if (!lua_checkstack(state, 4)) throw std::runtime_error("early_json_stack");
    using Type = Json::value_t;
    switch (value.type()) {
    case Type::null: lua_pushnil(state); break;
    case Type::boolean: lua_pushboolean(state, value.get<bool>()); break;
    case Type::number_integer: lua_pushinteger(state, value.get<lua_Integer>()); break;
    case Type::number_unsigned: lua_pushinteger(state, static_cast<lua_Integer>(value.get<uint64_t>())); break;
    case Type::number_float: lua_pushnumber(state, value.get<lua_Number>()); break;
    case Type::string: {
        const auto& text = value.get_ref<const std::string&>();
        lua_pushlstring(state, text.data(), text.size());
        break;
    }
    case Type::array: {
        lua_newtable(state);
        lua_Integer index = 0;
        for (const auto& row : value) {
            push_json(state, row);
            lua_seti(state, -2, ++index);
        }
        break;
    }
    case Type::object:
        lua_newtable(state);
        for (auto it = value.begin(); it != value.end(); ++it) {
            lua_pushlstring(state, it.key().data(), it.key().size());
            push_json(state, it.value());
            lua_rawset(state, -3);
        }
        break;
    default: lua_pushnil(state);
    }
}

inline std::string lua_text(lua_State* state, int index) {
    size_t length{};
    const auto* text = lua_tolstring(state, index, &length);
    return text ? std::string{text, length} : std::string{};
}

inline Json read_lua(lua_State* state, int value, unsigned depth = 0) {
    if (depth >= 128 || !lua_checkstack(state, 4)) throw std::runtime_error("early_json_stack");
    value = lua_absindex(state, value);
    switch (lua_type(state, value)) {
    case LUA_TBOOLEAN: return lua_toboolean(state, value) != 0;
    case LUA_TNUMBER:
        if (lua_isinteger(state, value)) return lua_tointeger(state, value);
        return lua_tonumber(state, value);
    case LUA_TSTRING: return lua_text(state, value);
    case LUA_TTABLE: {
        lua_Integer expected = 0;
        bool array = true;
        lua_pushnil(state);
        while (lua_next(state, value)) {
            array = array && lua_isinteger(state, -2) && lua_tointeger(state, -2) == ++expected;
            lua_pop(state, 1);
        }
        Json output; // Match REF: an empty table encodes as null.
        lua_pushnil(state);
        while (lua_next(state, value)) {
            if (array) {
                output.push_back(read_lua(state, -1, depth + 1));
            } else {
                // lua_tolstring is allowed to mutate a number, so copy the key.
                lua_pushvalue(state, -2);
                auto key = lua_text(state, -1);
                lua_pop(state, 1);
                output[std::move(key)] = read_lua(state, -1, depth + 1);
            }
            lua_pop(state, 1);
        }
        return output;
    }
    default: return nullptr;
    }
}


inline bool module_char(char value) {
    return (value >= 'A' && value <= 'Z') || (value >= 'a' && value <= 'z') ||
        (value >= '0' && value <= '9') || value == '_';
}

inline fs::path module_file(const Host& context, std::string_view name) {
    constexpr std::string_view prefix = "WildsMakeoverProject.";
    if (!name.starts_with(prefix)) return {};
    name.remove_prefix(prefix.size());
    fs::path relative;
    while (!name.empty()) {
        const auto separator = name.find('.');
        const auto component = name.substr(0, separator);
        if (component.empty() || !std::all_of(component.begin(), component.end(), module_char)) return {};
        relative /= fs::path{component};
        if (separator == name.npos) {
            relative += L".lua";
            return scoped_child(context.modules, relative);
        }
        name.remove_prefix(separator + 1);
    }
    return {};
}

inline int load_module(lua_State* state) {
    try {
        const auto name = lua_text(state, 1);
        const auto file = module_file(host(state), name);
        if (!file.empty() && fs::is_regular_file(file)) {
            // Compile text only. The selected module stays under WMP's own autorun folder.
            const auto filename = file.string();
            luaL_loadfilex(state, filename.c_str(), "t");
            return 1; // require collects the Lua parser's error as a search diagnostic.
        }
    } catch (...) {}
    lua_pushliteral(state, "\n\tmodule unavailable in early WMP startup");
    return 1;
}

inline int module_source(lua_State* state) {
    // A pair of UBS modules finds a sibling from its own Lua source name.
    lua_Debug frame{};
    if (lua_gettop(state) != 2 || !lua_isinteger(state, 1) || lua_tointeger(state, 1) != 1
        || lua_text(state, 2) != "S" || !lua_getstack(state, 1, &frame) || !lua_getinfo(state, "S", &frame)) {
        lua_pushnil(state);
        return 1;
    }
    lua_newtable(state);
    lua_pushlstring(state, frame.source, frame.srclen);
    lua_setfield(state, -2, "source");
    return 1;
}

inline int scoped_loadfile(lua_State* state) {
    try {
        const auto name = lua_text(state, 1);
        if (lua_gettop(state) == 1 && !name.empty() && name.find('\0') == std::string::npos) {
            const auto& modules = host(state).modules;
            const fs::path requested{name};
            if (requested.is_absolute() && requested.extension() == L".lua") {
                const auto [base_end, path_part] = std::mismatch(
                    modules.begin(), modules.end(), requested.begin(), requested.end());
                fs::path relative;
                if (base_end == modules.end()) {
                    for (auto it = path_part; it != requested.end(); ++it) {
                        if (!valid_relative_text(it->string())) {
                            relative.clear();
                            break;
                        }
                        relative /= *it;
                    }
                }
                const auto file = scoped_child(modules, relative);
                if (!file.empty() && fs::is_regular_file(file)) {
                    const auto filename = file.string();
                    if (luaL_loadfilex(state, filename.c_str(), "t") == LUA_OK) return 1;
                    lua_pushnil(state);
                    lua_insert(state, -2);
                    return 2;
                }
            }
        }
    } catch (...) {}
    lua_pushnil(state);
    lua_pushliteral(state, "file unavailable in early WMP startup");
    return 2;
}

inline void open_libraries(lua_State* state, const Host& context) {
    struct Library { const char* name; lua_CFunction loader; };
    for (const auto& library : {Library{"_G", luaopen_base}, Library{LUA_TABLIBNAME, luaopen_table},
            Library{LUA_STRLIBNAME, luaopen_string}, Library{LUA_MATHLIBNAME, luaopen_math},
            Library{LUA_UTF8LIBNAME, luaopen_utf8}}) {
        luaL_requiref(state, library.name, library.loader, 1);
        lua_pop(state, 1);
    }
    for (const auto* name : {"load", "dofile"}) {
        lua_pushnil(state);
        lua_setglobal(state, name);
    }

    lua_pushlightuserdata(state, const_cast<Host*>(&context));
    lua_pushcclosure(state, scoped_loadfile, 1);
    lua_setglobal(state, "loadfile");
    lua_newtable(state);
    lua_pushcfunction(state, module_source);
    lua_setfield(state, -2, "getinfo");
    lua_setglobal(state, "debug");

    luaopen_os(state);
    lua_newtable(state);
    for (const auto* name : {"clock", "time"}) {
        lua_getfield(state, -2, name);
        lua_setfield(state, -2, name);
    }
    lua_setglobal(state, "os");
    lua_pop(state, 1);

    luaopen_package(state); // Expose require, but keep its package table out of Lua's globals.
    lua_newtable(state);
    lua_pushlightuserdata(state, const_cast<Host*>(&context));
    lua_pushcclosure(state, load_module, 1);
    lua_seti(state, -2, 1);
    lua_setfield(state, -2, "searchers");
    lua_pop(state, 1);
}

inline int load_string(lua_State* state) {
    try {
        const auto value = Json::parse(lua_text(state, 1));
        push_json(state, value);
        return 1;
    } catch (...) { lua_pushnil(state); return 1; }
}

inline int dump_string(lua_State* state) {
    try {
        const auto text = read_lua(state, 1).dump();
        lua_pushlstring(state, text.data(), text.size());
        return 1;
    } catch (...) { lua_pushliteral(state, ""); return 1; }
}

inline int scoped_open(lua_State* state) {
    const int args = lua_gettop(state);
    bool allowed = false;
    try {
        const auto name = lua_text(state, 1);
        const auto mode = lua_text(state, 2);
        if (args == 2 && (mode == "rb" || (mode == "wb" && writable_config(name)))) {
            const auto& context = host(state);
            const auto file = name.starts_with("$") ? skeleton_path(context, name) : data_path(context, name);
            if (!file.empty() && (mode == "wb" || fs::is_regular_file(file))) {
                const auto filename = file.string();
                lua_pushvalue(state, lua_upvalueindex(2)); // The original io.open is private.
                lua_pushlstring(state, filename.data(), filename.size());
                lua_pushvalue(state, 2);
                allowed = true;
            }
        }
    } catch (...) {}
    if (!allowed) {
        lua_pushnil(state);
        return 1;
    }
    lua_call(state, 2, LUA_MULTRET);
    return lua_gettop(state) - args;
}

inline int load_file(lua_State* state) {
    try {
        const auto file = data_path(host(state), lua_text(state, 1));
        if (!file.empty() && fs::is_regular_file(file)) {
            const auto value = Json::parse(std::ifstream(file, std::ios::binary));
            push_json(state, value);
            return 1;
        }
    } catch (...) {}
    lua_pushnil(state);
    return 1;
}

inline int dump_file(lua_State* state) {
    bool written = false;
    try {
        const auto name = lua_text(state, 1);
        const auto file = writable_config(name) ? data_path(host(state), name) : fs::path{};
        if (!file.empty()) {
            const auto body = read_lua(state, 2).dump(4);
            fs::create_directories(file.parent_path());
            auto pending = file;
            pending += L".wmp-early-" + std::to_wstring(GetCurrentProcessId()) + L".tmp";
            std::ofstream stream(pending, std::ios::binary | std::ios::trunc);
            stream << body;
            stream.close();
            written = stream.good() && MoveFileExW(pending.c_str(), file.c_str(), MOVEFILE_REPLACE_EXISTING);
            if (!written) {
                std::error_code error;
                fs::remove(pending, error);
            }
        }
    } catch (...) {}
    lua_pushboolean(state, written);
    return 1;
}

inline int scoped_glob(lua_State* state) {
    try {
        const std::regex pattern(lua_text(state, 1), std::regex::ECMAScript);
        const auto paths = wmp::startup_files::scan(host(state).data);
        lua_newtable(state);
        lua_Integer count = 0;
        for (const auto& path : paths) {
            if (!std::regex_search(path, pattern)) continue;
            lua_pushlstring(state, path.data(), path.size());
            lua_seti(state, -2, ++count);
        }
        return 1;
    } catch (...) { lua_pushnil(state); return 1; }
}

inline int cached_value(lua_State* state) {
    lua_pushvalue(state, lua_upvalueindex(1));
    return 1;
}

inline void getter(lua_State* state, const char* name) {
    lua_pushcclosure(state, cached_value, 1);
    lua_setfield(state, -2, name);
}

inline int lookup_type(lua_State* state) {
    try {
        const auto& ctx = host(state);
        const auto name = lua_text(state, 1);
        const auto database = ctx.sdk->functions->get_tdb();
        const auto type = database && !name.empty() ? ctx.sdk->tdb->find_type(database, name.c_str()) : nullptr;
        if (type) {
            lua_newtable(state);
            lua_pushinteger(state, ctx.sdk->type_definition->get_fqn(type));
            getter(state, "get_fqn_hash");
            lua_pushinteger(state, public_type_crc(*ctx.sdk, type));
            getter(state, "get_crc_hash");
            const auto count = ctx.sdk->type_definition->get_num_fields(type);
            std::vector<REFrameworkFieldHandle> fields(count);
            unsigned int actual{};
            const auto size = static_cast<unsigned int>(fields.size() * sizeof(REFrameworkFieldHandle));
            if (count != 0) {
                const auto result = ctx.sdk->type_definition->get_fields(type, fields.data(), size, &actual);
                if (result != REFRAMEWORK_ERROR_NONE || actual != count) return 0;
            }
            lua_newtable(state);
            lua_Integer index = 0;
            for (const auto& field : fields) {
                if (!field) return 0;
                const auto* label = ctx.sdk->field->get_name(field);
                if (!label) return 0;
                lua_newtable(state);
                lua_pushstring(state, label);
                getter(state, "get_name");
                lua_pushboolean(state, ctx.sdk->field->is_static(field));
                getter(state, "is_static");
                lua_seti(state, -2, ++index);
            }
            getter(state, "get_fields");
            return 1;
        }
    } catch (...) {}
    lua_pushnil(state);
    return 1;
}

inline bool metadata_available(const REFrameworkSDKData* sdk) {
    return sdk && sdk->functions && sdk->functions->get_tdb && sdk->tdb && sdk->tdb->find_type
        && sdk->type_definition && sdk->type_definition->get_fqn && sdk->type_definition->get_num_fields
        && sdk->type_definition->get_fields && sdk->type_definition->get_type_info
        && sdk->type_info && sdk->type_info->get_crc && sdk->field && sdk->field->get_name && sdk->field->is_static;
}

inline void write_report(const fs::path& root, Json data) {
    data["pid"] = GetCurrentProcessId();
    data["entry"] = "plugin_initialize";
    const auto target = root / L"reframework" / L"data" / L"WildsMakeoverProject" / L"StockRefEarlyStartup.json";
    std::ofstream stream(target, std::ios::binary | std::ios::trunc);
    stream << data.dump(2);
}

inline bool run(const fs::path& root, const REFrameworkSDKData* sdk,
                lua_CFunction open, lua_CFunction activate, lua_CFunction clock,
                lua_CFunction store_timing) {
    if (!metadata_available(sdk)) return false;
    const auto game = fs::weakly_canonical(root);
    const Host context{game, scoped_child(game, L"reframework/data"),
        scoped_child(game, L"reframework/autorun/WildsMakeoverProject"), sdk};
    if (context.data.empty() || context.modules.empty()) return false;
    std::unique_ptr<lua_State, decltype(&lua_close)> owned(luaL_newstate(), lua_close);
    if (!owned) return false;
    auto* state = owned.get();
    open_libraries(state, context);

    lua_newtable(state);
    lua_newtable(state);
    bind(state, "load_file", load_file, context);
    lua_pushcfunction(state, load_string);
    lua_setfield(state, -2, "load_string");
    lua_pushcfunction(state, dump_string);
    lua_setfield(state, -2, "dump_string");
    bind(state, "dump_file", dump_file, context);
    lua_setfield(state, -2, "json");
    lua_newtable(state);
    bind(state, "glob", scoped_glob, context);
    lua_setfield(state, -2, "fs");
    lua_newtable(state);
    bind(state, "find_type_definition", lookup_type, context);
    lua_setfield(state, -2, "sdk");
    lua_newtable(state);
    lua_pushlightuserdata(state, const_cast<Host*>(&context));
    luaopen_io(state); // Load privately to obtain file handles without exporting unrestricted io.
    lua_getfield(state, -1, "open");
    lua_remove(state, -2);
    lua_pushcclosure(state, scoped_open, 2);
    lua_setfield(state, -2, "open");
    lua_setfield(state, -2, "io");

    open(state);
    lua_pushboolean(state, true);
    lua_pushcclosure(state, activate, 1);
    lua_setfield(state, -2, "activate");
    lua_pushcfunction(state, clock);
    lua_setfield(state, -2, "startup_clock_us");
    lua_pushcfunction(state, store_timing);
    lua_setfield(state, -2, "store_startup_timing");
    lua_setfield(state, -2, "WMPStaticSession");
    static constexpr char script[] = R"lua(
        local env = ...
        return require("WildsMakeoverProject.EarlyStaticStartup").run(env)
    )lua";
    const int loaded = luaL_loadbufferx(state, script, sizeof(script) - 1, "WMP early Lua bootstrap", "t");
    if (loaded == LUA_OK) lua_insert(state, -2);
    if (loaded != LUA_OK || lua_pcall(state, 1, 1, 0) != LUA_OK) {
        write_report(root, {{"status", "failed"}, {"reason", lua_text(state, -1)}});
        return false;
    }
    auto details = read_lua(state, -1);
    if (!details.is_object()) return false;
    const bool committed = details.value("status", "") == "published";
    try {
        write_report(root, std::move(details));
    } catch (...) {
        // A diagnostic I/O error cannot undo an already committed publication.
    }
    return committed;
}
} // namespace wmp::early_static

