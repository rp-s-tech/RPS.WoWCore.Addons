local _, ns = ...
local P = ns.Properties

-- WorldObjects loads before Properties/State. Publish its callback only
-- once the shared editor API exists for the optional GM extension.
P.ForgetWorldSpawn = ns.ForgetWorldSpawn

local function Read(api, method, ...)
    if not api or type(api[method]) ~= "function" then return nil end
    local ok, value = pcall(api[method], ...)
    if not ok or (issecretvalue and issecretvalue(value)) then return nil end
    return value
end

local function Show(value)
    if (issecretvalue and issecretvalue(value)) or value == nil then return "нет данных" end
    if type(value) == "boolean" then return value and "да" or "нет" end
    return tostring(value)
end

local function Result(code)
    if code and Enum and Enum.HousingResult and code == Enum.HousingResult.Success then return "доступно" end
    local text = code and HousingResultToErrorText and HousingResultToErrorText[code]
    return text and (text .. " (" .. Show(code) .. ")") or Show(code)
end

local GuestPanel = {}
local function Identity()
    local map = GetInstanceInfo and select(8, GetInstanceInfo())
    if issecretvalue and issecretvalue(map) then map = nil end
    local info = Read(C_Housing, "GetCurrentHouseInfo")
    local guid
    if type(info) == "table" then guid = info.houseGUID end
    if (issecretvalue and issecretvalue(guid)) or type(guid) ~= "string" or guid == "" then guid = nil end
    return map, guid, Read(C_Housing, "IsInsideHouse"), Read(C_Housing, "IsInsideOwnedHouse"), info
end

function P.EditorStatus()
    local map, guid, inside, owned = Identity()
    local basic = Enum and Enum.HouseEditorMode and Enum.HouseEditorMode.BasicDecor
    local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
    local decor = basic and Read(C_HouseEditor, "GetHouseEditorModeAvailability", basic)
    ns.Print(("Карта %s. В доме - %s. Владелец - %s. GUID дома - %s."):format(
        Show(map), Show(inside), Show(owned), Show(guid)))
    if C_HouseEditor and type(C_HouseEditor.GetHouseEditorPlayerType) == "function" then
        local role = Read(C_HouseEditor, "GetHouseEditorPlayerType")
        local types = Enum and Enum.HouseEditorPlayerType
        local name = role ~= nil and types and (role == types.Visitor and "Visitor"
            or role == types.Owner and "Owner" or role == types.None and "None")
        ns.Print("Тип игрока в редакторе - " .. (name and name .. " (" .. Show(role) .. ")" or Show(role)) .. ".")
    end
    local modeText = mode == 0 and "выкл." or (mode and mode == basic and "расстановка (1)" or Show(mode))
    if GuestPanel.Active() then
        if mode == Enum.HouseEditorMode.ExpertDecor then modeText = "расширенный (" .. Show(mode) .. ")" end
        GuestPanel.Status(mode)
        return ns.Print("Режим - " .. modeText .. ". В гостях можно лишь перемещать разрешённые вещи. Список - /nnhome moves.")
    end
    ns.Print(("Статус получен - %s. Редактор - %s. Расстановка - %s. Режим - %s. Лимит декора - %s."):format(
        Show(Read(C_HouseEditor, "IsHouseEditorStatusAvailable")), Result(Read(C_HouseEditor, "GetHouseEditorAvailability")),
        Result(decor), modeText, Show(Read(C_HousingDecor, "GetMaxPlacementBudget"))))
end

-- World settings is a server aura, not a local toggle. Never treat a retail
-- neighborhood, a property visit or a guest's plot as a world editing session.
local housingMaps = { [2735]=true, [2736]=true, [2640]=true, [2783]=true, [5001]=true }
local function PlotState()
    local instance, kind
    if IsInInstance then instance, kind = IsInInstance() end
    if issecretvalue and issecretvalue(instance) then instance = nil end
    if issecretvalue and issecretvalue(kind) then kind = nil end
    return {
        enabled = ns.WorldSettingsActive and ns.WorldSettingsActive(),
        instance = instance, kind = kind,
        neighborhood = Read(C_Housing, "IsOnNeighborhoodMap"),
        onPlot = Read(C_Housing, "IsInsidePlot"),
        ownPlot = Read(C_Housing, "IsInsideOwnedPlot"),
        ownEither = Read(C_Housing, "IsInsideOwnedHouseOrPlot"),
    }
end

local function WorldPlot(map, inside, state)
    state = state or PlotState()
    if not state.enabled then
        return false, "Включите режим настройки мира командой .worldsettings."
    end
    -- Continents can report the neighborhood type before world settings are
    -- enabled. It identifies the map, never ownership of the current plot.
    local outdoor = state.kind == "none" and state.instance == false
    local district = state.kind == "neighborhood" and state.instance ~= nil
    if not map or housingMaps[map] or inside ~= false or not (outdoor or district) then
        return false, "Редактор участка доступен только в открытом мире."
    end
    if state.ownPlot ~= true and state.ownEither ~= true then
        if state.onPlot == false then
            return false, "Клиент не видит границы участка в этой точке. Обновить данные - .gdecor edit."
        end
        return false, "Клиент не подтвердил владение участком. Обновить данные - .gdecor edit."
    end
    return true
end

local listener, pending, activePlot, lastPlot, previewHouse, plotConfirmation
-- World placement is counted per account and real map. The client sees the
-- technical neighborhood alias, and Blizzard's chest total counts owned decor.
local quota, hookedPanel, painted, queued
local ObservePlot, Finish, ReceiveTicket, ReceiveScale, RefreshGroupTools

local function QuotaFor(map)
    if quota and (quota.alias == map or quota.map == map) then return quota end
end

-- A complete snapshot can precede the summary. Incomplete batches have no view.
local function AvailableCopies(count)
    local view = count.worldStock and count.worldStock.view
    return view and tostring(view.total) or count.shelf.available
end

local function StockHint(count)
    local shelf = count and count.shelf
    if not shelf then return end
    if shelf.mode == "denied" then
        return "Склад недоступен. Для работы с личным декором выключите режим ГМ командой .gm off."
    end
    local available = AvailableCopies(count)
    local text
    if shelf.mode == "service" then
        text = "Служебная библиотека ГМ. Установка декора бесплатна. При удалении он не попадёт на личный склад."
    elseif available == "0" then
        text = "Личный склад Battle.net. Свободных экземпляров нет. Для новой установки верните декор на склад."
    else
        text = "Личный склад Battle.net. Свободно " .. available .. ". Поставить можно только декор. Список - /nnplot stock."
    end
    if shelf.busy then text = text .. " Дождитесь подтверждения сервера." end
    return text
end

local function CurrentShelf()
    if not quota or not quota.shelf then return end
    local map, _, inside = Identity()
    local count = QuotaFor(map)
    if count and WorldPlot(map, inside) then return count.shelf end
end

function P.WorldStockHint()
    local shelf = CurrentShelf()
    if shelf then return StockHint(quota), shelf.mode end
end

-- /reload preserves the native plot and aura but not the Lua session.
-- Ask once for the current mirror. Never toggle settings or open the editor.
function P.RestoreWorldContext()
    if quota or pending or activePlot or not ns.RunGmCommand or (InCombatLockdown and InCombatLockdown()) then return end
    local map, _, inside = Identity()
    if WorldPlot(map, inside) then return ns.RunGmCommand(".gdecor edit") end
end

-- A view only. Neither an aura nor addon access alone grants build rights.
function P.WorldWorkshopState()
    local _, _, inside = Identity()
    local shelf = CurrentShelf()
    local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
    return {
        inside = inside == true, pending = pending ~= nil, active = activePlot ~= nil,
        busy = pending ~= nil or (shelf and shelf.busy) or (not activePlot and mode ~= nil and mode ~= 0),
        serial = shelf and quota.serial, mode = shelf and shelf.mode, available = shelf and AvailableCopies(quota),
        stock = shelf and quota.worldStock and quota.worldStock.view, editor = activePlot,
        map = shelf and quota.map, used = shelf and quota.used, limit = shelf and quota.limit,
        groups = shelf and quota.groups and quota.blueprints,
        -- GO context actions and receipts use the reverse direction.
        groupConversion = shelf and quota.groups and (not quota.groupPermissions or quota.groupPermissions.decor),
        groupPermissions = shelf and quota.groupPermissions,
    }
end

-- The Lua client can expose a session-local Opaque-N instead of the server
-- GUID. Pin each representation separately. An opaque handle is only useful
-- to check that the client stayed in the same visit, never as authorization.
local opaqueCard
local function OpaqueHandle(guid)
    return guid and guid:match("^Opaque%-%d+$")
end

local function ReadOnlyVisit(guid)
    local serverGuid = opaqueCard and opaqueCard.handle == guid and opaqueCard.serverGuid or guid
    return P.IsReadOnlyVisit and P.IsReadOnlyVisit(serverGuid)
end

local function BindServerHouse(request, serverGuid)
    if type(serverGuid) ~= "string" or serverGuid == "" then return false end
    if request.serverGuid then return request.serverGuid == serverGuid end
    if OpaqueHandle(request.guid) then
        if not serverGuid:match("^Housing%-3%-%d+%-%d+%-%d+$") then return false end
    elseif request.guid ~= serverGuid then
        return false
    end
    request.serverGuid = serverGuid
    return true
end

local function BindVisitCard(request, snapshot)
    if snapshot.mapId ~= tostring(request.map) or not snapshot.visitId or not snapshot.propertyId
        or (opaqueCard and opaqueCard.serverGuid == snapshot.houseGuid and opaqueCard.handle ~= request.guid)
        or not BindServerHouse(request, snapshot.houseGuid) then return false end
    request.visitId, request.propertyId, request.unitId = snapshot.visitId, snapshot.propertyId, snapshot.unitId
    return true
end

local function SameHouse(request)
    local map, guid, inside, owned = Identity()
    if request.plot then return map == request.map and (not request.guid or guid == request.guid) and WorldPlot(map, inside) end
    if request.guest then
        return inside == true and owned == false and map == request.map and guid == request.guid and previewHouse ~= guid
            and (not request.player or request.player == Read(_G, "UnitGUID", "player"))
    end
    return inside and owned and map == request.map and guid == request.guid
end

local function IsEditorVisitor()
    local types = Enum and Enum.HouseEditorPlayerType
    if not types or not C_HouseEditor or not C_HouseEditor.GetHouseEditorPlayerType then return true end
    return Read(C_HouseEditor, "GetHouseEditorPlayerType") == types.Visitor
end

local function ResetSupport()
    if activePlot then activePlot.support = nil end
end

local function RefreshStockView()
    if P.RefreshWorldStockView then P.RefreshWorldStockView() end
    if P.RefreshWorldModelPreview then P.RefreshWorldModelPreview(activePlot and activePlot.mode) end
end

local function ResetStock()
    if not quota or not quota.shelf then return end
    if plotConfirmation then plotConfirmation.invalid = true end
    quota.shelf, quota.lock, quota.drag = nil, nil, nil
    quota.groupPermissions = nil
    quota.worldStock = nil
    quota.sentModelQuery, quota.modelBatch, quota.modelResult, quota.repeatModelQuery = nil, nil, nil, nil
    if activePlot then
        activePlot.modelSearch = nil
        activePlot.selected, activePlot.preview, activePlot.support = false, nil, nil
        activePlot.last, activePlot.decorID, activePlot.flags = nil, nil, nil
        RefreshStockView()
    end
end

-- Map identity can change before the old plot sends its exit event. Detach
-- only our state, never call LeaveHouseEditor on the destination's editor.
local function DropTransferredPlot(map, _, inside)
    local request = activePlot or (pending and pending.plot and pending)
    if not request or (inside ~= true and (not map or map == request.map)) then return false end
    quota = nil
    Finish()
    return true
end

-- Serials and editor epochs can exceed Lua's exact integer range.
local MAX_UINT64 = "18446744073709551615"
local function LessUnsigned(a, b)
    return #a < #b or (#a == #b and a < b)
end

local function SendPlot(body)
    local name = Read(_G, "UnitName", "player")
    if type(name) ~= "string" or name == "" or not C_ChatInfo or not C_ChatInfo.SendAddonMessage then return false end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, "NN_WPLOT", body, "WHISPER", name)
    return ok and not (issecretvalue and issecretvalue(result)) and (result == 0 or result == true or result == nil)
end

local function ReportMode()
    local count = activePlot and QuotaFor(activePlot.map)
    if not count or not count.groups or not count.epoch or count.closed then return end
    local modes = Enum.HouseEditorMode
    local mode = activePlot.mode == modes.BasicDecor and 1 or activePlot.mode == modes.ExpertDecor and 2 or 0
    if mode == (count.reportedMode or 0) or not SameHouse(activePlot) then return end
    local body = "3|" .. count.serial .. "|" .. count.epoch .. "|" .. mode
    if SendPlot(body) then count.reportedMode = mode end
end

-- Blizzard keeps the search text when the chest is hidden for placement.
-- Leave filtering, variants and refresh on HOUSING_STORAGE_UPDATED to the chest.
local hookedSearchBox
local function DecorMode(mode)
    local modes = Enum.HouseEditorMode
    return mode ~= nil and (mode == modes.BasicDecor or mode == modes.ExpertDecor)
end

local function InDecorMode(plot)
    return DecorMode(plot.mode)
        and Read(C_HouseEditor, "GetActiveHouseEditorMode") == plot.mode and SameHouse(plot)
end

