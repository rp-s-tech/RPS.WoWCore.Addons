local _, ns = ...

ns.RegisterModule("Трансмог", function(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:Hide()
    ns.CreateDisplayWardrobe(frame)
    return frame
end, "Изменить облик экипировки и выбрать наряд")
