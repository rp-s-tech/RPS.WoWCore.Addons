"""Build the addon appearance catalog from the verified site reference package."""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
from collections import defaultdict
from pathlib import Path

ADDONS = Path(__file__).resolve().parents[1]
SOURCE = ADDONS.parent / "noble-site/ng-sp-data/generated"
SELECTION = ADDONS / "tools/customnpc-races.snapshot.json"
TABLES = {
    "M": "race_models.csv", "O": "customization_options.csv",
    "C": "customization_choices.csv", "R": "customization_requirements.csv",
    "L": "customization_requirement_choices.csv",
}
TEXT_FIELDS = {
    "race_name", "race_name_female", "client_prefix", "option_name", "section_name",
    "category_name", "name", "source_text", "swatch0_argb", "swatch0_rgb",
    "swatch1_argb", "swatch1_rgb", "race_mask_0", "race_mask_1",
}
SLUGS = {
    1: "human", 2: "orc", 3: "dwarf", 4: "night_elf", 5: "undead", 6: "tauren",
    7: "gnome", 8: "troll", 9: "goblin", 10: "blood_elf", 11: "draenei",
    12: "fel_orc", 13: "naga", 14: "broken", 15: "skeleton", 16: "vrykul",
    17: "tuskarr", 18: "forest_troll", 19: "taunka", 20: "northrend_skeleton",
    21: "ice_troll", 22: "worgen", 23: "gilnean", 24: "pandaren_neutral",
    25: "pandaren_alliance", 26: "pandaren_horde", 27: "nightborne",
    28: "highmountain_tauren", 29: "void_elf", 30: "lightforged_draenei",
    31: "zandalari_troll", 32: "kul_tiran", 33: "thin_human", 34: "dark_iron_dwarf",
    35: "vulpera", 36: "maghar_orc", 37: "mechagnome", 52: "dracthyr_alliance",
    70: "dracthyr_horde", 75: "dracthyr_visage_alliance", 76: "dracthyr_visage_horde",
    84: "earthen_horde", 85: "earthen_alliance", 86: "haranir_alliance", 91: "haranir_horde",
}


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_package(source: Path):
    manifest = json.loads((source / "package_manifest.json").read_text(encoding="utf-8"))
    if manifest.get("format_version") != 1:
        raise ValueError("Unsupported reference manifest version")
    signature = "\n".join(f"{name}\0{meta['bytes']}\0{meta['sha256']}"
                          for name, meta in sorted(manifest["files"].items()))
    if digest(signature.encode()) != manifest["package_checksum"]:
        raise ValueError("Reference package checksum mismatch")
    tables = {}
    for name in list(TABLES.values()) + ["build.csv", "classes.csv", "source_manifest.csv"]:
        raw = (source / name).read_bytes()
        meta = manifest["files"][name]
        if len(raw) != meta["bytes"] or digest(raw) != meta["sha256"]:
            raise ValueError(f"Reference source checksum mismatch: {name}")
        with (source / name).open(encoding="utf-8-sig", newline="") as stream:
            reader = csv.DictReader(stream)
            tables[name] = list(reader)
    build = tables["build.csv"]
    if len(build) != 1 or int(build[0]["id"]) != manifest["build_id"] or build[0]["locale"] != manifest["locale"]:
        raise ValueError("Reference build/locale mismatch")
    for name in TABLES.values():
        if any(int(row["build_id"]) != manifest["build_id"] for row in tables[name]):
            raise ValueError(f"Mixed builds in {name}")
    return manifest, tables


def lua(value):
    if isinstance(value, dict):
        return "{" + ",".join("[" + lua(key) + "]=" + lua(val) for key, val in value.items()) + "}"
    if isinstance(value, list):
        return "{" + ",".join(lua(item) for item in value) + "}"
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


DISPLAY_FIELDS = ("name", "option_name", "section_name", "category_name", "race_name", "race_name_female")
DISPLAY_PUNCTUATION = str.maketrans({"–": "-", "—": "-", "…": "...", "·": "/"})


