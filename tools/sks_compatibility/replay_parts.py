"""Replay real transformed SKS modules with synthetic objects only."""
import hashlib
import re
import sys
import subprocess
from pathlib import Path
HERE=Path(__file__).resolve().parent
def sha(data):
    return hashlib.sha256(data).hexdigest()

def sources(legacy,code,authors,helpers=None):
    from sks_motion_face_readers import source_replay
    tail='''
for _,key in ipairs({"ShapeKeySystem_Core.Scene","ShapeKeySystem_Core.Names",
    "ShapeKeySystem_Core.Util","ShapeKeySystem_Core.MotionScan","ShapeKeySystem_Games.Wilds.Adapter"}) do
    if pkg.preload[key] then assert(pkg.preload[key])(key) end
    local src=raw[key] or assert(input[key])
    assert(load(src,"="..key,"t"))
    print("scope",key,(src:gsub(".",function(c) return string.format("%02x",c:byte()) end)))
end
'''
    script=source_replay(code,authors,{"name":"r94-scope","features":{"same_scene_actor_retirement":"matched"}},tail)
    proc=subprocess.run(['lua','-E','-'],input=script.encode('ascii'),capture_output=True)
    if proc.returncode:raise RuntimeError(proc.stderr.decode('utf-8','replace'))
    blocks={}
    for line in proc.stdout.splitlines():
        if line.startswith(b'scope\t'):
            _,key,data=line.split(b'\t')
            blocks[key.decode('ascii')]=bytes.fromhex(data.decode('ascii'))
    assert len(blocks)==5
    pick={'SksMeshLayouts','SksTargetChannelLayouts','SksWildsActorParts','SksCompanion',
          'SksActorRetirement','SksChannelKeys'}
    for module,encoded in re.findall(rb'\["(WMPDependencyCompatibility\.\w+)"\]\s*=\s*"([^"]*)"',code):
        key=module.decode('ascii')
        if key.split('.')[-1] in pick:
            helper=re.sub(rb'\\([0-9]{3})',lambda x:bytes([int(x[1])]),encoded)
            assert legacy.build_sks.lua(helper).encode('ascii')[1:-1]==encoded
            blocks[key]=helper
    blocks.update(helpers or {})
    return blocks

def run(legacy,baseline,candidate,authors,helpers=None,require_hit=False):
    a=sources(legacy,baseline,authors)
    b=sources(legacy,candidate,authors,helpers)
    retirement=b['WMPDependencyCompatibility.SksActorRetirement']
    literal=legacy.build_sks.lua
    fixture=(HERE/'ScopeReplay.lua').read_bytes()
    scene='ShapeKeySystem_Core.Scene'
    print('Scene.sha256',sha(a[scene]),sha(b[scene]),'payload',sha(candidate),flush=True)
    script=("local run=assert(load("+literal(fixture)+",'=ScopeReplay','t'))\nrun("+
            ','.join(map(literal,[a,b,retirement]))+','+('true' if require_hit else 'false')+")\n")
    result=subprocess.run(['lua','-E','-'],input=script.encode('ascii'),capture_output=True)
    log=result.stdout.decode('utf-8','replace')
    print(log,end='',flush=True)
    if result.returncode:raise AssertionError(result.stderr.decode('utf-8','replace'))
    return {'control':sha(a[scene]),'candidate':sha(b[scene]),'log':log}
