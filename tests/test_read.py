#!/usr/bin/env python3
"""easybind read contract, tested at the CLI boundary on both fixture trees: the stock tree (tests/fixtures/root,
golden contract/fixture.json) and the same tree with Mod3 binds (tests/fixtures/root-mod3).

  python3 -m pytest -q tests      (from the repo root)

The CLI runs with hyprctl off PATH and HOME pointed elsewhere, so a pass proves the fixture path never
touches the live session. The tree's hyprctl snapshot is derived from the scan (tests/make_fixture.py), so
checks against it prove the read joins the JSON and text dumps to the config's declarations, not that the scan
matches a live Hyprland; the hand-written values (workspace code keys, families, actions) pin the rest.
"""
import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ROOT = REPO / "tests/fixtures/root"
FIXTURE = REPO / "contract/fixture.json"
MOD3_ROOT = REPO / "tests/fixtures/root-mod3"
SCHEMA = REPO / "contract/schema.json"
sys.path.insert(0, str(REPO / "backend"))
sys.dont_write_bytecode = True
from easybind.keys import family_base  # noqa: E402
from easybind.read import COMBOS, program_of  # noqa: E402
from easybind.sources import SCAN, Source  # noqa: E402


def run_easybind(*args, root=ROOT):
    """bin/easybind on a fixture root, with a dead HOME and a hyprctl that fails if anything calls it."""
    with tempfile.TemporaryDirectory() as tmp:
        shim = Path(tmp, "bin")
        shim.mkdir()
        (shim / "hyprctl").write_text("#!/bin/sh\necho 'hyprctl called during a fixture read' >&2\nexit 99\n")
        (shim / "hyprctl").chmod(0o755)
        env = {"PATH": f"{shim}:{os.environ['PATH']}", "HOME": str(Path(tmp, "nohome")),
               "EASYBIND_CONFIG_ROOT": str(root)}
        return subprocess.run([shutil.which("python3"), str(REPO / "bin/easybind"), *args], capture_output=True,
                              text=True, env=env, timeout=30)


def validate(value, schema, path="$"):
    """The JSON Schema subset contract/schema.json uses: type, const, enum, required, properties, items."""
    errors = []
    t = schema.get("type")
    if t:
        kinds = t if isinstance(t, list) else [t]
        ok = {"object": dict, "array": list, "string": str, "boolean": bool, "null": type(None)}
        if not any((k == "integer" and isinstance(value, int) and not isinstance(value, bool))
                   or (k in ok and isinstance(value, ok[k])) for k in kinds):
            return [f"{path}: {type(value).__name__} is not {t}"]
    if "const" in schema and value != schema["const"]:
        errors.append(f"{path}: {value!r} != {schema['const']!r}")
    if "enum" in schema and value not in schema["enum"]:
        errors.append(f"{path}: {value!r} not in {schema['enum']}")
    if isinstance(value, dict):
        errors += [f"{path}: missing {k}" for k in schema.get("required", []) if k not in value]
        for k, sub in schema.get("properties", {}).items():
            if k in value:
                errors += validate(value[k], sub, f"{path}.{k}")
    if isinstance(value, list) and "items" in schema:
        for i, item in enumerate(value):
            errors += validate(item, schema["items"], f"{path}[{i}]")
    return errors


