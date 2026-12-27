"""Test131: use the existing optional binding reader outside the author's startup inventory."""
from pathlib import Path
HERE=Path(__file__).resolve().parent
def apply(legacy,code):
    text=code.decode('ascii')
    prev="""    assert(guard.first == exists.first and fast.first == guard.last + 1
        and alternate.first == fast.last + 1 and alternate.last == exists.last, "unexpected file existence reader")"""
    text=legacy.once(text,prev,(HERE/'BindingIndex131.lua').read_text('ascii').rstrip())
    text=legacy.once(text,".SksBindingAbsence\").register(@api)', u)",".SksBindingAbsence\").register(@api'..scope..')', u)")
    text=legacy.once(text,'function M.register(util)','function M.register(util, scanning, reader_io, reader_json, reader_fs)')
    text=legacy.once(text,'glob=fs_lib.glob, missing=missing}', 'glob=fs_lib.glob, missing=missing, scanning=scanning}')
    text=legacy.once(text,'if not bound.missing(path) then return false end',
                     'if (bound.scanning and bound.scanning()) or not bound.missing(path) then return false end')
    text=legacy.once(text,'owner = nil\\010    if not native(bind_absence)',
       'owner = nil\\010    if scanning and (io_lib~=reader_io or json_lib~=reader_json or fs_lib~=reader_fs) then return end\\010    if not native(bind_absence)')
    data=text.encode('ascii')
    legacy.build_sks.check_syntax(data)
    return data
