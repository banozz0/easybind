"""`easybind read`: every live bind, grouped into families and modifier layers, with its owning file and action.

Schema: contract/schema.json.
"""
import json
import re
import shlex
from collections import Counter, defaultdict
from itertools import combinations
from pathlib import Path

from .keys import ALT, CTRL, SHIFT, SUPER, Keymap, chord, family_base, family_id, family_name
from .sources import MARKERS, Source, effective

DATA = Path(__file__).resolve().parent.parent / "data"
COMBOS = sorted(sum(c) for n in range(4) for c in combinations((SHIFT, CTRL, ALT), n))  # 0 1 4 5 8 9 12 13
WRITES_TO = "~/.config/hypr/bindings.lua"  # every edit lands in easybind's block here
GROUPS = [
    {"id": "apps", "name": "Apps", "color": "#d2ab8d"},
    {"id": "win", "name": "Windows", "color": "#96b7d0"},
    {"id": "ws", "name": "Workspaces", "color": "#b7a1c8"},
    {"id": "cap", "name": "Captures", "color": "#d88d91"},
    {"id": "sys", "name": "System", "color": "#7e8970"},
    {"id": "media", "name": "Media", "color": "#c5cc91"},
]
CATEGORY_GROUP = {"Workspaces": "ws", "Window Management": "win", "Media & Audio": "media",
                  "Menus & System": "sys", "Applications": "apps"}

CAPTURE = {
    "proven": True,
    "evidence": "A capture spike on Hyprland 0.56 (Quickshell ShortcutInhibitor on the editor's own window) recorded "
                "chords without the live bind firing, under the conditions below.",
    "conditions": [
        "easybind runs standalone (quickshell -p <easybind/qml>), as the spike did; never inside the Omarchy shell.",
        "The inhibitor (Quickshell ShortcutInhibitor) sits on easybind's own overlay window, never a helper window: "
        "Hyprland does not return keyboard focus to easybind when a helper surface closes.",
        "It is enabled only while recording and stays enabled until every key is up, so release binds "
        "(a modifier tap) never fire when recording ends.",
        "A bare modifier press (Super, Shift, Ctrl, Alt) never records a chord.",
        "Escape with no modifiers cancels; easybind also cancels on its own timeout.",
        "Qt's key modifiers have no Mod3 or Mod5: a key Qt cannot name refuses the recording and never adds a "
        "modifier; a chord on those layers is picked on the map instead.",
        "The emergency dont_inhibit bind in `install` must ship with capture.",
        "Capture lives in easybind's QML window; the CLI has no capture verbs. `easybind validate` checks a recorded "
        "chord.",
    ],
    "unverified": [
        "A tap-only key bound with release + ignore_mods (code:66): wtype cannot inject it; covered by a stand-in.",
        "A bare Super tap during recording: only a Shift-class bare modifier was injected.",
    ],
}
INSTALL = [{
    "id": "emergency-bind",
    "required": True,
    "phase": "first run",
    "what": "A permanent dont_inhibit bind, SUPER + CTRL + ALT + SHIFT + ESCAPE, that runs "
            "backend/easybind-emergency.sh to kill a hung easybind holding the shortcuts inhibitor, so it cannot "
            "lock out every bind.",
    "where": "easybind's block in ~/.config/hypr/bindings.lua, with the opener, added at first run only after "
             "the user says yes; easybind never edits hyprland.lua.",
    "rules": ["dont_inhibit = true", "a chord free in every layer (checked before the block is written)",
              "kill by pidfile ($XDG_RUNTIME_DIR/easybind/easybind.pid, written by backend/easybind-open.sh), "
              "never pkill -f",
              "kill only a process whose argv is exactly three words: quickshell or qs, then -p or --path, then "
              "a path resolving to the easybind checkout's qml dir (a trailing / or /shell.qml allowed; a relative "
              "path is resolved from the process's cwd). easybind runs standalone, so the Omarchy shell is never "
              "the target",
              "easybind shows the bind read-only: no edit changes it (dont_inhibit binds are refused); only the "
              "first-run block write adds it"],
}]


