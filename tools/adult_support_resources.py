"""Build the adult support JCNS palette from the two game-tested templates."""

import hashlib
import struct

PREFIX = "natives/STM/WildsMakeoverProject/Constraints/"
RESET_SHA256 = "64d806fe151d295c4a2302dea1531c9429c4c8eb07048f4e5e65940fd9a70b3a"
PLACE_SHA256 = "8c8606a617a5ff4f679268c82457e8e93e7cb2345f44c0b9ef033e188e6fc54c"
TEMPLATE_SIZE = 816

# Three output knots of the Y source record in the pinned Place template.
_Y_START = 0x254
_Y_KNOTS = struct.Struct("<3f")
_Y_END = _Y_START + _Y_KNOTS.size


def _require_template(raw, expected_hash, label):
    if (type(raw) is not bytes or len(raw) != TEMPLATE_SIZE
            or hashlib.sha256(raw).hexdigest() != expected_hash):
        raise ValueError(f"adult support {label} must be the pinned {TEMPLATE_SIZE}-byte JCNS102 template")


def payload(reset_bytes: bytes, place_bytes: bytes) -> dict[str, bytes]:
    """Return the unchanged reset and placements for each whole mm from 17 to 48."""
    _require_template(reset_bytes, RESET_SHA256, "reset")
    _require_template(place_bytes, PLACE_SHA256, "place")
    files = {PREFIX + "WMPAdultSupportReset.jcns.102": reset_bytes}
    before, after = place_bytes[:_Y_START], place_bytes[_Y_END:]
    for mm in range(17, 49):
        cm = mm / 10
        files[PREFIX + f"WMPAdultSupportPlace{mm:02d}.jcns.102"] = (
            place_bytes if mm == 48 else before + _Y_KNOTS.pack(cm, cm, cm) + after
        )
    return files
