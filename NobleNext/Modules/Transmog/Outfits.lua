local _, ns = ...

local PAGE_SIZE = 4
local WIDTH, HEIGHT = 300, 380

function ns.CreateDisplayOutfitPicker(parent, outfits, onSelect, drawPreview)
    local picker = {}
    local window, empty, counter, prev, nextPage
    local cards, names = {}, {}
    local page, selected = 1, nil

    local function highlight()
        for _, card in ipairs(cards) do
            if selected and selected == card.outfit then
                card:SetBackdropBorderColor(1, 0.82, 0, 1)
            else
                card:SetBackdropBorderColor(0.35, 0.30, 0.23, 1)
            end
        end
    end

    local function displayPage(number)
        local total = math.max(1, math.ceil(#names / PAGE_SIZE))
        page = math.min(total, math.max(1, number))
        prev:SetEnabled(page > 1)
        nextPage:SetEnabled(page < total)
        counter:SetText(#names > 0 and (page .. " / " .. total) or "")
        empty:SetShown(#names == 0)
        for i, card in ipairs(cards) do
            local name = names[(page - 1) * PAGE_SIZE + i]
            card.outfit = name
            card:SetShown(name ~= nil)
            if name then
                card.label:SetText(name)
                card.awaitingModel = true
                card.model._nnDressSignature = nil
                card.model:ClearModel()
                card.model:SetUnit("player")
                card.requestModel()
                card:Paint()
            end
        end
        highlight()
        if C_Timer and C_Timer.After then
            local shownPage = page
            C_Timer.After(0.45, function()
                if not window or not window:IsVisible() or page ~= shownPage then return end
                for _, card in ipairs(cards) do
                    if card.outfit and card.pending then
                        card.model._nnDressSignature = nil
                        card:Paint()
                    end
                end
            end)
        end
    end

    function picker:Refresh(selectedName)
        if selectedName then selected = selectedName end
        if selected and not outfits[selected] then selected = nil end
        if not window or not window:IsShown() then return end
        wipe(names)
        for name in pairs(outfits) do names[#names + 1] = name end
        table.sort(names)
        if selectedName then
            for i, name in ipairs(names) do
                if name == selectedName then page = math.ceil(i / PAGE_SIZE); break end
            end
        end
        displayPage(page)
    end

    function picker:Repaint()
        if not window or not window:IsVisible() then return end
        for _, card in ipairs(cards) do
            if card.pending then card:Paint() end
        end
    end

    local function createWindow()
        local lib = ns.NNL
        local shell = lib.Window.Create({title = "Мои наряды", width = WIDTH, height = HEIGHT,
            resizable = false, strata = "DIALOG"})
        window = shell.frame
        shell.minimizeBtn:Hide()
        if window.DragBar then
            window.DragBar:ClearAllPoints()
            window.DragBar:SetPoint("TOPLEFT", window, "TOPLEFT", 4, -4)
            window.DragBar:SetPoint("TOPRIGHT", window, "TOPRIGHT", -34, -4)
            window.DragBar:SetHeight(34)
        end
        local body = shell.content
        if lib.StateView and lib.StateView.Create then
            empty = lib.StateView.Create(body, {
                icon = "Interface\\AddOns\\NobleNext\\Assets\\Icons\\Equipment",
                title = "У вас пока нет сохранённых нарядов",
                text = "Введите название в панели «Мои наряды» и нажмите «Сохранить надетое», чтобы добавить первый комплект.",
            })
            empty:SetPoint("TOPLEFT", 12, -12)
            empty:SetPoint("BOTTOMRIGHT", -12, 36)
        else
            empty = body:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            empty:SetPoint("CENTER")
            empty:SetText("У вас пока нет сохранённых нарядов")
        end

        for i = 1, PAGE_SIZE do
            local card = CreateFrame("Button", nil, body, "BackdropTemplate")
            cards[i] = card
            lib.Theme.Apply(card, "section")
            card:SetSize(132, 142)
            card:SetPoint("TOPLEFT", 6 + (i-1)%2 * 138, -6 - math.floor((i-1)/2) * 148)
            card.model = CreateFrame("DressUpModel", nil, card)
            card.model:SetPoint("TOPLEFT", 2, -2)
            card.model:SetPoint("BOTTOMRIGHT", -2, 23)
            card.model:EnableMouse(false)
            if card.model.SetAutoDress then card.model:SetAutoDress(false) end
            card.label = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            card.label:SetPoint("BOTTOMLEFT", 5, 6)
            card.label:SetPoint("BOTTOMRIGHT", -5, 6)
            card.label:SetWordWrap(false)
            card:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
            function card:Paint()
                local gear = self.outfit and outfits[self.outfit]
                if gear and self:IsVisible() then
                    local result = drawPreview(self.model, gear)
                    self.pending, self.partial = result == nil, result == false
                    self.label:SetText(self.partial and (self.outfit .. " (!)") or self.outfit)
                end
            end
            card.requestModel = lib.Widgets.BindModelReady(card.model, function()
                if card.outfit then
                    card.awaitingModel = nil
                    -- SetUnit("player") finishes asynchronously and resets the 3D actor;
                    -- clear the cached signature so Paint() always applies the saved outfit.
                    card.model._nnDressSignature = nil
                    card:Paint()
                end
            end)
            card:SetScript("OnClick", function(self)
                if self.outfit and onSelect(self.outfit) ~= false then
                    selected = self.outfit
                    highlight()
                end
            end)
            card:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.outfit)
                if self.partial then GameTooltip:AddLine("Часть обликов недоступна для примерки.", 1, 0.82, 0) end
                GameTooltip:Show()
            end)
            card:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        prev = lib.Widgets.CreateButton(body, {text = "Назад", width = 76,
            onClick = function() displayPage(page - 1) end})
        prev:SetPoint("BOTTOMLEFT", 6, 5)
        nextPage = lib.Widgets.CreateButton(body, {text = "Далее", width = 76,
            onClick = function() displayPage(page + 1) end})
        nextPage:SetPoint("BOTTOMRIGHT", -6, 5)
        counter = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        counter:SetPoint("BOTTOM", 0, 10)
        body:EnableMouseWheel(true)
        body:SetScript("OnMouseWheel", function(_, delta)
            if (delta > 0 and page > 1) or (delta < 0 and page * PAGE_SIZE < #names) then
                displayPage(page + (delta > 0 and -1 or 1))
            end
        end)
        local scale = parent:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local roomLeft = parent:GetLeft() * scale
        local roomRight = UIParent:GetWidth() - parent:GetRight() * scale
        window:ClearAllPoints()
        if roomRight >= WIDTH + 4 or roomRight >= roomLeft then
            window:SetPoint("TOPLEFT", parent, "TOPRIGHT", 4, 0)
        else
            window:SetPoint("TOPRIGHT", parent, "TOPLEFT", -4, 0)
        end
        parent:HookScript("OnHide", function() window:Hide() end)
    end

    function picker:Toggle()
        if not window then createWindow() end
        window:SetShown(not window:IsShown())
        if window:IsShown() then self:Refresh(selected) end
    end
    return picker
end
