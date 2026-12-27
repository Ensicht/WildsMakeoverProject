"""Append one independent, source-matched Names.keys feature to the SKS loader."""
from pathlib import Path

HERE = Path(__file__).resolve().parent
FEATURE = "raw_channel_keys"
BOUNDARY = "\nreturn M\n\nend)()\nlocal Loader = (function()"


def apply(legacy, code: bytes) -> bytes:
    """Apply after BindingIndex131.apply. Keep the old scene_channel_keys feature intact."""
    if not isinstance(code, bytes):
        raise TypeError("expected a bytes SKS compatibility payload")
    source = code.decode("ascii")
    if FEATURE in source or "__wmp_key_add_raw" in source:
        raise ValueError("raw channel keys already claimed")
    patch = (HERE / "NamesKeys65.lua").read_text(encoding="ascii").strip()
    if patch.count('id="' + FEATURE + '"') != 1:
        raise ValueError("incorrect raw key mechanism")
    out = legacy.once(source, BOUNDARY, "\n" + patch + "\n" + BOUNDARY).encode("ascii")
    legacy.build_sks.check_syntax(out)
    return out
