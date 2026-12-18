-- Both the class tutorial pointer and the ordinary micro-menu HelpTip call
-- MicroButtonPulse after showing. Keep the buttons and all their events intact.
local listener = CreateFrame("Frame")

local function talentButton()
    return GetTalentMicroButton and GetTalentMicroButton() or PlayerSpellsMicroButton
end

local function dismissTalentAlert(button)
    if not button or button ~= talentButton() then return end
    if InCombatLockdown() then
        listener:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end

    -- Let the tutorial finish its own cleanup and release the next queued step.
    local step = TutorialQueue and TutorialQueue.currentTutorial
    if button.currentNPEPointer and step and TutorialManager then
        local key = step:Name()
        if (key == "TalentPoints" or key == "ChangeSpec" or key == "ChangeSpec_NPE")
            and TutorialManager:GetTutorial(key) == step then
            TutorialManager:Finished(key)
        end
    end

    if not HelpTip then return end
    for _, text in pairs({ TALENT_MICRO_BUTTON_UNSPENT_TALENTS, NPEV2_SPEC_TUTORIAL_GOSSIP_CLOSED }) do
        if HelpTip:IsShowing(UIParent, text) then
            MicroButtonPulseStop(button)
            HelpTip:HideAllSystem("MicroButtons", text)
            break
        end
    end
end

listener:RegisterEvent("PLAYER_LOGIN")
listener:SetScript("OnEvent", function(self, event)
    self:UnregisterEvent(event)
    if event == "PLAYER_LOGIN" then
        NobleNextCompat:Apply("TalentAlerts", function()
            if not MicroButtonPulse or not MicroButtonPulseStop then return false end
            hooksecurefunc("MicroButtonPulse", dismissTalentAlert)
            return true
        end)
    end
    if NobleNextCompat:IsApplied("TalentAlerts") then
        dismissTalentAlert(talentButton())
    end
end)
