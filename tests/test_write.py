#!/usr/bin/env python3
"""easybind's write path at the CLI boundary, each test on a temp copy of the fixture tree.

  python3 -m pytest -q tests      (from the repo root)

hyprctl is a shim that fails if called, so nothing here can reach the live session. "Reload" in a fixture
tree answers from <tree>/hyprctl/configerrors.json, which a test sets to make the reload fail.
"""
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
sys.path.insert(0, str(REPO / "backend"))
sys.dont_write_bytecode = True
from easybind.keys import parse_chord  # noqa: E402
from easybind.read import Model  # noqa: E402
from easybind.sources import Source  # noqa: E402
from easybind.write import Planner, WriteError, join_block, render, sha256  # noqa: E402
from make_fixture import snapshot  # noqa: E402
from test_read import validate as schema_errors  # noqa: E402

FIXTURE_BINDS = {}
for _b in json.loads((REPO / "contract/fixture.json").read_text())["binds"]:
    FIXTURE_BINDS.setdefault(_b["description"], _b)  # the first bind with each description
VERBS = json.loads((REPO / "contract/verbs.schema.json").read_text())["$defs"]

BINDS = "user/.config/hypr/bindings.lua"
FREE = "SUPER + CTRL + SHIFT + J"
FREE2 = "SUPER + CTRL + SHIFT + K"