class ReadContract(unittest.TestCase):
    """The stock tree: Omarchy's own binds plus a submap, a Caps tap and a universal bind."""
    ROOT, FIXTURE = ROOT, FIXTURE
    FAMILIES = {"super": ("Super", 64), "plain": ("Plain", 0)}

    @classmethod
    def setUpClass(cls):
        out = run_easybind("read", "--json", root=cls.ROOT)
        assert out.returncode == 0, out.stdout + out.stderr  # the hyprctl shim fails any live call
        cls.stderr = out.stderr
        cls.data = json.loads(out.stdout)
        cls.raw = json.loads((cls.ROOT / "hyprctl/binds.json").read_text())
        cls.binds = cls.data["binds"]

    def test_golden_matches_fixture(self):
        self.assertEqual(self.data, json.loads(self.FIXTURE.read_text()))

    def test_every_live_bind_listed_in_order(self):
        self.assertEqual(len(self.binds), len(self.raw))
        self.assertEqual(self.data["counts"]["live"], len(self.raw))
        self.assertEqual([(b["modmask"], b["description"], b["submap"]) for b in self.binds],
                         [(r["modmask"], r["description"], r["submap"]) for r in self.raw])

    def test_code_keys_recovered_for_workspaces(self):
        by = {(b["modmask"], b["description"]): b["key"] for b in self.binds}
        for n in range(1, 10):
            self.assertEqual(by[(64, f"Switch to workspace {n}")], f"code:{9 + n}")
        moved = {b["key"] for b in self.binds if b["modmask"] == 65 and "to workspace" in b["description"]
                 and b["description"].split()[-1] in "123456789"}
        self.assertEqual(moved, {f"code:{n}" for n in range(10, 19)})
        empty = [r for r in self.raw if not r["key"]]
        self.assertTrue(empty and all(self.binds[self.raw.index(r)]["key"] for r in empty))

    def test_families_and_layers(self):
        """One family per base modmask in the snapshot, named from its modifiers; nothing hard-coded."""
        fams = {f["id"]: f for f in self.data["families"]}
        self.assertEqual({fid: (f["name"], f["layers"][0]["modmask"]) for fid, f in fams.items()}, self.FAMILIES)
        self.assertEqual(list(fams)[:2], ["super", "plain"])
        self.assertEqual({family_base(r["modmask"]) for r in self.raw}, {base for _, base in self.FAMILIES.values()})
        self.assertFalse([f for f in fams.values() if "readOnly" in f])
        for f in fams.values():
            base = f["layers"][0]["modmask"]
            self.assertEqual([l["modmask"] for l in f["layers"]], [base | c for c in COMBOS])
        main = [b for b in self.binds if b["submap"] == ""]
        self.assertEqual(sum(l["count"] for f in fams.values() for l in f["layers"]), len(main))
        layers = {l["chord"]: l["count"] for f in fams.values() for l in f["layers"]}
        for live in ("SUPER", "SUPER + SHIFT", "ALT", "(no modifier)"):
            self.assertGreater(layers[live], 0, live)
        self.assertIn(0, [l["count"] for l in fams["super"]["layers"]])  # empty layers kept, for the view to dim

    def test_family_inventory(self):
        for fid, (_, base) in self.FAMILIES.items():
            ours = [b for b in self.binds if b["family"] == fid]
            self.assertEqual(len(ours), sum(1 for r in self.raw if family_base(r["modmask"]) == base), fid)
        self.assertEqual(self.data["counts"]["byFamily"], {fid: sum(b["family"] == fid for b in self.binds)
                                                           for fid in self.FAMILIES})

    def test_editability(self):
        for b in self.binds:
            expect = (not b["mouse"] and b["submap"] == ""
                      and not b["key"].startswith("switch:") and "ignore_mods" not in b["flags"])
            self.assertEqual(b["source"]["editable"], expect, b["id"])
            self.assertEqual(b["source"]["readOnlyReason"] is None, expect, b["id"])
        sub = [b for b in self.binds if b["submap"]]
        self.assertTrue(sub and all(not b["source"]["editable"] for b in sub))
        self.assertTrue(any("ignore_mods" in b["flags"] for b in self.binds))
        self.assertFalse([b["id"] for b in self.binds if b["source"].get("editShadowed")])  # stock sets none late

    def test_every_bind_attributed(self):
        self.assertEqual(self.data["counts"]["unattributed"], 0)
        self.assertTrue(all(b["source"]["file"] and b["source"]["line"] for b in self.binds))

    def test_ids_unique(self):
        self.assertEqual(len({b["id"] for b in self.binds}), len(self.binds))

    def test_universal_flagged(self):
        ours = ["submap_universal" in b["flags"] for b in self.binds]
        self.assertTrue(any(ours))
        self.assertEqual(ours, [r["submap_universal"] == "true" for r in self.raw])

    def test_opener(self):
        o = self.data["opener"]
        taken = [r for r in self.raw if r["modmask"] == 64 and r["submap"] == "" and r["key"].lower() == "slash"]
        self.assertEqual(o["free"], not taken and not any(
            b["modmask"] == 64 and b["key"] == "code:61" for b in self.binds))
        self.assertEqual((o["modmask"], o["key"]), (64, "SLASH"))

    def test_capture_proven_with_conditions(self):
        c = self.data["capture"]
        self.assertTrue(self.data["captureProven"] and c["proven"])
        self.assertTrue(c["conditions"] and c["unverified"])
        self.assertEqual(self.data["install"][0]["id"], "emergency-bind")

    def test_schema(self):
        schema = json.loads(SCHEMA.read_text())
        self.assertEqual(validate(self.data, schema), [])
        broken = copy.deepcopy(self.data)
        broken["binds"][0]["family"] = 3
        del broken["opener"]
        self.assertEqual(len(validate(broken, schema)), 2)

    def test_actions_only_what_runs_here(self):
        out = run_easybind("actions", "--json", root=self.ROOT)
        self.assertEqual(out.returncode, 0, out.stderr)
        acts = json.loads(out.stdout)["actions"]
        self.assertEqual(acts, self.data["actions"])
        self.assertEqual({a["source"] for a in acts}, {"omarchy", "app", "custom"})
        # The catalog's 90 less app.docker: the tree has no lazydocker marker, so a dead action is hidden.
        self.assertEqual(sum(a["source"] == "omarchy" for a in acts), 89)
        self.assertNotIn("app.docker", {a["id"] for a in acts})
        for a in acts:  # every offered command's program is installed in the tree (hyprctl is off the host PATH)
            if a["command"] and not a.get("lua"):
                self.assertTrue((self.ROOT / "bin" / program_of(a["command"])).is_file(), a["id"])
        self.assertEqual([a["name"] for a in acts if a["source"] == "custom"], ["Your own command"])
        apps = [a for a in acts if a["source"] == "app"]
        # the fixture's .desktop files: the user's btop shadows the system one, NoDisplay is left out
        self.assertEqual([(a["id"], a["name"]) for a in apps],
                         [("app.btop", "btop++ (user copy)"), ("app.example-notes", "Example Notes"),
                          ("app.nvim", "Neovim")])
        self.assertTrue(all(a["command"] == "gtk-launch " + a["id"][4:] for a in apps))

    def test_program_of(self):
        self.assertEqual(program_of("omarchy-launch-or-focus-tui lazydocker"), "omarchy-launch-or-focus-tui")
        self.assertEqual(program_of("GDK_SCALE=2 foo --x"), "foo")
        self.assertEqual(program_of("foo 'unclosed"), "foo")  # bad quoting falls back to whitespace
        self.assertIsNone(program_of(""))

    def test_scan_reads_only_the_fixture_tree(self):
        _, err = Source.from_root(self.ROOT).scan(trace=True).communicate(timeout=20)
        traced = [l.split(" ", 1)[1] for l in err.splitlines() if l.startswith("EASYBIND_TRACED ")]
        self.assertTrue(traced)
        self.assertEqual([t for t in traced if not t.startswith(str(self.ROOT)) and t != str(SCAN)], [])

    def test_lid_switch_and_mouse_not_editable(self):
        odd = [b for b in self.binds if b["mouse"] or b["key"].startswith("switch:")]
        self.assertTrue(odd and not any(b["source"]["editable"] for b in odd))

    def test_fixture_read_never_calls_hyprctl(self):
        self.assertNotIn("hyprctl called", self.stderr)

    def test_text_read(self):
        out = run_easybind("read", root=self.ROOT)
        self.assertEqual(out.returncode, 0, out.stderr)
        for name, _ in self.FAMILIES.values():
            self.assertIn(f"\n{name}: ", "\n" + out.stdout)


class Mod3ReadContract(ReadContract):
    """The stock tree plus MOD3 binds on two layers: a Mod3 family appears, named like any other and editable."""
    ROOT, FIXTURE = MOD3_ROOT, REPO / "tests/fixtures/root-mod3.json"
    FAMILIES = {**ReadContract.FAMILIES, "mod3": ("Mod3", 32)}

    def test_mod3_binds_are_ordinary(self):
        mod3 = [b for b in self.binds if b["family"] == "mod3"]
        self.assertEqual({(b["chord"], b["source"]["editable"]) for b in mod3},
                         {("MOD3 + C", True), ("MOD3 + SHIFT + V", True)})
        mod3_family = next(f for f in self.data["families"] if f["id"] == "mod3")
        counts = {l["chord"]: l["count"] for l in mod3_family["layers"]}
        self.assertEqual((counts["MOD3"], counts["MOD3 + SHIFT"], counts["MOD3 + CTRL"]), (1, 1, 0))
        text = self.FIXTURE.read_text() + FIXTURE.read_text()
        for word in ("Command", "left Windows", "lwin", "caps:super", "Level5"):
            self.assertNotIn(word, text)


if __name__ == "__main__":
    unittest.main()