def lua_row(row):
    fields = []
    for key, value in row.items():
        if value != "":
            if key in DISPLAY_FIELDS:
                value = value.translate(DISPLAY_PUNCTUATION)
            value = value if key in TEXT_FIELDS else int(value)
            fields.append(f"{key} = {lua(value)}")
    return "{ " + ", ".join(fields) + " }"


def load_selection(path, manifest, available_races):
    selection = json.loads(path.read_text(encoding="utf-8"))
    if selection.get("schemaVersion") != 1 or selection.get("referencePackageChecksum") != manifest["package_checksum"]:
        raise ValueError("Race selection source mismatch")
    policy = ADDONS.parent / "noble-site/common/services/CustomNpcRaceCatalog.php"
    if digest(policy.read_bytes()) != selection["sourceSha256"]:
        raise ValueError("Site race policy changed; refresh the read-only selection snapshot")
    expected = (set(selection["playableRaceIds"]) | set(selection["observedWorldRaces"])) & available_races
    if selection["raceIds"] != sorted(expected):
        raise ValueError("Race selection does not match site policy snapshot")
    return selection


def build_files(source: Path, selection_path: Path = SELECTION, output_dir: Path = ADDONS):
    manifest, tables = load_package(source)
    by_race, options_by_model, choices_by_option, links_by_req = (defaultdict(list) for _ in range(4))
    for row in tables[TABLES["M"]]:
        by_race[int(row["race_id"])].append(row)
    for row in tables[TABLES["O"]]:
        options_by_model[int(row["chr_model_id"])].append(row)
    for row in tables[TABLES["C"]]:
        choices_by_option[int(row["option_id"])].append(row)
    for row in tables[TABLES["L"]]:
        links_by_req[int(row["requirement_id"])].append(row)
    requirements = {int(row["requirement_id"]): row for row in tables[TABLES["R"]]}
    option_ids = {int(row["option_id"]) for row in tables[TABLES["O"]]}
    choice_ids = {int(row["choice_id"]) for row in tables[TABLES["C"]]}
    if any(key not in option_ids for key in choices_by_option):
        raise ValueError("Choice references unknown option")
    if any(int(row["required_choice_id"]) not in choice_ids for row in tables[TABLES["L"]]):
        raise ValueError("Dependency references unknown choice")
    selection = load_selection(selection_path, manifest, set(by_race))
    files, catalog_models, races = {}, [], []
    metadata = {"schemaVersion": 2, "build_id": manifest["build_id"], "locale": manifest["locale"],
                "package_checksum": manifest["package_checksum"], "source": "site-reference-package",
                "build_id_origin": "site-package-exporter-inferred"}
    tags = {"M": "model", "O": "option", "C": "choice", "R": "requirement", "L": "dependency"}
    for race_id in selection["raceIds"]:
        models = by_race[race_id]
        models.sort(key=lambda row: (int(row["sex"]), int(row["chr_model_id"])))
        if len({row["sex"] for row in models}) != len(models):
            raise ValueError(f"Race {race_id}: ambiguous model for sex")
        slug = SLUGS.get(race_id, f"race_{race_id}")
        option_count, choice_count = 0, 0
        for model in models:
            sex = int(model["sex"])
            if sex not in (0, 1):
                raise ValueError(f"Race {race_id}: unsupported sex {sex}")
            options = sorted(options_by_model[int(model["chr_model_id"])],
                             key=lambda row: (int(row["order_index"]), int(row["option_id"])))
            choices = [row for option in options for row in sorted(choices_by_option[int(option["option_id"])],
                       key=lambda row: (int(row["ui_order_index"]), int(row["choice_id"])))]
            req_ids = {int(row["requirement_id"] or 0) for row in options + choices} - {0}
            if req_ids - requirements.keys():
                raise ValueError(f"Race {race_id}: missing requirements")
            rows_by_tag = {"M": [model], "O": options, "C": choices,
                           "R": [requirements[key] for key in sorted(req_ids)],
                           "L": [row for key in sorted(req_ids) for row in links_by_req[key]]}
            suffix = "male" if sex == 0 else "female"
            filename = f"{slug}/{slug}_{suffix}.lua"
            body = "".join(f'    emit("{tags[tag]}", {lua_row(row)})\n'
                           for tag, rows in rows_by_tag.items() for row in rows)
            content = ("-- Generated by tools/build_creature_catalog.py; edit the source catalog.\n"
                       f"NobleNextData.RegisterModel({race_id}, {sex}, {manifest['build_id']}, "
                       + lua(manifest["package_checksum"]) + ", function(emit)\n" + body + "end)\n").encode("utf-8")
            files[f"NobleNextDB/creature_templates/{filename}"] = content
            catalog_models.append({"raceId": race_id, "sex": sex, "file": filename, "sha256": digest(content)})
            option_count += len(options)
            choice_count += len(choices)
        races.append({"race_id": race_id, "name": models[0]["race_name"],
                      "has_options": option_count > 0, "model_count": len(models),
                      "option_count": option_count, "choice_count": choice_count})
    data = {"metadata": metadata, "races": races, "classes": tables["classes.csv"]}
    files["NobleNextDB/creature_templates/Manifest.lua"] = (
        "-- Generated by tools/build_creature_catalog.py; edit the source catalog.\n"
        "local _, ns = ...\nns.manifest = " + lua(data) + "\n").encode("utf-8")
    files["NobleNextDB/creature_templates/catalog.json"] = (
        json.dumps({"schemaVersion": 2, "models": catalog_models, "source": metadata,
                    "selection": selection}, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    files["NobleNextDB/creature_templates/provenance.json"] = (json.dumps({
        **metadata, "files": {name: manifest["files"][name] for name in sorted(tables)},
        "db2_sources": tables["source_manifest.csv"], "selection": selection,
    }, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    # Companion aura/emote catalogs are maintained by tools/build_aura_emote_catalog.py and
    # are not generated here; only declare them when they already exist in the target tree.
    auras_emotes = [reference for reference in ("auras_emotes/Auras.lua", "auras_emotes/Emotes.lua")
                    if (output_dir / "NobleNextDB" / reference).is_file()]
    files["NobleNextDB/NobleNextDB.toc"] = (
        "## Interface: 120005, 120007, 120100, 120105, 120107\n## Title: NobleNextDB\n"
        "## Notes: Appearance reference catalog for NobleNext.\n"
        "## Author: Role Play Systems & Noblegarden\n## Version: 0.3.182\n"
        "## LoadOnDemand: 1\n## X-NobleNext-Data: creature-templates-v2\n"
        "creature_templates/Manifest.lua\nInit.lua\n"
        + "".join("creature_templates/" + model["file"] + "\n" for model in catalog_models)
        + "".join(reference + "\n" for reference in auras_emotes)).encode()
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--output", type=Path, default=ADDONS)
    parser.add_argument("--selection", type=Path, default=SELECTION)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    files = build_files(args.source, args.selection, args.output)
    data_root = args.output / "NobleNextDB/creature_templates"
    extras = sorted(path.relative_to(args.output).as_posix() for path in data_root.rglob("*")
                    if path.is_file() and path.suffix in (".lua", ".json")
                    and path.relative_to(args.output).as_posix() not in files)
    if extras:
        raise SystemExit("Unexpected catalog files; review and remove obsolete generated files:\n" + "\n".join(extras))
    mismatches = []
    for relative, content in files.items():
        target = args.output / relative
        if args.check:
            if not target.is_file() or target.read_bytes() != content:
                mismatches.append(relative)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(content)
    if mismatches:
        raise SystemExit("Generated catalog differs:\n" + "\n".join(mismatches))
    print(f"{'Checked' if args.check else 'Generated'} {len(files)} catalog files; verified source SHA-256/build/locale")


if __name__ == "__main__":
    main()
