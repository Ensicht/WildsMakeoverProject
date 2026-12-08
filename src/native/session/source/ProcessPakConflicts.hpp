#pragma once
#include <windows.h>
#include <bcrypt.h>
#include <array>
#include <algorithm>
#include <bit>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace wmp::static_npc::publication::pak {
namespace fs = std::filesystem;
struct OfficialPak { std::string_view name; std::uint64_t manifest_bytes; };
struct PackedEntry {
    std::uint64_t offset, bytes, flags, expanded;
};
using Entries = std::unordered_multimap<std::uint64_t, PackedEntry>;
using VerifiedStock = std::map<std::wstring, std::unordered_set<std::uint64_t>>;

struct Conflicts {
    std::unordered_set<std::uint64_t> custom;
    std::unordered_set<std::uint64_t> changed;
};

inline char lower(char ch) { return ch >= 'A' && ch <= 'Z' ? char(ch + 'a' - 'A') : ch; }
inline char upper(char ch) { return ch >= 'a' && ch <= 'z' ? char(ch + 'A' - 'a') : ch; }

// RE path keys use MurmurHash3 x86-32, seed -1, on lower and upper UTF-16LE.
inline std::uint32_t path_hash(std::string_view path, char (*fold)(char)) {
    constexpr std::uint32_t c1 = 0xcc9e2d51, c2 = 0x1b873593;
    const auto mix = [](std::uint32_t word) { return std::rotl(word * c1, 15) * c2; };
    std::uint32_t hash = 0xffffffff;
    std::size_t at = 0;
    for (; at + 1 < path.size(); at += 2) {
        const auto word = static_cast<std::uint32_t>(static_cast<unsigned char>(fold(path[at])))
            | (static_cast<std::uint32_t>(static_cast<unsigned char>(fold(path[at + 1]))) << 16);
        hash = std::rotl(hash ^ mix(word), 13) * 5 + 0xe6546b64;
    }
    if (at < path.size()) hash ^= mix(static_cast<unsigned char>(fold(path[at])));
    hash ^= static_cast<std::uint32_t>(path.size() * 2);
    hash = (hash ^ (hash >> 16)) * 0x85ebca6b;
    hash = (hash ^ (hash >> 13)) * 0xc2b2ae35;
    return hash ^ (hash >> 16);
}
inline std::uint64_t key(std::string_view path) {
    return (static_cast<std::uint64_t>(path_hash(path, lower)) << 32) | path_hash(path, upper);
}

inline std::uint64_t manifest_size(std::wstring_view filename, std::span<const OfficialPak> official) {
    for (const auto& pak : official) {
        if (std::equal(filename.begin(), filename.end(), pak.name.begin(), pak.name.end(),
                       [](wchar_t left, char right) { return left == lower(right); }))
            return pak.manifest_bytes;
    }
    return 0;
}