class Tree(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="easybind-test-")
        self.root = Path(self.tmp.name, "root")
        shutil.copytree(ROOT, self.root, symlinks=True)
        self.binds = self.root / BINDS
        os.chmod(self.binds, 0o600)
        self.original = self.binds.read_bytes()
        shim = Path(self.tmp.name, "bin")
        shim.mkdir()
        (shim / "hyprctl").write_text("#!/bin/sh\necho 'hyprctl called' >&2\nexit 99\n")
        (shim / "hyprctl").chmod(0o755)
        self.env = {"PATH": f"{shim}:{os.environ['PATH']}", "HOME": str(Path(self.tmp.name, "nohome")),
                    "EASYBIND_CONFIG_ROOT": str(self.root)}

    def tearDown(self):
        self.tmp.cleanup()

    def easybind(self, *args, shape=None):
        out = subprocess.run([sys.executable, str(REPO / "bin/easybind"), *args, "--json"], capture_output=True, text=True,
                             env=self.env, timeout=60)
        self.assertNotIn("hyprctl called", out.stderr)
        data = json.loads(out.stdout)
        if shape and out.returncode == 0:
            self.assertEqual(schema_errors(data, VERBS[shape]), [], shape)  # the contract the QML wires to
        return out.returncode, data

    def op(self, verb, **req):
        return self.easybind(verb, "--op", json.dumps(req), shape=verb)

    def decls_on(self, chord_text):
        """What the tree's config declares on this chord now (the fixture's hyprctl snapshot never reloads)."""
        m = Model(Source.from_root(self.root))
        target = m.chord_id("", *parse_chord(chord_text))
        return [d for d in m.decls if m.chord_id(d["submap"], d["modmask"], d["key"]) == target]

    def bind_id(self, description):
        return FIXTURE_BINDS[description]

    def set_late(self, chord_text):
        """Set chord_text again in autostart.lua, which loads after bindings.lua, and refresh the hyprctl snapshot:
        a save in easybind's block would not stick there."""
        late = self.root / "user/.config/hypr/autostart.lua"
        late.write_text(late.read_text() + render({"op": "set", "chord": chord_text, "description": "Set late",
                                                   "command": "true"}) + "\n")
        snapshot(self.root)

    def write_block(self, *entries):
        """bindings.lua with easybind's block already holding these entries, and the hyprctl snapshot to match."""
        self.binds.write_text(join_block(self.original.decode(), list(entries), ""))
        self.original = self.binds.read_bytes()
        snapshot(self.root)

    # -- round trips --------------------------------------------------------------------------------------
    def test_create_round_trip_keeps_unrelated_bytes(self):
        rc, v = self.easybind("validate", "--chord", FREE, shape="validate")
        self.assertTrue(v["ok"], v)
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="notify-send easybind", description="easybind test")
        self.assertEqual(rc, 0, res)
        new = self.binds.read_bytes()
        prefix = self.original if self.original.endswith(b"\n") else self.original + b"\n"
        self.assertTrue(new.startswith(prefix), "bytes outside the easybind block changed")
        self.assertEqual(Path(res["backup"]).read_bytes(), self.original)
        self.assertEqual(self.binds.stat().st_mode & 0o777, 0o600)
        d = self.decls_on(FREE)
        self.assertEqual([(x["description"], x["arg"], Path(x["file"])) for x in d],
                         [("easybind test", "notify-send easybind", self.binds)])

    def test_edit_existing_bind_needs_replaces_and_keeps_flags(self):
        mute = self.bind_id("Mute")
        rc, res = self.op("plan", op="set", chord=mute["chord"], action="custom", command="true")
        self.assertEqual(rc, 2)
        self.assertIn("Mute", res["error"])  # the colliding bind is named
        rc, res = self.op("apply", op="set", chord=mute["chord"], action="custom", command="true",
                          description="Mute (easybind)", replaces=mute["id"])
        self.assertEqual(rc, 0, res)
        self.assertIn("locked = true", "\n".join(res["lines"]))  # volume keys keep working on the lock screen
        self.assertEqual([x["description"] for x in self.decls_on(mute["chord"])], ["Mute (easybind)"])

    def test_unbind_round_trip(self):
        b = self.bind_id("Mute")
        rc, res = self.op("apply", op="unbind", chord=b["chord"])
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.decls_on(b["chord"]), [])

    def test_move_round_trip(self):
        b = self.bind_id("Mute")
        rc, res = self.op("apply", op="move", **{"from": b["chord"], "to": FREE2})
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.decls_on(b["chord"]), [])
        self.assertEqual([x["description"] for x in self.decls_on(FREE2)], ["Mute"])

    def test_second_change_rewrites_only_its_entry(self):
        self.op("apply", op="set", chord=FREE, action="custom", command="one")
        rc, res = self.op("apply", op="set", chord=FREE2, action="custom", command="two")
        self.assertEqual(rc, 0, res)
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="three")
        self.assertEqual(rc, 0, res)  # the fixture's hyprctl snapshot does not see easybind's own block
        text = self.binds.read_text()
        self.assertEqual(text.count("-- easybind: "), 2)
        self.assertEqual([x["arg"] for x in self.decls_on(FREE)], ["three"])

    # -- refusals -----------------------------------------------------------------------------------------
    def test_refusals_write_nothing(self):
        self.set_late("SUPER + code:10")
        cases = [
            ({"op": "set", "chord": "MOD3 + Q", "action": "custom", "command": "x"}, "read-only"),
            ({"op": "set", "chord": "SUPER + code:10", "action": "custom", "command": "x",
              "replaces": "|64|code:10"}, "would not stick"),
            ({"op": "set", "chord": 'SUPER + B")', "action": "custom", "command": "x"}, "not a key"),
            ({"op": "set", "chord": FREE, "action": "nope"}, "unknown action"),
            ({"op": "unbind", "chord": FREE}, "not bound"),
            ({"op": "unbind", "chord": "MOD3 + C"}, "read-only"),
            ({"op": "drop", "chord": FREE}, "unknown op"),
        ]
        planner = Planner(Model(Source.from_root(self.root)))
        for req, word in cases:
            with self.assertRaises(WriteError, msg=req) as e:
                planner.plan(req)
            self.assertIn(word, str(e.exception), req)
        for req, word in cases[:2]:  # the CLI turns a refusal into exit 2 and {"error"}
            rc, res = self.op("apply", **req)
            self.assertEqual((rc, word in res["error"]), (2, True), req)
        self.assertEqual(self.binds.read_bytes(), self.original)
        self.assertEqual(list(self.binds.parent.glob("*.easybind-*.bak")), [])

    def test_a_bind_set_again_after_bindings_lua_is_marked_shadowed(self):
        self.set_late("SUPER + code:10")
        m = Model(Source.from_root(self.root))
        b = next(x for x in m.binds if x["description"] == "Set late")
        self.assertTrue(b["source"]["editable"] and b["source"]["editShadowed"], b["source"])
        self.assertTrue(m.verdict(64, "code:10", replaces=b["id"])["shadowedBy"])

    def test_invalid_lua_refused_before_write(self):
        planner = Planner(Model(Source.from_root(self.root)))
        plan = planner.plan({"op": "set", "chord": FREE, "action": "custom", "command": "x"})
        for broken in ("o.rebind(", "undefined_function_easybind()"):
            bad = {**plan, "new_text": plan["new_text"] + broken + "\n"}
            with self.assertRaises(WriteError):
                planner.apply(bad)
            self.assertEqual(self.binds.read_bytes(), self.original)

    def test_failed_reload_restores_byte_identical(self):
        (self.root / "hyprctl/configerrors-after-reload.json").write_text('["bindings.lua:99: simulated error"]')
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual(rc, 2)
        self.assertFalse(res["applied"])
        self.assertTrue(res["restored"])
        self.assertEqual(self.binds.read_bytes(), self.original)
        self.assertEqual(res["sha256"], sha256(self.original))

    def test_reload_that_fails_outright_restores_and_answers_json(self):
        (self.root / "hyprctl/configerrors-after-reload.json").write_text("not json: hyprctl timed out")
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual((rc, res["applied"], res["restored"]), (2, False, True))
        self.assertIn("reload failed", res["errors"][0])
        self.assertEqual(self.binds.read_bytes(), self.original)

    def test_reload_that_silently_drops_the_bind_restores(self):
        # configerrors may not report a Lua error: a planned bind missing after the reload restores too
        m = Model(Source.from_root(self.root))
        planner = Planner(m)
        plan = planner.plan({"op": "set", "chord": FREE, "action": "win.close"})
        real = m.src.binds_after_reload
        m.src.binds_after_reload = lambda: [x for x in real() if x["description"] != plan["changes"][-1]["description"]
                                            or x["modmask"] != 69]
        res = planner.apply(plan)
        self.assertEqual((res["applied"], res["restored"]), (False, True), res)
        self.assertIn("after the reload", res["errors"][0])
        self.assertEqual(self.binds.read_bytes(), self.original)

    def test_reload_raising_in_process_restores(self):
        m = Model(Source.from_root(self.root))
        planner = Planner(m)
        plan = planner.plan({"op": "set", "chord": FREE, "action": "custom", "command": "x"})

        def boom():
            raise TimeoutError("hyprctl reload timed out")
        m.src.reload = boom
        res = planner.apply(plan)
        self.assertEqual((res["applied"], res["restored"]), (False, True))
        self.assertEqual(self.binds.read_bytes(), self.original)

    def test_errors_already_there_do_not_block_a_save(self):
        (self.root / "hyprctl/configerrors.json").write_text('["looknfeel.lua:3: an old error"]')
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual((rc, res["applied"]), (0, True), res)

    def test_unreadable_errors_before_the_write_refuse_and_write_nothing(self):
        (self.root / "hyprctl/configerrors.json").write_text("garbage")
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual(rc, 2)
        self.assertIn("unreadable", res["error"])
        self.assertEqual(self.binds.read_bytes(), self.original)
        self.assertEqual(list(self.binds.parent.glob("*.easybind-*.bak")), [])

    def test_crlf_and_non_utf8_refused_as_json(self):
        for data, word in ((self.original.replace(b"\n", b"\r\n"), "CRLF"), (self.original + b"\xff\n", "UTF-8")):
            self.binds.write_bytes(data)
            rc, res = self.op("plan", op="set", chord=FREE, action="custom", command="x")
            self.assertEqual(rc, 2)
            self.assertIn(word, res["error"])
            self.assertEqual(self.binds.read_bytes(), data)

    def test_emergency_and_mod3_binds_are_read_only(self):
        from easybind.read import blocked
        self.assertIn("emergency", blocked(64 | 1 | 4 | 8, "", "ESCAPE", False, ["dont_inhibit"]))
        self.assertIn("Mod3", blocked(64 | 32, "", "Q", False, []))
        m = Model(Source.from_root(self.root))
        fake = {"id": "|77|ESCAPE", "modmask": 77, "key": "ESCAPE", "chord": "SUPER + CTRL + ALT + SHIFT + ESCAPE",
                "submap": "", "family": "super", "description": "easybind: emergency release", "mouse": False,
                "flags": ["dont_inhibit"], "action": {"id": "x", "name": "x", "command": "easybind-emergency.sh"},
                "source": {"file": "~/.config/hypr/bindings.lua", "editable": False, "line": 1, "writesTo": None,
                           "readOnlyReason": blocked(77, "", "ESCAPE", False, ["dont_inhibit"])}}
        m.binds.append(fake)
        planner = Planner(m)
        for req in ({"op": "unbind", "chord": fake["chord"]},
                    {"op": "set", "chord": fake["chord"], "action": "custom", "command": "y", "replaces": fake["id"]},
                    {"op": "move", "from": fake["chord"], "to": FREE},
                    {"op": "set", "chord": "SUPER + MOD3 + Q", "action": "custom", "command": "y"}):
            with self.assertRaises(WriteError, msg=req) as e:
                planner.plan(req)
            self.assertIn("read-only", str(e.exception), req)
        from easybind.write import KEEP_FLAGS
        self.assertIn("dont_inhibit", KEEP_FLAGS)

    def test_changed_file_since_plan_refused(self):
        _, plan = self.op("plan", op="set", chord=FREE, action="custom", command="x")
        self.binds.write_bytes(self.original + b"-- edited by someone else\n")
        rc, res = self.easybind("apply", "--op", json.dumps({"op": "set", "chord": FREE, "action": "custom",
                                                       "command": "x"}), "--expect-sha", plan["sha256"])
        self.assertEqual(rc, 2)
        self.assertIn("changed since the plan", res["error"])

    def test_hand_edited_block_refused(self):
        self.op("apply", op="set", chord=FREE, action="custom", command="x")
        text = self.binds.read_text().replace('"x")', '"y")')
        self.binds.write_text(text)
        rc, res = self.op("plan", op="set", chord=FREE2, action="custom", command="z")
        self.assertEqual(rc, 2)
        self.assertIn("edited by hand", res["error"])

    def test_caller_text_stays_a_string(self):
        nasty = 'echo "a" \\ b ]] \n os.execute("x") -- end'
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command=nasty, description='easybind "q" ]]')
        self.assertEqual(rc, 0, res)
        d = self.decls_on(FREE)
        self.assertEqual([(x["description"], x["arg"]) for x in d], [('easybind "q" ]]', nasty)])

    def test_symlinked_bindings_lua_written_through(self):
        target = self.binds.with_name("real-bindings.lua")
        self.binds.rename(target)
        self.binds.symlink_to(target.name)
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual(rc, 0, res)
        self.assertTrue(self.binds.is_symlink())
        self.assertIn("-- easybind: ", target.read_text())
        self.assertEqual(Path(res["backup"]).parent, target.parent)
        self.assertTrue(Path(res["backup"]).name.startswith("real-bindings.lua.easybind-edit-"))

    def test_mode_kept_without_group_or_world_write(self):
        os.chmod(self.binds, 0o664)
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.binds.stat().st_mode & 0o777, 0o644)
        self.assertEqual(Path(res["backup"]).stat().st_mode & 0o777, 0o644)

    def test_rollback_restores_previous_file(self):
        self.op("apply", op="set", chord=FREE, action="custom", command="x")
        rc, res = self.easybind("rollback", shape="rollback")
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.binds.read_bytes(), self.original)

    def test_rollback_refuses_hand_edits_and_repeats(self):
        rc, res = self.easybind("rollback")
        self.assertEqual(rc, 2)  # nothing easybind wrote yet
        self.op("apply", op="set", chord=FREE, action="custom", command="x")
        edited = self.binds.read_bytes() + b"-- a hand edit\n"
        self.binds.write_bytes(edited)
        rc, res = self.easybind("rollback")
        self.assertEqual(rc, 2)
        self.assertIn("changed since easybind's last write", res["error"])
        self.assertEqual(self.binds.read_bytes(), edited)

    def test_rollback_after_a_failed_apply_undoes_the_last_good_write(self):
        self.op("apply", op="set", chord=FREE, action="custom", command="x")
        (self.root / "hyprctl/configerrors-after-reload.json").write_text('["boom"]')
        rc, res = self.op("apply", op="set", chord=FREE2, action="custom", command="y")
        self.assertEqual((rc, res["restored"]), (2, True))
        (self.root / "hyprctl/configerrors-after-reload.json").write_text("[]")
        rc, res = self.easybind("rollback")
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.binds.read_bytes(), self.original)
        rc, res = self.easybind("rollback")
        self.assertEqual(rc, 2)  # once

    def test_rollback_with_a_broken_record_or_a_lost_backup_answers_json(self):
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual(rc, 0, res)
        record = self.root / "state/last-write.json"
        good = record.read_text()
        written = self.binds.read_bytes()
        for setup, word in ((lambda: record.write_text(good[:len(good) // 2]), "unreadable"),
                            (lambda: record.write_text(""), "unreadable"),
                            (lambda: (record.write_text(good), Path(res["backup"]).unlink()), "cannot roll back")):
            setup()
            rc, out = self.easybind("rollback")
            self.assertEqual(rc, 2, out)
            self.assertIn(word, out["error"])
            self.assertEqual(self.binds.read_bytes(), written)
            self.assertEqual(list(self.binds.parent.glob("*before-rollback*")), [])

    def test_rollback_record_with_a_non_path_backup(self):
        self.op("apply", op="set", chord=FREE, action="custom", command="x")
        record = self.root / "state/last-write.json"
        record.write_text(json.dumps({**json.loads(record.read_text()), "backup": 123}))
        rc, out = self.easybind("rollback")
        self.assertEqual(rc, 2, out)
        self.assertIn("cannot roll back", out["error"])

    def test_warning_paths_after_a_landed_write(self):
        (self.root / "state").write_text("a file where easybind's state dir should be")  # the record cannot be written
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        self.assertEqual((rc, res["applied"]), (0, True), res)
        self.assertIn("could not record it", res["warning"])
        (self.root / "state").unlink()
        rc, res = self.op("apply", op="set", chord=FREE2, action="custom", command="y")
        self.assertEqual(rc, 0, res)
        from easybind.write import rollback
        src = Source.from_root(self.root)

        def boom():
            raise TimeoutError("hyprctl reload timed out")
        src.reload = boom
        res = rollback(src)  # the restore lands; the failing reload is reported, not raised
        self.assertIn("reload failed", res["errors"][0])
        self.assertNotIn("-- easybind: {\"op\": \"set\", \"chord\": \"SUPER + CTRL + SHIFT + K\"", self.binds.read_text())

    def test_apply_on_an_absent_bindings_lua_restores_absent(self):
        m = Model(Source.from_root(self.root))  # the config requires hypr.bindings, so read it first
        self.binds.unlink()
        (self.root / "hyprctl/configerrors-after-reload.json").write_text('["boom"]')
        planner = Planner(m)
        res = planner.apply(planner.plan({"op": "set", "chord": FREE, "action": "custom", "command": "x"}))
        self.assertEqual((res["applied"], res["restored"], res["sha256"]), (False, True, None))
        self.assertFalse(self.binds.exists())

    def test_typing_keys_refused_for_plain_chords(self):
        planner = Planner(Model(Source.from_root(self.root)))
        for c in ("B", "SHIFT + B", "code:56", "SPACE", "SHIFT + slash", "numbersign", "exclam", "SHIFT + at"):
            with self.assertRaises(WriteError, msg=c) as e:
                planner.plan({"op": "set", "chord": c, "action": "custom", "command": "x"})
            self.assertIn("take over typing", str(e.exception), c)
        rc, v = self.easybind("validate", "--chord", "SHIFT + B", shape="validate")
        self.assertIn("take over typing", v["reason"])
        rc, v = self.easybind("validate", "--chord", "CTRL + ALT + SHIFT + J", shape="validate")
        self.assertIsNone(v["reason"])

    def test_editing_an_existing_plain_bind_on_a_typing_key_is_allowed(self):
        m = Model(Source.from_root(self.root))
        fake = {"id": "|0|B", "modmask": 0, "key": "B", "chord": "B", "submap": "", "family": "plain",
                "description": "old", "mouse": False, "flags": [], "action": {"id": "x", "name": "x", "command": "x"},
                "source": {"file": "~/.config/hypr/bindings.lua", "editable": True, "line": 1,
                           "writesTo": "~/.config/hypr/bindings.lua", "readOnlyReason": None}}
        m.binds.append(fake)
        self.assertIsNone(m.verdict(0, "B", replaces="|0|B")["reason"])
        self.assertIn("typing", m.verdict(0, "B")["reason"])

    def test_the_opener_is_read_only(self):
        self.write_block({"op": "set", "chord": "SUPER + SLASH", "description": "easybind shortcuts",
                          "command": str(REPO / "backend/easybind-open.sh")})
        m = Model(Source.from_root(self.root))
        b = next(x for x in m.binds if x["description"] == "easybind shortcuts")
        self.assertFalse(b["source"]["editable"])
        self.assertIn("opener", b["source"]["readOnlyReason"])  # derived from the scan: it runs easybind-open.sh
        planner = Planner(m)
        for req in ({"op": "unbind", "chord": "SUPER + SLASH"},
                    {"op": "move", "from": "SUPER + SLASH", "to": FREE},
                    {"op": "set", "chord": "SUPER + SLASH", "action": "custom", "command": "x", "replaces": b["id"]}):
            with self.assertRaises(WriteError, msg=req) as e:
                planner.plan(req)
            self.assertIn("read-only", str(e.exception), req)

    def test_dont_inhibit_from_the_scan_makes_a_bind_read_only(self):
        # a real declaration through bindings.lua and the scan, with the matching hyprctl rows
        self.write_block({"op": "set", "chord": "SUPER + CTRL + ALT + SHIFT + ESCAPE",
                          "description": "easybind: emergency release", "command": "true", "flags": ["dont_inhibit"]})
        m = Model(Source.from_root(self.root))
        b = next(x for x in m.binds if x["description"] == "easybind: emergency release")
        self.assertIn("dont_inhibit", b["flags"])
        self.assertFalse(b["source"]["editable"])
        self.assertIn("emergency", b["source"]["readOnlyReason"])
        with self.assertRaises(WriteError) as e:
            Planner(m).plan({"op": "unbind", "chord": b["chord"]})
        self.assertIn("read-only", str(e.exception))

    def test_rollback_works_on_a_broken_bindings_lua(self):
        rc, res = self.op("apply", op="set", chord=FREE, action="custom", command="x")
        record = self.root / "state/last-write.json"
        self.binds.write_text(self.binds.read_text() + "o.rebind(\n")  # broken; easybind's record follows the file
        record.write_text(json.dumps({**json.loads(record.read_text()), "sha256": sha256(self.binds.read_bytes())}))
        rc, res = self.easybind("rollback")
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.binds.read_bytes(), self.original)

    def test_catalog_action_uses_vendored_lua(self):
        rc, res = self.op("apply", op="set", chord=FREE, action="win.close")
        self.assertEqual(rc, 0, res)
        self.assertEqual([x["kind"] for x in self.decls_on(FREE)], ["lua"])

    def test_replacing_a_code_bind_with_its_keysym_unbinds_the_code_form(self):
        # Hyprland unbinds literally: SUPER + 1 over the stock SUPER + code:10 must unbind code:10 too.
        rc, plan = self.op("plan", op="set", chord="SUPER + 1", action="custom", command="true",
                           description="easybind workspace probe", replaces="|64|code:10")
        self.assertEqual(rc, 0, plan)
        self.assertEqual([(c["op"], c["chord"]) for c in plan["changes"]],
                         [("unbind", "SUPER + code:10"), ("set", "SUPER + 1")])
        rc, res = self.op("apply", op="set", chord="SUPER + 1", action="custom", command="true",
                          description="easybind workspace probe", replaces="|64|code:10")
        self.assertEqual(rc, 0, res)
        self.assertEqual([d["description"] for d in self.decls_on("SUPER + 1")], ["easybind workspace probe"])
        rc, res = self.op("apply", op="unbind", chord="SUPER + 1")
        self.assertEqual(rc, 0, res)
        self.assertEqual(self.decls_on("SUPER + 1"), [])

class Emergency(unittest.TestCase):
    """backend/easybind-emergency.sh against a fake /proc: it kills only easybind's own standalone Quickshell."""
    QML = str((REPO / "qml").resolve())

    def run_script(self, pidfile, cmdline=None, cwd=None):
        with tempfile.TemporaryDirectory() as tmp:
            run, proc = Path(tmp, "run/easybind"), Path(tmp, "proc/4242")
            run.mkdir(parents=True)
            if pidfile is not None:
                (run / "easybind.pid").write_text(pidfile)
            if cmdline is not None:
                proc.mkdir(parents=True)
                (proc / "cmdline").write_bytes(b"\0".join(a.encode() for a in cmdline) + b"\0")
                if cwd:
                    (proc / "cwd").symlink_to(cwd)
            env = {**os.environ, "XDG_RUNTIME_DIR": str(Path(tmp, "run")), "EASYBIND_PROC": str(Path(tmp, "proc")),
                   "EASYBIND_KILL": "echo killed"}
            out = subprocess.run(["sh", str(REPO / "backend/easybind-emergency.sh")], capture_output=True, text=True, env=env)
            return out.returncode, out.stdout.strip()

    def test_kills_easybind_standalone(self):
        for argv in (["quickshell", "-p", self.QML], ["/usr/bin/qs", "--path", self.QML + "/"],
                     ["quickshell", "-p", self.QML + "/shell.qml"]):
            self.assertEqual(self.run_script("4242\n", argv), (0, "killed 4242"), argv)
        self.assertEqual(self.run_script("4242", ["quickshell", "-p", "qml"], cwd=str(REPO)), (0, "killed 4242"))

    def test_never_the_omarchy_shell_or_another_config(self):
        for argv in (["quickshell", "-n", "-p", "/usr/share/omarchy/shell"], ["quickshell", "-p", "/usr/share/omarchy/shell"],
                     ["quickshell", "-p", "/tmp/easybind-something"], ["quickshell", "-p", self.QML, "--extra"],
                     ["python3", "-p", self.QML], ["bash", "-c", "quickshell -p " + self.QML],
                     ["quickshell", "-p", "*"], ["quickshell", "-p", self.QML + " extra"]):
            self.assertEqual(self.run_script("4242", argv), (1, ""), argv)

    def test_pidfile_parsing(self):
        self.assertEqual(self.run_script(None), (0, ""))  # no pidfile: nothing to do
        self.assertEqual(self.run_script("4242"), (0, ""))  # pid gone
        for bad in ("42a", "../4242", "-1", "4242 1"):
            self.assertEqual(self.run_script(bad, ["quickshell", "-p", self.QML]), (1, ""), bad)


if __name__ == "__main__":
    unittest.main()
