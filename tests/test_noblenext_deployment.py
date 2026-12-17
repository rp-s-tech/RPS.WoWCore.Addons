"""PowerShell deployment preflight/WhatIf tests; never targets an installed client."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
POWERSHELL = shutil.which('pwsh') or shutil.which('powershell')
PACKAGES = {
    'NobleNextLib': [],
    'NobleNext': ['NobleNextLib'],
    'NobleNextDM': ['NobleNext'],
    'NobleNextGM': ['NobleNext', 'NobleNextDM'],
    'NobleNextDB': [],
    'NobleNextCompat': [],
    'NobleNextMogIt': [],
}


@unittest.skipUnless(POWERSHELL, 'PowerShell is required for executable preflight tests')
class DeploymentPreflight(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='noblenext-deploy-test-')
        self.base = Path(self.temp.name)
        self.root = self.base / 'workspace'
        (self.root / 'scripts').mkdir(parents=True)
        for name in ('noblenext-deployment.ps1', 'noblenext-client-manifest.psd1', 'deploy-noblenext.ps1'):
            shutil.copyfile(ROOT / 'scripts' / name, self.root / 'scripts' / name)
        shutil.copyfile(ROOT / 'addonSync.ps1', self.root / 'addonSync.ps1')
        shutil.copytree(ROOT / 'Addons/tools', self.root / 'Addons/tools')
        self.client = self.base / 'client' / 'Interface' / 'AddOns'
        self.client.mkdir(parents=True)
        self.server = self.base / 'server'
        self.server.mkdir()
        (self.root / 'NobleNextLua').mkdir()
        (self.root / 'NobleNextLua' / 'NobleNext.lua').write_text('-- fixture\n', encoding='utf-8')
        for name, dependencies in PACKAGES.items():
            self.package(self.root / 'Addons' / name, name, dependencies)
        data = self.root / 'Addons/NobleNextDB/creature_templates'
        (data / 'human').mkdir(parents=True)
        (data / 'Manifest.lua').write_text('-- manifest fixture\n', encoding='utf-8')
        content = b'-- compact race data fixture\n'
        models = []
        for sex, name in enumerate(('male', 'female')):
            file = f'human/human_{name}.lua'
            (data / file).write_bytes(content)
            models.append({'file': file, 'raceId': 1, 'sex': sex,
                           'sha256': hashlib.sha256(content).hexdigest()})
        (data / 'catalog.json').write_text(json.dumps({'schemaVersion': 2, 'models': models}), encoding='utf-8')
        toc = data.parent / 'NobleNextDB.toc'
        references = ['creature_templates/Manifest.lua', 'Init.lua'] + ['creature_templates/' + row['file'] for row in models]
        toc.write_text(toc.read_text(encoding='utf-8').replace('Init.lua\n', '\n'.join(references) + '\n'), encoding='utf-8')

    def tearDown(self):
        self.temp.cleanup()

    def package(self, path, name, dependencies, script='Init.lua'):
        path.mkdir(parents=True)
        version = 'v4.1.7-mod.0.1.0' if name == 'NobleNextMogIt' else '0.3.182'
        toc = ['## Version: ' + version, '## Title: ' + name]
        if dependencies:
            toc += ['## Dependencies: ' + ', '.join(dependencies)]
        if name in ('NobleNextDM', 'NobleNextGM', 'NobleNextDB'):
            toc += ['## LoadOnDemand: 1']
        if name == 'NobleNextDB':
            toc += ['## X-NobleNext-Data: creature-templates-v2']
        if name == 'NobleNextCompat':
            toc += ['## OptionalDeps: MogIt, NobleNextMogIt, HereBeDragons, NobleNext, UnlimitedChatMessage']
        if name == 'NobleNextMogIt':
            toc += ['## SavedVariables: MogItDB, MogItWishlist']
        if name == 'NobleNext':
            toc += ['## SavedVariables: NobleNextDB', '## SavedVariablesPerCharacter: NobleNextCharDB']
        toc += [script]
        (path / (name + '.toc')).write_text('\n'.join(toc) + '\n', encoding='utf-8')
        (path / script).write_text('-- fixture\n', encoding='utf-8')

    def run_script(self, entry='addonSync.ps1', *args):
        return subprocess.run([POWERSHELL, '-NoLogo', '-NoProfile', '-NonInteractive', '-File', str(self.root / entry),
                               '-ClientAddons', str(self.client), *args], capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=45)

    def snapshot(self):
        return {str(p.relative_to(self.base)): hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else '<directory>'
                for p in self.base.rglob('*')}

    def assert_failed_without_writes(self, result, before):
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertNotIn('[WhatIf] mirror', result.stdout)
        self.assertEqual(before, self.snapshot())

    def test_both_entrypoints_plan_same_packages_without_legacy(self):
        manifest = (self.root / 'scripts' / 'noblenext-client-manifest.psd1').read_text(encoding='utf-8')
        self.assertIn('LibraryAPI = 5', manifest)
        self.assertEqual(re.findall(r"Name = '([^']+)'", manifest), list(PACKAGES))
        before = self.snapshot()
        outputs = []
        for entry, args in [('addonSync.ps1', []), ('scripts/deploy-noblenext.ps1', ['-AddonOnly'])]:
            result = self.run_script(entry, *args, '-WhatIf')
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            lines = [line for line in result.stdout.splitlines() if '[WhatIf] mirror' in line]
            self.assertEqual(len(lines), len(PACKAGES))
            for line, name in zip(lines, PACKAGES):
                self.assertIn(str(self.client / name), line)
            self.assertNotIn('isolate', result.stdout)
            outputs.append(lines)
        self.assertEqual(outputs[0], outputs[1])
        self.assertEqual(before, self.snapshot())

    def test_compat_is_delivered_as_an_optional_runtime_patch_without_savedvariables(self):
        manifest = (self.root / 'scripts' / 'noblenext-client-manifest.psd1').read_text(encoding='utf-8')
        self.assertIn(
            "@{ Name = 'NobleNextCompat'; Dependencies = @(); "
            "OptionalDeps = @('MogIt', 'NobleNextMogIt', 'HereBeDragons', 'NobleNext', 'UnlimitedChatMessage'); "
            "MinimumLevel = 0; LoadOnDemand = $false; SavedVariables = @() }",
            manifest)
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertIn(str(self.client / 'NobleNextCompat'), result.stdout)
        self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))

    def test_compat_optional_dependencies_and_savedvariables_contract_is_enforced(self):
        toc = self.root / 'Addons/NobleNextCompat/NobleNextCompat.toc'
        original = toc.read_text(encoding='utf-8')
        variants = [
            original.replace('MogIt, NobleNextMogIt, HereBeDragons, NobleNext', 'MogIt, NobleNext'),
            original.replace(', UnlimitedChatMessage', ''),
            original.replace('## OptionalDeps: MogIt, NobleNextMogIt, HereBeDragons, NobleNext',
                             '## Dependencies: MogIt, NobleNextMogIt, HereBeDragons, NobleNext'),
            original + '## SavedVariables: NobleNextCompat\n',
            original + '## SavedVariablesPerCharacter: NobleNextCompat\n',
        ]
        for invalid in variants:
            toc.write_text(invalid, encoding='utf-8')
            before = self.snapshot()
            self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def third_party_mogit(self):
        source = self.root / 'Addons/MogIt'
        source.mkdir()
        # Even a malformed/outdated source tree must never be inspected or mirrored.
        (source / 'MogIt.toc').write_text('## Version: incompatible\n../escape.lua\n', encoding='utf-8')
        installed = self.client / 'MogIt'
        installed.mkdir()
        (installed / 'MogIt.toc').write_text('## Version: upstream-future\nOriginal.lua\n', encoding='utf-8')
        (installed / 'Original.lua').write_text('-- installed upstream MogIt\n', encoding='utf-8')
        (installed / 'UserExtra.lua').write_text('-- retain local third-party files\n', encoding='utf-8')
        return installed

    def test_installed_mogit_is_excluded_from_both_delivery_plans(self):
        self.third_party_mogit()
        before = self.snapshot()
        for entry, args in [('addonSync.ps1', []), ('scripts/deploy-noblenext.ps1', ['-AddonOnly'])]:
            result = self.run_script(entry, *args, '-WhatIf')
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))
            self.assertNotIn(str(self.client / 'MogIt'), result.stdout)
        self.assertEqual(before, self.snapshot())

    @unittest.skipUnless(os.name == 'nt' and shutil.which('robocopy'), 'Windows real mirror regression test')
    def test_real_delivery_does_not_change_installed_mogit(self):
        installed = self.third_party_mogit()
        before = {p.relative_to(installed): p.read_bytes() for p in installed.rglob('*') if p.is_file()}
        for entry, args in [('addonSync.ps1', []), ('scripts/deploy-noblenext.ps1', ['-AddonOnly'])]:
            result = self.run_script(entry, *args)
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            self.assertEqual(before, {p.relative_to(installed): p.read_bytes() for p in installed.rglob('*') if p.is_file()})
            self.assertTrue((self.client / 'NobleNext/NobleNext.toc').exists())

    def test_missing_mogit_source_does_not_block_noblenext_delivery(self):
        (self.client / 'MogIt').mkdir()
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))
        self.assertEqual(before, self.snapshot())

    def test_nested_xml_is_resolved_relative_to_the_xml_file(self):
        source = self.root / 'Addons/NobleNextLib'
        (source / 'Nested').mkdir()
        toc = source / 'NobleNextLib.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + 'Nested/Embeds.xml\n', encoding='utf-8')
        (source / 'Nested/Embeds.xml').write_text('<Ui><Script file="Script.lua"/></Ui>', encoding='utf-8')
        (source / 'Nested/Script.lua').write_text('-- nested script\n', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual(before, self.snapshot())

    def test_nested_xml_cannot_escape_the_package(self):
        source = self.root / 'Addons/NobleNextLib'
        (source / 'Nested').mkdir()
        toc = source / 'NobleNextLib.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + 'Nested/Embeds.xml\n', encoding='utf-8')
        (source / 'Nested/Embeds.xml').write_text('<Ui><Script file="../../outside.lua"/></Ui>', encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_unsupported_ui_symbol_blocks_delivery_before_writes(self):
        path = self.root / 'Addons/NobleNext/Init.lua'
        path.write_text('label:SetText("\u2212")', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assert_failed_without_writes(result, before)
        self.assertIn('U+2212', result.stdout)

    def test_existing_housing_is_retired_without_reinstalling_a_loader(self):
        old = self.client / 'RPSHousing'
        old.mkdir()
        (old / 'old-handler.lua').write_text('-- old', encoding='utf-8')
        wtf = self.base / 'client' / 'WTF' / 'SavedVariables'
        wtf.mkdir(parents=True)
        (wtf / 'RPSHousing.lua').write_text('RPSHousingRecovery={}', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertIn('[WhatIf] isolate', result.stdout)
        self.assertIn(str(self.client.parent / 'NobleNextAddonBackups'), result.stdout)
        self.assertNotIn(str(self.root / 'Addons' / 'Compatibility'), result.stdout)
        self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))
        self.assertEqual(before, self.snapshot())

    def test_retired_gui_and_db_are_isolated_without_compatibility_or_settings_write(self):
        for name in ('NobleNextGUI', 'NobleNextDB'):
            (self.client / name).mkdir()
            (self.client / name / 'keep.lua').write_text('-- old ' + name, encoding='utf-8')
        wtf = self.base / 'client' / 'WTF' / 'SavedVariables'
        wtf.mkdir(parents=True)
        (wtf / 'NobleNext.lua').write_text('NobleNextDB={ui={}}', encoding='utf-8')
        before = self.snapshot()
        for entry, args in [('addonSync.ps1', []), ('scripts/deploy-noblenext.ps1', ['-AddonOnly'])]:
            result = self.run_script(entry, *args, '-WhatIf')
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            isolated = [line for line in result.stdout.splitlines() if '[WhatIf] isolate' in line]
            self.assertEqual(len(isolated), 2)
            for line, name in zip(isolated, ('NobleNextGUI', 'NobleNextDB')):
                self.assertIn(str(self.client / name), line)
                self.assertIn(str(self.client.parent / 'NobleNextAddonBackups'), line)
            self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))
            self.assertNotIn(str(self.root / 'Addons' / 'Compatibility'), result.stdout)
            self.assertEqual(before, self.snapshot())

    def test_all_retired_directories_are_planned_before_active_packages(self):
        for name in ('NobleNextGUI', 'NobleNextDB', 'RPSHousing'):
            (self.client / name).mkdir()
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual(result.stdout.count('[WhatIf] isolate'), 3)
        self.assertEqual(result.stdout.count('[WhatIf] mirror'), len(PACKAGES))
        self.assertLess(result.stdout.rindex('[WhatIf] isolate'), result.stdout.index('[WhatIf] mirror'))
        self.assertEqual(before, self.snapshot())

    def test_missing_last_package_stops_combined_before_client_or_server_writes(self):
        shutil.rmtree(self.root / 'Addons' / 'NobleNextGM')
        old = self.client / 'RPSHousing'
        old.mkdir()
        (old / 'keep.lua').write_text('-- keep', encoding='utf-8')
        for name in ('NobleNextGUI', 'NobleNextDB'):
            (self.client / name).mkdir()
        before = self.snapshot()
        result = self.run_script('scripts/deploy-noblenext.ps1', '-ServerBin', str(self.server))
        self.assert_failed_without_writes(result, before)
        self.assertFalse((self.server / 'lua_scripts').exists())

    def test_missing_server_source_stops_complete_client_before_writes(self):
        shutil.rmtree(self.root / 'NobleNextLua')
        before = self.snapshot()
        result = self.run_script('scripts/deploy-noblenext.ps1', '-ServerBin', str(self.server))
        self.assert_failed_without_writes(result, before)

    def test_missing_toc_reference_and_version_are_fail_closed(self):
        folder = self.root / 'Addons' / 'NobleNextGM'
        (folder / 'Init.lua').unlink()
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        (folder / 'Init.lua').write_text('-- fixture', encoding='utf-8')
        toc = folder / 'NobleNextGM.toc'
        toc.write_text(toc.read_text(encoding='utf-8').replace('0.3.182', '2.0.0'), encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_unsafe_toc_traversal_is_rejected(self):
        toc = self.root / 'Addons' / 'NobleNextGM' / 'NobleNextGM.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + '../outside.lua\n', encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_current_data_package_is_not_isolated_or_treated_as_savedvariables(self):
        self.package(self.client / 'NobleNextDB', 'NobleNextDB', [])
        toc = self.client / 'NobleNextDB/NobleNextDB.toc'
        original = toc.read_text(encoding='utf-8')
        for marker in ('creature-templates-v1', 'creature-templates-v2'):
            toc.write_text(original.replace('creature-templates-v2', marker), encoding='utf-8')
            before = self.snapshot()
            result = self.run_script('addonSync.ps1', '-WhatIf')
            self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
            self.assertNotIn('[WhatIf] isolate', result.stdout)
            self.assertEqual(before, self.snapshot())

    def test_corrupt_or_missing_race_data_stops_all_delivery(self):
        data = self.root / 'Addons/NobleNextDB/creature_templates/human/human_male.lua'
        data.write_text('-- different source', encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        data.unlink()
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_extra_model_file_outside_catalog_stops_delivery_without_writes(self):
        data = self.root / 'Addons/NobleNextDB/creature_templates/human/human_unused.lua'
        data.write_text('-- obsolete generated file\n', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assert_failed_without_writes(result, before)
        self.assertIn('Lua inventory does not match', result.stderr)

    def test_cross_package_reference_is_rejected_in_data_package(self):
        toc = self.root / 'Addons/NobleNextDB/NobleNextDB.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + '../NobleNext/Init.lua\n', encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_auras_emotes_are_declared_after_models_and_must_exist(self):
        source = self.root / 'Addons/NobleNextDB'
        (source / 'auras_emotes').mkdir()
        for name in ('Auras.lua', 'Emotes.lua'):
            (source / 'auras_emotes' / name).write_text('-- fixture ' + name + '\n', encoding='utf-8')
        toc = source / 'NobleNextDB.toc'
        original = toc.read_text(encoding='utf-8')
        references = ['auras_emotes/Auras.lua', 'auras_emotes/Emotes.lua']
        # Present on disk but undeclared: the data package contract is incomplete.
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        # Declared before the model files: catalog order is violated.
        toc.write_text(original.replace('Init.lua\n', 'Init.lua\n' + '\n'.join(reversed(references)) + '\n'),
                       encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        # Declared after the model files: the read-only preflight passes without any write.
        toc.write_text(original + '\n'.join(references) + '\n', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual(before, self.snapshot())
        # Every declared companion file is validated for existence, not just listed.
        for name in ('Auras.lua', 'Emotes.lua'):
            path = source / 'auras_emotes' / name
            content = path.read_bytes()
            path.unlink()
            before = self.snapshot()
            self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
            path.write_bytes(content)

    def test_data_toc_requires_exact_inventory_order_and_no_savedvariables(self):
        toc = self.root / 'Addons/NobleNextDB/NobleNextDB.toc'
        original = toc.read_text(encoding='utf-8')
        variants = [
            original + 'Init.lua\n',
            original + '## SavedVariables: NobleNextDB\n',
            original + '## SavedVariablesPerCharacter: NobleNextDB\n',
            original.replace('creature_templates/Manifest.lua\nInit.lua', 'Init.lua\ncreature_templates/Manifest.lua'),
            original.replace('creature_templates/human/human_female.lua\n', ''),
            original.replace('creature-templates-v2', 'creature-templates-v1'),
        ]
        for invalid in variants:
            toc.write_text(invalid, encoding='utf-8')
            before = self.snapshot()
            self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_server_and_mogit_glyphs_block_sync_before_copy(self):
        for name, glyph in (("NobleNextLua/NobleNext.lua", "—"), ("Addons/NobleNextMogIt/bad.lua", "–")):
            (self.root / name).write_text('return "' + glyph + '"', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assert_failed_without_writes(result, before)
        self.assertIn('U+2013', result.stdout)
        self.assertIn('U+2014', result.stdout)

    def test_data_package_is_checked_by_ui_text_policy(self):
        toc = self.root / 'Addons/NobleNextDB/NobleNextDB.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + '# \u25a0\n', encoding='utf-8')
        before = self.snapshot()
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assert_failed_without_writes(result, before)
        self.assertIn('U+25A0', result.stdout)

    def test_invalid_model_catalog_paths_identities_and_duplicates_are_rejected(self):
        path = self.root / 'Addons/NobleNextDB/creature_templates/catalog.json'
        original = json.loads(path.read_text(encoding='utf-8'))
        changes = [('schemaVersion', 1), ('file', '../escape.lua'), ('file', 'human/orc_male.lua'),
                   ('file', 'human\\human_male.lua'), ('file', 'human/human_other.lua'),
                   ('raceId', 0), ('raceId', 1.5), ('sex', 1), ('sex', 2), ('sha256', 'bad'),
                   ('duplicate', None), ('duplicateRaceSex', None), ('empty', None)]
        for change, value in changes:
            payload = json.loads(json.dumps(original))
            if change == 'duplicate':
                payload['models'].append(payload['models'][0].copy())
            elif change == 'duplicateRaceSex':
                payload['models'][1].update({'sex': 0, 'file': 'orc/orc_male.lua'})
            elif change == 'empty':
                payload['models'] = []
            elif change == 'schemaVersion':
                payload['schemaVersion'] = value
            else:
                payload['models'][0][change] = value
            path.write_text(json.dumps(payload), encoding='utf-8')
            before = self.snapshot()
            self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_wrong_dependencies_or_missing_savedvariables_are_rejected(self):
        toc = self.root / 'Addons' / 'NobleNext' / 'NobleNext.toc'
        original = toc.read_text(encoding='utf-8')
        toc.write_text(original.replace('## Dependencies: NobleNextLib', '## Dependencies: NobleNextLib, NobleNextGUI'), encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        toc.write_text(original.replace('## SavedVariables: NobleNextDB', '## SavedVariables: Unrelated'), encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)
        toc.write_text(original, encoding='utf-8')
        manifest = self.root / 'scripts' / 'noblenext-client-manifest.psd1'
        manifest.write_text(manifest.read_text(encoding='utf-8').replace('LibraryAPI = 5', 'LibraryAPI = 4'), encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_nested_xml_reference_is_checked(self):
        folder = self.root / 'Addons' / 'NobleNextLib'
        toc = folder / 'NobleNextLib.toc'
        toc.write_text(toc.read_text(encoding='utf-8') + 'Templates.xml\n', encoding='utf-8')
        (folder / 'Templates.xml').write_text('<Ui><Script file="missing.lua"/></Ui>', encoding='utf-8')
        before = self.snapshot()
        self.assert_failed_without_writes(self.run_script('addonSync.ps1', '-WhatIf'), before)

    def test_removed_housing_delivery_mode_is_rejected_without_writes(self):
        before = self.snapshot()
        result = self.run_script('scripts/deploy-noblenext.ps1', '-HousingOnly', '-WhatIf')
        self.assert_failed_without_writes(result, before)

    @unittest.skipUnless(os.name == 'nt', 'Windows junction safety test')
    def test_nested_destination_junction_is_rejected(self):
        folder = self.client / 'NobleNextGM'
        folder.mkdir()
        target = self.base / 'outside-target'
        target.mkdir()
        link = folder / 'nested'
        command = "New-Item -ItemType Junction -Path '" + str(link).replace("'", "''") + "' -Target '" + str(target).replace("'", "''") + "' | Out-Null"
        made = subprocess.run([POWERSHELL, '-NoProfile', '-NonInteractive', '-Command', command], capture_output=True, text=True)
        self.assertEqual(made.returncode, 0, made.stderr)
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Reparse point', result.stderr)
        self.assertNotIn('[WhatIf] mirror', result.stdout)

    @unittest.skipUnless(os.name == 'nt', 'Windows junction safety test')
    def test_retired_addon_junction_is_rejected_before_isolation(self):
        target = self.base / 'outside-retired'
        target.mkdir()
        link = self.client / 'NobleNextDB'
        command = "New-Item -ItemType Junction -Path '" + str(link).replace("'", "''") + "' -Target '" + str(target).replace("'", "''") + "' | Out-Null"
        made = subprocess.run([POWERSHELL, '-NoProfile', '-NonInteractive', '-Command', command], capture_output=True, text=True)
        self.assertEqual(made.returncode, 0, made.stderr)
        result = self.run_script('addonSync.ps1', '-WhatIf')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Reparse point', result.stderr)
        self.assertNotIn('[WhatIf] mirror', result.stdout)
        self.assertNotIn('[WhatIf] isolate', result.stdout)


if __name__ == '__main__':
    unittest.main()
