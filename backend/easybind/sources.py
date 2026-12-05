"""Where easybind reads from: the live session, or a fixture tree named by EASYBIND_CONFIG_ROOT.

A fixture root is a fake filesystem:
  <root>/hyprctl/binds.json         `hyprctl binds -j`
  <root>/hyprctl/binds.txt          `hyprctl binds`
  <root>/user/...                   stands in for $HOME (.config/hypr, .local/share/applications, .local/state)
  <root>/usr/share/omarchy/...      stands in for $OMARCHY_PATH
  <root>/usr/share/applications/    system .desktop files
  <root>/hyprctl/kb.json            {"layout", "variant", "options"} of the session's keyboard
  <root>/hyprctl/configerrors.json  what `hyprctl -j configerrors` answers now
  <root>/hyprctl/configerrors-after-reload.json  what it answers after a reload, when a test sets it
  <root>/state/                     stands in for ~/.local/state/easybind (easybind's record of its last write)
  <root>/bin/<name>                 an empty file per installed program, for the config's checks (o.cmd_present)
                                    and the catalog's actions (Source.installed)
With a root set, no hyprctl call, no file under the real $HOME, and no host PATH lookup by the config or easybind.
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

SCAN = Path(__file__).resolve().parent.parent / "scan_binds.lua"


MARKERS = frozenset({"load", "loaded", "ok"})  # scan records that are not binds or unbinds


class ReadError(RuntimeError):
    pass


class Source:
    def __init__(self, home, omarchy, app_dirs, root=None):
        self.home, self.omarchy, self.app_dirs, self.root = Path(home), Path(omarchy), app_dirs, root
        self._shown, self._installed = {}, {}

    def installed(self, program):
        """Is this program on PATH? A fixture tree answers from its <root>/bin markers, never the host."""
        if program not in self._installed:
            if self.root:
                self._installed[program] = "/" not in program and (self.root / "bin" / program).is_file()
            else:
                self._installed[program] = shutil.which(program) is not None
        return self._installed[program]

    @classmethod
    def from_root(cls, root):
        r = Path(root).resolve()
        return cls(r / "user", r / "usr/share/omarchy", [r / "user/.local/share/applications",
                                                        r / "usr/share/applications"], root=r)

    @classmethod
    def from_env(cls):
        if os.environ.get("EASYBIND_CONFIG_ROOT"):
            return cls.from_root(os.environ["EASYBIND_CONFIG_ROOT"])
        home = Path.home()
        data_home = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share")
        data_dirs = (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
        return cls(home, os.environ.get("OMARCHY_PATH") or "/usr/share/omarchy",
                   [data_home / "applications"] + [Path(d) / "applications" for d in data_dirs if d])

    def display(self, path):
        """A path as easybind shows it: ~ for the (fixture) home, the root prefix stripped."""
        if not path:
            return None
        if path not in self._shown:
            p = Path(path)
            if p.is_relative_to(self.home):
                self._shown[path] = "~/" + str(p.relative_to(self.home))
            elif self.root and p.is_relative_to(self.root):
                self._shown[path] = "/" + str(p.relative_to(self.root))
            else:
                self._shown[path] = str(p)
        return self._shown[path]

    def snapshot(self):
        """Raw (`hyprctl binds -j`, `hyprctl binds`) from one consistent moment; a reload mid-read is retried."""
        if self.root:
            return ((self.root / "hyprctl/binds.json").read_text(), (self.root / "hyprctl/binds.txt").read_text())
        for _ in range(5):
            first, text, second = _hyprctl("binds", "-j"), _hyprctl("binds"), _hyprctl("binds", "-j")
            if first == second and _consistent(json.loads(first), parse_text(text)):
                return first, text
            time.sleep(0.3)
        raise ReadError("Hyprland's binds kept changing during the read (config reloading?); try again")

    def binds(self):
        """(json rows, text blocks), checked to describe the same binds in the same order."""
        raw, text = self.snapshot()
        rows, blocks = json.loads(raw), parse_text(text)
        if not _consistent(rows, blocks):
            raise ReadError("binds.json and binds.txt disagree; regenerate the fixture")
        return rows, blocks

    def scan(self, trace=False, override=None):
        """Start scan_binds.lua on this tree's hyprland.lua; read() collects it while hyprctl runs.
        override maps real paths to candidate files the scan reads instead (validate)."""
        config = self.home / ".config/hypr/hyprland.lua"
        if not config.exists():
            raise ReadError(f"no Hyprland config at {self.display(str(config))}")
        env = {"HOME": str(self.home), "OMARCHY_PATH": str(self.omarchy), "PATH": os.environ.get("PATH", "")}
        if self.root:
            env["EASYBIND_CMD_PATH"] = str(self.root / "bin")  # installed programs as recorded in the tree
        if trace:
            env["EASYBIND_TRACE"] = "1"
        if override:
            env["EASYBIND_OVERRIDE"] = "\n".join(f"{real}={cand}" for real, cand in override.items())
        try:
            return subprocess.Popen(["lua", "-E", str(SCAN), str(config)], stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE, text=True, env=env)
        except OSError as e:
            raise ReadError(f"bind scan failed: {e}") from e

    def events(self, proc=None):
        """The scan's records in config order: binds, unbinds, file load/loaded. Raises unless it ended cleanly."""
        proc = proc or self.scan()
        try:
            out, err = proc.communicate(timeout=10)
        except subprocess.TimeoutExpired as e:
            proc.kill()
            raise ReadError("bind scan timed out") from e
        events = []
        for line in out.splitlines():
            f = [_unescape(x) for x in line.split("\t")]
            if len(f) == 9:
                events.append({"submap": f[0], "modmask": int(f[1]), "key": f[2], "description": f[3],
                               "kind": f[4], "arg": f[5], "file": f[6], "line": int(f[7]),
                               "flags": [x for x in f[8].split(",") if x]})
        if proc.returncode or not events or events[-1]["kind"] != "ok":
            detail = "; ".join(l for l in err.splitlines() if not l.startswith(("easybind denied", "EASYBIND_TRACED")))
            raise ReadError(f"the Hyprland config did not load cleanly: {detail or 'no ok record'}")
        return events

    def candidate_events(self, real, text):
        """The scan's events with text read in place of the file at real, which is never touched. Used to check a
        planned bindings.lua."""
        with tempfile.TemporaryDirectory(prefix="easybind-") as tmp:
            cand = Path(tmp, Path(real).name)
            cand.write_text(text)
            return self.events(self.scan(override={str(real): str(cand)}))

    def keyboard_query(self):
        """Start reading the session's keyboard (live: one hyprctl batch); keyboard() collects it."""
        if self.root:
            return None
        return subprocess.Popen(["hyprctl", "--batch", "j/getoption input:kb_layout;j/getoption input:kb_variant;"
                                 "j/getoption input:kb_options"], stdout=subprocess.PIPE, text=True)

    def keyboard(self, proc=None):
        """(layout, variant, options) of the session, for key identity."""
        if self.root:
            kb = self.root / "hyprctl/kb.json"
            d = json.loads(kb.read_text()) if kb.exists() else {}
            return d.get("layout", "us"), d.get("variant", ""), d.get("options", "")
        out, _ = (proc or self.keyboard_query()).communicate(timeout=5)
        values = [json.loads(chunk)["str"] for chunk in re.findall(r"\{[^{}]*\}", out)]
        return tuple(values + ["", "", ""])[:3]

    def config_errors(self):
        """Hyprland's current config errors, without reloading ([] when clean)."""
        if self.root:
            return _errors((self.root / "hyprctl/configerrors.json").read_text()
                           if (self.root / "hyprctl/configerrors.json").exists() else "[]")
        return _errors(_hyprctl("-j", "configerrors") or "[]")

    def reload(self):
        """Ask Hyprland to reload and return its config errors afterwards. Raises ReadError when the reload
        or the error query fails (timeout, exit status, unreadable answer)."""
        if self.root:
            after = self.root / "hyprctl/configerrors-after-reload.json"
            return _errors(after.read_text()) if after.exists() else self.config_errors()
        _hyprctl("reload", "config-only")
        return self.config_errors()

    def binds_after_reload(self):
        """What Hyprland runs now, as [{submap, modmask, key, description}]: live from `hyprctl binds` (code:NN
        from the text join); in a fixture tree, the effective binds of a fresh scan stand in for Hyprland."""
        if self.root:
            return [{k: d[k] for k in ("submap", "modmask", "key", "description")} for d in effective(self.events())]
        rows, blocks = self.binds()
        return [{"submap": r["submap"], "modmask": r["modmask"], "description": r["description"],
                 "key": r["key"] or (b.get("key") or "").split(" + ")[-1].strip()} for r, b in zip(rows, blocks)]

    @property
    def state_dir(self):
        if self.root:
            return self.root / "state"
        return Path(os.environ.get("XDG_STATE_HOME") or self.home / ".local/state") / "easybind"