-- On a map transfer Blizzard can hide the panel after the native mode has
-- cleared. OnHide then retains the mode frame, and the next identical mode
-- skips ShowUIPanel. Let the native event finish before repairing that case.
local panelCheck
local function QueueEditorPanel(mode)
    local frame = HouseEditorFrame
    if not frame or not ShowUIPanel or not DecorMode(mode) or Read(frame, "IsShown", frame) ~= false then return end
    local child = Read(frame, "GetActiveModeFrame", frame)
    if Read(child, "GetModeType", child) ~= mode or Read(child, "IsShown", child) ~= true then return end
    local map, guid, inside, owned = Identity()
    local visit = activePlot
    if inside then
        if (map ~= 2783 and map ~= 5001) or not owned or not guid then return end
        visit = {map=map, guid=guid}
    elseif not visit then return end

    local check = {}
    panelCheck = check
    C_Timer.After(0, function()
        if panelCheck ~= check then return end
        panelCheck = nil
        if (InCombatLockdown and InCombatLockdown()) or not SameHouse(visit) then return end
        if visit.plot then
            local count = QuotaFor(visit.map)
            if activePlot ~= visit or visit.mode ~= mode or (count and count.shelf and count.shelf.mode == "denied") then return end
        elseif previewHouse == guid or ReadOnlyVisit(guid) then return end
        if Read(C_HouseEditor, "IsHouseEditorActive") ~= true
            or Read(C_HouseEditor, "GetActiveHouseEditorMode") ~= mode
            or HouseEditorFrame ~= frame or Read(frame, "IsShown", frame) ~= false
            or Read(frame, "GetActiveModeFrame", frame) ~= child or Read(child, "IsShown", child) ~= true then return end
        local full = Read(_G, "GetUIPanel", "fullscreen")
        if not full or full == frame then ShowUIPanel(frame) end
    end)
    return true
end

local loadingStock = { loading = true }
function P.GetWorldStock()
    local count = activePlot and QuotaFor(activePlot.map)
    if count and count.worldStock and count.shelf and count.shelf.mode == "personal"
        and DecorMode(Read(C_HouseEditor, "GetActiveHouseEditorMode")) and SameHouse(activePlot) then
        return count.worldStock.view or loadingStock
    end
end

local function ModelQuery(plot, panel)
    if not InDecorMode(plot) or not panel.storageTabID or Read(panel, "GetTab", panel) ~= panel.storageTabID
        or panel.customCatalogData or not Read(panel, "IsVisible", panel)
        or not Read(panel.SearchBox, "IsVisible", panel.SearchBox) then return end
    local text = Read(panel.SearchBox, "GetText", panel.SearchBox)
    if type(text) ~= "string" then return end
    text = text:match("^ *(.-) *$")
    if #text < 3 or #text > 100 or text:find("[^ -~]") or text:find("|", 1, true) then return "" end
    return text:lower()
end

-- The server matches substrings of full paths. The native search may return
-- an empty page for that same suffix. Never override its filters or provider.
function P.EmptyWorldModelMatch(panel)
    local plot = activePlot
    local count = plot and QuotaFor(plot.map)
    local batch = count and count.modelResult
    if not batch or batch.size ~= "1" or batch.retry ~= false or plot.modelSearch
        or not count.shelf or count.shelf.mode ~= "service" or not HouseEditorFrame
        or HouseEditorFrame.StoragePanel ~= panel then return end
    local query = ModelQuery(plot, panel)
    local search = panel.catalogSearcher
    if not query or query == "" or query ~= count.sentModelQuery
        or Read(search, "IsSearchInProgress", search) ~= false
        or Read(panel.Categories, "IsAllCategoryFocused", panel.Categories) ~= true then return end
    local results = Read(search, "GetCatalogSearchResults", search)
    if type(results) ~= "table" or (canaccesstable and not canaccesstable(results)) or next(results) then return end
    return batch.first, query
end

local function QueueModelSearch(source)
    local plot = activePlot
    local count = plot and QuotaFor(plot.map)
    if not count or not count.shelf or count.shelf.mode ~= "service" then return end
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    local box = panel and panel.SearchBox
    if not box or not box.HookScript or not panel.HookScript then return end
    if hookedSearchBox ~= box then
        hookedSearchBox = box
        box:HookScript("OnTextChanged", QueueModelSearch)
        panel:HookScript("OnShow", QueueModelSearch)
        panel:HookScript("OnHide", QueueModelSearch)
        if hooksecurefunc and panel.OnTabChanged then hooksecurefunc(panel, "OnTabChanged", QueueModelSearch) end
    end
    local query = ModelQuery(plot, panel)
    if P.HideWorldModelHint then P.HideWorldModelHint(panel) end
    local request = plot.modelSearch
    if request and request.box == box and request.query == query then return end
    plot.modelSearch = nil
    if not query then return end
    local changed = query ~= (count.sentModelQuery or "") or count.repeatModelQuery
    if changed or (source == box and query == "") then count.modelResult = nil end
    if not changed then return end
    request = { box = box, query = query }
    plot.modelSearch = request
    C_Timer.After(0.3, function()
        if activePlot ~= plot or quota ~= count or plot.modelSearch ~= request then return end
        plot.modelSearch = nil
        if not HouseEditorFrame or HouseEditorFrame.StoragePanel ~= panel or panel.SearchBox ~= box
            or ModelQuery(plot, panel) ~= query then return end
        if SendPlot("5|" .. count.serial .. "|" .. query) then
            count.sentModelQuery, count.repeatModelQuery = query, nil
        end
    end)
end

-- REALM sends this marker after the model records. The other connection
-- delivers storage offers only after our reply, so a catalog lookup can wait.
local function ReceiveModelBatch(body)
    local serial, ticket, first, size = body:match("^6|([1-9]%d*)|([1-9]%d*)|([1-9]%d*)|([1-9]%d*)$")
    local plot = activePlot
    local count = plot and QuotaFor(plot.map)
    if not serial or not count or count.serial ~= serial or not count.shelf or count.shelf.mode ~= "service"
        or LessUnsigned(MAX_UINT64, ticket) or LessUnsigned("4294967295", first)
        or LessUnsigned("1024", size) or not InDecorMode(plot) then return end
    local batch = count.modelBatch
    if batch and batch.ticket == ticket then
        if not batch.retry then return end
    else
        if batch and LessUnsigned(ticket, batch.ticket) then return end
        batch = { ticket = ticket, first = tonumber(first), size = size }
        count.modelBatch = batch
        if not plot.modelSearch and count.sentModelQuery ~= "" then count.modelResult = batch end
    end
    batch.retry = nil
    C_Timer.After(0, function()
        if quota ~= count or count.modelBatch ~= batch then return end
        if activePlot ~= plot or not InDecorMode(plot) then
            batch.retry = true
            return
        end
        batch.retry = not SendPlot("6|" .. serial .. "|" .. ticket)
        if not batch.retry and batch.size == "1" and P.RefreshWorldModelHint then
            C_Timer.After(0.65, function()
                if activePlot == plot and quota == count and count.modelResult == batch then
                    P.RefreshWorldModelHint(HouseEditorFrame and HouseEditorFrame.StoragePanel)
                end
            end)
        end
    end)
end

local function RestoreTotal()
    if not painted then return end
    local label = painted.label
    if Read(GameTooltip, "IsOwned", GameTooltip, label) then GameTooltip:Hide() end
    if Read(label, "GetText", label) == painted.text then label:SetText(painted.original) end
    painted = nil
end

local function TotalTooltip(label)
    if not painted or painted.label ~= label or not GameTooltip then return end
    GameTooltip:SetOwner(label, "ANCHOR_RIGHT")
    GameTooltip:SetText(painted.text)
    local hint, mode = P.WorldStockHint()
    if mode == "service" then
        GameTooltip:AddLine("Служебные размещения на карте учитываются отдельно.", 1, 1, 1, true)
    elseif mode ~= "denied" then
        GameTooltip:AddLine("Декор всех персонажей аккаунта на этой карте. Снять предмет может тот, кто его поставил.", 1, 1, 1, true)
    end
    if hint then GameTooltip:AddLine(hint, 1, 1, 1, true) end
    GameTooltip:Show()
end

local function PaintTotal()
    if not activePlot then return RestoreTotal() end
    local panel = HouseEditorFrame and HouseEditorFrame.StoragePanel
    local label = panel and panel.OptionsContainer and panel.OptionsContainer.CategoryTotal
    if not label or not hooksecurefunc or not panel.UpdateCategoryTotal then return end
    if panel ~= hookedPanel then
        hookedPanel = panel
        hooksecurefunc(panel, "UpdateCategoryTotal", function()
            if activePlot then PaintTotal() end
        end)
        if label.HookScript then label:HookScript("OnEnter", TotalTooltip) end
    end
    local map, _, inside = Identity()
    local count = QuotaFor(map)
    if not count or (count.shelf and count.shelf.mode == "denied") or map ~= activePlot.map or not WorldPlot(map, inside)
        or Read(panel, "IsInMarketTab", panel) ~= false or Read(panel, "IsInLayoutMode", panel) ~= false
        or Read(panel.Categories, "IsAllCategoryFocused", panel.Categories) ~= true then
        return RestoreTotal()
    end
    local original = Read(label, "GetText", label)
    if type(original) ~= "string" then return end
    if painted and painted.label == label and original == painted.text then original = painted.original end
    local text = ("Карта %d / %d"):format(count.used, count.limit)
    painted = { label = label, original = original, text = text }
    label:SetText(text)
    if Read(GameTooltip, "IsOwned", GameTooltip, label) then TotalTooltip(label) end
end

local function QueueStorageUpdate()
    if not queued and activePlot and HouseEditorFrame then
        queued = true
        C_Timer.After(0, function()
            queued = nil
            RefreshGroupTools()
            PaintTotal()
            QueueModelSearch()
            RefreshStockView()
        end)
    end
end

-- This reply may fill a matching preview. It never authorizes or confirms a write.
local function ReceiveGroupPreview(body)
    if not P.AcceptGroupPreview or #body > 80 then return end
    local serial, token, action, kind, id = body:match("^8|([1-9]%d*)|([1-9]%d*)|(%l+)|(%l+)|([1-9]%d*)$")
    if not serial or LessUnsigned(MAX_UINT64, token)
        or LessUnsigned(kind == "decor" and "140737488355327" or MAX_UINT64, id) then return end
    if not ((action == "copy" and (kind == "decor" or kind == "go"))
        or (action == "store" and kind == "decor")
        or ((action == "spawn" or action == "erase") and kind == "plan")) then return end
    local current, _, busy, _, active = P.GroupToolsContext()
    if current ~= serial or busy or active then return end
    P.AcceptGroupPreview(serial, token, action, kind, id)
end

-- Older servers advertise grouping but no conversion permissions. Only an
-- explicit refusal for this plot and shelf blocks the old command path.
function P.GroupConversionBlock(form)
    if quota and quota.groupPermissions and quota.groupPermissions[form] == false then
        return form == "go" and "Сервер не разрешил перевод группы в GO."
            or "Сервер не разрешил перевод группы в декор."
    end
end

local function ReceiveGroupPermissions(body)
    local serial, mode, toGo, fromGo = body:match("^X|([1-9]%d*)|(%l+)|([01])|([01])$")
    if not serial or not quota or quota.serial ~= serial or not QuotaFor(Identity())
        or (mode ~= "personal" and mode ~= "service") or not quota.shelf or quota.shelf.mode ~= mode then return end
    toGo, fromGo = toGo == "1", fromGo == "1"
    local last = quota.groupPermissions
    if last and last.go == toGo and last.decor == fromGo then return end
    quota.groupPermissions = { go = toGo, decor = fromGo }
    -- Restoring a revoked grant must not revive the old confirmation.
    if plotConfirmation and plotConfirmation.groupForm and P.GroupConversionBlock(plotConfirmation.groupForm) then
        plotConfirmation.revoked = true
    end
    RefreshGroupTools()
end

function P.ResetPlotGesture(body)
    local lock = quota and quota.lock
    if not lock or not QuotaFor(Identity()) or body ~= "J" .. lock.body:sub(2) then return end
    -- Retain the ticket number to reject a delayed duplicate LOCK. A gesture
    -- without a prefix may already be waiting for the next selection's LOCK.
    lock.retired = true
    if quota.drag and quota.drag.prefix then quota.drag = nil end
end