// 读取 RE PAK 的文件目录。仅解开目录掩码，资源本身仍由游戏读取。
inline bool decode_index(std::span<std::byte> table, std::array<UCHAR, 128> stored_key) {
    // 文件格式的公开 RSA 参数。PAK 写成小端，Windows 的 RSA 接口使用大端。
    constexpr std::array<UCHAR, 128> modulus{
        0x7d,0x0b,0xf8,0xc1,0x7c,0x23,0xfd,0x3b,0xd4,0x75,0x16,0xd2,0x33,0x21,0xd8,0x10,
        0x71,0xf9,0x7c,0xd1,0x34,0x93,0xba,0x77,0x26,0xfc,0xab,0x2c,0xee,0xda,0xd9,0x1c,
        0x89,0xe7,0x29,0x7b,0xdd,0x8a,0xae,0x50,0x39,0xb6,0x01,0x6d,0x21,0x89,0x5d,0xa5,
        0xa1,0x3e,0xa2,0xc0,0x8c,0x93,0x13,0x36,0x65,0xeb,0xe8,0xdf,0x06,0x17,0x67,0x96,
        0x06,0x2b,0xac,0x23,0xed,0x8c,0xb7,0x8b,0x90,0xad,0xea,0x71,0xc4,0x40,0x44,0x9d,
        0x1c,0x7b,0xba,0xc4,0xb6,0x2d,0xd6,0xd2,0x4b,0x62,0xd6,0x26,0xfc,0x74,0x20,0x07,
        0xec,0xe3,0x59,0x9a,0xe6,0xaf,0xb9,0xa8,0x35,0x8b,0xe0,0xe8,0xd3,0xcd,0x45,0x65,
        0xb0,0x91,0xc4,0x95,0x1b,0xf3,0x23,0x1e,0xc6,0x71,0xcf,0x3e,0x35,0x2d,0x6b,0xe3,
    };
    const BCRYPT_RSAKEY_BLOB header{BCRYPT_RSAPUBLIC_MAGIC,1024,3,128,0,0};
    std::array<UCHAR, sizeof(header)+3+modulus.size()> blob{};
    std::memcpy(blob.data(),&header,sizeof(header));
    const auto exponent = blob.begin() + sizeof(header);
    exponent[0]=1;
    exponent[2]=1;
    std::reverse_copy(modulus.begin(),modulus.end(),exponent+3);
    std::reverse(stored_key.begin(),stored_key.end());
    BCRYPT_ALG_HANDLE algorithm{};
    if (BCryptOpenAlgorithmProvider(&algorithm,BCRYPT_RSA_ALGORITHM,nullptr,0)<0) return false;
    BCRYPT_KEY_HANDLE key_handle{};
    const auto status = BCryptImportKeyPair(algorithm,nullptr,BCRYPT_RSAPUBLIC_BLOB,
        &key_handle,blob.data(),static_cast<ULONG>(blob.size()),0);
    std::array<UCHAR,128> mask{};
    ULONG size{};
    const bool decoded = status >= 0 && BCryptEncrypt(key_handle,stored_key.data(),
        static_cast<ULONG>(stored_key.size()),nullptr,nullptr,0,mask.data(),
        static_cast<ULONG>(mask.size()),&size,BCRYPT_PAD_NONE)>=0 && size==mask.size();
    if (key_handle) BCryptDestroyKey(key_handle);
    BCryptCloseAlgorithmProvider(algorithm,0);
    if (!decoded) return false;
    std::reverse(mask.begin(),mask.end());
    for (std::size_t i=0; i<table.size(); ++i)
        table[i] ^= static_cast<std::byte>((i+mask[i%32]*mask[i%29])&255);
    return true;
}

inline std::uint64_t swap_hash_halves(std::uint64_t value) { return std::rotl(value,32); }

inline bool index(const fs::path& path, const std::unordered_set<std::uint64_t>& wanted,
                  std::unordered_set<std::uint64_t>& conflicts, std::uint64_t& budget,
                  Entries* packed = nullptr) {
    struct Header { char magic[4]; std::uint8_t major, minor; std::uint16_t flags; std::uint32_t count, pad; };
    struct Entry { std::uint32_t low, high; std::uint64_t offset, packed, expanded, flags, checksum; };
    struct Alias { std::uint64_t stored, public_hash; };
    static_assert(sizeof(Header) == 16 && sizeof(Entry) == 48 && std::endian::native == std::endian::little);
    constexpr unsigned padding=4, encrypted=8, marker=16, chunks=32, remap=64;
    constexpr unsigned supported=padding|encrypted|marker|chunks|remap;
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    const std::streamoff end = input.tellg();
    Header header{};
    input.seekg(0);
    if (!input.read(reinterpret_cast<char*>(&header), sizeof(header)) || std::memcmp(header.magic, "KPKA", 4)
        || end < static_cast<std::streamoff>(sizeof(header)) || header.major != 4
        || (header.flags & ~supported) || header.count > budget) return false;
    const auto size = static_cast<std::uint64_t>(end);
    auto position = std::uint64_t{sizeof(header)};
    auto can_read = [&](std::uint64_t count) {
        if (position > size || count > size-position) return false;
        position += count;
        return true;
    };
    auto read = [&](void* data, std::uint64_t bytes) {
        return can_read(bytes) && input.read(static_cast<char*>(data),static_cast<std::streamsize>(bytes)).good();
    };
    if (header.count==0) return true;
    const auto bytes = sizeof(Entry)*std::uint64_t{header.count};
    if (bytes>size-position) return false;
    budget -= header.count;
    std::vector<Entry> entries(header.count);
    if (!read(entries.data(),bytes)) return false;
    const auto skip = ((header.flags & marker) ? 4u : 0u) + ((header.flags & padding) ? 9u : 0u);
    if (!can_read(skip) || !input.seekg(skip,std::ios::cur)) return false;

    std::unordered_multimap<std::uint64_t,std::uint64_t> aliases;
    if (header.flags & remap) {
        std::uint64_t count{};
        if (!read(&count,sizeof(count)) || count>budget || count>(size-position)/sizeof(Alias)) return false;
        budget -= count;
        for (std::uint64_t i=0; i<count; ++i) {
            Alias alias{};
            if (!read(&alias,sizeof(alias))) return false;
            const auto key = swap_hash_halves(alias.public_hash);
            if (packed || wanted.contains(key)) aliases.emplace(swap_hash_halves(alias.stored),key);
        }
    }
    if (header.flags & encrypted) {
        std::array<UCHAR,128> stored_key{};
        if (!read(stored_key.data(),stored_key.size()) ||
            !decode_index(std::as_writable_bytes(std::span(entries)),stored_key)) return false;
    }
    std::uint32_t chunk_count{};
    if (header.flags & chunks) {
        std::uint32_t chunk_header[2]{};
        if (!read(chunk_header,sizeof(chunk_header)) || !can_read(std::uint64_t(chunk_header[1])*8)) return false;
        chunk_count=chunk_header[1];
    }
    if (header.flags & encrypted) {
        // 密钥或目录损坏时，不能把随机字节当成一个无冲突的目录。
        const auto plausible = std::count_if(entries.begin(),entries.end(),[&](const Entry& entry) {
            return (entry.offset>=position && entry.offset<size) ||
                ((entry.flags&0x1000000) && entry.offset<chunk_count);
        });
        if (static_cast<std::size_t>(plausible) <= entries.size()/2) return false;
    }
    if (packed) packed->reserve(entries.size() + aliases.size());
    for (const auto& entry : entries) {
        const auto hash = (static_cast<std::uint64_t>(entry.low) << 32) | entry.high;
        const auto record = [&](std::uint64_t key) {
            // 即使文件的压缩方式未知，也保留资源路径用于冲突识别。
            if (wanted.contains(key)) conflicts.insert(key);
            if (packed) packed->emplace(key, PackedEntry{entry.offset, entry.packed, entry.flags, entry.expanded});
        };
        record(hash);
        auto [first,last] = aliases.equal_range(hash);
        for (; first != last; ++first) if (first->second != hash) record(first->second);
    }
    return true;
}