def group_for(text, category=None):
    if category in CATEGORY_GROUP:
        return CATEGORY_GROUP[category]
    s = (text or "").lower()  # keyword rules: a bind with no catalog category gets a group from its words
    if "workspace" in s:
        return "ws"
    if re.search(r"screenshot|record|ocr|colou?r pick|capture|webcam", s):
        return "cap"
    if re.search(r"volume|bright|mute|play|pause|track|audio|mic|media|kbd|keyboard light", s):
        return "media"
    if re.search(r"window|focus|swap|full ?screen|float|split|group|monitor|gaps|pseudo|pin|resize|grow|shrink|"
                 r"expand|centre|center|close|minimi|scratchpad", s):
        return "win"
    if re.search(r"menu|lock|power|theme|wallpaper|clipboard|emoji|notif|bar|toggle|nightlight|idle|reload|shell|"
                 r"keybind|calculator|dictat|touchpad|suspend|logout|transcri", s):
        return "sys"
    return "apps"


def _vendored(name):
    return json.loads((DATA / name).read_text())["actions"]


def static_actions():
    """The vendored Omarchy catalog."""
    omarchy = []
    for e in _vendored("omarchy-catalog.json"):
        a = {"id": e["id"], "name": e["name"], "group": group_for(e["name"], e["category"]), "source": "omarchy",
             "command": e["command"], "description": e["description"]}
        if e["dispatcher"].startswith("hl."):
            a["lua"] = e["dispatcher"]
        omarchy.append(a)
    return omarchy


def program_of(command):
    """The program a shell command runs: its first word after any VAR=value assignments, or None."""
    try:
        words = shlex.split(command or "")
    except ValueError:
        words = (command or "").split()
    return next((w for w in words if not re.fullmatch(r"[A-Za-z_]\w*=.*", w)), None)


def runnable(a, src):
    """Can this action run here? A dispatcher (lua) always can; a command needs its program on PATH."""
    if a.get("lua"):
        return True
    program = program_of(a.get("command"))
    return bool(program) and src.installed(program)


MAX_APPS = 1024


def app_actions(src):
    """Installed apps from .desktop files: the first directory wins for an id, as XDG lookup does.
    The command is always gtk-launch <id>; the file's Exec line is untrusted and never used."""
    seen = {}
    for d in src.app_dirs:
        if not d.is_dir():
            continue
        for f in sorted(d.glob("*.desktop")):
            if len(seen) >= MAX_APPS:
                break
            if f.stem not in seen:
                seen[f.stem] = _desktop_entry(f)
    apps = []
    for app_id, e in sorted(seen.items(), key=lambda kv: kv[0].lower()):
        if not e or e.get("Type") != "Application" or e.get("NoDisplay") == "true" or e.get("Hidden") == "true":
            continue
        if not e.get("Name"):
            continue
        apps.append({"id": "app." + app_id, "name": e["Name"], "group": "apps", "source": "app",
                     "command": "gtk-launch " + app_id})
    return apps


def _desktop_entry(path):
    try:
        with path.open(errors="replace") as fh:
            text = fh.read(65536)
    except OSError:
        return None
    entry, inside = {}, False
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("["):
            if inside:
                break
            inside = line == "[Desktop Entry]"
        elif inside and "=" in line:
            k, _, v = line.partition("=")
            entry.setdefault(k.strip(), v.strip())
    return entry


CUSTOM = {"id": "custom", "name": "Your own command", "group": "apps", "source": "custom", "command": ""}


def actions(src):
    """The catalog easybind offers: only actions that can run on this machine, so nothing dead is offered."""
    return [a for a in static_actions() + app_actions(src) if runnable(a, src)] + [CUSTOM]


def families_of(masks, main):
    """One family per base modmask in use, Super then Plain then the rest by modmask. Each lists its eight
    Shift/Ctrl/Alt layers, empty ones included (the view dims them); count is main-map binds only."""
    bases = sorted({family_base(m) for m in masks}, key=lambda b: (b != SUPER, b != 0, b))
    return [{"id": family_id(b), "name": family_name(b),
             "layers": [{"modmask": b | c, "chord": chord(b | c, "").rstrip(" +") or "(no modifier)",
                         "count": main[b | c]} for c in COMBOS]}
            for b in bases]


def _key_of(row, block):
    """The key as the config wrote it: Lua binds report an empty JSON key, so take the text output's
    chord (`SUPER + code:10`) and keep its last part."""
    if row["key"]:
        return row["key"]
    return (block.get("key") or "").split(" + ")[-1].strip()


