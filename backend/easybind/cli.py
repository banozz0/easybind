"""easybind's one backend seam. The QML only ever runs this CLI.

  easybind read [--json]                    every live bind by family and layer (contract easybind/1)
  easybind actions [--json]                 the actions that can run here: omarchy, app, custom
  easybind validate --chord C [--replaces ID] [--json]
                                            can easybind write C? conflicts, read-only reason, shadowing
  easybind plan --op JSON [--json]          the change to bindings.lua, validated, writing nothing
  easybind apply --op JSON [--expect-sha S] [--json]
                                            back up, write, reload; restore on a failed reload
  easybind rollback [--json]                restore the newest easybind backup of bindings.lua

--op JSON: {"op": "set", "chord": "SUPER + B", "action": "<action id>" | "custom", "command": "...",
            "description": "...", "replaces": "<bind id>"}
           {"op": "unbind", "chord": "..."}      {"op": "move", "from": "...", "to": "..."}
EASYBIND_CONFIG_ROOT=<dir> works on a fixture tree instead of the live session (see easybind/sources.py).
Errors and refusals: exit 2, and with --json a {"error": "..."} object on stdout.
"""
import json
import sys

from . import read as reader
from .sources import ReadError, Source

USAGE = __doc__.split("\n\n")[1]
FLAGS_WITH_VALUE = {"--chord", "--replaces", "--op", "--expect-sha"}
VERBS = {"read", "actions", "validate", "plan", "apply", "rollback"}


def _parse(args):
    verb, opts, i = args[0], {}, 1
    while i < len(args):
        a = args[i]
        if a in FLAGS_WITH_VALUE and i + 1 < len(args):
            opts[a] = args[i + 1]
            i += 2
        elif a == "--json":
            opts[a] = True
            i += 1
        else:
            raise ValueError(f"unknown argument {a!r}")
    return verb, opts


def main(argv=None):
    args = sys.argv[1:] if argv is None else argv
    if not args or args[0] not in VERBS:
        print("usage:\n" + USAGE, file=sys.stderr)
        return 0 if args[:1] in (["-h"], ["--help"]) else 2
    try:
        verb, opts = _parse(args)
    except ValueError as e:
        print(f"easybind: {e}\nusage:\n{USAGE}", file=sys.stderr)
        return 2
    as_json = opts.get("--json", False)
    try:
        data = _run(verb, opts)
    except ReadError as e:
        if as_json:
            print(json.dumps({"error": str(e)}, ensure_ascii=False))
        else:
            print(f"easybind: {e}", file=sys.stderr)
        return 2
    if as_json:
        json.dump(data, sys.stdout, indent=1, ensure_ascii=False)
        sys.stdout.write("\n")
    else:
        _print(verb, data)
    return 0 if data.get("applied", True) else 2


def _op(opts):
    try:
        req = json.loads(opts.get("--op") or sys.stdin.read())
    except ValueError as e:
        raise ReadError(f"--op is not JSON: {e}") from e
    if not isinstance(req, dict):
        raise ReadError("--op must be a JSON object")
    return req


def _run(verb, opts):
    if verb == "read":
        return reader.read()
    if verb == "actions":
        return {"schema": "easybind/1", "actions": reader.actions(Source.from_env())}
    if verb == "validate":
        return validate(opts.get("--chord", ""), opts.get("--replaces"))
    from . import write  # the write path loads only for the verbs that need it
    if verb == "plan":
        p = write.Planner()
        plan = p.plan(_op(opts))
        p.validate(plan)
        return {**write.public(plan), "valid": True}
    if verb == "apply":
        p = write.Planner()
        return p.apply(p.plan(_op(opts)), opts.get("--expect-sha"))
    return write.rollback()


def validate(text, replaces=None):
    """Can easybind write a bind on this chord? For a chord the overlay just recorded: Model.verdict, as plan uses."""
    from .keys import chord, parse_chord
    try:
        mask, key = parse_chord(text)
    except ValueError as e:
        return {"chord": text, "ok": False, "reason": str(e), "conflicts": [], "shadowed": False, "shadowedBy": None}
    v = reader.Model().verdict(mask, key, replaces)
    reason = v["reason"] or (v["readOnly"][0]["source"]["readOnlyReason"] if v["readOnly"] else None)
    return {"chord": chord(mask, key), "modmask": mask, "key": key, "family": reader.family_of(mask),
            "ok": not (reason or v["conflicts"] or v["shadowedBy"]), "reason": reason,
            "conflicts": [{"id": b["id"], "chord": b["chord"], "description": b["description"],
                           "file": b["source"]["file"], "editable": b["source"]["editable"]} for b in v["conflicts"]],
            "shadowed": v["shadowedBy"] is not None, "shadowedBy": v["shadowedBy"]}


def _print(verb, data):
    if verb == "read":
        c, o = data["counts"], data["opener"]
        print(f"binds {c['binds']} (hyprctl {c['live']}) · " +
              " · ".join(f"{k} {v}" for k, v in c["byFamily"].items()) + f" · unattributed {c['unattributed']}")
        for f in data["families"]:
            print(f"{f['name']}{' (read-only)' if f['readOnly'] else ''}: " +
                  ", ".join(f"{l['chord']} {l['count']}" for l in f["layers"]))
        print(f"opener {o['chord']}: " + ("free" if o["free"] else "TAKEN by " +
              "; ".join(f"{x['description']} ({x['file']})" for x in o["conflict"])))
        print(f"capture proven: {data['captureProven']}")
    elif verb == "actions":
        for x in data["actions"]:
            print(f"{x['source']:8} {x['id']:40} {x['name']}")
    elif verb == "plan":
        print(data["diff"] or "no change")
    else:
        print(json.dumps(data, indent=1, ensure_ascii=False))