def _errors(text):
    try:
        errors = json.loads(text)
    except ValueError as e:
        raise ReadError(f"Hyprland's config errors are unreadable: {text[:80]!r}") from e
    if not isinstance(errors, list):
        raise ReadError(f"Hyprland's config errors are not a list: {text[:80]!r}")
    return [str(e) for e in errors if e]


def effective(events, chord_id=None):
    """The binds still declared once the config finishes. An unbind drops the earlier binds written with the same
    key form only: Hyprland 0.56 matches hl.unbind literally, so unbinding SUPER + 1 leaves a SUPER + code:10 bind on
    the same key (seen live). chord_id is accepted for callers' symmetry and unused. Every bind keeps its
    event position as "at"."""
    decls = []
    for at, e in enumerate(events):
        if e["kind"] == "unbind":
            gone = (e["submap"], e["modmask"], e["key"].lower())
            decls = [d for d in decls if (d["submap"], d["modmask"], d["key"].lower()) != gone]
        elif e["kind"] not in MARKERS:
            decls.append({**e, "at": at})
    return decls


def _hyprctl(*args):
    try:
        out = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise ReadError(f"hyprctl {' '.join(args)} failed: {e}") from e
    if out.returncode:
        raise ReadError(f"hyprctl {' '.join(args)} failed: {out.stderr.strip()}")
    return out.stdout


def _unescape(s):
    return re.sub(r"\\(.)", lambda m: {"t": "\t", "n": "\n"}.get(m[1], m[1]), s)


def parse_text(text):
    """`hyprctl binds` text: one block per bind, in the same order as `hyprctl binds -j`."""
    blocks, cur = [], None
    for line in text.splitlines():
        if line and not line[0].isspace():
            cur = {"kind": line.strip()}
            blocks.append(cur)
        elif cur is not None and ":" in line:
            k, _, v = line.strip().partition(":")
            cur[k.strip()] = v.strip()
    return blocks


def _consistent(rows, blocks):
    return len(rows) == len(blocks) and all(
        str(r["modmask"]) == b.get("modmask") and r["submap"] == b.get("submap", "")
        and r["description"] == b.get("description", "") and str(r["arg"]) == b.get("arg")
        for r, b in zip(rows, blocks))
