"""Exercise startup and reload consumers from the actual unified installer."""
from pathlib import Path
from zipfile import ZipFile
import json
import sys

from lupa.lua54 import LuaRuntime

root = Path(__file__).resolve().parents[1]
version = json.loads((root / 'source_manifest.json').read_bytes())['version']
path = Path(sys.argv[1]) if len(sys.argv) > 1 else root / f'dist/WildsMakeoverProject_v{version}/WildsMakeoverProject_v{version}.zip'
prefix = 'reframework/autorun/WildsMakeoverProject/'
with ZipFile(path) as archive:
    assert archive.testzip() is None
    files = {name: archive.read(name) for name in archive.namelist()}
assert len({name.casefold() for name in files}) == len(files)
assert not any(name.endswith(('/Settings.json','/PersonalFaceCache.json','/BoneSystem.dll','/UnifiedBonesystem.dll')) for name in files)
assert not any("shapekeysystem" in name.lower() or "/wmpsks" in name.lower() for name in files)
assert f'Main.VERSION = "{version}"'.encode() in files[prefix + 'Main.lua']
for name in ('SkeletonBackend','SkeletonClient','BoneSystemClient','UbsClient','UbsSkeleton'):
    assert prefix + name + '.lua' in files
with ZipFile(root / 'compatibility/BoneSystemLookupFix_v1.0.0.zip') as compatibility:
    assert prefix + 'Compatibility/BoneSystemLookupEntry.lua' not in files
    assert not any(b'package.loadlib' in data for name,data in files.items() if name.endswith('.lua'))
    for name in ('reframework/autorun/BoneSystemLookupFix/Lookup.lua',
                 'reframework/autorun/BoneSystemLookupFix/bootstrap.lua','reframework/plugins/BoneSystemLookupFix.dll'):
        assert files[name] == compatibility.read(name)

lua = LuaRuntime(unpack_returned_tuples=True)
compile_text = lua.eval('function(s,n) local f,e=load(s,n,"t"); assert(f,e) end')
for name, data in files.items():
    if name.endswith('.lua'): compile_text(data,name)

# 逐个核对安装包里的坐标、旋转字节和时间轴。测试调用的是安装包实际解码代码。
compare_timeline = lua.eval('''
    function(original, installed)
        local function equal(left, right)
            assert(type(left) == type(right))
            if type(left) == 'table' then
                for key, value in pairs(left) do equal(value, right[key]) end
                for key in pairs(right) do assert(left[key] ~= nil) end
            elseif type(left) == 'number' then
                assert(math.type(left) == math.type(right) and left == right)
                assert(string.pack('<d', left) == string.pack('<d', right))
            else
                assert(left == right)
            end
        end
        return equal(assert(load(original, 'source', 't'))(), assert(load(installed, 'archive', 't'))())
    end
''')
compare_timeline((root / 'src/runtime/NpcSmallGroundSitData.lua').read_bytes(),
                 files[prefix + 'NpcSmallGroundSitData.lua'])

def package_text(filename):
    name = str(filename).replace('\\','/')
    if name == 'src/runtime/BoneSystemLookupEntry.lua':
        name = 'reframework/autorun/BoneSystemLookupFix.lua'
    elif name.startswith('src/runtime/'):
        name = prefix + name.removeprefix('src/runtime/')
    if name.startswith('reframework/'):
        return files[name].decode() if name in files else None
    return (root / name).read_text(encoding='utf-8')

def runtime():
    env = LuaRuntime(unpack_returned_tuples=True)
    env.globals().arg = env.table()
    env.globals().package_text = package_text
    env.execute('''
        loadfile = function(filename, mode, scope)
            local source = package_text(filename)
            if not source then return nil, "module not packaged" end
            return load(source, "@" .. filename, mode or "t", scope or _G)
        end
    ''')
    return env

for test in ('compatibility_status','native_bindings','skeleton_backend','private_skeleton_startup','early_static_startup','avm_catalog','npc_avm_presets','npc_policy_reload',
             'npc_empty_chest','npc_scene_reclamation','npc_adult_leg_reload','ubs_private_skeleton','ubs_native_restore','ubs_restore_visibility',
             'npc_live_menu','npc_static_input','npc_skeleton_reload','npc_live_reload','npc_live_native', 'sks_native_policy','sks_scene_link',
             'npc_visibility_late_head','npc_head_appearance','npc_face_prefab_loading','npc_face_capture','npc_fixed_face_reload',
             'outfit_source_store','outfit_source_reload','outfit_source_menu','npc_reload_changes'):
    runtime().execute((root / f'tests/{test}.lua').read_text(encoding='utf-8'))

# Execute the registered lookup entry, including its once-per-VM guard.
runtime().execute('''
    for _,case in ipairs({{true,false,1},{false,true,0},{false,false,0},{true,true,0}}) do
        local calls,env = 0,{}
        setmetatable(env,{__index=_G}); env._G=env
        env.WMPStaticSession={skeleton_installed=function(name)
            return name == "bonesystem" and case[1] or name == "ubs" and case[2]
        end}
        env.package={loadlib=function() error("unexpected library load") end}
        env.WMPStaticSession.bindings={bonesystem_lookup_bootstrap=function() calls=calls+1 end}
        env.log={error=function(message) error(message) end}
        env.loadfile=function(path) return loadfile(path,"t",env) end
        for i=1,2 do assert(env.loadfile("reframework/autorun/BoneSystemLookupFix.lua"))() end
        assert(calls == case[3])
    end
''')
print(f'PASS unified installer: {len(files)} members, Lua compilation, exclusive bootstrap and packaged consumers')