if ns.RegisterAddonPrefix then
    ns.RegisterAddonPrefix("NN_WPLOT", function(_, body, channel, sender)
        if issecretvalue and (issecretvalue(body) or issecretvalue(channel) or issecretvalue(sender)) then return end
        if channel ~= "WHISPER" or not ns.Util.IsSelfSender(sender) or type(body) ~= "string" then return end
        -- Forced plot exit. Cancel the live dye preview synchronously, before
        -- the server releases the selection. Never follow it into another visit.
        if body:sub(1, 2) == "Y|" then
            local plot, mode = activePlot, Enum.HouseEditorMode.Customize
            if not plot or not mode or plot.mode ~= mode or not P.CancelWorldDyePreview
                or not quota or not quota.epoch or quota.closed or not QuotaFor(plot.map)
                or body ~= "Y|" .. quota.serial .. "|" .. quota.epoch or plot.dyeExit == body
                or Read(C_HouseEditor, "GetActiveHouseEditorMode") ~= mode or not SameHouse(plot) then return end
            plot.dyeExit = body
            return P.CancelWorldDyePreview()
        end
        if body:sub(1, 2) == "W|" then
            local serial, ticket = body:match("^W|([1-9]%d*)|([1-9]%d*)$")
            if not serial or LessUnsigned(MAX_UINT64, serial) or LessUnsigned(MAX_UINT64, ticket) then return end
            -- Let native storage updates run first. The server checks the ticket even after plot closure.
            C_Timer.After(0, function() SendPlot(body) end)
            return
        end
        if body == "1|0|0|0|0|0" then
            ResetStock()
            quota = nil
            RefreshGroupTools()
            if activePlot and activePlot.observed then return Finish() end
            ResetSupport()
            return RestoreTotal()
        end
        if body:sub(1, 2) == "4|" then return ReceiveTicket(body) end
        if body:sub(1, 2) == "J|" then return P.ResetPlotGesture(body) end
        if body:sub(1, 2) == "R|" then return ReceiveScale(body) end
        if body:sub(1, 2) == "C|" or body:sub(1, 2) == "S|" then
            if not quota or not quota.shelf or quota.shelf.mode ~= "personal"
                or not QuotaFor(Identity()) or not P.ReceiveWorldStock then return end
            local changed = P.ReceiveWorldStock(quota, body)
            if changed and activePlot then RefreshStockView() end
            return
        end
        if body:sub(1, 2) == "6|" then return ReceiveModelBatch(body) end
        if body:sub(1, 2) == "8|" then return ReceiveGroupPreview(body) end
        if body:sub(1, 2) == "X|" then return ReceiveGroupPermissions(body) end
        local toolsSerial, enabled = body:match("^7|([1-9]%d*)|([01])$")
        if toolsSerial then
            if not quota or quota.serial ~= toolsSerial or not QuotaFor(Identity()) then return end
            quota.blueprints = enabled == "1"
            return RefreshGroupTools()
        end
        -- Stock belongs to the plot session, even with grouping off or the editor closed.
        local owner, mode, available, busy = body:match("^5|([1-9]%d*)|(%l+)|(%d+)|([01])$")
        if owner then
            if not quota or quota.serial ~= owner or not QuotaFor(Identity())
                or (mode ~= "personal" and mode ~= "service" and mode ~= "denied")
                or available:match("^0%d") or LessUnsigned("4294967295", available) then return end
            local changed = not quota.shelf or quota.shelf.mode ~= mode
            if changed then ResetStock() end
            -- The summary can precede the first page, but cannot veto a newer snapshot.
            local stock = quota.worldStock
            if stock and stock.view and quota.shelf.available ~= available and stock.view.total ~= tonumber(available) then
                stock.view = nil
            end
            quota.shelf = { mode = mode, available = available, busy = busy == "1" }
            RefreshGroupTools()
            if mode == "denied" and pending and pending.plot and not pending.cancelled and SameHouse(pending) then
                -- A late native acknowledgement must not reopen an explicitly denied editor.
                pending.cancelled = true
                ns.PrintError(StockHint(quota))
            elseif changed and activePlot and SameHouse(activePlot) then
                quota.announced = mode
                ns.Print(StockHint(quota))
            end
            return QueueStorageUpdate()
        end
        -- Both capabilities belong to the current quota and can arrive in either order.
        local ownerSession, epoch = body:match("^3|([1-9]%d*)|([1-9]%d*)$")
        if ownerSession then
            if not quota or quota.serial ~= ownerSession or not QuotaFor(Identity())
                or LessUnsigned(MAX_UINT64, epoch) or (quota.epoch and LessUnsigned(epoch, quota.epoch)) then return end
            if quota.epoch ~= epoch then
                quota.epoch, quota.closed, quota.reportedMode = epoch, nil, nil
                quota.lock, quota.drag = nil, nil
            end
            return ReportMode()
        end
        local session, real, client, flag = body:match("^2|([1-9]%d*)|(%d+)|(%d+)|([01])$")
        if session then
            if not quota or quota.serial ~= session or tostring(quota.map) ~= real or tostring(quota.alias) ~= client
                or not QuotaFor(Identity()) then return end
            quota.groups = flag == "1"
            RefreshGroupTools()
            if not quota.groups then
                quota.reportedMode, quota.lock, quota.drag = nil, nil, nil
                return ResetSupport()
            end
            return ReportMode()
        end
        local serial, map, alias, used, limit = body:match("^1|([1-9]%d*)|(%d+)|(%d+)|(%d+)|(%d+)$")
        if not serial or LessUnsigned(MAX_UINT64, serial) or #map > 10 or #alias > 10 or #used > 10 or #limit > 10 then return end
        local here, guid, inside = Identity()
        map, alias = tonumber(map), tonumber(alias)
        if here ~= alias and here ~= map then return end
        DropTransferredPlot(here, guid, inside)
        if inside or housingMaps[here] then return end
        if quota and LessUnsigned(serial, quota.serial) then return end
        if not quota or quota.serial ~= serial or quota.map ~= map or quota.alias ~= alias then
            ResetStock()
            ResetSupport()
            quota = { serial = serial, map = map, alias = alias }
            RefreshGroupTools()
        end
        quota.used, quota.limit = tonumber(used), tonumber(limit)
        if ns.RefreshWorldWorkshop then ns.RefreshWorldWorkshop() end
        -- The native toolbar may have opened before the quota arrived.
        if ObservePlot and not pending and not activePlot then
            ObservePlot(Read(C_HouseEditor, "GetActiveHouseEditorMode"))
        end
        QueueStorageUpdate()
    end, { key = "world-plot" })
end

local placementEvents = {
    HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED = "select",
    HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED = "select",
    HOUSING_BASIC_MODE_PLACEMENT_FLAGS_UPDATED = "flags",
    HOUSING_EXPERT_MODE_PLACEMENT_FLAGS_UPDATED = "flags",
    HOUSING_DECOR_PLACE_FAILURE = "failure",
    HOUSING_DECOR_PLACE_SUCCESS = "success",
}

local function SelectedDecor()
    local info = Read(C_HousingDecor, "GetSelectedDecorInfo") or Read(C_HousingBasicMode, "GetSelectedDecorInfo")
        or Read(C_HousingExpertMode, "GetSelectedDecorInfo")
    if type(info) == "table" and (not canaccesstable or canaccesstable(info)) then return info end
end

-- Render::DecorGuid uses a 6FFF prefix and a 47-bit placement ID.
-- Lua 5.1 can truncate base-16 conversions at 32 bits on Windows.
local function Placement(info)
    local guid = info and info.decorGUID
    if (issecretvalue and issecretvalue(guid)) or type(guid) ~= "string" then return end
    local realm, entry, hex = guid:match("^Housing%-1%-(%d+)%-([1-9]%d*)%-6[Ff][Ff][Ff]([0-7]%x+)$")
    if not hex or #hex ~= 12 or #realm > 5 or tonumber(realm) > 65535 or tonumber(entry) > 4294967295 then return end
    local id = tonumber(hex:sub(1, 6), 16) * 16777216 + tonumber(hex:sub(7), 16)
    if id > 0 then return guid, ("%.0f"):format(id) end
end

local function SelectedPlacement()
    if not activePlot or activePlot.preview or activePlot.selected == false or Read(C_HousingDecor, "IsPreviewState") then return end
    local modes = Enum.HouseEditorMode
    if activePlot.mode ~= modes.BasicDecor and activePlot.mode ~= modes.ExpertDecor then return end
    return Placement(SelectedDecor())
end

function P.WorldPlacementID(guid)
    local _, id = Placement({ decorGUID = guid })
    return id
end

-- A ticket identifies one server-approved support. Only gesture boundaries
-- affect its temporary preview. The native MOVE remains the only pose source.
local function ExpertPlot()
    return activePlot and activePlot.mode == Enum.HouseEditorMode.ExpertDecor
        and quota and quota.groups and quota.epoch and not quota.closed and quota.reportedMode == 2
        and QuotaFor(activePlot.map) and SameHouse(activePlot) and not (InCombatLockdown and InCombatLockdown())
end

-- 70575 exposes a WOWGUID, not necessarily a printable Housing GUID.
-- Opaque tokens only identify the local selection, never a server placement.
local function ExpertSelection()
    if not activePlot or activePlot.mode ~= Enum.HouseEditorMode.ExpertDecor or activePlot.selected == false
        or activePlot.preview or Read(C_HousingDecor, "IsPreviewState") then return end
    local api = C_HousingExpertMode and C_HousingExpertMode.GetSelectedDecorInfo and C_HousingExpertMode or C_HousingDecor
    local info = Read(api, "GetSelectedDecorInfo")
    if type(info) ~= "table" or (canaccesstable and not canaccesstable(info)) then return end
    local guid = info.decorGUID
    if (issecretvalue and issecretvalue(guid)) or type(guid) ~= "string" then return end
    if #guid <= 64 and guid:match("^Opaque%-%d+$") then return guid end
    return Placement(info)
end

-- The native manipulator creates this slider lazily. Never substitute another
-- slider or reset the transform if the client doesn't expose the template.
local function ReadableControl(frame)
    return not (issecretvalue and issecretvalue(frame)) and type(frame) == "table"
        and (not canaccesstable or canaccesstable(frame))
end

local function ScaleSlider()
    local slider, mixin = ScaleControlFrame, ScaleControlFrameMixin
    local scale = Enum.HousingPrecisionSubmode and Enum.HousingPrecisionSubmode.Scale
    if not scale or Read(C_HousingExpertMode, "GetPrecisionSubmode") ~= scale
        or not ReadableControl(slider) or not ReadableControl(mixin) or type(mixin.OnValueChanged) ~= "function"
        or Read(slider, "IsForbidden", slider) ~= false or Read(slider, "IsProtected", slider) ~= false
        or Read(slider, "IsObjectType", slider, "Slider") ~= true or Read(slider, "IsVisible", slider) ~= true
        or slider.OnValueChanged ~= mixin.OnValueChanged or slider.UpdateFill ~= mixin.UpdateFill
        or slider.FormatValue ~= mixin.FormatValue then return end
    return slider
end

local function ArrowIdle(button)
    if not ReadableControl(button) then return false end
    -- ButtonStateBehaviorMixin returns nil on release. Treat an unreadable
    -- state differently from a successful call that returned nil.
    local ok, down = pcall(button.IsDown, button)
    return ok and not (issecretvalue and issecretvalue(down)) and not down
end

-- Native MOVE can be rejected before local mouse-up. The first of the
-- reply and release starts the same five-second window as the server.
local function QueueScale(lock, drag)
    if not lock or lock.scale ~= drag or lock.retired then return end
    drag.expires = drag.expires or GetTime() + 5
    if not drag.correction or not drag.ending or type(drag.attempt) ~= "number" then return end
    C_Timer.After(0, function()
        if GetTime() >= drag.expires or not ExpertPlot() or quota.lock ~= lock or lock.retired
            or lock.scale ~= drag or (quota.drag and quota.drag ~= drag)
            or Read(C_HouseEditor, "GetActiveHouseEditorMode") ~= activePlot.mode
            or ExpertSelection() ~= drag.guid or ScaleSlider() ~= drag.slider then return end
        local slider = drag.slider
        local amount = slider.AmountFrame
        if Read(slider, "IsDraggingThumb", slider) ~= false or not ReadableControl(amount)
            or not ArrowIdle(amount.LeftButton) or not ArrowIdle(amount.RightButton)
            or Read(slider, "GetValue", slider) ~= drag.attempt then return end
        local ok, low, high = pcall(slider.GetMinMaxValues, slider)
        if not ok or (issecretvalue and (issecretvalue(low) or issecretvalue(high)))
            or type(low) ~= "number" or type(high) ~= "number" or not (low >= 0 and low < high and high < math.huge) then return end
        lock.scale = nil
        -- .gdecor can save scales beyond the native drag range. Clamp only
        -- the displayed value and let Blizzard redraw the percentage and fill.
        local display = math.max(low, math.min(high, drag.correction))
        if display ~= drag.attempt then Read(slider, "SetValue", slider, display, false) end
        -- The native slider uses float endpoints, the reply uses decimal text.
        if quota.shelf and math.abs(display - drag.correction) > 0.000001 then
            ns.Print(("Сохранённый размер - %.5g%%. Предел шкалы редактора - %.5g%%."):format(
                drag.correction * 100, display * 100))
        end
    end)
end

-- A native failure carries neither the placement nor the original scale.
-- Accept only the first matching server reply, including during an END retry.
ReceiveScale = function(body)
    local lock = quota and quota.lock
    local drag = lock and lock.scale
    if not drag or not drag.sent or drag.correction or lock.retired
        or (quota.drag and quota.drag ~= drag) then return end
    local raw = body:match("^R" .. drag.prefix:sub(2) .. "|(%d%.%d+)$")
    if not raw or #raw ~= 10 then return end
    local scale = tonumber(raw)
    if not scale or scale < 0.01 or scale > 5 then return end
    drag.correction = scale
    QueueScale(lock, drag)
end

local function ReportDrag(drag, ending, retry)
    if not quota or quota.drag ~= drag or drag.ending ~= ending or not ExpertPlot() then return end
    local lock = quota.lock
    if not lock or (drag.id and lock.id ~= drag.id) or (lock.guid and lock.guid ~= drag.guid) then return end
    if not ending and (lock.retired or ExpertSelection() ~= drag.guid) then return end
    if not drag.prefix then
        lock.guid = drag.guid
        lock.seq = lock.seq + 1
        drag.prefix = lock.body .. "|" .. lock.seq
        lock.scale = drag.slider and drag or nil
    end
    if SendPlot(drag.prefix .. (ending and "|0" or "|1")) then
        drag.sent = true
        if ending then quota.drag = nil end
    elseif not retry then
        C_Timer.After(0.1, function() ReportDrag(drag, ending, true) end)
    end
end

local function EndDrag()
    local drag = quota and quota.drag
    if not drag or drag.ending then return end
    if not drag.sent then
        quota.drag = nil
        return
    end
    drag.ending = true
    if drag.slider and ScaleSlider() == drag.slider then
        drag.attempt = Read(drag.slider, "GetValue", drag.slider)
        QueueScale(quota.lock, drag)
    end
    ReportDrag(drag, true)
end

local function BeginDrag()
    if not ExpertPlot() then return end
    local guid, id = ExpertSelection()
    if not guid or (quota.drag and not quota.drag.ending and quota.drag.guid == guid) then return end
    EndDrag()
    quota.drag = { guid = guid, id = id, ending = false, slider = ScaleSlider() }
    ReportDrag(quota.drag, false)
end

