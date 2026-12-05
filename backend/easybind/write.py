"""easybind's write path: plan, apply and roll back one change to ~/.config/hypr/bindings.lua.

easybind owns one block at the end of bindings.lua, between two marker lines. Every byte outside the block is
copied untouched. Each entry in the block is a JSON comment easybind reads back, followed by the Lua line easybind
renders from it; a block whose Lua no longer matches its JSON was hand-edited, and easybind refuses to write.

  set     o.rebind(chord, description, action[, options])   create, or edit the bind on that chord
  unbind  hl.unbind(chord)
  move    unbind the old chord, set the same action on the new one

Caller text (descriptions, custom commands) only ever becomes a quoted Lua string. Lua dispatcher
expressions come from the vendored catalog by action id, or from the bind being moved, never from a caller.
"""
import difflib
import hashlib
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

from .keys import chord, parse_chord
from .read import WRITES_TO, Model, blocked
from .sources import ReadError, Source, effective

BEGIN = "-- >>> easybind managed binds: written by easybind. Edit them in easybind; add your own above. >>>"
END = "-- <<< easybind managed binds <<<"
ENTRY = "-- easybind: "
KEEP_FLAGS = ("locked", "repeating", "release", "non_consuming", "long_press", "submap_universal", "transparent",
              "dont_inhibit")


class WriteError(ReadError):
    """A refused change: nothing was written."""


def lua_string(text):
    out = ['"']
    for ch in str(text):
        if ch in '"\\':
            out.append("\\" + ch)
        elif ch == "\n":
            out.append("\\n")
        elif ord(ch) < 32 or ord(ch) == 127:
            out.append(f"\\{ord(ch):03d}")
        else:
            out.append(ch)
    return "".join(out) + '"'


def render(entry):
    """The Lua line for one block entry."""
    if entry["op"] == "unbind":
        return f"hl.unbind({lua_string(entry['chord'])})"
    action = entry["lua"] if "lua" in entry else lua_string(entry["command"])
    opts = ", ".join(f"{f} = true" for f in entry.get("flags", []))
    tail = f", {{ {opts} }}" if opts else ""
    return f"o.rebind({lua_string(entry['chord'])}, {lua_string(entry['description'])}, {action}{tail})"


def split_block(text):
    """(before, entries, after). Refuses duplicate or broken markers and hand-edited block lines."""
    lines = text.splitlines(keepends=True)
    starts = [i for i, l in enumerate(lines) if l.rstrip("\n") == BEGIN]
    ends = [i for i, l in enumerate(lines) if l.rstrip("\n") == END]
    if not starts and not ends:
        return text, [], ""
    if len(starts) != 1 or len(ends) != 1 or ends[0] < starts[0]:
        raise WriteError(f"{WRITES_TO}: the easybind block markers are missing, duplicated or out of order; fix by hand")
    body = [l.rstrip("\n") for l in lines[starts[0] + 1:ends[0]]]
    entries = []
    i = 0
    while i < len(body):
        if not body[i].startswith(ENTRY) or i + 1 >= len(body):
            raise WriteError(f"{WRITES_TO}: line {starts[0] + 2 + i} inside the easybind block was edited by hand")
        try:
            entry = json.loads(body[i][len(ENTRY):])
        except ValueError as e:
            raise WriteError(f"{WRITES_TO}: line {starts[0] + 2 + i} inside the easybind block is not easybind's") from e
        if render(entry) != body[i + 1]:
            raise WriteError(f"{WRITES_TO}: line {starts[0] + 3 + i} inside the easybind block was edited by hand")
        entries.append(entry)
        i += 2
    return "".join(lines[:starts[0]]), entries, "".join(lines[ends[0] + 1:])


def join_block(before, entries, after):
    if not entries:
        return before + after
    if before and not before.endswith("\n"):
        before += "\n"
    body = "".join(f"{ENTRY}{json.dumps(e, ensure_ascii=False)}\n{render(e)}\n" for e in entries)
    return f"{before}{BEGIN}\n{body}{END}\n{after}"