inline const char* scan(const fs::path& root, const std::unordered_set<std::uint64_t>& wanted,
                        std::span<const OfficialPak> official, Conflicts& conflicts,
                        const VerifiedStock& verified = {}, std::span<const OfficialPak> inventory = {}) {
    std::uint64_t budget = 2'000'000;
    auto archive = [&](const fs::directory_entry& item, bool mod_directory) -> const char* {
        const auto& path = item.path();
        auto name = path.filename().native();
        for (auto& ch : name) if (ch >= L'A' && ch <= L'Z') ch = wchar_t(ch + L'a' - L'A');
        if (!name.ends_with(L".pak")) return nullptr;
        const auto attr = GetFileAttributesW(path.c_str());
        if (attr == INVALID_FILE_ATTRIBUTES || attr & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT))
            return "pak_path_unverified";
        const auto expected = mod_directory ? 0 : manifest_size(name, official);
        if (expected && item.file_size() == expected) return nullptr;
        const bool known = expected || (!mod_directory && manifest_size(name, inventory));
        if (!known)
            return index(path, wanted, conflicts.custom, budget) ? nullptr : "custom_pak_index_unverified";
        const auto stock = verified.find(name);
        if (stock == verified.end())
            return index(path, wanted, conflicts.changed, budget) ? nullptr : "changed_steam_pak_index_unverified";
        std::unordered_set<std::uint64_t> matching;
        if (!index(path, wanted, matching, budget)) return "changed_steam_pak_index_unverified";
        for (const auto key : matching) if (!stock->second.contains(key)) conflicts.changed.insert(key);
        return nullptr;
    };
    for (const auto& item : fs::directory_iterator(root))
        if (const auto* error = archive(item, false)) return error;
    const auto custom = root / L"pak_mods";
    const auto attr = GetFileAttributesW(custom.c_str());
    if (attr == INVALID_FILE_ATTRIBUTES)
        return GetLastError() == ERROR_FILE_NOT_FOUND ? nullptr : "custom_pak_path_unverified";
    if (!(attr & FILE_ATTRIBUTE_DIRECTORY) || attr & FILE_ATTRIBUTE_REPARSE_POINT) return "custom_pak_path_unverified";
    for (const auto& item : fs::recursive_directory_iterator(custom)) {
        const auto member = GetFileAttributesW(item.path().c_str());
        if (member == INVALID_FILE_ATTRIBUTES || member & FILE_ATTRIBUTE_REPARSE_POINT) return "custom_pak_path_unverified";
        if (!(member & FILE_ATTRIBUTE_DIRECTORY))
            if (const auto* error = archive(item, true)) return error;
    }
    return nullptr;
}
}
