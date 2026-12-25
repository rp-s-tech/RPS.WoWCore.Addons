import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import lua_runtime as runtime
from test_object_search import function_source


class PhaseUxRuntime(runtime.LuaRuntimeCase):
    def run_editor(self, replies=()):
        fixtures = runtime.ROOT / 'Addons/tests/fixtures'
        messages = ','.join(json.dumps(value) for value in replies)
        self.run_lua('ROOT=[[' + runtime.ROOT.as_posix() + ']]\nNATIVE={' + messages + '}\n'
                     + (fixtures / 'phase_ux.lua').read_text(encoding='utf-8-sig')
                     + '\n' + (fixtures / 'phase_layers.lua').read_text(encoding='utf-8-sig'))

    def test_layer_editor_uses_pinned_subject_and_confirmed_state(self):
        self.run_editor()

    def test_native_command_replies_and_stale_edits(self):
        compiler = shutil.which("c++")
        if not compiler:
            self.skipTest("Run in WSL with a C++ compiler")
        core = runtime.ROOT / "RPS.WoWCore"
        script = core / "src/server/scripts/Custom/NobleNext/Phase/custom_rpphase_commands.cpp"
        source = script.read_text(encoding="utf-8")
        parse = function_source(source, "static Optional<RoleplayPhaseSpawnType> ParseSpawnType(")
        command = source[source.index("static std::string_view SpawnTypeName("):source.index("static bool HandleHelp(")]
        fixture = runtime.ROOT / "Addons/tests/fixtures/phase_layers.cpp"
        with tempfile.TemporaryDirectory() as work:
            tmp = Path(work)
            (tmp / "Define.h").touch()
            (tmp / "layer_command.inc").write_text(parse + "\n" + command, encoding="utf-8")
            binary = tmp / "layer_command"
            build = subprocess.run([compiler, "-std=c++20", "-DFMT_HEADER_ONLY", "-I", str(tmp),
                                    "-I", str(core / "src/server/game/RolePlay"), "-I", str(core / "dep/fmt/include"),
                                    str(fixture), "-o", str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=10)
            self.assertEqual(run.returncode, 0, run.stderr)
            replies = run.stdout.splitlines()
            self.assertEqual(len(replies), 3)
            self.run_editor(replies)

    def test_phase_views_layout_and_existing_actions(self):
        fixture = runtime.ROOT / 'Addons/tests/fixtures/phase_ux.lua'
        self.run_lua('ROOT=[[' + runtime.ROOT.as_posix() + ']]\nassert(loadfile([[' + fixture.as_posix() + ']]))()')


if __name__ == '__main__':
    unittest.main()