ReceiveTicket = function(body)
    local serial, epoch, id, ticket = body:match("^4|([1-9]%d*)|([1-9]%d*)|([1-9]%d*)|([1-9]%d*)$")
    if not serial or not quota or quota.serial ~= serial or quota.epoch ~= epoch or quota.closed or not quota.groups
        or LessUnsigned("140737488355327", id) or LessUnsigned(MAX_UINT64, ticket)
        or (quota.lock and not LessUnsigned(quota.lock.ticket, ticket)) or not QuotaFor(Identity()) then return end
    local guid, selectedID = ExpertSelection()
    if selectedID and selectedID ~= id then guid = nil end
    quota.lock = { id = id, ticket = ticket, body = body, seq = 0, guid = guid }
    -- A quick press can precede LOCK. Never replay a completed gesture or
    -- carry over a retry belonging to the previous ticket.
    local drag = quota.drag
    if drag and drag.prefix then
        quota.drag = nil
    elseif drag then
        ReportDrag(drag, false)
    end
    if P.RefreshGroupSelection then P.RefreshGroupSelection() end
end

local function ManipulatorEvent(value)
    local event = Enum.TransformManipulatorEvent
    if not event then return end
    if value == event.Start then return BeginDrag() end
    if value == event.Cancel and quota and quota.lock then quota.lock.scale = nil end
    if value == event.Complete or value == event.Cancel then return EndDrag() end
    if (value == event.MouseDown or value == event.MouseUp) and Enum.HousingPrecisionSubmode
        and Read(C_HousingExpertMode, "GetPrecisionSubmode") == Enum.HousingPrecisionSubmode.Scale then
        if value == event.MouseDown then return BeginDrag() end
        return EndDrag()
    end
end

local function ValidID(value, limit)
    return value and value:match("^[1-9]%d*$") and not LessUnsigned(limit or "140737488355327", value)
end

-- A live editor and a live plot have different lifetimes. Leaving the native
-- mode enables writes without changing the plot serial or the selected shelf.
function P.GroupToolsContext()
    if not quota or not quota.groups or not quota.blueprints then return end
    local shelf = CurrentShelf()
    if not shelf or shelf.mode == "denied" then return end
    local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
    local active = activePlot ~= nil or pending ~= nil or (mode ~= nil and mode ~= 0)
    return quota.serial, shelf.mode, shelf.busy, true, active, quota.groupPermissions
end

function P.GroupToolsSelection()
    local serial, _, busy = P.GroupToolsContext()
    if not serial or busy or pending or (quota.drag and not quota.drag.ending) then return end
    if not activePlot or not InDecorMode(activePlot) then return end
    if activePlot.mode == Enum.HouseEditorMode.ExpertDecor then
        local guid, id = ExpertSelection()
        if id then return id end
        -- An opaque selection is usable only with its current server lock.
        local lock = quota.lock
        if guid and lock and not lock.retired and lock.guid == guid and ExpertPlot() then return lock.id end
        return
    end
    local _, id = SelectedPlacement()
    return id
end

local function OpenGroupTools(args)
    if args ~= "" and not ValidID(args) then return ns.PrintError("Введите /nnplot tools [ID размещения].") end
    local serial, _, busy = P.GroupToolsContext()
    if not serial or not P.OpenGroupTools then
        return ns.PrintError("Шаблоны групп недоступны. Проверьте .worldsettings и /nnplot status.")
    end
    if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Дождитесь окончания боя.") end
    if busy or pending or (quota.drag and not quota.drag.ending) then
        return ns.PrintError("Завершите перемещение и дождитесь подтверждения сервера.")
    end
    P.OpenGroupTools("decor", args ~= "" and args or P.GroupToolsSelection())
end

local toolsButton, toolsListeners = nil, {}
local toolsSerial, toolsMode, toolsBusy, toolsActive, toolsPermissions
function P.OnGroupToolsContextChanged(callback)
    toolsListeners[callback] = true
end

RefreshGroupTools = function()
    if P.RefreshWorldDyes then P.RefreshWorldDyes() end
    if ns.RefreshWorldWorkshop then ns.RefreshWorldWorkshop() end
    local serial, mode, busy, _, active, permissions = P.GroupToolsContext()
    local bar = HouseEditorFrame and HouseEditorFrame.ModeBar
    if serial and bar and activePlot and P.OpenGroupTools and InDecorMode(activePlot) then
        -- Keep the button outside Blizzard's horizontal layout and bookends.
        if not toolsButton and ns.NNL and ns.NNL.Widgets and ns.NNL.Widgets.CreateButton then
            toolsButton = ns.NNL.Widgets.CreateButton(HouseEditorFrame, {
                text = "Группы", width = 90, height = 26, variant = "secondary",
                tooltip = "Группы и шаблоны декора",
                tooltipLines = { "Открыть для выбранного предмета или указать ID через /nnplot tools." },
                onClick = function() OpenGroupTools("") end,
            })
            toolsButton:SetPoint("LEFT", bar, "RIGHT", 65, 0)
        end
        if toolsButton then
            toolsButton:SetEnabled(not busy)
            toolsButton:Show()
        end
    elseif toolsButton then
        toolsButton:Hide()
    end
    if serial == toolsSerial and mode == toolsMode and busy == toolsBusy and active == toolsActive
        and permissions == toolsPermissions then return end
    toolsSerial, toolsMode, toolsBusy, toolsActive, toolsPermissions = serial, mode, busy, active, permissions
    for callback in pairs(toolsListeners) do callback() end
end

-- The link label is untrusted. Show the validated command and its cost,
-- then recheck the same plot and permissions when the user confirms.
local function ConfirmPlotAction(command, question, groupForm, run)
    if not StaticPopupDialogs or not StaticPopup_Show then
        return ns.PrintError("Окно подтверждения недоступно. Команду можно ввести вручную - " .. command)
    end
    local key = "NOBLENEXT_PLOT_ACTION"
    if StaticPopup_Visible and StaticPopup_Visible(key) then
        return ns.PrintError("Сначала подтвердите или отмените предыдущее действие.")
    end
    if not StaticPopupDialogs[key] then
        StaticPopupDialogs[key] = {
            text = "%s", button1 = "Подтвердить", button2 = "Отмена",
            timeout = 30, hideOnEscape = true, preferredIndex = 3,
            OnAccept = function(_, token)
                local request = plotConfirmation
                if not request or request.token ~= token then return end
                plotConfirmation = nil
                if request.invalid or quota ~= request.session then
                    return ns.PrintError("Изменился участок или режим склада. Обновите список.")
                end
                if request.revoked then return ns.PrintError("Права на перевод группы изменились. Повторите действие.") end
                request.run()
            end,
            OnCancel = function(_, token)
                if plotConfirmation and plotConfirmation.token == token then plotConfirmation = nil end
            end,
        }
    end
    local token = {}
    plotConfirmation = { token = token, session = quota, groupForm = groupForm, run = run }
    StaticPopup_Show(key, question .. "\n" .. command, nil, token)
end

local function RunPlotAction(action, args, fromLink, isCurrent, confirmed)
    local shelf = CurrentShelf()
    local service = action == "editgo" or action == "endgo" or action == "store"
    local build = action == "add" or action == "duplicate"
    if service then
        if not shelf or shelf.mode ~= "service" then
            if action == "store" then return ns.PrintError("Списать можно только свой служебный декор в режиме ГМ.") end
            return ns.PrintError("Для перемещения GO нужен служебный режим. Включите .gm on и .worldsettings, затем проверьте /nnplot status.")
        end
    elseif not shelf then
        if build then
            local map, _, inside = Identity()
            if QuotaFor(map) and WorldPlot(map, inside) then
                local syntax = action == "add" and "add <entry> [ID склада]" or "duplicate <ID> <ревизия>"
                return ns.PrintError("Режим склада не подтверждён. Проверьте /nnplot status. На сервере без единой коллекции введите вручную .gdecor " .. syntax .. ".")
            end
        end
        return ns.PrintError("Включите .worldsettings на своём участке. Проверьте /nnplot status.")
    elseif shelf.mode == "denied" then
        return ns.PrintError(StockHint(quota))
    elseif shelf.mode ~= "personal" and not (shelf.mode == "service" and (build or action == "convert" or action == "fromgo")) then
        return ns.PrintError("Команда доступна только в личном режиме. Выключите режим ГМ через .gm off.")
    end
    if shelf.busy then return ns.PrintError("Дождитесь подтверждения сервера.") end
    if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Дождитесь окончания боя.") end
    if action == "endgo" then
        if args ~= "" then return ns.PrintError("Введите /nnplot endgo без аргументов.") end
        return ns.RunGmCommand(".gdecor endgo")
    end
    local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
    if pending or activePlot or (mode and mode ~= 0) then
        return ns.PrintError("Закройте редактор через /nnplot off. Участок останется открыт.")
    end
    -- Check again on acceptance. Another action may have taken the last copy.
    if build and shelf.mode == "personal" and AvailableCopies(quota) == "0" then
        return ns.PrintError(StockHint(quota))
    end
    -- Preserve the full args through confirmation. A group request must never
    -- fall back to a single object if the editor or its capabilities change.
    local groupArgs = (action == "fromgo" or action == "convert") and args:match("^(.-) +group$")
    if groupArgs and not quota.groups then
        return ns.PrintError("Группировка недоступна. Проверьте /nnplot status.")
    end
    local command = ".gdecor " .. action .. " "
    local question, form
    if action == "editgo" or action == "fromgo" then
        local guid = groupArgs or args
        if not ValidID(guid, MAX_UINT64) then
            local syntax = action == "fromgo" and " <GUID спавна> [group]" or " <GUID спавна>"
            return ns.PrintError("Введите /nnplot " .. action .. syntax .. ". GUID покажет .gobject target.")
        end
        command = command .. guid
        if action == "fromgo" then
            question = "Заменить GO с GUID " .. guid .. " декором на текущем месте? Постоянный спавн будет удалён."
        else
            question = "Выбрать постоянный GO для однократного изменения в редакторе?"
        end
    elseif action == "add" then
        local entry, item = args:match("^(%d+) +(%d+)$")
        entry = entry or args
        if not ValidID(entry, "4294967295") or (item and not ValidID(item, MAX_UINT64)) then
            return ns.PrintError("Введите /nnplot add <entry> [ID склада]. Номера экземпляров покажет /nnplot stock.")
        end
        if item and shelf.mode == "service" then
            return ns.PrintError("Служебное размещение не использует личный склад. Введите /nnplot add <entry> без ID склада.")
        end
        command = command .. entry .. (item and " " .. item or "")
        question = "Поставить декор у ног персонажа?"
    else
        local id, revision
        if action == "convert" then
            id, form, revision = (groupArgs or args):match("^(%d+) +(%l+) +(%d+)$")
        else
            id, revision = args:match("^(%d+) +(%d+)$")
        end
        if not ValidID(id) or not ValidID(revision, MAX_UINT64) or (form and form ~= "go" and form ~= "decor") then
            local syntax = action == "convert" and "<ID> <go|decor> <ревизия> [group]" or "<ID> <ревизия>"
            return ns.PrintError("Введите /nnplot " .. action .. " " .. syntax .. ". ID размещения и ревизию покажут /nnplot near и /nnplot info <ID>.")
        end
        command = command .. id .. (form and " " .. form or "") .. " " .. revision
        if action == "duplicate" then question = "Поставить у ног такой же декор с тем же поворотом и масштабом, без окраски и связей?"
        elseif action == "store" then question = "Списать служебный декор " .. id .. " без возврата на склад? Снятие главной опоры разорвёт связи всей группы. Остальные предметы останутся на месте."
        elseif action == "return" then question = "Снять предмет и вернуть его на личный склад в виде декора? Снятие главной опоры разорвёт связи всей группы."
        elseif action == "bring" then question = "Переместить свой GO к персонажу?"
        elseif form == "go" then question = "Заменить декор постоянным GO с собственным GUID спавна?"
        else question = "Вернуть декор на текущее место GO? Связанный постоянный спавн будет удалён." end
    end
    local groupForm = groupArgs and (form or "decor")
    if groupArgs then
        local reason = P.GroupConversionBlock(groupForm)
        if reason then return ns.PrintError(reason) end
        command = command .. " group"
        question = form == "go"
            and "Преобразовать всю группу декора в группу GO? Каждый предмет получит отдельный GUID спавна."
            or "Заменить всю группу GO декором? Все спавны этой группы будут удалены. Расстановка и связи сохранятся."
    end
    if not confirmed and (fromLink or action == "store") then
        if build then
            if shelf.mode == "service" then
                question = question .. " Служебное размещение не расходует личный склад."
            elseif action == "duplicate" then
                question = question .. " С личного склада будет взят один экземпляр без окраски."
            else
                question = question .. " С личного склада будет взят один экземпляр."
            end
        end
        return ConfirmPlotAction(command, question, groupForm, function()
            if isCurrent and not isCurrent() then
                return ns.PrintError("Выбор изменился. Проверьте предмет и повторите действие.")
            end
            RunPlotAction(action, args, false, nil, true)
        end)
    end
    if not ns.RunGmCommand(command) then return end
    if form == "go" then
        if shelf.mode == "personal" then ns.Print("В форме GO цвета сохраняются, но могут не отображаться.") end
    elseif action == "editgo" then
        ns.Print("После подтверждения сервера откройте /nnplot. Сеанс завершится после перемещения, поворота или смены масштаба GO (от 0,1 до 3). Отмена - /nnplot endgo.")
    end
end

