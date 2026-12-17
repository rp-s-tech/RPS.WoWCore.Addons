"""Exercise the player module with simulated AIO and retail UI events."""
import lua_runtime as runtime


class ReputationRuntime(runtime.LuaRuntimeCase):
    def test_player_views(self):
        fixture = runtime.ROOT / "Addons/tests/fixtures/reputation.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nassert(loadfile([[" +
                     fixture.as_posix() + "]]))()")
