#pragma once
// 在 wmp::visibility 中引入。只在一次同步装配里复用从索引 0 开始读过的 FQN。
// 相同 FQN 仍取最先出现的类型，不能直接改按名称查找。只存数值，不保存游戏对象。
struct MetadataLookup {
    using Type = REFrameworkTypeDefinitionHandle;
    using DB = REFrameworkTDBHandle;
    DB database{};
    decltype(REFrameworkTDB::find_type_by_fqn) find{};
    decltype(REFrameworkTDB::get_num_types) size{};
    decltype(REFrameworkTDB::get_type) at{};
    decltype(REFrameworkTDBTypeDefinition::get_index) index_of{};
    decltype(REFrameworkTDBTypeDefinition::get_fqn) hash_of{};
    unsigned* codes{};
    unsigned total{}, used{};
    bool closed{};

    void close() noexcept {
        closed = true;
        std::free(codes);
        codes = nullptr;
    }

    bool current(const REFrameworkSDKData* a, DB db) const {
        return db == database && find == a->tdb->find_type_by_fqn && at == a->tdb->get_type
            && size == a->tdb->get_num_types && hash_of == a->type_definition->get_fqn
            && index_of == a->type_definition->get_index && size(db) == total;
    }

    Type first(const REFrameworkSDKData* a, DB db, unsigned hash) {
        if (!codes) {
            database = db;
            find = a->tdb->find_type_by_fqn;
            at = a->tdb->get_type;
            size = a->tdb->get_num_types;
            hash_of = a->type_definition->get_fqn;
            index_of = a->type_definition->get_index;
            if (!size || !(total = size(db))) return nullptr;
            codes = static_cast<unsigned*>(std::malloc(sizeof(unsigned) * total));
            if (!codes) return nullptr;
        } else if (!current(a, db)) return nullptr;

        const auto end = codes + used;
        const auto match = std::find(codes, end, hash);
        unsigned i = static_cast<unsigned>(match - codes);
        // 按需延长前缀。不提前反射后面的类型，也不改变 Lua 申请绑定的顺序。
        while (i == used && used < total) {
            const auto row = at(db, used);
            if (!row) return nullptr;
            codes[used++] = hash_of(row);
            if (codes[i] == hash) break;
            ++i;
        }
        if (i == used || a->functions->get_tdb() != db || !current(a, db)) return nullptr;
        const auto t = at(db, i);
        return t && index_of(t) == i && hash_of(t) == hash ? t : nullptr;
    }

    static Type lookup(MetadataLookup* batch, const REFrameworkSDKData* a, DB db, unsigned hash) {
        const auto direct = a->tdb->find_type_by_fqn;
        if (!batch || batch->closed) return direct(db, hash);

        // 第一次仍由 SDK 决定结果。只有按索引取到同一类型，后续请求才复用已读前缀。
        const bool first_call = !batch->codes;
        const auto original = first_call ? direct(db, hash) : nullptr;
        if (first_call && !original) {
            batch->close();
            return nullptr;
        }
        try {
            Type t{};
            const auto read = [&]() { return batch->first(a, db, hash); };
            if (memory_guard(read, &t) && t && (!first_call || t == original)) return t;
        } catch (...) {}
        // 可选接口异常、缺项或 TDB 改变时放弃临时索引，本次及后续按原接口查询。
        batch->close();
        return first_call && direct == a->tdb->find_type_by_fqn ? original : a->tdb->find_type_by_fqn(db, hash);
    }
};

inline MetadataLookup* metadata_lookup(lua_State* l) {
    const int i = lua_upvalueindex(6);
    if (lua_type(l, i) != LUA_TUSERDATA || lua_rawlen(l, i) != sizeof(MetadataLookup)) return nullptr;
    return static_cast<MetadataLookup*>(lua_touserdata(l, i));
}