local function RunLinkAction(action, args)
    if not activePlot or not SameHouse(activePlot) then
        local shelf = action == "near" and CurrentShelf()
        if not shelf or shelf.mode == "denied" then return ns.PrintError("Откройте редактор участка через /nnplot.") end
    end
    if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Дождитесь окончания боя.") end
    if action == "near" then
        if args ~= "" and (not ValidID(args) or tonumber(args) > 100) then return ns.PrintError("Укажите радиус от 1 до 100.") end
        return ns.RunGmCommand(".gdecor near" .. (args ~= "" and " " .. args or ""))
    end
    local count = QuotaFor(activePlot.map)
    if not count or not count.groups then return ns.PrintError("Группировка недоступна. Проверьте /nnplot status.") end
    local item, parent
    if args == "" then
        local guid, id = SelectedPlacement()
        if not guid then
            return ns.PrintError("Выберите размещённый предмет или найдите его ID через /nnplot near.")
        end
        if action == "support" then
            activePlot.support = guid
            return ns.Print("Выбрана опора #" .. id .. ". Выберите другой предмет и введите /nnplot attach.")
        end
        item = guid
        if action == "attach" then parent = activePlot.support end
    elseif action == "attach" then
        item, parent = args:match("^(%d+) +(%d+)$")
        if not ValidID(item) or not ValidID(parent) then return ns.PrintError("Введите /nnplot attach <ID предмета> <ID опоры>.") end
    elseif action ~= "support" and ValidID(args) then
        item = args
    else
        return ns.PrintError("Проверьте аргументы команды. Справка - /nnplot help.")
    end
    if action == "attach" and (not parent or parent == item) then
        return ns.PrintError("Выберите отдельную опору через /nnplot support.")
    end
    ns.RunGmCommand(".gdecor " .. action .. " " .. item .. (parent and " " .. parent or ""))
end

function P.WorldDecorCommand(text, fromLink, isCurrent)
    local action, args = text:match("^(%S+) *(.*)$")
    if action == "tools" then
        OpenGroupTools(args)
        return true
    end
    if action == "convert" or action == "fromgo" or action == "return" or action == "bring" or action == "editgo" or action == "endgo"
        or action == "add" or action == "duplicate" or action == "store" then
        RunPlotAction(action, args, fromLink, isCurrent)
        return true
    end
    if action ~= "near" and action ~= "group" and action ~= "support" and action ~= "attach" and action ~= "detach" then return false end
    RunLinkAction(action, args)
    return true
end

-- Flags change while dragging, often before a placement reaches the server.
-- Keep only this selection and the last result in the current editor request.
local function RecordPlacement(plot, action, value, detail, isNew, preview)
    if action == "select" then
        -- Selection can clear before the placement reply arrives.
        plot.selected = value == true and not (issecretvalue and issecretvalue(detail)) and detail == 1
        plot.preview = (issecretvalue and issecretvalue(isNew)) or isNew == true
        if plot.selected then
            local info = SelectedDecor()
            plot.flags, plot.decorID = nil, info and Show(info.decorID)
        end
    elseif action == "flags" then
        -- Both target enums use 1 for Decor. Ignore dragging the house itself.
        if value ~= 1 or (issecretvalue and issecretvalue(detail)) or type(detail) ~= "number" then return end
        plot.selected, plot.flags = true, detail
        if not plot.decorID then
            local info = SelectedDecor()
            if info then plot.decorID = Show(info.decorID) end
        end
    elseif action == "failure" or action == "success" then
        if issecretvalue and issecretvalue(preview) then return end
        local info = SelectedDecor()
        local result = action == "failure" and Result(value) or (preview and "предпросмотр" or "успешно")
        plot.last = ("Последнее действие с декором - %s. ID модели - %s. Флаги - %s."):format(
            result, info and Show(info.decorID) or Show(plot.decorID), Show(plot.flags))
        if action == "failure" and quota and quota.shelf and SameHouse(plot) then
            -- PLACE_FAILURE also reports rejected moves and carries no gesture ID.
            local count = QuotaFor(plot.map)
            if not count then return end
            local hint = value == (Enum.HousingResult.InvalidInteraction or 58)
                and "Проверьте опору и границы участка для всех прикреплённых предметов."
                or StockHint(count)
            ns.PrintError("Действие с декором отклонено. " .. result .. ". " .. hint)
        end
    end
end

-- Enum.HousingDecorPlacementRestriction, in bit order.
local restrictions = { "слишком далеко", "вне границ комнаты", "вне границ участка",
    "вложенный предмет вне границ", "неверная цель", "коллизия", "пересечение света" }
