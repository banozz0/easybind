#!/usr/bin/env python3
"""Build the synthetic EASYBIND_CONFIG_ROOT fixture trees from a stock Omarchy install, then regenerate their goldens:
  <root>        the stock tree, golden contract/fixture.json
  <root>-mod3   the same tree plus MOD3 binds on two layers, golden tests/fixtures/root-mod3.json

  python3 tests/make_fixture.py [--omarchy /usr/share/omarchy] [--root tests/fixtures/root]

Nothing comes from anyone's own config or session:
  user/.config/hypr/*.lua           Omarchy's stock user templates ($OMARCHY_PATH/config/hypr); bindings.lua gains
                                    SYNTHETIC: one bind of each kind the tests need that stock Omarchy lacks
  usr/share/omarchy/default/hypr/   Omarchy's stock defaults ($OMARCHY_PATH/default/hypr, Lua files only)
  user/.local/state/omarchy/...     the one file Omarchy's toggle loader needs, written here
  *.desktop, kb.json, bin/          written here: a few apps, a US keyboard, and one marker per installed program
  hyprctl/binds.json, binds.txt     derived from the binds the stock config declares (the scan's effective binds),
                                    in the shape `hyprctl binds` prints them: every Lua bind reports dispatcher
                                    __lua with its own arg; a code:NN key leaves the JSON key empty and the text
                                    block carries the whole chord.
The trees are rebuilt from scratch, so neither root may exist yet: remove the old ones first. The tests compare
`easybind read` on the tree to contract/fixture.json, and check the tree's raw snapshot independently.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "backend"))
sys.dont_write_bytecode = True
from easybind.keys import chord  # noqa: E402
from easybind.read import program_of, static_actions  # noqa: E402
from easybind.sources import Source, effective  # noqa: E402

NOT_INSTALLED = {"lazydocker"}  # a catalog program the tree lacks, so a dead action is hidden (and the stock
#                                 config's cmd_present("lazydocker") bind is left out, as on a machine without it)
APPS = {  # (where, file name): .desktop text. btop is in both dirs: the user's copy wins, as in XDG lookup.
    ("user", "btop.desktop"): "Name=btop++ (user copy)\nExec=btop\n",
    ("user", "example-notes.desktop"): "Name=Example Notes\nExec=example-notes %U\n",
    ("user", "hidden-helper.desktop"): "Name=Hidden helper\nExec=hidden-helper\nNoDisplay=true\n",
    ("system", "btop.desktop"): "Name=btop++\nExec=btop\n",
    ("system", "nvim.desktop"): "Name=Neovim\nExec=nvim %F\nTerminal=true\n",
}
SYNTHETIC = """
-- Synthetic test binds (tests/make_fixture.py): one of each kind the tests need that stock Omarchy lacks.
hl.define_submap("resize", function()
  hl.bind("ESCAPE", hl.dsp.submap("reset"))
end)
o.bind("code:66", "Escape (Caps tap)", function() end, { release = true, ignore_mods = true })
o.bind("SUPER + ALT + F12", "Notify (every submap)", "notify-send hello", { submap_universal = true })
"""
MOD3_BINDS = """
-- Synthetic Mod3 binds (tests/make_fixture.py): a keyboard with a Mod3 modifier, on two of its layers.
o.bind("MOD3 + C", "Copy (Mod3 layer)", "wl-copy")
o.bind("MOD3 + SHIFT + V", "Paste (Mod3 Shift layer)", "wl-paste")
"""
FLAG_FIELDS = (("locked", "locked"), ("release", "release"), ("long_press", "longPress"), ("repeating", "repeat"),
               ("non_consuming", "non_consuming"))
KIND_LETTERS = (("locked", "l"), ("release", "r"), ("longPress", "o"), ("repeat", "e"), ("non_consuming", "n"),
                ("mouse", "m"), ("has_description", "d"))


def hyprctl_rows(decls):
    """(binds.json rows, binds.txt text) for the effective binds, in config order."""
    rows, blocks = [], []
    for n, d in enumerate(decls):
        key, flags = d["key"], set(d["flags"])
        row = {name: name_in in flags for name_in, name in FLAG_FIELDS}
        row.update({"mouse": key.startswith("mouse"), "auto_consuming": False,
                    "has_description": bool(d["description"]), "modmask": d["modmask"], "submap": d["submap"],
                    "submap_universal": "true" if "submap_universal" in flags else "false",
                    "key": "" if key.startswith("code:") else key, "keycode": 0, "catch_all": key == "catchall",
                    "description": d["description"], "allow_input_capture": False, "dispatcher": "__lua",
                    "arg": str(100 + 2 * n)})
        rows.append(row)
        kind = "bind" + "".join(letter for field, letter in KIND_LETTERS if row[field])
        shown = chord(d["modmask"], key) if key.startswith("code:") else key
        blocks.append(f"{kind}\n\tmodmask: {d['modmask']}\n\tsubmap: {d['submap']}\n\tkey: {shown}\n\tkeycode: 0\n"
                      f"\tcatchall: {str(row['catch_all']).lower()}\n\tdescription: {d['description']}\n"
                      f"\tdispatcher: __lua\n\targ: {row['arg']}\n")
    return rows, "\n".join(blocks)


def snapshot(root):
    """Write <root>/hyprctl/binds.json and binds.txt from what the tree's config declares now."""
    rows, text = hyprctl_rows(effective(Source.from_root(root).events()))
    (Path(root) / "hyprctl/binds.json").write_text(json.dumps(rows, indent=1) + "\n")
    (Path(root) / "hyprctl/binds.txt").write_text(text)
    return rows


