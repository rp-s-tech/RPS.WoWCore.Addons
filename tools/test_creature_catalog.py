"""Generator integrity and original-ID regression checks."""
import hashlib
import json
import re
import shutil
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

import build_creature_catalog as catalog


class CreatureCatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not (catalog.SOURCE / "package_manifest.json").is_file():
            raise unittest.SkipTest("Site reference package is required for generator checks")
        cls.files = catalog.build_files(catalog.SOURCE)

    def test_generated_files_match_and_package_hashes_cover_exact_lua(self):
        for name, expected in self.files.items():
            self.assertEqual((catalog.ADDONS / name).read_bytes(), expected, name)
        manifest = json.loads(self.files["NobleNextDB/creature_templates/catalog.json"])
        self.assertEqual(len({(row["raceId"], row["sex"]) for row in manifest["models"]}), len(manifest["models"]))
        self.assertTrue(all(name.startswith("NobleNextDB/") for name in self.files))
        self.assertEqual(sum(name.endswith(".toc") for name in self.files), 1)
        toc = self.files["NobleNextDB/NobleNextDB.toc"].decode()
        self.assertIn("## LoadOnDemand: 1", toc)
        self.assertNotIn("../", toc)
        self.assertEqual({row["raceId"] for row in manifest["models"]}, set(manifest["selection"]["raceIds"]))
        for row in manifest["models"]:
            content = self.files["NobleNextDB/creature_templates/" + row["file"]]
            self.assertEqual(hashlib.sha256(content).hexdigest(), row["sha256"])
            self.assertIn("creature_templates/" + row["file"], toc)

    def test_race_files_preserve_original_ids_values_and_dependencies(self):
        _, tables = catalog.load_package(catalog.SOURCE)
        tags = {"model": "M", "option": "O", "choice": "C", "requirement": "R", "dependency": "L"}
        for race_id in (1, 52, 84, 91):
            for sex, suffix in ((0, "male"), (1, "female")):
                slug = catalog.SLUGS[race_id]
                content = self.files[f"NobleNextDB/creature_templates/{slug}/{slug}_{suffix}.lua"].decode()
                decoded = {tag: [] for tag in catalog.TABLES}
                for line in content.splitlines():
                    match = re.fullmatch(r'    emit\("(\w+)", \{ (.*) \}\)', line)
                    if not match:
                        continue
                    values = {key: str(json.loads(value)) for key, value in
                              re.findall(r'(\w+) = ("(?:\\.|[^"\\])*"|-?\d+)', match[2])}
                    decoded[tags[match[1]]].append(values)
                self.assertEqual(len(decoded["M"]), 1)
                self.assertEqual(decoded["M"][0]["sex"], str(sex))
                models = {row["chr_model_id"] for row in decoded["M"]}
                options = [row for row in tables[catalog.TABLES["O"]] if row["chr_model_id"] in models]
                self.assertEqual({row["option_id"] for row in options}, {row["option_id"] for row in decoded["O"]})
                for tag in catalog.TABLES:
                    originals = [{key: value.translate(catalog.DISPLAY_PUNCTUATION) if key in catalog.DISPLAY_FIELDS else value
                                  for key, value in row.items() if value != ""}
                                 for row in tables[catalog.TABLES[tag]]]
                    for row in decoded[tag]:
                        self.assertIn(row, originals, (race_id, sex, tag))
                wanted_options = {row["option_id"] for row in options}
                self.assertEqual({row["choice_id"] for row in tables[catalog.TABLES["C"]] if row["option_id"] in wanted_options},
                                 {row["choice_id"] for row in decoded["C"]})

    def test_display_labels_use_safe_punctuation_without_changing_keys(self):
        row = {"name": "Имя – вид…", "option_name": "Цвет · тон", "client_prefix": "X-Y"}
        self.assertEqual(catalog.lua_row(row),
                         '{ name = "Имя - вид...", option_name = "Цвет / тон", client_prefix = "X-Y" }')

    def test_selection_must_match_recorded_site_policy(self):
        with tempfile.TemporaryDirectory() as name:
            selection = json.loads(catalog.SELECTION.read_text(encoding="utf-8"))
            selection["raceIds"].append(86)
            path = Path(name) / "selection.json"
            path.write_text(json.dumps(selection), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "does not match site policy"):
                catalog.build_files(catalog.SOURCE, path)

    def test_extra_generated_file_rejected_without_removal_or_rewrite(self):
        with tempfile.TemporaryDirectory() as name:
            output = Path(name)
            extra = output / "NobleNextDB/creature_templates/obsolete.lua"
            extra.parent.mkdir(parents=True)
            extra.write_bytes(b"-- old catalog\n")
            for mode in ([], ["--check"]):
                with patch("sys.argv", ["build_creature_catalog", "--output", name, *mode]), \
                     patch.object(catalog, "build_files", return_value=self.files):
                    with self.assertRaisesRegex(SystemExit, "Unexpected catalog files"):
                        catalog.main()
                self.assertEqual(extra.read_bytes(), b"-- old catalog\n")
                self.assertEqual([p for p in output.rglob("*") if p.is_file()], [extra])

    def test_corrupt_selected_source_fails_before_output(self):
        with tempfile.TemporaryDirectory() as name:
            source = Path(name)
            required = list(catalog.TABLES.values()) + ["build.csv", "classes.csv", "source_manifest.csv", "package_manifest.json"]
            for filename in required:
                shutil.copyfile(catalog.SOURCE / filename, source / filename)
            with (source / "customization_choices.csv").open("ab") as stream:
                stream.write(b"\n")
            with self.assertRaisesRegex(ValueError, "checksum mismatch: customization_choices"):
                catalog.build_files(source)

    def test_manifest_build_cannot_disagree_with_verified_rows(self):
        with tempfile.TemporaryDirectory() as name:
            source = Path(name)
            for filename in list(catalog.TABLES.values()) + ["build.csv", "classes.csv", "source_manifest.csv", "package_manifest.json"]:
                shutil.copyfile(catalog.SOURCE / filename, source / filename)
            manifest = json.loads((source / "package_manifest.json").read_text())
            manifest["build_id"] += 1
            (source / "package_manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "build/locale mismatch"):
                catalog.build_files(source)


if __name__ == "__main__":
    unittest.main()