local function PlacementStatus(plot)
    local info = plot.selected ~= false and SelectedDecor()
    if info or plot.selected then
        local labels = {}
        for i, label in ipairs(restrictions) do
            if plot.flags and math.floor(plot.flags / 2^(i-1)) % 2 == 1 then labels[#labels+1] = label end
        end
        local _, id = SelectedPlacement()
        ns.Print(("ID размещения - %s. ID модели - %s. Снаружи - %s. Флаги - %s%s."):format(
            Show(id), info and Show(info.decorID) or Show(plot.decorID), Show(info and info.isAllowedOutdoors), Show(plot.flags),
            #labels > 0 and " (" .. table.concat(labels, ", ") .. ")" or ""))
        local dyes = info and P.WorldDecorDyeText and P.WorldDecorDyeText(info)
        if dyes then ns.Print(dyes) end
    end
    if plot.last then ns.Print(plot.last) end
    if not UnitPosition then return end
    local ok, x, y, z, map = pcall(UnitPosition, "player")
    if not ok or (issecretvalue and (issecretvalue(x) or issecretvalue(y) or issecretvalue(z))) then return end
    if type(x) == "number" and type(y) == "number" and type(z) == "number" then
        ns.Print(("Персонаж на карте %s. X %.3f, Y %.3f, Z %.3f."):format(Show(map), x, y, z))
    end
end

function P.WorldEditorStatus()
    if GuestPanel.Active() then return P.EditorStatus() end
    local map, guid, inside, _, info = Identity()
    if type(info) ~= "table" then info = {} end
    local state = PlotState()
    local ok, reason = WorldPlot(map, inside, state)
    local basic = Enum and Enum.HouseEditorMode and Enum.HouseEditorMode.BasicDecor
    ns.Print(("Карта %s (%s). Инстанс - %s. Настройка мира - %s. Район - %s. В доме - %s."):format(
        Show(map), Show(state.kind), Show(state.instance), Show(state.enabled), Show(state.neighborhood), Show(inside)))
    ns.Print(("На участке - %s. Свой участок - %s. Свой дом или участок - %s."):format(
        Show(state.onPlot), Show(state.ownPlot), Show(state.ownEither)))
    -- HouseInfo can outlive a plot exit. Show its identifiers only as diagnostics.
    ns.Print(("ID участка - %s. GUID дома - %s. GUID района дома - %s. Текущий район - %s."):format(
        Show(info.plotID), Show(guid), Show(info.neighborhoodGUID), Show(Read(C_Housing, "GetCurrentNeighborhoodGUID"))))
    ns.Print(("Статус получен - %s. Редактор - %s. Расстановка - %s. Режим - %s. Бюджет веса - %s."):format(
        Show(Read(C_HouseEditor, "IsHouseEditorStatusAvailable")), Result(Read(C_HouseEditor, "GetHouseEditorAvailability")),
        Result(basic and Read(C_HouseEditor, "GetHouseEditorModeAvailability", basic)),
        Show(Read(C_HouseEditor, "GetActiveHouseEditorMode")), Show(Read(C_HousingDecor, "GetMaxPlacementBudget"))))
    if not ok then return ns.Print(reason) end
    local count = QuotaFor(map)
    if count then
        local mode = count.shelf and count.shelf.mode
        if mode ~= "denied" then
            local label = mode == "service" and "Служебные размещения" or "Предметы аккаунта"
            ns.Print(("%s на карте %d - %d / %d."):format(label, count.map, count.used, count.limit))
        end
        if count.shelf then ns.Print(StockHint(count)) end
        local batch = count.modelResult
        if mode == "service" and batch then
            local decor = Enum and Enum.HousingCatalogEntryType and Enum.HousingCatalogEntryType.Decor
            local recognized
            if decor and C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByRecordID then
                recognized = type(Read(C_HousingCatalog, "GetCatalogEntryInfoByRecordID", decor, batch.first)) == "table"
            end
            ns.Print(("Моделей GO от сервера - %s. Первый ID - %s. Клиент распознал модель - %s."):format(
                batch.size, batch.first, Show(recognized)))
        end
    else
        ns.Print("Лимит карты ещё не получен. Обновить данные - .gdecor edit.")
    end
    ns.Print("Группировка - " .. (count and count.groups == true and "доступна" or
        (count and count.groups == false and "выключена" or "нет подтверждения сервера")) .. ". ID размещений - /nnplot near.")
    if count and count.groups then
        ns.Print("Связи - /nnplot group [ID]. Опора - /nnplot support. Привязать - /nnplot attach. Отвязать - /nnplot detach [ID].")
        if P.GroupToolsContext() then ns.Print("Шаблоны и действия со всей группой - /nnplot tools [ID].") end
    end
    if activePlot and map == activePlot.map and (not activePlot.guid or guid == activePlot.guid) then
        PlacementStatus(activePlot)
    end
end

Finish = function()
    local wasActive = activePlot ~= nil
    if activePlot or (pending and pending.plot) then lastPlot = true end
    -- Closing the editor cancels an unacknowledged batch on the server.
    -- The same plot serial and the text field can survive that transition.
    if activePlot and quota and quota.sentModelQuery and quota.sentModelQuery ~= "" then
        quota.repeatModelQuery = not quota.modelResult or quota.modelResult.retry ~= false
    end
    pending, activePlot = nil, nil
    if wasActive then RefreshStockView() end
    RefreshGroupTools()
    RestoreTotal()
    listener:UnregisterAllEvents()
end

local function LeavePlot(request)
    Finish()
    local map, _, inside = Identity()
    if map == request.map and inside == false then Read(C_HouseEditor, "LeaveHouseEditor") end
end

function P.CloseWorldEditor()
    local request = activePlot or (pending and pending.plot and pending)
    if not request or not SameHouse(request) then return ns.Print("Редактор участка не открыт.") end
    if pending then
        pending.cancelled = true
        return
    end
    -- Preserve the native confirmation when the player has preview decor.
    if HousingFramesUtil and HousingFramesUtil.LeaveHouseEditor then
        HousingFramesUtil.LeaveHouseEditor()
    else
        Read(C_HouseEditor, "LeaveHouseEditor")
    end
end

function P.CancelEditor()
    if not pending or pending.pilot then return end
    local waiting = pending.phase == "visit"
    Finish()
    if waiting then P.Cancel("editor") end
end

local function Fail(message)
    local refresh = pending.phase == "native" and not pending.pilot and not pending.guest and SameHouse(pending)
    Finish()
    ns.PrintError(message)
    if refresh then P.Send("visit") end
end

-- Blizzard rebuilds the bar on every OnShow. Only hide Layout for this WMO,
-- after the confirmed switch, without replacing mixins or key bindings.
local function HideLayout(request)
    if request.map ~= 5001 or not HouseEditorFrame then return end
    C_Timer.After(0, function()
        if (InCombatLockdown and InCombatLockdown()) or not SameHouse(request) then return end
        local bar = HouseEditorFrame and HouseEditorFrame.ModeBar
        local button = bar and bar.LayoutModeButton
        if button and button:IsShown() then
            button:Hide()
            bar:Layout()
        end
    end)
end

-- Blizzard rebuilds the hints on selection and reopens storage on deselect.
-- Leave its scripts, binding contexts, collapsed state and movement overlay intact.
do
    local watcher, hint, session
    local events = {
        "HOUSE_EDITOR_MODE_CHANGED", "HOUSE_EDITOR_MODE_CHANGE_FAILURE", "HOUSE_EDITOR_AVAILABILITY_CHANGED", "HOUSE_INFO_UPDATED",
        "HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED", "HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED",
        "HOUSING_BASIC_MODE_HOVERED_TARGET_CHANGED", "HOUSING_EXPERT_MODE_HOVERED_TARGET_CHANGED",
        "HOUSING_DECOR_PRECISION_SUBMODE_CHANGED", "HOUSING_DECOR_PRECISION_MANIPULATION_STATUS_CHANGED",
        "PLAYER_LEAVING_WORLD", "PLAYER_REGEN_ENABLED", "ADDON_LOADED",
    }

    local function Translate()
        local translate = Enum.HousingPrecisionSubmode and Enum.HousingPrecisionSubmode.Translate
        if translate == nil or Read(C_HousingExpertMode, "GetPrecisionSubmode") == translate then return end
        local limit = Read(C_HousingExpertMode, "GetPrecisionSubmodeRestriction", translate)
        if limit == nil or (Enum.HousingExpertSubmodeRestriction and limit == Enum.HousingExpertSubmodeRestriction.None) then
            Read(C_HousingExpertMode, "SetPrecisionSubmode", translate)
        end
    end

    local function Safe(frame)
        return frame and not (frame.IsForbidden and frame:IsForbidden())
            and not (frame.IsProtected and frame:IsProtected())
    end

    function GuestPanel.Active()
        return session and not session.closing and SameHouse(session.visit) and IsEditorVisitor()
            and DecorMode(Read(C_HouseEditor, "GetActiveHouseEditorMode"))
    end

    -- High-bit decor counters are hex strings. Even adjacent counters above
    -- 2^53 must remain distinct, including on Lua 5.1.
    local function DecorKey(guid)
        if not guid then return end
        local realm, entry, hex = guid:match("^Housing%-1%-(%d+)%-([1-9]%d*)%-([1-9a-fA-F][0-9a-fA-F]*)$")
        if realm and (realm == "0" or ValidID(realm, "65535")) and ValidID(entry, "4294967295") and #hex <= 16 then
            return "Housing-1-" .. realm .. "-" .. entry .. "-" .. hex:upper()
        end
    end

    local function Denied(visit, info)
        local list = visit.rights
        if not list then return info.locked == true end
        return not list.ready or not list.byGuid[DecorKey(info.guid)]
    end

    -- Read only the active mode. The shared getter can still refer to the
    -- previous selection. Opaque handles are comparable within this visit.
    local function Selection(mode, hovered)
        local api = C_HousingBasicMode
        if mode == Enum.HouseEditorMode.ExpertDecor then api = C_HousingExpertMode end
        local selected = Read(api, hovered and "IsHoveringDecor" or "IsDecorSelected")
        if selected ~= true then return nil, selected end
        local info = Read(api, hovered and "GetHoveredDecorInfo" or "GetSelectedDecorInfo")
        if not ReadableControl(info) then return {}, true end
        local guid, locked, id = info.decorGUID, info.isLocked, info.decorID
        if (issecretvalue and issecretvalue(guid)) or type(guid) ~= "string" or #guid > 96
            or not guid:match("^[%w%-_]+$") then guid = nil end
        if (issecretvalue and issecretvalue(locked)) or type(locked) ~= "boolean" then locked = nil end
        if (issecretvalue and issecretvalue(id)) or type(id) ~= "number" then id = nil end
        return {guid=guid, locked=locked, id=id, mode=mode, api=api}, true
    end

    local function AccessText(state, mode, last)
        local list = state.visit.rights
        if list and not list.ready then return "Выбор закрыт до обновления списка" end
        if list and list.count == 0 then return "Выбор запрещён" end
        local info = Selection(mode) or Selection(mode, true) or (last and state.lastLocked)
        if list and not info then return "Наведите курсор на предмет" end
        if not info or not info.guid or (not list and info.locked == nil) then return "Нет данных о выборе" end
        return Denied(state.visit, info) and "Выбор запрещён" or "Выбор разрешён"
    end

    function GuestPanel.Status(mode)
        local list = session.visit.rights
        local count = not list and "не передан" or (list.ready and tostring(list.count) or "обновляется")
        ns.Print(AccessText(session, mode, true) .. ". Список разрешений - " .. count .. ".")
    end

    local function ActiveVisitor(state)
        local visitor = Enum.HouseEditorPlayerType and Enum.HouseEditorPlayerType.Visitor
        return session == state and visitor and Read(C_HouseEditor, "GetHouseEditorPlayerType") == visitor
            and Read(C_HouseEditor, "IsHouseEditorActive") == true
    end

    -- Let the native selection handlers finish before issuing the same cancel
    -- as Escape. A later selection event supersedes this attempt, even on A -> B -> A.
    local function CheckLock(state, mode, child, pending)
        if not pending or pending.mode ~= mode or not pending.guid or not GuestPanel.Active() or not ActiveVisitor(state)
            or Read(state.editor, "GetActiveModeFrame", state.editor) ~= child
            or Read(C_HousingDecor, "IsPreviewState") ~= false then return end
        local current = Selection(mode)
        if not current or current.guid ~= pending.guid or current.id ~= pending.id then return end
        local api = current.api
        if Read(api, "IsHouseExteriorSelected") ~= false
            or (mode == Enum.HouseEditorMode.BasicDecor and Read(api, "IsPlacingNewDecor") ~= false) then return end
        if mode == Enum.HouseEditorMode.ExpertDecor then
            local moving = child.isManipulating
            -- A revoked grant also cancels an in-progress translation, just
            -- like Escape. Never interrupt a drag using only the legacy flag.
            if (issecretvalue and issecretvalue(moving)) or (moving and not state.visit.rights) then return end
        end
        if not Denied(state.visit, current) then return end
        state.lastLocked = current
        if not pcall(api.CancelActiveEditing) then
            ns.PrintError("Предмет заблокирован. Нажмите Esc, чтобы снять выделение.")
        end
    end

    local function Hide(frame, restore)
        if not Safe(frame) or not frame:IsShown() then return false end
        if restore then session.hidden[frame] = true end
        frame:Hide()
        return true
    end

    local function Trim(bar, names, instructions)
        if not Safe(bar) then return end
        local changed = false
        for _, name in ipairs(names) do
            if Hide(bar[name], not instructions) then changed = true end
        end
        if changed then
            if instructions then bar:UpdateLayout() else bar:Layout() end
        end
    end

    function GuestPanel.Stop()
        if not session then return end
        if InCombatLockdown and InCombatLockdown() then
            session.closing = true
            return
        end
        local old = session
        session = nil
        watcher:UnregisterAllEvents()
        if hint then hint:Hide() end
        -- Basic/Expert OnShow restore selection-dependent hints, storage and list.
        -- Persistent controls need their original visibility even on the next map.
        for frame in pairs(old.hidden) do
            if Safe(frame) then frame:Show() end
        end
        local editor = old.editor
        if not Safe(editor) then return end
        if Safe(editor.ModeBar) then editor.ModeBar:Layout() end
        local bar = editor.ExpertDecorModeFrame and editor.ExpertDecorModeFrame.SubmodeBar
        if Safe(bar) then bar:Layout() end
    end

    local function RecoveryFailed(state)
        if session ~= state or state.recovery ~= "requested" then return end
        state.recovery = "failed"
        ns.PrintError("Гостю доступно только перемещение. Выберите обычный или расширенный режим либо выйдите из редактора.")
    end

    -- Keyboard shortcuts bypass hidden buttons. Return at most once until an
    -- allowed mode is really visible, even if the native call fires events inline.
    local function RestoreGuestMode(state)
        if state.closing or state.recovery or pending or not ActiveVisitor(state) then return end
        local target, success = state.lastMode, Enum.HousingResult and Enum.HousingResult.Success
        if not DecorMode(target) or success == nil then return end
        state.recovery = "requested"
        if Read(C_HouseEditor, "GetHouseEditorAvailability") ~= success
            or Read(C_HouseEditor, "GetHouseEditorModeAvailability", target) ~= success
            or (HousingFramesUtil and HousingFramesUtil.IsHouseEditorModeAvailable
                and not Read(HousingFramesUtil, "IsHouseEditorModeAvailable", target))
            or Read(C_HouseEditor, "ActivateHouseEditorMode", target) ~= success then
            RecoveryFailed(state)
        end
    end

    local function Refresh(state)
        if session ~= state then return end
        local pendingLock, recheck = state.pendingLock, state.recheck
        state.queued, state.pendingLock, state.recheck = nil, nil, nil
        if InCombatLockdown and InCombatLockdown() then return end
        local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
        local editor = HouseEditorFrame
        if state.closing or not SameHouse(state.visit) or not IsEditorVisitor() or mode == (Enum.HouseEditorMode.None or 0)
            or (state.editor and state.editor ~= editor) then return GuestPanel.Stop() end
        if type(mode) ~= "number" or mode <= 0 or not Safe(editor) or not editor:IsShown() then return end
        state.editor = editor
        local expert = mode == Enum.HouseEditorMode.ExpertDecor
        local child
        if DecorMode(mode) then
            child = editor[expert and "ExpertDecorModeFrame" or "BasicDecorModeFrame"]
            if not Safe(child) or not child:IsShown() then return end
            state.lastMode, state.recovery = mode, nil
            if recheck and not pendingLock then pendingLock = Selection(mode) end
            CheckLock(state, mode, child, pendingLock)
            if session ~= state or state.closing then return end
        end
        Trim(editor.ModeBar, {"LayoutModeButton", "CleanupModeButton", "CustomizeModeButton", "ExteriorCustomizationModeButton"})
        Hide(editor.StoragePanel)
        Hide(editor.StorageButton)
        if not child then return RestoreGuestMode(state) end
        Hide(child.DecorCount, true)
        Hide(child.PetCount, true)
        if expert then
            Trim(child.SubmodeBar, {"ResetButton", "RotateSubmodeButton", "ScaleSubmodeButton"})
            Hide(child.PlacedDecorList)
            Hide(child.PlacedDecorListButton)
            if state.translate then
                state.translate = nil
                Translate()
            end
        end
        Trim(child.Instructions, {
            "RemoveInstruction", "RotateLeftInstruction", "RotateRightInstruction", "RotateChangeSelectedAxisInstruction",
            "RotateSnapInstruction", "ScaleUpInstruction", "ScaleDownInstruction", "ScaleSnapInstruction",
            "ResetInstruction", "ResetAllInstruction",
        }, true)
        if not hint or hint:GetParent() ~= editor then
            hint = editor:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
            hint:SetPoint("TOPRIGHT", editor, "TOPRIGHT", -40, -40)
            hint:SetJustifyH("RIGHT")
        end
        local access = state.visit.rights and AccessText(state, mode) or "Список вещей"
        hint:SetText("В гостях - только перемещение\n|cffffffff" .. access .. " - /nnhome moves|r")
        hint:Show()
    end

    local function Queue(_, event, value, targetType, preview)
        local state = session
        if not state then return end
        local basic = event == "HOUSING_BASIC_MODE_SELECTED_TARGET_CHANGED"
        local expert = event == "HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED"
        if basic or expert or event == "HOUSE_EDITOR_MODE_CHANGED" then
            state.pendingLock, state.recheck = nil, nil
        end
        if issecretvalue and issecretvalue(value) then return end
        if event == "PLAYER_LEAVING_WORLD" or state.closing
            or (event == "HOUSE_EDITOR_MODE_CHANGED" and value == (Enum.HouseEditorMode.None or 0)) then return GuestPanel.Stop() end
        if event == "HOUSE_EDITOR_MODE_CHANGE_FAILURE" then return RecoveryFailed(state) end
        if event == "ADDON_LOADED" and value ~= "Blizzard_HouseEditor" then return end
        if event == "rights" or event == "HOUSE_EDITOR_MODE_CHANGED" or ((basic or expert) and value == true)
            or event == "HOUSING_BASIC_MODE_HOVERED_TARGET_CHANGED" or event == "HOUSING_EXPERT_MODE_HOVERED_TARGET_CHANGED" then
            state.lastLocked = nil
        end
        if (basic or expert) and value == true and not (InCombatLockdown and InCombatLockdown())
            and not (issecretvalue and (issecretvalue(targetType) or issecretvalue(preview))) then
            local mode = basic and Enum.HouseEditorMode.BasicDecor or Enum.HouseEditorMode.ExpertDecor
            local types = Enum[basic and "HousingBasicModeTargetType" or "HousingExpertModeTargetType"]
            if types and types.Decor and targetType == types.Decor and (expert or preview == false)
                and Read(C_HouseEditor, "GetActiveHouseEditorMode") == mode and GuestPanel.Active() then
                local info = Selection(mode)
                if info and info.guid then
                    if Denied(state.visit, info) then state.pendingLock = info end
                elseif state.visit.rights then
                    -- Some native handlers publish the selected GUID after the event.
                    state.recheck = true
                end
            end
        end
        if state.visit.rights and (event == "rights" or event == "HOUSE_EDITOR_MODE_CHANGED" or event == "PLAYER_REGEN_ENABLED"
            or event == "HOUSING_DECOR_PRECISION_MANIPULATION_STATUS_CHANGED") then
            state.recheck = true
        end
        if event == "HOUSE_EDITOR_MODE_CHANGED" or event == "HOUSING_DECOR_PRECISION_SUBMODE_CHANGED" then
            state.translate = true
        end
        if state.queued or (InCombatLockdown and InCombatLockdown()) then return end
        state.queued = true
        C_Timer.After(0, function() Refresh(state) end)
    end

    -- NN_HGEDIT shares one request across admission, native mode changes and
    -- subsequent grant updates. Retire the previous list at the header, not
    -- after the last packet. A partial batch can never authorize a selection.
    function GuestPanel.BeginList(request)
        request.rights = {id=request.requestId, generation="0"}
        local current = session and session.visit
        if current and current.guid == request.guid and current.serverGuid == request.serverGuid
            and current.player == request.player and SameHouse(current) then
            current.rights = request.rights
            Queue(nil, "rights")
        end
    end

    local function FillList(list, first, payload)
        if not list.count or not ValidID(first, "1000") then return false end
        local index = tonumber(first)
        for value in (payload .. "|"):gmatch("([^|]*)|") do
            local key = DecorKey(value)
            if not key or index > list.count then return false end
            if list.byIndex[index] ~= key then
                if list.byIndex[index] or list.byGuid[key] then return false end
                list.byIndex[index], list.byGuid[key] = key, true
                list.received = list.received + 1
            end
            index = index + 1
        end
        return true
    end

    function GuestPanel.Receive(request, body)
        local kind, id, generation, number, payload = body:match("^([23])|([1-9]%d*)|([1-9]%d*)|(%d+)|(.+)$")
        if not kind or not ValidID(generation, MAX_UINT64) then return end
        local visit = request and request.guest and request.rights and request.rights.id == id and request
            or (session and not session.closing and session.visit)
        local list = visit and visit.rights
        if not list or list.id ~= id or not SameHouse(visit) or LessUnsigned(generation, list.generation)
            or (kind == "2" and payload ~= visit.serverGuid) then return end
        local fresh = generation ~= list.generation
        if fresh then
            list.generation, list.ready, list.invalid = generation, false, false
            list.byIndex, list.byGuid, list.count, list.received = {}, {}, nil, 0
        elseif list.invalid then return end
        if kind == "2" then
            if number ~= "0" and not ValidID(number, "1000") then
                list.invalid = true
            elseif list.count and list.count ~= tonumber(number) then
                list.invalid = true
            else
                list.count = tonumber(number)
            end
        elseif not FillList(list, number, payload) then
            list.invalid = true
        end
        local ready = not list.invalid and list.received == list.count
        if fresh or ready ~= list.ready then
            list.ready = ready
            if session and session.visit.rights == list then Queue(nil, "rights") end
        end
        return visit == request and ready and list.count > 0
    end

    function GuestPanel.Start(request)
        if request.mode == Enum.HouseEditorMode.ExpertDecor then Translate() end
        GuestPanel.Stop()
        if not HouseEditorFrame and not EventRegistry then return end
        session = {visit=request, hidden={}, lastMode=request.mode}
        if not watcher then
            watcher = CreateFrame("Frame")
            watcher:SetScript("OnEvent", Queue)
        end
        for _, event in ipairs(events) do watcher:RegisterEvent(event) end
        Queue(nil, "rights")
    end

    function GuestPanel.Visit(data)
        local visit = session and session.visit
        if not visit or data.ok ~= "1" then return end
        if data.op == "leave" or (data.op == "visit" and (data.canMove ~= "1" or data.preview ~= "0"
            or data.canEdit ~= "0" or data.houseGuid ~= visit.serverGuid or data.mapId ~= tostring(visit.map)
            or (visit.visitId and data.visitId ~= visit.visitId) or (visit.propertyId and data.propertyId ~= visit.propertyId)
            or (visit.unitId and data.unitId ~= visit.unitId))) then
            GuestPanel.Stop()
        end
    end

    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("HouseEditor.StateUpdated", function(_, active)
            if active then Queue() else GuestPanel.Stop() end
        end, GuestPanel)
    end
end

local function TrackPlot(request)
    activePlot, pending = request, nil
    QueueEditorPanel(request.mode)
    local count = QuotaFor(request.map)
    local hint = StockHint(count)
    if hint and count.announced ~= count.shelf.mode then
        count.announced = count.shelf.mode
        local panel = ns.WorldWorkshopLink and (" " .. ns.WorldWorkshopLink()) or ""
        ns.Print(hint .. " Выход - /nnplot off." .. panel)
    elseif not hint and not request.observed then
        ns.Print("Расстановка в мире включена. Декор останется за вашим персонажем. Выход - /nnplot off.")
    end
    ReportMode()
    QueueStorageUpdate()
    for event in pairs(placementEvents) do listener:RegisterEvent(event) end
    listener:RegisterEvent("HOUSING_DECOR_REMOVED")
    listener:RegisterEvent("HOUSING_DECOR_PRECISION_MANIPULATION_EVENT")
    listener:RegisterEvent("HOUSING_DECOR_PRECISION_MANIPULATION_STATUS_CHANGED")
    listener:RegisterEvent("HOUSING_DECOR_PRECISION_SUBMODE_CHANGED")
end

local Activate
local function Activated(request)
    if request.plot then
        if request.cancelled or not SameHouse(request) then return LeavePlot(request) end
        TrackPlot(request)
        if request.onActivated then request.onActivated() end
        return
    end
    if not SameHouse(request) then return Fail("Дом изменился. Откройте редактор заново.") end
    if request.guest and (not IsEditorVisitor() or (InCombatLockdown and InCombatLockdown())) then
        return Fail("Гостевой режим недоступен. Проверьте /nnhome status.")
    end
    if request.rights and (not request.rights.ready or request.rights.count == 0) then
        return Fail("Список разрешений изменился. Проверьте /nnhome moves.")
    end
    -- Both tools use DECOR on the server. An arriving Basic mode update can
    -- follow the requested Expert event. Check the settled client state first.
    if request.guest and (HouseEditorFrame or C_HouseEditor.IsHouseEditorActive) and request.phase ~= "confirm" then
        request.phase = "confirm"
        return C_Timer.After(0.15, function()
            if pending ~= request then return end
            local mode = Read(C_HouseEditor, "GetActiveHouseEditorMode")
            if not SameHouse(request) or not IsEditorVisitor() or (InCombatLockdown and InCombatLockdown()) then
                return Fail("Гостевой режим недоступен. Проверьте /nnhome status.")
            end
            local child = Read(HouseEditorFrame, "GetActiveModeFrame", HouseEditorFrame)
            local visibleMode = Read(child, "GetModeType", child)
            if mode == request.mode and (not visibleMode or visibleMode == mode) then return Activated(request) end
            if not request.retried and mode == Enum.HouseEditorMode.BasicDecor
                and request.mode == Enum.HouseEditorMode.ExpertDecor then
                request.retried, request.phase = true, "permissions"
                return Activate(request)
            end
            Fail("Клиент не подтвердил выбранный режим. Проверьте /nnhome status.")
        end)
    end
    Finish()
    if request.guest then
        GuestPanel.Start(request)
        local title = request.mode == Enum.HouseEditorMode.ExpertDecor and "расширенный" or "обычный"
        ns.Print("Гостевой редактор открыт (" .. title .. "). Можно только перемещать вещи из /nnhome moves. Поворот и размер сохраняются.")
    else
        HideLayout(request)
        ns.Print("Клиент подтвердил режим " .. (request.layout and "планировки." or "расстановки декора."))
    end
    if type(request.onActivated) == "function" then request.onActivated() end
end

local function OnEvent(_, event, value, detail, isNew, preview)
    if issecretvalue and issecretvalue(value) then return end
    if event == "PLAYER_LEAVING_WORLD" then
        panelCheck = nil
        quota, previewHouse, opaqueCard = nil, nil, nil
        RefreshGroupTools()
    elseif event == "HOUSE_EDITOR_MODE_CHANGED" then
        panelCheck = nil
        QueueEditorPanel(value)
    end
    if event == "UNIT_AURA" and (value ~= "player" or ns.WorldSettingsActive()) then return end
    local plotLost = event == "HOUSE_PLOT_EXITED" or event == "UNIT_AURA"
    if event == "PLAYER_ENTERING_WORLD" or plotLost or event == "HOUSE_EDITOR_MODE_CHANGED"
        or event == "HOUSE_EDITOR_MODE_CHANGE_FAILURE" then
        if (activePlot or (pending and pending.plot)) and DropTransferredPlot(Identity()) then return end
    end
    if activePlot then
        if event == "ADDON_LOADED" and value == "Blizzard_HouseEditor" then
            return QueueStorageUpdate()
        end
        if plotLost then
            quota = nil
            return LeavePlot(activePlot)
        end
        if quota and quota.lock and (event == "HOUSING_DECOR_PRECISION_SUBMODE_CHANGED"
            or event == "HOUSE_EDITOR_MODE_CHANGED"
            or (event == "HOUSING_DECOR_REMOVED" and value == quota.lock.guid)) then
            quota.lock.scale = nil
        end
        if event == "HOUSING_DECOR_PRECISION_MANIPULATION_EVENT" then return ManipulatorEvent(value) end
        if event == "HOUSING_DECOR_PRECISION_MANIPULATION_STATUS_CHANGED" then
            if value == true then return BeginDrag() end
            if value == false then return EndDrag() end
            return
        end
        if placementEvents[event] then
            RecordPlacement(activePlot, placementEvents[event], value, detail, isNew, preview)
            if event == "HOUSING_EXPERT_MODE_SELECTED_TARGET_CHANGED" and quota then
                local guid, id = ExpertSelection()
                local lock = quota.lock
                -- A repeated notification for the same selection keeps its pending correction.
                if lock and lock.guid ~= guid then lock.scale = nil end
                -- A positive target event can precede its getter by one frame.
                if activePlot.selected and not guid then return end
                if quota.drag and quota.drag.guid ~= guid then EndDrag() end
                -- Keep the ticket watermark but require a new LOCK on reselection.
                if lock then
                    if not guid or (lock.guid and lock.guid ~= guid) or (id and lock.id ~= id) then
                        lock.retired = true
                    else
                        lock.guid = guid
                    end
                end
            end
            return
        end
        if event == "PLAYER_LEAVING_WORLD" then return Finish() end
        if event == "HOUSE_EDITOR_MODE_CHANGED" then
            local wasDecor = DecorMode(activePlot.mode)
            if activePlot.mode ~= value then EndDrag() end
            activePlot.mode = value
            ReportMode()
            if value == 0 then
                -- A reopened editor receives a new epoch even on the same plot.
                if quota then quota.closed, quota.reportedMode, quota.lock, quota.drag = true, nil, nil, nil end
                return Finish()
            end
            RefreshGroupTools()
            QueueModelSearch()
            -- Expert -> Basic reads the clicked entry on the next frame.
            if wasDecor ~= DecorMode(value) then RefreshStockView() end
        elseif event == "HOUSING_DECOR_REMOVED" and activePlot.support == value then
            ResetSupport()
        end
        return
    end
    if not pending then
        if event == "HOUSE_EDITOR_MODE_CHANGED" and ObservePlot then ObservePlot(value) end
        return
    end
    if pending.plot and plotLost then
        pending.cancelled = true
        return
    end
    if event == "PLAYER_LEAVING_WORLD" then
        if pending.pilot then Finish() else P.CancelEditor() end
        return
    end
    if pending.phase == "confirm" and event == "HOUSE_EDITOR_MODE_CHANGE_FAILURE" then
        return Fail("Редактор отклонил запрос. Код " .. Result(value))
    end
    if pending.phase ~= "native" then return end
    -- Native mode events carry no request ID. After a plot, confirm the
    -- destination's mode before accepting a delayed BasicDecor response.
    local failed = event == "HOUSE_EDITOR_MODE_CHANGE_FAILURE"
    if pending.afterPlot and (failed or (event == "HOUSE_EDITOR_MODE_CHANGED" and value == pending.mode)) then
        local request = pending
        return C_Timer.After(0, function()
            if pending ~= request or not SameHouse(request) then return end
            if Read(C_HouseEditor, "GetActiveHouseEditorMode") == request.mode then
                Activated(request)
            elseif failed then
                Fail("Редактор отклонил запрос. Код " .. Result(value))
            end
        end)
    end
    if failed then
        if pending.cancelled then return Finish() end
        Fail("Редактор отклонил запрос. Код " .. Result(value))
    elseif event == "HOUSE_EDITOR_MODE_CHANGED" and value == pending.mode then
        Activated(pending)
    end
end

local function WatchEditor(plot)
    if not listener then
        listener = CreateFrame("Frame")
        listener:SetScript("OnEvent", OnEvent)
    end
    if not ObservePlot then
        listener:RegisterEvent("PLAYER_LEAVING_WORLD")
        listener:RegisterEvent("HOUSE_EDITOR_MODE_CHANGED")
    end
    if plot then
        listener:RegisterEvent("PLAYER_ENTERING_WORLD")
        listener:RegisterUnitEvent("UNIT_AURA", "player")
        if not HouseEditorFrame then listener:RegisterEvent("ADDON_LOADED") end
        listener:RegisterEvent("HOUSE_PLOT_EXITED")
    end
end

-- Share the same event route for the native toolbar and explicit /nnplot.
-- Observing an already active editor never asks Blizzard to change modes.
if EventRegistry and EventRegistry.RegisterFrameEventAndCallback then
    ObservePlot = function(mode)
        local modes = Enum and Enum.HouseEditorMode
        if not quota or not mode or not modes or (mode ~= modes.BasicDecor and mode ~= modes.ExpertDecor)
            or (InCombatLockdown and InCombatLockdown()) then return end
        local map, guid, inside = Identity()
        if not QuotaFor(map) or not WorldPlot(map, inside) then return end
        WatchEditor(true)
        TrackPlot({ map = map, guid = guid, mode = mode, plot = true, observed = true })
    end
    EventRegistry:RegisterFrameEventAndCallback("HOUSE_EDITOR_MODE_CHANGED", function(_, mode)
        OnEvent(nil, "HOUSE_EDITOR_MODE_CHANGED", mode)
        if not (issecretvalue and issecretvalue(mode)) and mode == 0 and quota and quota.blueprints then
            C_Timer.After(0, RefreshGroupTools)
        end
    end, P)
    -- The plot capability may precede the native ownership acknowledgement,
    -- including while only a GM window is visible. Re-read after the event.
    local function PlotChanged()
        if quota and quota.blueprints then C_Timer.After(0, RefreshGroupTools) end
    end
    EventRegistry:RegisterFrameEventAndCallback("HOUSE_PLOT_ENTERED", PlotChanged, P)
    EventRegistry:RegisterFrameEventAndCallback("HOUSE_PLOT_EXITED", PlotChanged, P)
    EventRegistry:RegisterFrameEventAndCallback("PLAYER_LEAVING_WORLD", function()
        OnEvent(nil, "PLAYER_LEAVING_WORLD")
    end, P)
end

-- ActivateHouseEditorMode returns the initial status. It can dispatch the final event synchronously.
Activate = function(request)
    if not SameHouse(request) then return Fail("Дом изменился. Откройте редактор заново.") end
    if request.guest and InCombatLockdown and InCombatLockdown() then return Fail("Откройте редактор после боя.") end
    -- Guest permissions and the addon reply can reach the UI in different frames.
    local function Unavailable(reason)
        if not request.guest or request.retries >= 10 then return Fail(reason) end
        request.retries = request.retries + 1
        C_Timer.After(0.1, function()
            if pending == request and request.phase == "permissions" then Activate(request) end
        end)
    end
    local success = Enum and Enum.HousingResult and Enum.HousingResult.Success
    if not success or not Read(C_HouseEditor, "IsHouseEditorStatusAvailable") then
        return Unavailable(request.plot and "Статус участка ещё не получен. Проверьте /nnplot status."
            or "Статус редактора ещё не получен. Повторите после загрузки дома.")
    end
    if request.guest and not IsEditorVisitor() then
        return Unavailable("Клиент не подтвердил гостевой режим. Проверьте /nnhome status.")
    end
    if Read(C_HouseEditor, "GetActiveHouseEditorMode") == request.mode then
        -- After /reload an already running mode will not request storage again.
        if request.plot and not QuotaFor(request.map) and ns.RunGmCommand then ns.RunGmCommand(".gdecor edit") end
        if not request.plot then QueueEditorPanel(request.mode) end
        return Activated(request)
    end
    local editor = Read(C_HouseEditor, "GetHouseEditorAvailability")
    if editor ~= success then return Unavailable("Редактор недоступен. Код " .. Result(editor)) end
    local availability = Read(C_HouseEditor, "GetHouseEditorModeAvailability", request.mode)
    if availability ~= success then return Unavailable("Режим недоступен. Код " .. Result(availability)) end
    if HousingFramesUtil and HousingFramesUtil.IsHouseEditorModeAvailable
        and not Read(HousingFramesUtil, "IsHouseEditorModeAvailable", request.mode) then
        return Fail("Интерфейс Blizzard пока блокирует редактор. Проверьте обучение и предпросмотр.")
    end
    request.phase = "native"
    listener:RegisterEvent("HOUSE_EDITOR_MODE_CHANGE_FAILURE")
    -- EnterHouseEditor opens the default mode. Guests select Basic or Expert directly, without the owner toolbar.
    local result = Read(C_HouseEditor, "ActivateHouseEditorMode", request.mode)
    if pending ~= request then return end
    if result ~= success then return Fail("Запрос редактора отклонён. Код " .. Result(result)) end
    C_Timer.After(10, function()
        if pending ~= request then return end
        if request.plot and DropTransferredPlot(Identity()) then return end
        if request.cancelled then return Finish() end
        Fail(request.plot and "Клиент не подтвердил режим за 10 секунд. Проверьте /nnplot status."
            or "Клиент не подтвердил режим за 10 секунд. Проверьте состояние дома.")
    end)
end

local function Begin(mode, onActivated, plot, guest)
    local map, guid, inside, owned = Identity()
    DropTransferredPlot(map, guid, inside)
    if pending then return ns.Print("Дождитесь ответа редактора.") end
    if activePlot then
        if plot and QueueEditorPanel(activePlot.mode) then return end
        return ns.Print("Редактор участка уже открыт. Выход - /nnplot off.")
    end
    if plot then
        if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Откройте редактор после боя.") end
        local ok, reason = WorldPlot(map, inside)
        if not ok then return ns.PrintError(reason .. " Проверка - /nnplot status.") end
        local count = QuotaFor(map)
        if count and count.shelf and count.shelf.mode == "denied" then return ns.PrintError(StockHint(count)) end
    elseif guest then
        if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Откройте редактор после боя.") end
        if (map ~= 2783 and map ~= 5001) or inside ~= true or owned ~= false or not guid or previewHouse == guid then
            return ns.PrintError("Гостевой редактор доступен в чужом доме по приглашению, вне осмотра.")
        end
    elseif (map ~= 2783 and map ~= 5001) or not inside or not owned or not guid then
        return ns.PrintError("Клиент ещё не подтвердил вход в свой дом.")
    end
    if not guest and mode ~= nil and mode ~= "decor" and mode ~= "layout" then return ns.PrintError("Неизвестный режим.") end
    if mode == "layout" and map ~= 2783 then return ns.PrintError("На этой карте доступна только расстановка декора.") end
    local modes = Enum and Enum.HouseEditorMode
    local target = modes and modes[mode == "layout" and "Layout" or mode == "expert" and "ExpertDecor" or "BasicDecor"]
    if not target then return ns.PrintError("В клиенте недоступен этот режим редактора.") end
    WatchEditor(plot)
    pending = {map = map, guid = guid, mode = target, layout = mode == "layout", onActivated = onActivated, plot = plot, guest = guest}
    pending.afterPlot, lastPlot = not plot and lastPlot, nil
    return pending
end

function P.OpenWorldEditor(onActivated)
    local request = Begin("decor", onActivated, true)
    if not request then return end
    request.pilot = true
    Activate(request)
end

-- The pilot works with only Roleplay.Properties.Enable, even when the market is disabled.
-- Ownership and current visit are always enforced in the native packet handlers.
function P.OpenPilotEditor()
    local request = Begin("decor")
    if not request then return end
    request.pilot = true
    Activate(request)
end

local homeHelp = {
    stock = "/nnhome stock [страница] - свободный декор на личном складе и ID экземпляров.",
    place = "/nnhome place <ID экземпляра> - поставить декор у ног. Возьмите ID из /nnhome stock.",
    items = "/nnhome items [страница] - экземпляры, установленные в этом доме.",
    ["return"] = "/nnhome return <ID экземпляра> - вернуть декор на склад. Возьмите ID из /nnhome items.",
    allowmove = "/nnhome allowmove <ID экземпляра> <GUID персонажа> [минуты] - разрешить гостю двигать одну вещь из /nnhome items. Оба должны быть в одном доме с адресом. Срок от 1 до 10080 минут, по умолчанию 60.",
    denymove = "/nnhome denymove <ID экземпляра> <GUID персонажа> - отозвать разрешение на перемещение этой вещи. Доступ в дом настраивается отдельно.",
    moves = "/nnhome moves [страница] - разрешения в этом доме. Гость видит только свои и может узнать свой GUID даже без разрешений.",
    move = "/nnhome move <ID экземпляра> - в гостях переносит вещь из /nnhome moves к вашим ногам. Поворот и размер сохраняются.",
    edit = "/nnhome edit [basic|expert] - открыть гостевой редактор для вещей из /nnhome moves. По умолчанию режим basic, расширенный режим - expert.",
}

-- A millisecond seed keeps late replies from a previous /reload out of this visit.
local guestSequence = math.floor((Read(_G, "GetTime") or 0) * 1000)

function P.OpenGuestEditor(mode, onActivated, snapshot)
    if mode ~= nil and mode ~= "basic" and mode ~= "expert" then return ns.PrintError(homeHelp.edit) end
    if not ns.RegisterAddonPrefix or not ns.RunGmCommand then return ns.PrintError("Связь с редактором недоступна.") end
    local request = Begin(mode or "basic", onActivated, false, true)
    if not request then return end
    if snapshot then
        if snapshot.preview ~= "0" or snapshot.canEdit ~= "0" or snapshot.canMove ~= "1"
            or not BindVisitCard(request, snapshot) then
            return Fail("Проверьте разрешения гостя через /nnhome moves и заново откройте карточку дома.")
        end
    end
    request.player = Read(_G, "UnitGUID", "player")
    if UnitGUID and (type(request.player) ~= "string" or request.player == "") then
        return Fail("Клиент ещё не подтвердил персонажа.")
    end
    guestSequence = guestSequence % 4294967295 + 1
    request.requestId, request.phase = ("%.0f"):format(guestSequence), "guest"
    local sent = ns.RunGmCommand(".rps home edit " .. request.requestId)
    if pending ~= request or request.phase ~= "guest" then return end
    if not sent then return Fail("Не удалось запросить гостевой редактор.") end
    C_Timer.After(10, function()
        if pending == request and (request.phase == "guest" or request.phase == "list") then
            Fail("Сервер не подтвердил доступ за 10 секунд. Проверьте /nnhome moves.")
        end
    end)
end

if ns.RegisterAddonPrefix then
    ns.RegisterAddonPrefix("NN_HGEDIT", function(_, body, channel, sender, target)
        local request = pending
        if issecretvalue and (issecretvalue(body) or issecretvalue(channel) or issecretvalue(sender) or issecretvalue(target)) then return end
        if channel ~= "WHISPER" or type(body) ~= "string" or type(sender) ~= "string" or sender == ""
            or not ns.Util.IsSelfSender(sender) or (target and target ~= "" and not ns.Util.IsSelfSender(target)) then return end
        if #body > 240 or body:find("[^!-~]") then return end
        if body:sub(1, 2) ~= "1|" then
            if GuestPanel.Receive(request, body) and request and request.phase == "list" then
                request.phase, request.retries = "permissions", 0
                Activate(request)
            end
            return
        end
        if not request or not request.guest or not request.requestId then return end
        local id, allowed, map, guid, flag = body:match("^1|([1-9]%d*)|([01])|(%d+)|([^|]+)(.*)$")
        if id ~= request.requestId then return end
        if flag ~= "" and flag ~= "|1" then return end
        if allowed == "0" and map == "0" and guid == "0" then
            return Fail("Гостевой редактор недоступен. Проверьте /nnhome moves.")
        end
        if request.phase ~= "guest" or allowed ~= "1" or map ~= tostring(request.map)
            or not BindServerHouse(request, guid) then return end
        if flag == "|1" then
            request.phase = "list"
            return GuestPanel.BeginList(request)
        end
        request.phase, request.retries = "permissions", 0
        Activate(request)
    end, { key = "guest-editor" })
end

local function HomeArguments(action, arg)
    if action == "allowmove" or action == "denymove" then
        local item, guest, minutes = arg:match("^(%d+) +(%d+) *(%d*)$")
        if not ValidID(item, MAX_UINT64) or not ValidID(guest, MAX_UINT64) then return end
        if minutes ~= "" and (action ~= "allowmove" or not ValidID(minutes, "10080")) then return end
        return item .. " " .. guest .. (minutes ~= "" and " " .. minutes or "")
    end
    local paged = action == "stock" or action == "items" or action == "moves"
    if (paged and arg == "") or ValidID(arg, paged and "4294967295" or MAX_UINT64) then return arg end
end

local function HomeCollection(action, arg)
    arg = HomeArguments(action, arg)
    if not arg then return ns.PrintError(homeHelp[action]) end
    if InCombatLockdown and InCombatLockdown() then return ns.PrintError("Дождитесь окончания боя.") end
    local map, guid, inside, owned = Identity()
    if (map ~= 2783 and map ~= 5001) or inside ~= true or not guid or type(owned) ~= "boolean" then
        return ns.PrintError("Войдите в дом и дождитесь подтверждения визита. Проверка - /nnhome status.")
    end
    if previewHouse == guid or (owned and ReadOnlyVisit(guid)) then
        return ns.PrintError("Изменения недоступны. Проверьте права на дом и завершите осмотр.")
    end
    if not owned and action ~= "moves" and action ~= "move" then
        return ns.PrintError("Эта команда доступна владельцу дома. Гость может проверить разрешения через /nnhome moves.")
    end
    if owned and action == "move" then
        return ns.PrintError("Команда предназначена для гостя. В своём доме перемещайте декор в редакторе.")
    end
    -- The server resolves GM mode, the active visit and ownership of the exact item.
    ns.RunGmCommand(".rps home " .. action .. (arg ~= "" and " " .. arg or ""))
end

local function HomeCommand(message)
    if issecretvalue and issecretvalue(message) then return end
    if message and message:find("[\r\n]") then return ns.PrintError("Введите одну команду. Справка - /nnhome.") end
    local input = (message or ""):lower():match("^%s*(.-)%s*$")
    if input == "status" then return P.EditorStatus() end
    local action, arg = input:match("^(%S+) *(.*)$")
    if action == "edit" then return P.OpenGuestEditor(arg == "" and "basic" or arg) end
    if homeHelp[action] then return HomeCollection(action, arg) end
    if action == "help" and homeHelp[arg] then return ns.Print(homeHelp[arg]) end
    if input == "" or input == "help" or not P.StaffHomeCommand then
        ns.Print("Личная коллекция доступна в своём доме вне боя. Если включён режим ГМ, выключите его через .gm off. Страницы начинаются с 1.")
        ns.Print("Если сервер включил каталог личного декора в штатном редакторе, откройте /nnhouses и выберите «Декор».")
        ns.Print(homeHelp.stock)
        ns.Print(homeHelp.place)
        ns.Print(homeHelp.items)
        ns.Print(homeHelp["return"])
        ns.Print(homeHelp.allowmove)
        ns.Print(homeHelp.denymove)
        ns.Print(homeHelp.moves)
        ns.Print(homeHelp.move)
        ns.Print(homeHelp.edit)
    end
    if P.StaffHomeCommand then return P.StaffHomeCommand(input) end
end

if ns.RegisterSlashCommand then ns.RegisterSlashCommand("NNHOME", HomeCommand, "nnhome") end

local changedVisit = "Данные визита изменились. Откройте карточку текущего дома заново."
function P.OpenEditor(mode, onActivated, snapshot)
    local request = Begin(mode, onActivated)
    if not request then return end
    if snapshot and snapshot.houseGuid then
        if snapshot.canEdit ~= "1" or snapshot.preview ~= "0" or not BindVisitCard(request, snapshot) then
            return Fail(changedVisit)
        end
    elseif OpaqueHandle(request.guid) then
        return Fail(changedVisit)
    else
        -- Callers with only visit/property IDs must have a directly comparable native GUID.
        request.visitId = snapshot and snapshot.visitId
        request.propertyId = snapshot and snapshot.propertyId
        request.serverGuid = request.guid
    end
    request.phase = "visit"
    request.requestId = P.Send("visit", {}, "editor")
    if pending ~= request or request.phase ~= "visit" then return end
    if not request.requestId then return Fail("Не удалось запросить подтверждение визита.") end
    C_Timer.After(10, function()
        if pending ~= request or request.phase ~= "visit" then return end
        P.CancelEditor()
        ns.PrintError("Сервер не подтвердил визит за 10 секунд. Откройте дом ещё раз.")
    end)
end

P.On("Result", function(data)
    GuestPanel.Visit(data)
    -- Both a guest and a preview can report canEdit=0. Only a guest may use a move grant.
    if data.ok == "1" and data.op == "visit" then
        local _, handle = Identity()
        local opaque = OpaqueHandle(handle)
        if data.channel == "player" or data.channel == "arrival" then
            opaqueCard = opaque and {handle=handle, serverGuid=data.houseGuid} or nil
        end
        previewHouse = data.preview == "1" and (opaque or data.houseGuid) or nil
    elseif data.ok == "1" and data.op == "leave" then
        previewHouse, opaqueCard = nil, nil
    end
    local request = pending
    if request and request.guest and data.ok == "1" then
        if data.op == "leave" or (data.op == "visit" and (data.preview == "1" or data.canMove == "0"
            or data.canEdit == "1" or not BindServerHouse(request, data.houseGuid) or data.mapId ~= tostring(request.map)
            or (request.visitId and data.visitId ~= request.visitId)
            or (request.unitId and data.unitId ~= request.unitId)
            or (request.propertyId and data.propertyId ~= request.propertyId))) then
            return Fail("Визит или разрешения изменились. Проверьте /nnhome moves.")
        end
        return
    end
    if not request or request.phase ~= "visit" or data.channel ~= "editor" or data.op ~= "visit"
        or (request.requestId and data.requestId ~= request.requestId) then return end
    if data.ok ~= "1" or data.canEdit ~= "1" or data.preview == "1" then
        return Fail(data.error and data.error ~= "" and P.DisplayText(data.error) or "У вас нет права редактировать этот дом.")
    end
    if not data.visitId or data.visitId == "" or data.visitId == "0"
        or not data.propertyId or data.propertyId == "" or data.propertyId == "0"
        or (request.visitId and data.visitId ~= request.visitId)
        or (request.propertyId and data.propertyId ~= request.propertyId)
        or (request.unitId and data.unitId ~= request.unitId)
        or data.mapId ~= tostring(request.map) or data.houseGuid ~= request.serverGuid then
        return Fail(changedVisit)
    end
    Activate(request)
end)