def golden(root, out):
    """Write `easybind read --json` on root to out."""
    res = subprocess.run([sys.executable, str(REPO / "bin/easybind"), "read", "--json"], capture_output=True,
                         text=True, env={**os.environ, "EASYBIND_CONFIG_ROOT": str(root)})
    if res.returncode:
        sys.exit(res.stdout + res.stderr)
    out.write_text(res.stdout)
    print(f"{out.relative_to(REPO)} regenerated ({len(json.loads(res.stdout)['binds'])} binds)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--omarchy", type=Path, default=Path(os.environ.get("OMARCHY_PATH") or "/usr/share/omarchy"))
    ap.add_argument("--root", type=Path, default=REPO / "tests/fixtures/root")
    a = ap.parse_args()
    mod3 = a.root.with_name(a.root.name + "-mod3")
    for r in (a.root, mod3):
        if r.exists():
            sys.exit(f"{r} exists: remove it first, the tree is rebuilt from scratch")
    tree = Source.from_root(a.root)

    hypr = tree.home / ".config/hypr"
    hypr.mkdir(parents=True)
    for f in sorted((a.omarchy / "config/hypr").glob("*.lua")):
        shutil.copy2(f, hypr / f.name)
    with (hypr / "bindings.lua").open("a") as fh:
        fh.write(SYNTHETIC)
    for f in sorted((a.omarchy / "default/hypr").rglob("*.lua")):
        dst = tree.omarchy / f.relative_to(a.omarchy)
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, dst)
    toggles = tree.home / ".local/state/omarchy/toggles/hypr"
    toggles.mkdir(parents=True)
    (toggles / "flags.lua").write_text("-- Permanent config toggle flags (none set).\n")

    for (where, name), body in APPS.items():
        d = tree.app_dirs[0] if where == "user" else tree.app_dirs[1]
        d.mkdir(parents=True, exist_ok=True)
        (d / name).write_text(f"[Desktop Entry]\nType=Application\n{body}")

    (a.root / "bin").mkdir(parents=True)
    programs = {program_of(x["command"]) for x in static_actions() if not x.get("lua")} | {"gtk-launch"}
    for name in sorted(programs - NOT_INSTALLED - {None}):
        (a.root / "bin" / name).touch()

    out = a.root / "hyprctl"
    out.mkdir()
    (out / "kb.json").write_text(json.dumps({"layout": "us", "variant": "", "options": ""}, indent=1) + "\n")
    (out / "configerrors.json").write_text("[]\n")  # a clean reload; write tests make it fail
    print(f"{len(snapshot(a.root))} binds → {a.root}")
    golden(a.root, REPO / "contract/fixture.json")

    shutil.copytree(a.root, mod3, symlinks=True)
    with (Source.from_root(mod3).home / ".config/hypr/bindings.lua").open("a") as fh:
        fh.write(MOD3_BINDS)
    print(f"{len(snapshot(mod3))} binds → {mod3}")
    golden(mod3, REPO / "tests/fixtures/root-mod3.json")


if __name__ == "__main__":
    main()