def blocked(modmask, submap, key, mouse, flags):
    """Why easybind must not write this bind, or None. One rule for read, validate and the write path."""
    if submap:
        return f"binds in the {submap} submap are read-only"
    if mouse or key.startswith("mouse"):
        return "mouse binds are read-only"
    if key.startswith("switch:"):
        return "lid and switch binds are read-only"
    if "ignore_mods" in flags:
        return "keyboard-behaviour binds (ignore_mods, such as a tap-only key) are read-only"
    if "dont_inhibit" in flags:
        return "the emergency release bind (dont_inhibit) is read-only: it must survive every edit"
    return None


def shadows_after(events, writes_to, chord_id):
    """{chord id: the last bind/unbind of it} for events after bindings.lua finished loading: easybind's block runs
    at that point, so a chord set again later would lose a easybind save on reload. None if bindings.lua never loads."""
    ends = [i for i, e in enumerate(events) if e["kind"] == "loaded" and Path(e["file"]) == writes_to]
    if not ends:
        return None
    return {chord_id(e["submap"], e["modmask"], e["key"]): e for e in events[ends[-1] + 1:]
            if e["kind"] not in MARKERS}


class Model:
    """One consistent picture of the session: hyprctl's binds, the config's events, the keymap, and the
    contract-shaped binds built from them. read, validate, plan and apply all start here."""

    def __init__(self, src=None):
        self.src = src = src or Source.from_env()
        scan, kb = src.scan(), src.keyboard_query()  # the scan and the keyboard query run while hyprctl is read
        self.rows, blocks = src.binds()
        self.keymap = Keymap(*src.keyboard(kb))
        self.events = src.events(scan)
        self.decls = effective(self.events, self.chord_id)
        self.writes_to = src.home / ".config/hypr/bindings.lua"
        self.shadows = shadows_after(self.events, self.writes_to, self.chord_id)
        self.actions = actions(src)
        self.binds, self.unattributed = self._binds(blocks)

    def chord_id(self, submap, modmask, key):
        """Chord identity: two binds collide when they name the same physical key (keys.Keymap.ident)."""
        return (submap, modmask, self.keymap.ident(key))

    def shadowed(self, submap, modmask, key):
        """The event that sets this chord again after bindings.lua (so a easybind save there would not stick), or None."""
        if self.shadows is None:
            return {"file": str(self.writes_to), "line": 0, "kind": "not loaded"}
        return self.shadows.get(self.chord_id(submap, modmask, key))

    def on(self, modmask, key):
        """The main-map binds on exactly this chord."""
        target = self.chord_id("", modmask, key)
        return [b for b in self.binds if self.chord_id(b["submap"], b["modmask"], b["key"]) == target]

    def conflicts(self, modmask, key, exclude=()):
        """Main-map binds a new bind on (modmask, key) would collide with: the same physical chord, or a
        bind on that key that ignores modifiers. exclude: bind ids being replaced."""
        ident = self.keymap.ident(key)
        return [b for b in self.binds if b["id"] not in exclude and b["submap"] == ""
                and self.keymap.ident(b["key"]) == ident
                and (b["modmask"] == modmask or "ignore_mods" in b["flags"])]

    def verdict(self, modmask, key, replaces=None):
        """Can easybind write a bind on this chord now? The one answer validate, plan and the opener use."""
        replaced = [b for b in self.on(modmask, key) if b["id"] == replaces]
        shadow = self.shadowed("", modmask, key)
        reason = blocked(modmask, "", key, False, [])
        # A new Plain bind on a typing key would take over typing; editing the action of one already there
        # (replaces names it) is allowed, as read lists it editable.
        if not reason and not replaced and modmask in (0, SHIFT) and self.keymap.types_text(key):
            reason = "a Plain chord on a key that types (bare or with Shift) would take over typing everywhere"
        return {"reason": reason,
                "conflicts": self.conflicts(modmask, key, exclude=[replaces] if replaces else []),
                "readOnly": [b for b in replaced if not b["source"]["editable"]],
                "shadowedBy": shadow and {"file": self.src.display(shadow["file"]), "line": shadow["line"]}}

    def _binds(self, blocks):
        by_command, by_name = {}, {}
        for a in self.actions:
            if a.get("command"):
                by_command.setdefault(a["command"], a)
            by_name.setdefault(a["name"].lower(), a)
        by_chord = defaultdict(list)
        for d in self.decls:
            by_chord[(d["submap"], d["modmask"], d["key"].lower())].append(d)
        binds, ids, unattributed = [], {}, 0
        for row, block in zip(self.rows, blocks):
            key = _key_of(row, block)
            mask, sub, desc = row["modmask"], row["submap"], row["description"]
            matches = by_chord[(sub, mask, key.lower())]
            decl = ([d for d in matches if d["description"] == desc] or matches or [None])[-1]
            unattributed += decl is None
            fam = family_id(mask)
            mouse = bool(row["mouse"]) or key.startswith("mouse")
            flags = sorted(set((decl or {}).get("flags", [])) | {f for f, on in (
                ("release", row["release"]), ("submap_universal", row["submap_universal"] == "true"),
                ("locked", row["locked"]), ("repeating", row["repeat"]), ("non_consuming", row["non_consuming"]),
                ("long_press", row["longPress"]), ("catch_all", row["catch_all"])) if on})
            reason = blocked(mask, sub, key, mouse, flags)
            if not reason and decl and decl["kind"] == "exec" and decl["arg"].endswith("/easybind-open.sh"):
                reason = "the easybind opener (Super+/) is read-only: easybind must always be reachable"
            source = {"file": self.src.display((decl or {}).get("file")), "editable": reason is None,
                      "line": decl["line"] if decl else None, "writesTo": WRITES_TO if reason is None else None,
                      "readOnlyReason": reason}
            if reason is None and self.shadowed(sub, mask, key) is not None:
                source["editShadowed"] = True  # set again after bindings.lua: a save there loses on reload

            action = _action_for(decl, desc, by_command, by_name)
            bid = f"{sub}|{mask}|{key}" + ("|release" if row["release"] else "") + ("|mouse" if mouse else "")
            n = ids.get(bid, 0)
            ids[bid] = n + 1
            if n:
                bid += f"|{n + 1}"
            binds.append({"id": bid, "modmask": mask, "key": key, "chord": chord(mask, key), "submap": sub,
                          "family": fam, "description": desc, "action": action,
                          "group": action.get("group") or group_for(desc or key), "source": source, "mouse": mouse,
                          "flags": flags})
        return binds, unattributed


