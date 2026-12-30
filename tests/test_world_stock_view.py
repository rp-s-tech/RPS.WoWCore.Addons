"""Exercise the personal plot storage overlay against a simulated Blizzard catalog."""
import unittest

import lua_runtime as runtime


class WorldStockView(runtime.LuaRuntimeCase):
    def run_view(self, checks):
        modules = runtime.ROOT / "Addons/NobleNext/Modules/Properties"
        self.run_lua("local modules=[[" + modules.as_posix() + "/]]\n" + r"""
local stock
local P = { GetWorldStock = function() return stock end }
Enum = { HousingCatalogEntryType = { Decor = 1, Room = 2 } }
local function decor(entry, variant)
    return {entryType=1, recordID=entry, variantIdentifier=variant or 0}
end
local desk, dyed, otherDye, chair = decor(9184), decor(9184,81), decor(9184,82), decor(494)
local results = {desk, chair}
local slots = {
    [81] = {{channel=1,dyeColorID=37}, {channel=0}},
    [82] = {{channel=0,dyeColorID=37}, {channel=1}},
}
local unavailable = {}
local nativeStored, nativePlaced, nativeCredit = 0, 12, 5
local function variant(id)
    if unavailable[id] then return nil end
    return {entryVariantID=id, numStored=id.variantIdentifier==0 and nativeStored or 9,
        dyeSlots=slots[id.variantIdentifier] or {}}
end
local function info(id)
    return {name="Decor "..id.recordID, totalNumStored=nativeStored,
        remainingRedeemable=nativeCredit, totalNumPlaced=nativePlaced}
end
C_HousingCatalog = { GetCatalogEntryVariantInfo=variant, GetCatalogEntryInfo=info }
HOUSING_DECOR_OWNED_COUNT_FORMAT = "Total %d (placed %d, stored %d)"
local function hookScript(self,key,fn) self[key]=fn end
local function label()
    return {
        HookScript=hookScript,
        SetPoint=function() end,
        Show=function(self) self.shown=true end,
        Hide=function(self) self.shown=false end,
        SetShown=function(self,shown) self.shown=shown end,
        SetText=function(self,text) self.text=tostring(text) end,
        GetText=function(self) return self.text end,
    }
end
local scroll, cards = {}, {}
function scroll:ForEachFrame(cb)
    for _,card in ipairs(cards) do
        local result = cb(card,card.elementData)
        if result then return result end
    end
end
local options = {ScrollBox=scroll, CategoryTotal=label()}
function options:CreateFontString()
    self.notice=label()
    return self.notice
end
local panel = {OptionsContainer=options, storageTabID=1, tab=1, marketTabID=2, HookScript=hookScript,
    catalogSearcher={GetCatalogSearchResults=function() return results end,
        IsSearchInProgress=function(self) return self.searching end},
    Categories={IsAllCategoryFocused=function(self) return not self.filtered end}}
HouseEditorFrame = {StoragePanel=panel}
function panel:GetTab() return self.tab end
function panel:IsShown() return not self.hidden end
function panel:IsInLayoutMode() return self.layout end
function panel:IsInMarketTab() return self.tab==self.marketTabID end
function panel:UpdateCategoryTotal() options.CategoryTotal:SetText("29 / 5000") end
function panel:OnTabChanged() self:UpdateCategoryTotal() end
function panel:UpdateCatalogData()
    if not self:IsShown() or self.customCatalogData then return end
    options:SetCatalogData(self.catalogSearcher:GetCatalogSearchResults(), true)
    self:UpdateCategoryTotal()
end
function panel:OnCatalogEntryUpdated(id)
    for _,card in ipairs(cards) do
        if card.entryVariantID==id then card:UpdateEntryData() end
    end
end
function hooksecurefunc(object, key, hook)
    local original = assert(object[key], key)
    object[key] = function(...) original(...); hook(...) end
end
ScrollUtil = {}
function ScrollUtil.AddInitializedFrameCallback(box,cb,owner)
    box.initialize=function(frame) cb(owner,frame,frame.elementData) end
end
function ScrollUtil.AddReleasedFrameCallback(box,cb,owner)
    box.release=function(frame) cb(owner,frame,frame.elementData) end
end
local function newCard()
    local card = {InfoText=label()}
    function card:AddTooltipLines(tooltip)
        local entry=self.entryInfo
        local stored=entry.totalNumStored+entry.remainingRedeemable
        local total=stored+entry.totalNumPlaced
        tooltip:AddLine("Placement cost 5")
        if total~=0 then
            tooltip:AddLine(HOUSING_DECOR_OWNED_COUNT_FORMAT:format(total, entry.totalNumPlaced, stored))
        end
        if panel:IsInMarketTab() then tooltip:AddLine("Click to preview") end
        tooltip:AddLine("Dyes")
    end
    function card:UpdateVisuals()
        local credit = self.entryVariantID.variantIdentifier==0 and self.entryInfo.remainingRedeemable or 0
        local stored = self.variantInfo and self.variantInfo.numStored or self.entryInfo.totalNumStored
        self.InfoText:SetText(panel:IsInMarketTab() and "Market price" or stored+credit)
        self.InfoText:SetShown(true)
    end
    function card:UpdateEntryData()
        self.entryInfo = info(self.entryVariantID)
        self.variantInfo = variant(self.entryVariantID)
        self:UpdateVisuals()
    end
    return card
end
function options:SetCatalogData(entries)
    local previous = cards
    if scroll.release then
        for _,card in ipairs(previous) do scroll.release(card) end
    end
    cards = {}
    for i,id in ipairs(entries or {}) do
        local card = previous[i] or newCard()
        cards[i] = card
        card.entryVariantID, card.elementData = id, {entryVariantID=id}
        card:UpdateEntryData()
        if scroll.initialize then scroll.initialize(card) end
    end
end
local function refresh(value)
    stock=value
    P.RefreshWorldStockView()
end
local function check(i,id,quantity)
    local card = assert(cards[i], "missing card "..i)
    assert(card.entryVariantID==id, "wrong variant at "..i)
    assert(card.InfoText.shown and card.InfoText.text==tostring(quantity),
        "expected "..quantity..", got "..tostring(card.InfoText.text))
end
local function newTooltip()
    local tip = {}
    function tip:NumLines() return #self end
    function tip:GetLeftLine(i) return self[i] end
    function tip:AddLine(text)
        local line = label()
        line:SetText(text)
        self[#self+1] = line
    end
    function tip:GetOwner() return self.owner end
    function tip:IsOwned(target) return self.owner==target end
    function tip:Hide() self.owner=nil end
    function tip:Show() end
    return tip
end
local function tooltip(card, tip)
    if not tip then
        tip = newTooltip()
        card:AddTooltipLines(tip)
    end
    local native, count, dyes = {}, nil, nil
    for _,line in ipairs(tip) do
        if line.text=="Dyes" or line.text=="Placement cost 5" or line.text=="Click to preview" then
            native[#native+1]=line.text
        elseif line.text:find("Красители",1,true) then
            assert(not dyes, "duplicate dye description")
            dyes=line.text
        else
            assert(not count, "duplicate ownership count")
            count=line.text
        end
    end
    local preview = panel:IsInMarketTab() and "Click to preview|" or ""
    assert(table.concat(native,"|")=="Placement cost 5|"..preview.."Dyes", "lost native lines")
    return count, dyes
end
panel:UpdateCatalogData()
local events, deferred = {}, {}
EventRegistry = {RegisterFrameEventAndCallback=function(_, name, callback, owner)
    events[name] = function(...) callback(owner, ...) end
end}
C_Timer = {After=function(_, fn) deferred[#deferred+1]=fn end}
assert(loadfile(modules.."WorldStock.lua"))("NobleNext", {Properties=P})
assert(loadfile(modules.."WorldStockView.lua"))("NobleNext", {Properties=P})
local plot = {serial="42"}
local function receive(body)
    if P.ReceiveWorldStock(plot,body) then
        refresh(plot.worldStock and (plot.worldStock.view or {loading=true}))
    end
end
""" + checks)

    def test_indoor_last_color_removed_while_other_variants_stay_in_stock(self):
        self.run_view(r"""
local changed=assert(events.HOUSING_STORAGE_ENTRY_UPDATED)
local owner=true
C_Housing={ IsInsideOwnedHouse=function() return owner end }
panel.IsVisible=panel.IsShown
function options:TryGetElementAndFrame(id)
    for _,card in ipairs(cards) do
        if card.entryVariantID==id then return card.elementData,card end
    end
end
local searches=0
function panel.catalogSearcher:RunSearch()
    searches=searches+1
    results={desk,otherDye}
    panel:UpdateCatalogData()
end
nativeStored,nativeCredit=6,0
results={desk,otherDye,dyed}
panel:UpdateCatalogData()
changed(dyed)
assert(#deferred==0, "restarted search for available variant")
-- Placement via command keeps the panel open. The missing variant now
-- falls back to the aggregate quantity in Blizzard's retained frame.
nativeStored,unavailable[dyed]=5,true
panel:OnCatalogEntryUpdated(dyed)
check(3,dyed,5)
panel.tab=2; changed(dyed)
panel.tab=1; owner=false; changed(dyed)
owner=true; panel.hidden=true; changed(dyed)
panel.hidden=false
assert(#deferred==0)
changed(dyed); changed(dyed)
assert(#deferred==1 and searches==0)
deferred[1]()
assert(#cards==2 and searches==1)
assert(cards[1].entryVariantID==desk and cards[2].entryVariantID==otherDye)
changed(dyed)
assert(#deferred==1, "already removed")
unavailable[otherDye]=true
changed(otherDye)
panel.tab=2
deferred[2]()
assert(searches==1, "stale refresh after leaving storage")
""")

    def test_workshop_resolves_native_variant_only_in_the_current_spendable_stack(self):
        self.run_view(r"""
results={otherDye,dyed,desk,chair}
receive("C|42|personal|1")
receive("S|42|1|1|1|26711,9184,0,37,0,9,1;26711,9184,0,0,0,1,0")
C_HousingCatalog.GetAllVariantInfosForEntry=function(id)
    assert(id.entryType==1 and id.recordID==9184 and id.variantIdentifier==nil)
    return {variant(otherDye),variant(dyed),variant(desk)}
end
C_HousingCatalog.GetCatalogEntryInfo=function(id)
    return {recordID=id.recordID,entryType=1,isAllowedOutdoors=true,totalNumStored=10}
end
local function lookup(entry, colors)
    return P.WorldStockVariant(stock,entry,colors)
end
panel.IsVisible=panel.IsShown
assert(lookup("26711","0 / 37 / 0")==dyed)
assert(not lookup("9184","0 / 37 / 0") and not lookup("26711","37 / 0 / 0"))
assert(not lookup("26711","0 / 0 / 0")) -- catalog credit alone is not a copy
nativeStored=1
assert(lookup("26711","0 / 0 / 0")==desk)
panel.catalogSearcher.searching=true
assert(lookup("26711","0 / 37 / 0")==dyed)
panel.catalogSearcher.searching=false
panel.tab=2
assert(not lookup("26711","0 / 37 / 0"))
panel.tab=1
local before=stock
receive("S|42|2|1|1|26711,9184,0,37,0,1,1")
assert(not P.WorldStockVariant(before,"26711","0 / 37 / 0"))
assert(not lookup("26711","0 / 37 / 0")) -- native count not caught up
receive("S|42|3|1|1|26711,9184,0,37,0,9,0")
slots[82]=slots[81]
assert(not lookup("26711","0 / 37 / 0")) -- two native variant IDs for one dye key
""")

    def test_native_stack_does_not_depend_on_search_filter_or_recreate_a_variant_id(self):
        self.run_view(r"""
panel.IsVisible=panel.IsShown
receive("C|42|personal|1")
receive("S|42|1|1|1|26711,26711,3,13,23,1,0;26711,26711,4,14,24,2,0;26711,26711,0,0,0,2,0;23870,56638,11,0,23,1,0")
local target=decor(26711,3591896204)
local alias=decor(56638,3289582121)
local plain=decor(26711)
local copies={
    [26711]={
        {entryVariantID=plain,numStored=2,dyeSlots={}},
        {entryVariantID=decor(26711,817876551),numStored=2,dyeSlots={{channel=0,dyeColorID=4},{channel=1,dyeColorID=14},{channel=2,dyeColorID=24}}},
        {entryVariantID=target,numStored=1,dyeSlots={{channel=1,dyeColorID=13},{channel=2,dyeColorID=23},{channel=0,dyeColorID=3}}},
    },
    [56638]={
        {entryVariantID=decor(56638,2157845717),numStored=1,dyeSlots={{channel=0,dyeColorID=11},{channel=2,dyeColorID=11}}},
        {entryVariantID=alias,numStored=1,dyeSlots={{channel=0,dyeColorID=11},{channel=2,dyeColorID=23}}},
    },
}
local outdoor=true
C_HousingCatalog.GetAllVariantInfosForEntry=function(id)
    assert(id.entryType==1 and id.variantIdentifier==nil)
    return assert(copies[id.recordID])
end
C_HousingCatalog.GetCatalogEntryInfo=function(id)
    return {recordID=id.recordID,entryType=1,isAllowedOutdoors=outdoor}
end
local function lookup() return P.WorldStockVariant(stock,"26711","3 / 13 / 23") end
panel.catalogSearcher.searching=true
assert(lookup()==target)
panel.catalogSearcher.searching=false
assert(lookup()==target) -- search results still show only unrelated models
assert(P.WorldStockVariant(stock,"26711","0 / 0 / 0")==plain)
assert(P.WorldStockVariant(stock,"23870","11 / 0 / 23")==alias)
assert(not P.WorldStockVariant(stock,"56638","11 / 0 / 23"))
outdoor=false
assert(not lookup())
outdoor=true
local chosen=copies[26711][3]
chosen.entryVariantID=decor(26711)
assert(not lookup()) -- a dyed copy can never use a base offer
chosen.entryVariantID=alias
assert(not lookup())
chosen.entryVariantID=target
chosen.numStored=2
assert(not lookup())
chosen.numStored=1
copies[26711][3]=nil
assert(not lookup()) -- never substitute the other dye or an undyed copy
""")

    def test_loading_empty_and_replaced_stock_hide_starter_credit(self):
        self.run_view(r"""
check(1,desk,5)
receive("C|42|personal|1")
assert(#cards==0 and options.notice.shown)
local loading=options.notice.text
assert(loading:find(".gdecor edit",1,true))
receive("S|42|1|1|1|")
panel:UpdateCatalogData()
assert(#cards==0 and options.notice.shown and options.notice.text~=loading)
receive("S|42|2|1|1|9184,9184,0,0,0,1,0")
assert(#cards==1 and not options.notice.shown)
check(1,desk,1)
nativeStored=1
panel:OnCatalogEntryUpdated(desk)
check(1,desk,1)
assert(tooltip(cards[1])=="Total 1 (placed 0, stored 1)")
receive("S|42|3|2|2|494,494,0,0,0,2,0")
assert(#cards==0 and options.notice.text==loading)
receive("S|42|2|1|1|9184,9184,0,0,0,1,0")
assert(#cards==0)
receive("S|42|3|1|2|9184,9184,0,0,0,0,1")
assert(#cards==1)
check(1,chair,2)
receive("C|42|personal|0")
assert(#cards==2 and #results==2)
check(1,desk,6)
""")

    def test_channels_and_search_results_select_only_matching_stacks(self):
        self.run_view(r"""
results = {otherDye,dyed,desk,chair}
refresh({counts={[9184]={["0,37,0"]=2,["0,0,0"]=1}},placed={[9184]={["0,0,0"]=4}},total=3})
assert(#cards==2)
check(1,dyed,2)
check(2,desk,1)
assert(tooltip(cards[1])=="Total 2 (placed 0, stored 2)")
assert(tooltip(cards[2])=="Total 5 (placed 4, stored 1)")
assert(cards[2].entryInfo.remainingRedeemable==5)
cards[1]:UpdateVisuals()
check(1,dyed,2)
results = {desk}
panel:UpdateCatalogData()
assert(#cards==1)
check(1,desk,1)
""")

    def test_unknown_dyed_variant_never_falls_back_to_base_quantity(self):
        self.run_view(r"""
results = {dyed,desk}
unavailable[dyed],unavailable[desk] = true,true
refresh({counts={[9184]={["0,0,0"]=1}},placed={},total=1})
assert(#cards==1)
check(1,desk,1)
""")

    def test_equal_stacks_describe_their_actual_channels_only_in_storage(self):
        self.run_view(r"""
results={otherDye,dyed,desk}
slots[81][1].dyeColorName="Бирюзовый"
slots[82][1].dyeColorName="Бирюзовый"
receive("C|42|personal|1")
receive("S|42|1|1|1|9184,9184,0,37,0,1,0;9184,9184,37,0,0,1,0")
check(1,otherDye,1)
check(2,dyed,1)
local first,a=tooltip(cards[1])
local second,b=tooltip(cards[2])
assert(first==second and a and b and a:find("Бирюзовый (37) / 0 / 0",1,true))
assert(b:find("0 / Бирюзовый (37) / 0",1,true))
cards[1].variantInfo=cards[2].variantInfo
assert(not select(2,tooltip(cards[1])), "stale dye information on a recycled card")
panel.tab=2
panel:OnTabChanged()
panel:UpdateCatalogData()
assert(not select(2,tooltip(cards[1])))
""")

    def test_dye_labels_use_safe_names_and_keep_unknown_numeric_colors(self):
        self.run_view(r"""
local hidden=setmetatable({}, {__tostring=function() error("secret value") end})
issecretvalue=function(value) return rawequal(value,hidden) end
canaccesstable=function(value) return not value.restricted end
C_DyeColor={GetDyeColorInfo=function(id)
    if id==37 then return {name="Лазурный"} end
    error("unknown dye")
end}
local info={dyeSlots={{channel=2,dyeColorID=845,dyeColorName=hidden},{channel=1,dyeColorID=37}}}
local text=P.WorldDecorDyeText(info)
assert(text:find("0 / Лазурный (37) / 845",1,true))
assert(not P.WorldDecorDyeText({dyeSlots={}}))
assert(not P.WorldDecorDyeText({dyeSlots={{channel=0,dyeColorID=hidden}}}))
assert(not P.WorldDecorDyeText({dyeSlots={{channel=1,dyeColorID=37},{channel=1,dyeColorID=3}}}))
assert(not P.WorldDecorDyeText({dyeSlots={hidden}}))
assert(not P.WorldDecorDyeText({dyeSlots={restricted=true}}))
""")

    def test_unresolved_dyes_wait_for_native_data_without_offering_a_base_copy(self):
        self.run_view(r"""
results={dyed,desk}
unavailable[dyed]=true
receive("C|42|personal|1")
receive("S|42|1|1|1|9184,9184,0,37,0,2,0")
assert(#cards==0 and options.notice.shown and options.notice.text:find("окраск",1,true))
local waiting=options.notice.text
unavailable[dyed]=nil
panel:UpdateCatalogData()
assert(#cards==1 and not options.notice.shown)
check(1,dyed,2)
slots[81]={}
panel:UpdateCatalogData()
assert(#cards==0 and options.notice.text==waiting)
results={chair}
panel:UpdateCatalogData()
assert(#cards==0 and options.notice.text~=waiting)
results={dyed,desk}
receive("S|42|2|1|1|9184,9184,0,37,0,1,0;9184,9184,0,0,0,1,0")
assert(#cards==1 and not options.notice.shown)
check(1,desk,1)
""")

    def test_filtered_total_deduplicates_results_and_drops_old_search(self):
        self.run_view(r"""
panel.Categories.filtered=true
results={desk,decor(9184),dyed}
refresh({counts={[9184]={["0,0,0"]=4,["0,37,0"]=2},[494]={["0,0,0"]=3}},placed={},total=9})
assert(#cards==2 and options.CategoryTotal.text=="6")
panel.catalogSearcher.searching=true
panel:UpdateCatalogData()
assert(#cards==0 and options.notice.shown)
results={chair}
panel.catalogSearcher.searching=false
panel:UpdateCatalogData()
assert(#cards==1 and options.CategoryTotal.text=="3")
check(1,chair,3)
panel.layout=true
results={desk,chair}
panel:UpdateCatalogData()
assert(#cards==2 and options.CategoryTotal.text=="29 / 5000")
check(1,desk,5)
""")

    def test_catalog_keeps_native_previews_and_restores_house_counts_on_exit(self):
        self.run_view(r"""
refresh({counts={[9184]={["0,0,0"]=1}},placed={},total=1})
check(1,desk,1)
panel.tab=panel.marketTabID
panel:OnTabChanged()
panel:UpdateCatalogData()
assert(#cards==2)
check(1,desk,"Market price")
assert(tooltip(cards[1])=="Total 1 (placed 0, stored 1)")
assert(tooltip(cards[2])=="Total 0 (placed 0, stored 0)")
assert(cards[1].entryInfo.remainingRedeemable==5 and cards[1].entryInfo.totalNumPlaced==12)
refresh(nil)
assert(tooltip(cards[1])=="Total 17 (placed 12, stored 5)")
refresh({counts={[9184]={["0,0,0"]=1}},placed={},total=1})
panel.tab=panel.storageTabID
panel:OnTabChanged()
panel:UpdateCatalogData()
assert(#cards==1)
check(1,desk,1)
refresh(nil)
assert(#cards==2)
check(1,desk,5)
assert(tooltip(cards[1])=="Total 17 (placed 12, stored 5)")
panel:OnCatalogEntryUpdated(desk)
check(1,desk,5)
""")

    def test_open_catalog_drops_service_offer_when_entering_personal_stock(self):
        self.run_view(r"""
nativeStored,nativePlaced,nativeCredit=1,0,0
panel.tab=panel.marketTabID
panel:UpdateCatalogData()
refresh(nil)
local offer="Total 1 (placed 0, stored 1)"
local empty="Total 0 (placed 0, stored 0)"
assert(tooltip(cards[1])==offer)
local function change(body,expected)
    GameTooltip=newTooltip()
    GameTooltip.owner=cards[1]
    cards[1]:AddTooltipLines(GameTooltip)
    receive(body)
    assert(not GameTooltip.owner or tooltip(cards[1],GameTooltip)==expected, "stale tooltip after "..body)
    assert(#cards==2)
    check(1,desk,"Market price")
    local actual=tooltip(cards[1])
    assert(actual==expected, "expected "..expected..", got "..tostring(actual))
end
change("C|42|personal|1","Загрузка личного склада...")
change("S|42|1|1|1|",empty)
panel:OnCatalogEntryUpdated(desk)
assert(tooltip(cards[1])==empty)
change("S|42|2|1|1|17,9184,0,0,0,0,2","Total 2 (placed 2, stored 0)")
change("C|42|personal|0",offer)
""")

    def test_catalog_ignores_rooms_and_featured_products_on_reused_cards(self):
        self.run_view(r"""
panel.tab=panel.marketTabID
panel:UpdateCatalogData()
receive("C|42|personal|1")
receive("S|42|1|1|1|")
local room={entryType=Enum.HousingCatalogEntryType.Room,recordID=desk.recordID,variantIdentifier=0}
results={room,desk}
panel:UpdateCatalogData()
assert(tooltip(cards[1])=="Total 17 (placed 12, stored 5)")
assert(tooltip(cards[2])=="Total 0 (placed 0, stored 0)")
local product={elementData={productID=17}}
scroll.initialize(product)
assert(not product.UpdateVisuals and not product.AddTooltipLines)
""")

    def test_catalog_sums_all_dyes_and_placed_copies_when_native_count_is_absent(self):
        self.run_view(r"""
nativeStored,nativePlaced,nativeCredit=0,0,0
panel.tab=panel.marketTabID
panel:UpdateCatalogData()
assert(not tooltip(cards[1]))
receive("C|42|personal|1")
receive("S|42|1|1|1|17,9184,0,0,0,1,2;19,9184,0,37,0,3,1;21,494,0,0,0,0,2")
assert(tooltip(cards[1])=="Total 7 (placed 3, stored 4)")
assert(tooltip(cards[2])=="Total 2 (placed 2, stored 0)")
results={chair,desk}
panel:UpdateCatalogData()
check(1,chair,"Market price")
assert(tooltip(cards[1])=="Total 2 (placed 2, stored 0)")
assert(tooltip(cards[2])=="Total 7 (placed 3, stored 4)")
receive("S|42|2|1|1|21,494,0,0,0,0,1")
assert(tooltip(cards[1])=="Total 1 (placed 1, stored 0)")
panel.customCatalogData=results
panel:UpdateCatalogData()
assert(not tooltip(cards[1]))
panel.customCatalogData=nil
panel.layout=true
panel:UpdateCatalogData()
assert(not tooltip(cards[1]))
""")

    def test_release_closes_tooltip_and_hidden_exit_discards_private_cards(self):
        self.run_view(r"""
GameTooltip = newTooltip()
refresh({counts={[9184]={["0,0,0"]=1}},placed={},total=1})
GameTooltip.owner=cards[1]
refresh({counts={[494]={["0,0,0"]=2}},placed={},total=2})
check(1,chair,2)
assert(not GameTooltip.owner)
GameTooltip.owner=cards[1]
panel.hidden=true
refresh({counts={},placed={},total=0})
check(1,chair,2)
refresh(nil)
assert(#cards==0 and not GameTooltip.owner)
panel.hidden=false
panel:OnShow()
panel:UpdateCatalogData()
assert(#cards==2)
check(1,desk,5)
""")


if __name__ == "__main__":
    unittest.main()
