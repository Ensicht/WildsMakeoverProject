#pragma once
// Include inside wmp::visibility, after bind() and before install().
namespace field_key {
struct Counters {
    std::atomic<std::uint64_t> binds{}, queries{}, ref_keys{}, scalar_keys{}, unsupported{}, errors{};
};
inline Counters counters;
inline bool available(const REFrameworkSDKData* a) noexcept {
    return a && a->functions && a->tdb && a->type_definition && a->field && a->managed_object
        && a->functions->get_tdb && a->tdb->find_type_by_fqn && a->tdb->get_type && a->tdb->get_field
        && a->type_definition->get_index && a->type_definition->get_fqn
        && a->type_definition->get_full_name && a->type_definition->find_field
        && a->type_definition->is_derived_from && a->type_definition->is_valuetype
        && a->type_definition->is_enum && a->type_definition->is_by_ref
        && a->type_definition->is_pointer && a->type_definition->is_primitive
        && a->type_definition->get_vm_obj_type && a->field->get_name && a->field->get_index
        && a->field->get_declaring_type && a->field->get_type && a->field->is_static
        && a->field->is_literal && a->field->get_data_raw
        && a->managed_object->is_managed_object && a->managed_object->get_type_definition;
}
inline int reject(lua_State* l, const char* why, bool fault = false) {
    bump(counters.unsupported);
    if (fault) bump(counters.errors);
    return unsupported(l, why);
}
inline int fail(lua_State* l, const char* why) {
    bump(counters.errors);
    return luaL_error(l, "visibility_field_key: %s", why);
}
enum class Kind { invalid, boolean, i32, u32, reference };
inline bool roundtrip(MetadataLookup* batch, const REFrameworkSDKData* a, REFrameworkTDBHandle db,
                      REFrameworkTypeDefinitionHandle t) {
    return t && a->tdb->get_type(db, a->type_definition->get_index(t)) == t
        && MetadataLookup::lookup(batch, a, db, a->type_definition->get_fqn(t)) == t;
}
inline bool named(const REFrameworkSDKData* a, REFrameworkTypeDefinitionHandle t,
                  const char* name, std::size_t length) {
    char full[1024]{}; unsigned size{};
    return a->type_definition->get_full_name(t, full, sizeof(full), &size) == REFRAMEWORK_ERROR_NONE
        && size == length && std::memcmp(full, name, length) == 0;
}
inline bool reference_type(const REFrameworkSDKData* a, REFrameworkTypeDefinitionHandle t) {
    const auto* d = a->type_definition;
    if (d->is_by_ref(t) || d->is_pointer(t) || d->is_enum(t) || d->is_valuetype(t) || d->is_primitive(t))
        return false;
    const auto vm = d->get_vm_obj_type(t);
    return vm == REFRAMEWORK_VM_OBJ_TYPE_OBJECT || vm == REFRAMEWORK_VM_OBJ_TYPE_ARRAY;
}
inline Kind classify(const REFrameworkSDKData* a, REFrameworkTypeDefinitionHandle t, const char* name) {
    const auto* d = a->type_definition;
    if (d->is_by_ref(t) || d->is_pointer(t) || d->is_enum(t) || std::strcmp(name, "System.String") == 0)
        return Kind::invalid;
    Kind scalar = Kind::invalid;
    if (std::strcmp(name, "System.Boolean") == 0) scalar = Kind::boolean;
    if (std::strcmp(name, "System.Int32") == 0) scalar = Kind::i32;
    if (std::strcmp(name, "System.UInt32") == 0) scalar = Kind::u32;
    if (scalar != Kind::invalid)
        return d->is_primitive(t) && d->is_valuetype(t) ? scalar : Kind::invalid;
    return reference_type(a, t) ? Kind::reference : Kind::invalid;
}
enum class State { ok, stale, object, type, primitive, reference, fault };
struct Value { State state{}; lua_Integer scalar{}; std::uintptr_t reference{}; };
// All SDK calls and raw storage reads stay in this POD-only fault boundary.
inline Value read(const REFrameworkSDKData* a, REFrameworkTDBHandle db,
                  REFrameworkTypeDefinitionHandle expected, REFrameworkFieldHandle field,
                  Kind kind, void* object) noexcept {
    try {
        const auto operation = [=]() -> Value {
            if (a->functions->get_tdb() != db) return {State::stale};
            if (!object || !a->managed_object->is_managed_object(object)) return {State::object};
            const auto actual = a->managed_object->get_type_definition(
                static_cast<REFrameworkManagedObjectHandle>(object));
            if (!actual || !a->type_definition->is_derived_from(actual, expected)) return {State::type};
            const auto* raw = a->field->get_data_raw(field, object, false);
            if (kind == Kind::reference) {
                void* ref{};
                if (raw) std::memcpy(&ref, raw, sizeof(ref));
                if (!ref) return {State::ok};
                if (!a->managed_object->is_managed_object(ref)) return {State::reference};
                const auto address = reinterpret_cast<std::uintptr_t>(ref);
                if (address > static_cast<std::uintptr_t>(INT64_MAX)) return {State::reference};
                return {State::ok, 0, address};
            }
            if (!raw) return {State::primitive};
            if (kind == Kind::boolean) {
                std::uint8_t v{}; std::memcpy(&v, raw, sizeof(v)); return {State::ok, v != 0};
            }
            if (kind == Kind::i32) {
                std::int32_t v{}; std::memcpy(&v, raw, sizeof(v)); return {State::ok, v};
            }
            std::uint32_t v{}; std::memcpy(&v, raw, sizeof(v)); return {State::ok, v};
        };
        Value result{};
        return memory_guard(operation, &result) ? result : Value{State::fault};
    } catch (...) { return {State::fault}; }
}
// Reader upvalues: original five, expected type, TDB, field, scalar kind.
inline int query(lua_State* l) {
    bump(counters.queries);
    if (lua_gettop(l) != 1) return reject(l, "argument_count");
    if (!current(l)) return reject(l, "sdk_callbacks_changed");
    if (!exact_wrapper(l, 1)) return reject(l, "wrapper_not_supported");
    const auto* a = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    if (!available(a)) return reject(l, "field_api_unavailable");
    lua_pushvalue(l, lua_upvalueindex(3)); lua_pushvalue(l, 1);
    if (lua_pcall(l, 1, 1, 0) != LUA_OK) { bump(counters.errors); return lua_error(l); }
    if (lua_type(l, -1) != LUA_TLIGHTUSERDATA) return fail(l, "converter did not return a pointer");
    auto* object = lua_touserdata(l, -1); lua_pop(l, 1);
    const auto expected = static_cast<REFrameworkTypeDefinitionHandle>(lua_touserdata(l, lua_upvalueindex(6)));
    const auto db = static_cast<REFrameworkTDBHandle>(lua_touserdata(l, lua_upvalueindex(7)));
    const auto field = static_cast<REFrameworkFieldHandle>(lua_touserdata(l, lua_upvalueindex(8)));
    const auto kind = static_cast<Kind>(lua_tointeger(l, lua_upvalueindex(9)));
    const auto value = read(a, db, expected, field, kind, object);
    switch (value.state) {
    case State::stale: return fail(l, "bound TDB changed");
    case State::object: return fail(l, "expected managed field receiver");
    case State::type: return fail(l, "guard object type");
    case State::primitive: return fail(l, kind == Kind::boolean ? "boolean field" : "integer field");
    case State::reference: return fail(l, "expected positive managed reference");
    case State::fault: return fail(l, "native field query failed");
    case State::ok: break;
    }
    if (kind == Kind::reference) {
        bump(counters.ref_keys);
        if (!value.reference) { lua_pushboolean(l, false); return 1; }
        char hex[2 * sizeof(std::uintptr_t)];
        auto address = value.reference; auto pos = sizeof(hex);
        do { hex[--pos] = "0123456789abcdef"[address & 15]; address >>= 4; } while (address);
        lua_pushlstring(l, hex + pos, sizeof(hex) - pos); return 1;
    }
    bump(counters.scalar_keys);
    if (kind == Kind::boolean) lua_pushboolean(l, value.scalar != 0);
    else lua_pushinteger(l, value.scalar);
    return 1;
}
inline int bind(lua_State* l) {
    bump(counters.binds);
    if (lua_gettop(l) != 4 || !lua_isinteger(l, 1)) return reject(l, "binding_arguments");
    const auto hash = lua_tointeger(l, 1);
    if (hash < 0 || hash > UINT32_MAX) return reject(l, "type_key_unsupported");
    const char* names[3]{}; std::size_t lengths[3]{};
    for (int i = 0; i < 3; ++i) {
        if (lua_type(l, i + 2) != LUA_TSTRING) return reject(l, "binding_arguments");
        names[i] = lua_tolstring(l, i + 2, &lengths[i]);
        if (!lengths[i] || lengths[i] > 1023 || std::memchr(names[i], 0, lengths[i]))
            return reject(l, "type_key_unsupported");
    }
    if (!current(l)) return reject(l, "sdk_callbacks_changed");
    const auto* a = static_cast<const REFrameworkSDKData*>(lua_touserdata(l, lua_upvalueindex(1)));
    if (!available(a)) return reject(l, "field_api_unavailable");
    auto batch = metadata_lookup(l);
    REFrameworkTDBHandle db{}; REFrameworkTypeDefinitionHandle expected{};
    REFrameworkFieldHandle field{}; Kind kind{}; bool matched{}, fault{};
    try {
        const auto operation = [&]() {
            db = a->functions->get_tdb();
            if (!db) return false;
            expected = MetadataLookup::lookup(batch, a, db, static_cast<unsigned>(hash));
            if (!roundtrip(batch, a, db, expected) || a->type_definition->get_fqn(expected) != hash
                || !named(a, expected, names[0], lengths[0]) || !reference_type(a, expected)) return false;
            field = a->type_definition->find_field(expected, names[1]);
            if (!field || a->field->get_declaring_type(field) != expected
                || a->field->is_static(field) || a->field->is_literal(field)
                || a->tdb->get_field(db, a->field->get_index(field)) != field) return false;
            const auto* field_name = a->field->get_name(field);
            if (!field_name || std::strcmp(field_name, names[1]) != 0) return false;
            const auto type = a->field->get_type(field);
            if (!roundtrip(batch, a, db, type) || !named(a, type, names[2], lengths[2])) return false;
            kind = classify(a, type, names[2]);
            return kind != Kind::invalid && a->functions->get_tdb() == db;
        };
        fault = !memory_guard(operation, &matched);
    } catch (...) { fault = true; }
    if (fault) return reject(l, "field_resolution_failed", true);
    if (!matched) return reject(l, "field_not_resolved_exactly");
    for (int i = 1; i <= 5; ++i) lua_pushvalue(l, lua_upvalueindex(i));
    lua_pushlightuserdata(l, expected); lua_pushlightuserdata(l, db); lua_pushlightuserdata(l, field);
    lua_pushinteger(l, static_cast<lua_Integer>(kind)); lua_pushcclosure(l, query, 9); return 1;
}
inline int snapshot(lua_State* l) {
    if (lua_gettop(l) != 0) return fail(l, "snapshot takes no arguments");
    lua_createtable(l, 0, 12);
    bool saturated{};
#define WMP_FIELD_KEY_COUNTER(name) \
    { const auto v = counters.name.load(std::memory_order_relaxed); \
      lua_pushinteger(l, static_cast<lua_Integer>(v)); lua_setfield(l, -2, #name); \
      saturated = saturated || v == counter_limit; }
    WMP_FIELD_KEY_COUNTER(binds) WMP_FIELD_KEY_COUNTER(queries)
    WMP_FIELD_KEY_COUNTER(ref_keys) WMP_FIELD_KEY_COUNTER(scalar_keys)
    WMP_FIELD_KEY_COUNTER(unsupported) WMP_FIELD_KEY_COUNTER(errors)
#undef WMP_FIELD_KEY_COUNTER
    lua_pushliteral(l, "wmp.visibility_field_key.counters.v1"); lua_setfield(l, -2, "schema");
    lua_pushliteral(l, "plugin_lifetime_all_lua_states"); lua_setfield(l, -2, "scope");
    lua_pushboolean(l, false); lua_setfield(l, -2, "resettable");
    lua_pushboolean(l, false); lua_setfield(l, -2, "coherent");
    lua_pushboolean(l, saturated); lua_setfield(l, -2, "saturated");
    lua_pushinteger(l, static_cast<lua_Integer>(counter_limit)); lua_setfield(l, -2, "limit");
    return 1;
}
} // namespace field_key
