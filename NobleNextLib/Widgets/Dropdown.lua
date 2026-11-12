local Lib = LibStub("NobleNextLib-1.0")
local Theme = Lib.Theme
local SafeString = Lib.Runtime.Util.SafeString

-- Return the native control; selection and actions remain owned by the caller.
-- menu(dropdown, rootDescription) uses the native CreateRadio/CreateButton API.
-- After an external selection change, call dropdown:GenerateMenu().
function Lib.Widgets.CreateDropdown(parent, options)
    options = options or {}
    local dropdown = CreateFrame("DropdownButton", options.name, parent, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(options.width or 190)
    if dropdown.Text and dropdown.Arrow and dropdown.Text.ClearAllPoints then
        dropdown.Text:ClearAllPoints()
        dropdown.Text:SetPoint("TOPLEFT", dropdown, "TOPLEFT", 10, -8)
        dropdown.Text:SetPoint("TOPRIGHT", dropdown.Arrow, "LEFT", -4, 0)
    end
    if dropdown.CreateTexture and Theme and Theme.SetSolid then
        local divider = dropdown:CreateTexture(nil, "ARTWORK")
        divider:SetWidth(1)
        divider:SetPoint("TOPRIGHT", dropdown, "TOPRIGHT", -23, -5)
        divider:SetPoint("BOTTOMRIGHT", dropdown, "BOTTOMRIGHT", -23, 5)
        Theme.SetSolid(divider, 0.30, 0.30, 0.35, 0.60)
        local glow = dropdown:CreateTexture(nil, "BORDER")
        glow:SetPoint("TOPLEFT", dropdown, "TOPLEFT", 3, -3)
        glow:SetPoint("BOTTOMRIGHT", dropdown, "BOTTOMRIGHT", -3, 3)
        Theme.SetSolid(glow, 0.90, 0.74, 0.42, 0.10)
        glow:Hide()
        if dropdown.HookScript then
            dropdown:HookScript("OnEnter", function() glow:Show() end)
            dropdown:HookScript("OnLeave", function() glow:Hide() end)
        end
    end
    dropdown:SetDefaultText(SafeString(options.defaultText))
    if options.menu then dropdown:SetupMenu(options.menu) end
    return dropdown
end
