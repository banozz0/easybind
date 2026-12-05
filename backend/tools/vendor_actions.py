#!/usr/bin/env python3
"""Vendor easybind's static action source into backend/data/ (rerun when it changes).

  python3 tools/vendor_actions.py [--catalog <keybinds_manager.py>]

- omarchy-catalog.json: PRESET_CATALOG (90 entries) from the meviusisback.keybinds plugin's
  backend/keybinds_manager.py (MIT License, "Copyright (c) 2026 meviusisback"; see NOTICE).
The source is imported (its top-level code runs): PRESET_CATALOG is built by code, not a literal, so
ast.literal_eval cannot read it. Run it only on that trusted file. The default is the plugin's install path;
pass --catalog to point at another copy.
"""
import argparse
import importlib.util
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"
DEFAULT_CATALOG = Path.home() / ".config/omarchy/plugins/meviusisback.keybinds/backend/keybinds_manager.py"


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    a = ap.parse_args()
    DATA.mkdir(exist_ok=True)

    catalog = [{k: e[k] for k in ("id", "category", "name", "description", "dispatcher", "command", "default_key")}
               for e in load(a.catalog, "keybinds_manager").PRESET_CATALOG]
    (DATA / "omarchy-catalog.json").write_text(json.dumps(
        {"source": "meviusisback.keybinds backend/keybinds_manager.py PRESET_CATALOG (MIT License, Copyright (c) 2026 meviusisback)",
         "actions": catalog}, indent=1) + "\n")
    print(f"omarchy {len(catalog)} → {DATA}")


if __name__ == "__main__":
    main()
