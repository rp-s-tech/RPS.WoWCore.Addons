local models, cards, buttons, selection = {}, {}, {}, {}
local function noop() end
function wipe(t) for key in pairs(t) do t[key] = nil end end
local function frame(kind)
    local self = {shown = true, scripts = {}}
    function self:SetScript(name, fn) self.scripts[name] = fn end
    self.HookScript = self.SetScript
    function self:Hide() self.shown = false end
    function self:IsShown() return self.shown end
    self.IsVisible = self.IsShown
    function self:SetShown(v) self.shown = v end
    function self:SetText(v) self.text = v end
    function self:SetEnabled(v) self.enabled = v end
    function self:ClearModel() self.preview = nil end
    function self:SetUnit(unit) assert(unit == "player") end
    function self:CreateFontString() return frame() end
    function self:GetEffectiveScale() return 1 end
    function self:GetWidth() return 1280 end
    function self:GetLeft() return 640 end
    function self:GetRight() return 1200 end
    for _, key in ipairs({"SetPoint", "SetSize", "ClearAllPoints", "SetWordWrap", "SetBackdropBorderColor",
        "SetHighlightTexture", "EnableMouse", "EnableMouseWheel", "SetAutoDress"}) do self[key] = noop end
    if kind == "Button" then table.insert(cards, self)
    elseif kind == "DressUpModel" then table.insert(models, self) end
    return self
end
CreateFrame = frame
UIParent = frame()
local shell
local lib = {Theme = {Apply = noop}, Widgets = {}, Window = {}}
lib.Window.Create = function()
    shell = {frame = frame(), content = frame(), minimizeBtn = frame()}
    shell.frame:Hide()
    return shell
end
lib.Widgets.CreateButton = function(_, options)
    local b = frame()
    buttons[options.text] = b
    b.click = options.onClick
    return b
end
LibStub=function() return lib end
assert(loadfile(ROOT.."/Addons/NobleNextLib/Widgets/Model.lua"))()
local ns = {NNL = lib}
assert(loadfile(ROOT.."/Addons/NobleNext/Modules/Transmog/Outfits.lua"))("NobleNext", ns)
local outfits = {}
for i = 1, 9 do outfits["Set "..i] = {id = i} end
local host = frame()
local picker = ns.CreateDisplayOutfitPicker(host, outfits,
    function(name) selection[#selection + 1] = name; return true end,
    function(model, gear) model.preview = gear.id; return gear.id ~= 2 end)
assert(not shell and #models == 0)
picker:Toggle()
assert(shell.frame:IsShown() and #models == 4)
assert(models[1].preview == 1 and cards[2].partial and cards[2].label.text == "Set 2 (!)")
cards[2].scripts.OnClick(cards[2])
cards[3].scripts.OnClick(cards[3])
assert(selection[1] == "Set 2" and selection[2] == "Set 3" and shell.frame:IsShown())
buttons["Далее"].click()
assert(models[1].preview == 5 and #models == 4)
shell.content.scripts.OnMouseWheel(nil, -1)
assert(models[1].preview == 9 and not cards[2]:IsShown() and not buttons["Далее"].enabled)
outfits["Set 9"] = nil
picker:Refresh()
assert(models[1].preview == 5 and not buttons["Далее"].enabled)
picker:Refresh("Set 2")
assert(models[2].preview == 2 and not buttons["Назад"].enabled)
host.scripts.OnHide()
assert(not shell.frame:IsShown())
wipe(outfits)
picker:Toggle()
assert(#models == 4 and not cards[1]:IsShown() and not buttons["Назад"].enabled)
