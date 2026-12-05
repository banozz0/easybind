"""Key and chord identity: one rule for conflicts, validate, the opener and the write path.

Hyprland binds a key either by keysym name (SLASH, B, XF86AudioMute) or by keycode (code:61). Two binds
collide when they name the same physical key, so names resolve to keycodes through the session's first
keyboard layout (libxkbcommon, level 1 of layout 1). A name the layout does not produce stays a name.
"""
import ctypes
import ctypes.util
import re

SHIFT, CTRL, ALT, MOD2, MOD3, SUPER, MOD5 = 1, 4, 8, 16, 32, 64, 128
MODS = {"SHIFT": SHIFT, "CTRL": CTRL, "CONTROL": CTRL, "ALT": ALT, "MOD2": MOD2, "MOD3": MOD3, "SUPER": SUPER,
        "MOD4": SUPER, "MOD5": MOD5}
MOD_NAMES = [(SUPER, "SUPER"), (MOD3, "MOD3"), (MOD5, "MOD5"), (MOD2, "MOD2"), (CTRL, "CTRL"), (ALT, "ALT"),
             (SHIFT, "SHIFT")]
KEY_RE = re.compile(r"^(code:\d{1,3}|[A-Za-z0-9_]{1,40})$")  # what easybind writes: a keysym name or code:NN


def chord(modmask, key):
    return " + ".join([n for bit, n in MOD_NAMES if modmask & bit] + [key])


def family_base(modmask):
    """A family is every modmask that differs only in Shift, Ctrl and Alt: its base is the rest (0 for Plain)."""
    return modmask & ~(SHIFT | CTRL | ALT)


def _base_names(modmask):
    base = family_base(modmask)
    return [n for bit, n in MOD_NAMES if base & bit]


def family_id(modmask):
    """'super', 'mod3', 'super+mod3', or 'plain': the family's base modifiers, named as Hyprland names them."""
    return "+".join(_base_names(modmask)).lower() or "plain"


def family_name(modmask):
    """'Super', 'Mod3', 'Super + Mod3', or 'Plain'."""
    return " + ".join(n.capitalize() for n in _base_names(modmask)) or "Plain"


def parse_chord(text):
    """'SUPER + SHIFT + code:10' -> (65, 'code:10'); ValueError for anything easybind would not write."""
    parts = [p.strip() for p in str(text).split("+")]
    if any(not p for p in parts):
        raise ValueError(f"not a chord: {text!r}")
    mask = 0
    for p in parts[:-1]:
        if p.upper() not in MODS:
            raise ValueError(f"unknown modifier {p!r} in {text!r}")
        mask |= MODS[p.upper()]
    key = parts[-1]
    if key.upper() in MODS or not KEY_RE.match(key):
        raise ValueError(f"not a key easybind writes: {key!r}")
    return mask, key


class Keymap:
    """keysym name (lowercase) -> keycode for a layout; empty when libxkbcommon is missing."""

    def __init__(self, layout="", variant="", options=""):
        self.codes, self.typing, self.typing_names = _codes(layout.split(",")[0], variant.split(",")[0], options)

    def types_text(self, key):
        """True when the key types a character bare or with Shift (xkb gives a printable character at level 1 or 2):
        letters, digits, space and every punctuation keysym, Shift-level names such as exclam included."""
        kind, value = self.ident(key)
        if kind == "code":
            return value in self.typing
        return value in self.typing_names or len(value) == 1
    def ident(self, key):
        """The physical identity of a bind's key: ('code', N) or ('name', lowercase name)."""
        k = str(key)
        m = re.fullmatch(r"code:(\d+)", k)
        if m:
            return ("code", int(m.group(1)))
        code = self.codes.get(k.lower())
        return ("code", code) if code else ("name", k.lower())


class _RuleNames(ctypes.Structure):
    _fields_ = [(n, ctypes.c_char_p) for n in ("rules", "model", "layout", "variant", "options")]


def _codes(layout, variant, options):
    lib_path = ctypes.util.find_library("xkbcommon")
    if not lib_path:
        return {}, set(), set()
    lib = ctypes.CDLL(lib_path)
    lib.xkb_context_new.restype = ctypes.c_void_p
    lib.xkb_context_new.argtypes = [ctypes.c_int]
    lib.xkb_keymap_new_from_names.restype = ctypes.c_void_p
    lib.xkb_keymap_new_from_names.argtypes = [ctypes.c_void_p, ctypes.POINTER(_RuleNames), ctypes.c_int]
    lib.xkb_keymap_key_get_syms_by_level.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint32,
                                                     ctypes.c_uint32, ctypes.POINTER(ctypes.POINTER(ctypes.c_uint32))]
    lib.xkb_keysym_get_name.argtypes = [ctypes.c_uint32, ctypes.c_char_p, ctypes.c_size_t]
    lib.xkb_keysym_to_utf32.restype = ctypes.c_uint32
    lib.xkb_keysym_to_utf32.argtypes = [ctypes.c_uint32]
    lib.xkb_keymap_unref.argtypes = [ctypes.c_void_p]
    lib.xkb_context_unref.argtypes = [ctypes.c_void_p]
    ctx = lib.xkb_context_new(0)
    if not ctx:
        return {}, set(), set()
    names = _RuleNames(None, None, (layout or "us").encode(), (variant or "").encode() or None,
                       (options or "").encode() or None)
    keymap = lib.xkb_keymap_new_from_names(ctx, ctypes.byref(names), 0)
    codes, typing, typing_names = {}, set(), set()
    if keymap:
        buf = ctypes.create_string_buffer(64)
        for code in range(8, 256):
            for level in (0, 1):  # bare, then Shift
                syms = ctypes.POINTER(ctypes.c_uint32)()
                if lib.xkb_keymap_key_get_syms_by_level(keymap, code, 0, level, ctypes.byref(syms)) > 0:
                    name = buf.value.decode().lower() if lib.xkb_keysym_get_name(syms[0], buf, 64) > 0 else ""
                    if level == 0 and name:  # key identity: only the bare keysym names the key (Hyprland
                        codes.setdefault(name, code)  # matches XF86AudioPause apart from XF86AudioPlay)
                    ch = lib.xkb_keysym_to_utf32(syms[0])
                    if ch >= 32 and ch != 127:
                        typing.add(code)
                        if name:
                            typing_names.add(name)
        lib.xkb_keymap_unref(keymap)
    lib.xkb_context_unref(ctx)
    return codes, typing, typing_names