def sha256(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()


class Planner:
    def __init__(self, model=None):
        src = model.src if model else Source.from_env()
        self.path = Path(os.path.realpath(src.home / ".config/hypr/bindings.lua"))  # symlinks are written through
        self.text = read_config(self.path)  # CRLF or non-UTF-8: refused before anything else reads the file
        self.m = model or Model(src)
        self.actions = {a["id"]: a for a in self.m.actions}

    # -- request checks -----------------------------------------------------------------------------------
    def _chord(self, text):
        try:
            return parse_chord(text)
        except ValueError as e:
            raise WriteError(str(e)) from e

    def _check(self, mask, key, replaces=None, target=True):
        """Raise unless easybind may change this chord. target: a new bind lands here (conflicts matter)."""
        v = self.m.verdict(mask, key, replaces)
        name = chord(mask, key)
        reason = v["reason"] if target else blocked(mask, "", key, False, [])  # the typing rule is for new binds
        if reason:
            raise WriteError(f"{name}: {reason}")
        stuck = [b for b in (v["readOnly"] if target else self.m.on(mask, key)) if not b["source"]["editable"]]
        if stuck:
            raise WriteError(f"{name}: {stuck[0]['source']['readOnlyReason']}")
        if target and v["conflicts"]:
            names = "; ".join(f"{b['chord']} “{b['description']}” ({b['source']['file']})" for b in v["conflicts"])
            raise WriteError(f"{name} is taken: {names}")
        if v["shadowedBy"]:
            at = v["shadowedBy"]
            raise WriteError(f"{at['file']}:{at['line']} sets {name} again after bindings.lua: "
                             "the save would not stick (move or remove that later bind first)")

    def _action_entry(self, req):
        """The action part of a set: a catalog/app action by id, or a custom command."""
        if req.get("action") in (None, "custom"):
            cmd = req.get("command")
            if not isinstance(cmd, str) or not cmd.strip():
                raise WriteError("a custom action needs a non-empty command")
            return {"command": cmd}, req.get("description") or cmd
        a = self.actions.get(req["action"])
        if not a:
            raise WriteError(f"unknown action {req['action']!r}")
        if not (a.get("lua") or a.get("command")):
            raise WriteError(f"action {a['id']} has nothing to run")
        return _runs(a), req.get("description") or a["name"]

    # -- plan -------------------------------------------------------------------------------------------
    def plan(self, req):
        op = req.get("op")
        before, entries, after = split_block(self.text)
        if op == "set":
            mask, key = self._chord(req.get("chord"))
            self._check(mask, key, req.get("replaces"))
            action, desc = self._action_entry(req)
            on = self.m.on(mask, key)
            # Hyprland unbinds by the literal key form: a replaced bind written another way (SUPER + code:10 for a
            # recorded SUPER + 1) needs its own unbind, or both stay live.
            changes = _unbind_forms([b for b in self._forms(mask, key) if b["key"].lower() != key.lower()])
            changes.append(_set(chord(mask, key), desc, action, on))
        elif op == "unbind":
            mask, key = self._chord(req.get("chord"))
            if not self.m.on(mask, key):
                raise WriteError(f"{chord(mask, key)} is not bound")
            self._check(mask, key, target=False)
            changes = _unbind_forms(self._forms(mask, key))  # each existing bind by its own key form
        elif op == "move":
            fmask, fkey = self._chord(req.get("from"))
            tmask, tkey = self._chord(req.get("to"))
            src = self.m.on(fmask, fkey)
            if len(src) != 1:
                raise WriteError(f"{chord(fmask, fkey)} is not bound" if not src else
                                 f"{chord(fmask, fkey)} has {len(src)} binds; edit one directly")
            self._check(fmask, fkey, target=False)
            self._check(tmask, tkey)
            b = src[0]
            if not ({"command", "lua"} & b["action"].keys()):
                raise WriteError(f"{b['chord']} runs a Lua function easybind cannot copy; set a new action instead")
            changes = _unbind_forms(src) + [_set(chord(tmask, tkey), b["description"], _runs(b["action"]), src)]
        else:
            raise WriteError(f"unknown op {op!r}: set, unbind or move")

        for change in changes:
            entries = [e for e in entries if not self._same_chord(e["chord"], change["chord"])]
            entries.append(change)
        new = join_block(before, entries, after)
        return {"op": op, "file": WRITES_TO, "path": str(self.path), "sha256": sha256(self.text),
                "changes": changes, "lines": [render(c) for c in changes], "diff": diff(self.text, new),
                "shadowed": [], "new_text": new}

    def _forms(self, mask, key):
        """Everything on this chord, live (hyprctl) and declared now (the scan), each with its own key form."""
        target = self.m.chord_id("", mask, key)
        declared = [{"chord": chord(d["modmask"], d["key"]), "key": d["key"]} for d in self.m.decls
                    if self.m.chord_id(d["submap"], d["modmask"], d["key"]) == target]
        return self.m.on(mask, key) + declared

    @staticmethod
    def _same_chord(a, b):
        """Block entries are literal statements: the same modifiers and the same key form."""
        (am, ak), (bm, bk) = parse_chord(a), parse_chord(b)
        return am == bm and ak.lower() == bk.lower()

    # -- validate ---------------------------------------------------------------------------------------
    def validate(self, plan):
        """Refuse a candidate that is not valid Lua, does not load, or does not have the planned effect."""
        with tempfile.TemporaryDirectory(prefix="easybind-") as tmp:
            cand = Path(tmp, "bindings.lua")
            cand.write_text(plan["new_text"])
            luac = subprocess.run(["luac", "-p", str(cand)], capture_output=True, text=True)
            if luac.returncode:
                raise WriteError(f"the new bindings.lua is not valid Lua: {luac.stderr.strip()}")
        try:
            events = self.m.src.candidate_events(self.m.writes_to, plan["new_text"])
        except ReadError as e:
            raise WriteError(f"the new bindings.lua does not load: {e}") from e
        decls = effective(events, self.m.chord_id)
        for c in plan["changes"]:
            target = self.m.chord_id("", *parse_chord(c["chord"]))
            on = [d for d in decls if self.m.chord_id(d["submap"], d["modmask"], d["key"]) == target]
            if c["op"] == "set":
                mine = [d for d in on if Path(d["file"]) == self.m.writes_to and d["description"] == c["description"]]
                if not mine:
                    raise WriteError(f"after the change {c['chord']} is not bound as planned")
                others = [d for d in on if d not in mine]
                if others:  # another key form of the same chord survived: both would fire
                    raise WriteError(f"after the change {c['chord']} would also run {others[-1]['description']!r} "
                                     f"({others[-1]['file']}:{others[-1]['line']})")
            mask, key = parse_chord(c["chord"])
            left = [d for d in on if d["key"].lower() == key.lower() and d["modmask"] == mask]
            if c["op"] == "unbind" and left:
                raise WriteError(f"after the change {c['chord']} is still bound ({left[-1]['file']}:{left[-1]['line']})")
        return True

    # -- apply ------------------------------------------------------------------------------------------
    def apply(self, plan, expect_sha=None):
        """Back up, write atomically, reload. Restore the previous file byte-identical when the reload fails in
        any way: new config errors (errors already there before the write do not count), or the reload or
        its error query failing. Always returns JSON-able data once the file was touched."""
        existed = self.path.exists()
        current = self.path.read_bytes() if existed else b""
        if sha256(current) != plan["sha256"] or (expect_sha and expect_sha != plan["sha256"]):
            raise WriteError("bindings.lua changed since the plan was made; plan again")
        self.validate(plan)
        before = self.m.src.config_errors()  # before anything is written: a failure here writes nothing
        backup = backup_of(self.path, current, "edit")
        _atomic_write(self.path, plan["new_text"].encode())
        try:
            errors = [e for e in self.m.src.reload() if e not in before]
            # configerrors is not proven to report Lua errors (seen live on Hyprland 0.56), so also check what Hyprland now
            # runs: every planned chord must be live as planned, read from `hyprctl binds` itself.
            errors = errors or not_live(plan["changes"], self.m.src.binds_after_reload())
        except BaseException as e:  # noqa: B902 — a reload that dies must still leave the old file
            errors = [f"reload failed: {e}"]
        if errors:
            if existed:
                _atomic_write(self.path, current)
            else:
                self.path.unlink()  # there was no bindings.lua: restore means absent again, not empty
            try:
                again = self.m.src.reload()
            except BaseException as e:  # noqa: B902
                again = [f"reload after restore failed: {e}"]
            return {"applied": False, "restored": True, "errors": errors, "errorsAfterRestore": again,
                    "backup": str(backup), "sha256": sha256(self.path.read_bytes()) if existed else None}
        written = sha256(self.path.read_bytes())
        result = {"applied": True, "backup": str(backup), "sha256": written, "lines": plan["lines"]}
        try:
            _record(self.m.src, {"path": str(self.path), "sha256": written, "backup": str(backup)})
        except OSError as e:  # the write landed; only rollback's record failed
            result["warning"] = f"saved, but easybind could not record it for rollback: {e}"
        return result


def not_live(changes, live):
    """What of the plan Hyprland is not running after the reload. live: [{submap, modmask, key, description}].
    A set must be live exactly once on its key form with its description (Hyprland reports Lua binds' action
    only as an opaque __lua ref, so the description easybind wrote stands for the action); an unbind leaves nothing."""
    problems = []
    for c in changes:
        mask, key = parse_chord(c["chord"])
        on = [x for x in live if x["submap"] == "" and x["modmask"] == mask and x["key"].lower() == key.lower()]
        if c["op"] == "set" and [x["description"] for x in on] != [c["description"]]:
            problems.append(f"after the reload {c['chord']} runs {[x['description'] for x in on]}, "
                            f"not {c['description']!r}")
        if c["op"] == "unbind" and on:
            problems.append(f"after the reload {c['chord']} is still bound ({on[0]['description']!r})")
    return problems


def read_config(path):
    """bindings.lua as text, refused unless it is UTF-8 with LF line ends (easybind rewrites it byte for byte)."""
    if not path.exists():
        return ""
    data = path.read_bytes()
    if b"\r\n" in data:
        raise WriteError(f"{WRITES_TO} has CRLF line ends; easybind writes only LF files (convert it first)")
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as e:
        raise WriteError(f"{WRITES_TO} is not UTF-8 (byte {e.start}); easybind will not rewrite it") from e


def _record(src, data):
    """easybind's record of its last write, which rollback checks before undoing anything."""
    src.state_dir.mkdir(parents=True, exist_ok=True)
    (src.state_dir / "last-write.json").write_text(json.dumps(data) + "\n")


def _unbind_forms(binds):
    """One unbind entry per distinct literal chord among these binds."""
    seen, out = set(), []
    for b in binds:
        mask, key = parse_chord(b["chord"])
        if (mask, key.lower()) not in seen:
            seen.add((mask, key.lower()))
            out.append({"op": "unbind", "chord": chord(mask, key)})
    return out


def _runs(action):
    """What a bind runs: a dispatcher expression or a shell command."""
    return {"lua": action["lua"]} if action.get("lua") else {"command": action["command"]}


def _set(chord_text, description, runs, replaced):
    """A set entry; it keeps the flags of the binds it replaces (locked, repeating, ...)."""
    flags = sorted({f for b in replaced for f in b["flags"] if f in KEEP_FLAGS})
    return {"op": "set", "chord": chord_text, "description": description, **runs, **({"flags": flags} if flags else {})}


def backup_of(path, data, tag):
    """<file>.easybind-<tag>-<stamp>.bak beside the real file, same mode minus group/world write. Never deleted."""
    stamp = time.strftime("%Y%m%dT%H%M%S")
    for n in range(1000):
        b = path.with_name(f"{path.name}.easybind-{tag}-{stamp}{'-' + str(n) if n else ''}.bak")
        if not b.exists():
            b.write_bytes(data)
            _copy_mode(path, b)
            return b
    raise WriteError("could not name a backup")


def rollback(src=None):
    """Undo easybind's last write: restore the backup it took. Refused unless bindings.lua is still exactly what easybind
    wrote, so hand edits made since are never undone silently. Needs no Model, so it works on a broken file.
    Every refusal is a WriteError (JSON, exit 2), and a refusal changes nothing on disk."""
    src = src or Source.from_env()
    path = Path(os.path.realpath(src.home / ".config/hypr/bindings.lua"))
    record_file = src.state_dir / "last-write.json"
    try:
        record = json.loads(record_file.read_text()) if record_file.exists() else {}
    except (OSError, ValueError) as e:
        raise WriteError(f"easybind's rollback record {record_file} is unreadable ({e}); roll back by hand") from e
    if not isinstance(record, dict) or not record.get("backup") or record.get("path") != str(path):
        raise WriteError("no easybind write to roll back")
    try:
        current = path.read_bytes()
        previous = Path(record["backup"]).read_bytes()  # read before anything is written
    except (OSError, TypeError) as e:  # TypeError: a hand-edited record whose backup is not a path
        raise WriteError(f"cannot roll back: {e}") from e
    if sha256(current) != record.get("sha256"):
        raise WriteError("bindings.lua changed since easybind's last write; roll back by hand from " + record["backup"])
    kept = backup_of(path, current, "before-rollback")
    _atomic_write(path, previous)
    result = {"restored": record["backup"], "kept": str(kept), "sha256": sha256(path.read_bytes())}
    try:
        _record(src, {"rolledBack": record})
    except OSError as e:
        result["warning"] = f"rolled back, but easybind could not update its record: {e}"
    try:
        result["errors"] = src.reload()
    except BaseException as e:  # noqa: B902 — the restore landed; report the reload, do not crash
        result["errors"] = [f"reload failed: {e}"]
    return result


def _copy_mode(src, dst):
    mode = (src.stat().st_mode if src.exists() else 0o600) & 0o7777
    os.chmod(dst, mode & ~0o022)  # never group- or world-writable


def _atomic_write(path, data):
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.easybind-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        _copy_mode(path, Path(tmp))
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def diff(old, new, label=WRITES_TO):
    return "".join(difflib.unified_diff(old.splitlines(keepends=True), new.splitlines(keepends=True), label, label))


def public(plan):
    """A plan without the full new file text, for --json output."""
    return {k: v for k, v in plan.items() if k != "new_text"}