def read(src=None):
    m = Model(src)
    main = Counter(b["modmask"] for b in m.binds if b["submap"] == "")
    families = families_of({b["modmask"] for b in m.binds}, main)
    by_family = Counter(b["family"] for b in m.binds)
    hits = m.conflicts(SUPER, "SLASH")
    return {
        "schema": "easybind/1",
        "note": "easybind read contract. Families and layers come from the live modmasks; editable binds write "
                "to " + WRITES_TO + ".",
        "captureProven": CAPTURE["proven"],
        "capture": CAPTURE,
        "install": INSTALL,
        "groups": GROUPS,
        "families": families,
        "binds": m.binds,
        "actions": m.actions,
        "opener": {"chord": "SUPER + SLASH", "modmask": SUPER, "key": "SLASH", "free": not hits,
                   "conflict": [{"id": b["id"], "description": b["description"], "file": b["source"]["file"]}
                                for b in hits]},
        "counts": {"live": len(m.rows), "binds": len(m.binds), "declared": len(m.decls),
                   "unattributed": m.unattributed, "byFamily": {f["id"]: by_family[f["id"]] for f in families}},
    }


def _action_for(decl, desc, by_command, by_name):
    if decl and decl["kind"] == "exec" and decl["arg"] in by_command:
        a = by_command[decl["arg"]]
    elif desc and desc.lower() in by_name:
        a = by_name[desc.lower()]
    else:
        a = None
    out = ({"id": a["id"], "name": a["name"], "source": a["source"], "group": a["group"]} if a else
           {"id": "bind:" + (desc or "unnamed"), "name": desc or "(no description)"})
    if decl and decl["kind"] == "exec":
        out["command"] = decl["arg"]
    elif decl and decl["kind"] == "lua":
        out["lua"] = decl["arg"]
    return out
