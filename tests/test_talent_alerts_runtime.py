"""Verify the two 12.1.7 talent notice paths with FrameXML doubles."""
import lua_runtime as runtime


class TalentAlertsRuntime(runtime.LuaRuntimeCase):
    def test_tutorial_helptip_and_combat(self):
        path = runtime.ROOT / "Addons/NobleNextCompat"
        self.assertIn("Patches/TalentAlerts.lua", (path / "NobleNextCompat.toc").read_text().splitlines())
        self.run_lua("local path=[[" + path.as_posix() + "/]]\n" + """
            local listener, combat, tip = {}, false
            function listener:RegisterEvent(event) self[event] = true end
            function listener:UnregisterEvent(event) self[event] = nil end
            function listener:SetScript(event, fn) self[event] = fn end
            function CreateFrame() return listener end
            function InCombatLockdown() return combat end
            function hooksecurefunc(name, hook)
                assert(name == "MicroButtonPulse")
                local original = _G[name]
                _G[name] = function(button) original(button) hook(button) end
            end
            local function click() return "open" end
            PlayerSpellsMicroButton, TalentMicroButton, UIParent = {OnClick=click}, {}, {}
            local button = PlayerSpellsMicroButton
            function GetTalentMicroButton() return button end
            function MicroButtonPulse(b) b.flashing = true end
            function MicroButtonPulseStop(b) assert(not combat) b.flashing = false end
            TALENT_MICRO_BUTTON_UNSPENT_TALENTS = "points"
            NPEV2_SPEC_TUTORIAL_GOSSIP_CLOSED = "spec"
            TutorialQueue, TutorialManager, HelpTip = {}, {}, {}
            function TutorialManager:GetTutorial(key) return self[key] end
            function TutorialManager:Finished(key)
                assert(not combat and self[key] == TutorialQueue.currentTutorial)
                self[key], TutorialQueue.currentTutorial, button.currentNPEPointer = nil, nil, nil
                MicroButtonPulseStop(button)
            end
            local function tutorial(key)
                local step = {Name=function() return key end}
                TutorialManager[key], TutorialQueue.currentTutorial, button.currentNPEPointer = step, step, {}
                MicroButtonPulse(button)
            end
            function HelpTip:IsShowing(parent, text) return parent == UIParent and text == tip end
            function HelpTip:HideAllSystem(system, text)
                assert(not combat and system == "MicroButtons" and text and text == tip)
                tip = nil
            end

            tutorial("TalentPoints")
            dofile(path .. "Init.lua")
            dofile(path .. "Patches/TalentAlerts.lua")
            assert(listener.PLAYER_LOGIN)
            listener:OnEvent("PLAYER_LOGIN")
            assert(not button.flashing and not TutorialQueue.currentTutorial)
            tutorial("ChangeSpec")
            assert(not button.flashing and not button.currentNPEPointer)
            tutorial("Other")
            assert(button.flashing and button.currentNPEPointer and TutorialManager.Other)
            tip = "points"
            MicroButtonPulse(TalentMicroButton)
            assert(tip and TalentMicroButton.flashing)
            for _, value in ipairs({"points", "spec"}) do
                tip = value
                MicroButtonPulse(button)
                assert(not tip and not button.flashing and TutorialManager.Other)
            end
            assert(button.OnClick == click and button:OnClick() == "open")
            button = TalentMicroButton
            for _, value in ipairs({"pvp", "points"}) do
                combat, tip = true, "points"
                MicroButtonPulse(button)
                assert(listener.PLAYER_REGEN_ENABLED and tip and button.flashing)
                combat, tip = false, value
                listener:OnEvent("PLAYER_REGEN_ENABLED")
                assert(not listener.PLAYER_REGEN_ENABLED)
                if value == "pvp" then assert(tip and button.flashing)
                else assert(not tip and not button.flashing) end
            end
        """)
