local title, UCM = ...;
local _G = _G;

local folder = title;
local version = C_AddOns.GetAddOnMetadata(folder, "X-Curse-Packaged-Version") or "";
local titleFull = title.." "..version

local coreFrame = CreateFrame("Frame");
local core = LibStub("AceAddon-3.0"):NewAddon(coreFrame, title, "AceConsole-3.0", "AceHook-3.0") -- 
local L = LibStub("AceLocale-3.0"):GetLocale(title, true)
local P; --db.profile

local fields = {"Author", "X-Category", "X-License", "X-Email", "Email", "eMail", "X-Website", "X-Credits", "X-Localizations", "X-Donate", "X-Bitcoin"}
local haseditbox = {["X-Website"] = true, ["X-Email"] = true, ["X-Donate"] = true, ["Email"] = true, ["eMail"] = true, ["X-Bitcoin"] = true}
local fNames = {
	["Author"] = L.author,
	["X-License"] = L.license,
	["X-Website"] = L.website,
	["X-Donate"] = L.donate,
	["X-Email"] = L.email,
	["X-Bitcoin"] = L.bitcoinAddress,
}
local yellow = "|cffffd100%s|r"

-- Don't touch these.
local defaultMaxLetters = 255;--blizzard's default limit.
local defaultMaxBytes = 256;
local queuedOutgoingMsgs = {};
local warnTooManyMsgs = 10; --ChatThrottleLib pauses every 10 messages for 10 seconds to prevent disconnect.
local tempMultiLine = false;
local inCombat = false;
local inMythicPlus = false;

--Default Settings
local db = {};
local defaultSettings = {profile = {}}
defaultSettings.profile.confirmLongMsgs = true
defaultSettings.profile.slashMultiLine = true
defaultSettings.profile.splitOOCTags = false
defaultSettings.profile.whatsnew_version = {
	version = 0
};

--Globals
local table_getn 		= _G.table.getn;
local table_insert 		= _G.table.insert;
local StaticPopup_Show_	= _G.StaticPopup_Show;
local strsplit_ 		= _G.strsplit;


-- Ace3 Functions
function core:OnInitialize()
	if _G.AddonLoader then
		if _G.AddonLoader.RemoveInterfaceOptions then
			_G.AddonLoader:RemoveInterfaceOptions("UCM")
		end

		_G["SLASH_UCM1"] = nil
		_G.SlashCmdList["UCM"] = nil
		_G.hash_SlashCmdList["/ucm"] = nil
	end

	db = LibStub("AceDB-3.0"):New("UCM_DB", defaultSettings, true)
	CoreOptionsTable.args.profiles = LibStub("AceDBOptions-3.0"):GetOptionsTable(db)--save option profile or load another chars opts.
	db.RegisterCallback(self, "OnProfileChanged", "OnProfileChanged")
	db.RegisterCallback(self, "OnProfileCopied", "OnProfileChanged")
	db.RegisterCallback(self, "OnProfileReset", "OnProfileChanged")
	db.RegisterCallback(self, "OnProfileDeleted", "OnProfileChanged")
	core:RegisterChatCommand("ucm", "MySlashProcessorFunc")

	self:BuildAboutMenu()
	
	local config = LibStub("AceConfig-3.0");
	local dialog = LibStub("AceConfigDialog-3.0");
	config:RegisterOptionsTable(title, CoreOptionsTable)
	coreOpts = dialog:AddToBlizOptions(title, "UCM "..version)
end


----------------------------------------------
function core:MySlashProcessorFunc(input)	--
-- /da function brings up the UI options.	--
----------------------------------------------
	InterfaceOptionsFrame_OpenToCategory(coreOpts)
end

function core:SetChatWindowLimit(limitLetters, limitBytes)
	for i = 1, NUM_CHAT_WINDOWS do                       -- shown... right?
		local editbox = _G["ChatFrame" .. i .. "EditBox"]
		editbox:SetMaxLetters( limitLetters )
		editbox:SetMaxBytes( limitBytes )
		-- A Blizzard dev added this function just for us. Without this, it
		--  would be absolute hell to get this addon to work with the default
		--  chat boxes, if not impossible. I'd have to create a whole new
		--  chatting interface.
		if editbox.SetVisibleTextByteLimit then
			editbox:SetVisibleTextByteLimit( limitBytes )
		end
	end
end

function core:OnEnable()
	P = db.profile;
	self:RawHook(C_ChatInfo, "SendChatMessage", true)
	UCM:DLAPI_DebugPrint("UCM Event: OnEnable") -- DEBUG
--	self:Hook("ChatEdit_OnShow", true)

	-- Unhook at combat start and re-hook after combat ends to avoid protected-call taint.
	-- Also handle Mythic+ challenges which have separate events
	coreFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
	coreFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	coreFrame:RegisterEvent("CHALLENGE_MODE_START")
	coreFrame:RegisterEvent("CHALLENGE_MODE_COMPLETED")
	coreFrame:RegisterEvent("CHALLENGE_MODE_RESET")
	coreFrame:RegisterEvent("PVP_MATCH_ACTIVE")
	coreFrame:RegisterEvent("PVP_MATCH_COMPLETE")
	
	coreFrame:SetScript("OnEvent", function(_, event, mapID)
		UCM:DLAPI_DebugPrint("UCM Event: " .. event) -- DEBUG
		if event == "PLAYER_REGEN_DISABLED" then
			UCM:DLAPI_DebugPrint("UCM: Combat started, IsHooked: " .. tostring(core:IsHooked(C_ChatInfo, "SendChatMessage"))) -- DEBUG
			inCombat = true
			if core:IsHooked(C_ChatInfo, "SendChatMessage") then
				UCM:DLAPI_DebugPrint("UCM: Unhooking...") -- DEBUG
				core:Unhook(C_ChatInfo, "SendChatMessage")
				core:SetChatWindowLimit(defaultMaxLetters, defaultMaxBytes)
			end
		elseif event == "PLAYER_REGEN_ENABLED" then
			inCombat = false
			-- Only re-hook if NOT in Mythic+ anymore
			if not inMythicPlus and not core:IsHooked(C_ChatInfo, "SendChatMessage") then
				core:RawHook(C_ChatInfo, "SendChatMessage", true)
				core:SetChatWindowLimit(0, 0)
				UCM:DLAPI_DebugPrint("UCM: Re-hooked after combat ended")
			end
		elseif event == "CHALLENGE_MODE_START" or event == "PVP_MATCH_ACTIVE" then
			inMythicPlus = true
			if core:IsHooked(C_ChatInfo, "SendChatMessage") then
				core:Unhook(C_ChatInfo, "SendChatMessage")
				core:SetChatWindowLimit(defaultMaxLetters, defaultMaxBytes)
				UCM:DLAPI_DebugPrint("UCM: Unhooked due to Mythic+ or PvP match start")
			end
		elseif event == "CHALLENGE_MODE_COMPLETED" or event == "CHALLENGE_MODE_RESET" or event == "PVP_MATCH_COMPLETE" then
			inMythicPlus = false
			-- Small delay to ensure protected-call context is cleared
			C_Timer.After(0.5, function()
				-- Only re-hook if NOT in combat anymore
				if not inCombat and not inMythicPlus and not core:IsHooked(C_ChatInfo, "SendChatMessage") then
					core:RawHook(C_ChatInfo, "SendChatMessage", true)
					core:SetChatWindowLimit(0, 0)
					UCM:DLAPI_DebugPrint("UCM: Re-hooked after Mythic+ or PvP match ended")
				end
			end)
		end
	end)

	UCM_ShowHelpLogin(P);

	core:SetChatWindowLimit(0, 0);

	local _, _, _, loadable1 = C_AddOns.GetAddOnInfo("EmoteSplitter")
	if (loadable1) then
		print(format(L.addonWarning, "EmoteSplitter", "EmoteSplitter"))
	end

	local _, _, _, loadable2 = C_AddOns.GetAddOnInfo("CrossRP")
	if (loadable2) then
		print(format(L.addonWarning, "CrossRP", "CrossRP"))
	end
end

function core:ChatEdit_OnShow( editbox ) -- someone is about to type!
	editbox:SetMaxLetters( 0 ); -- We're just removing the limit again here.
	editbox:SetMaxBytes( 0 );   -- Extra prudency, in case some rogue addon, or
	                            --  even the Blizzard UI, messes with it.
	if editbox.SetVisibleTextByteLimit then  -- 7.x compat
		editbox:SetVisibleTextByteLimit( 0 ) --
	end										 --
end 

function core:HookSetAttribute()
	local editBox
	for i=1, NUM_CHAT_WINDOWS do 
		editBox = _G["ChatFrame"..i.."EditBox"]
		self:SecureHook(editBox, "SetAttribute")
	end
end


function core:HookOnHide()
	local editBox
	for i=1, NUM_CHAT_WINDOWS do 
		editBox = _G["ChatFrame"..i.."EditBox"]
		self:HookScript(editBox, "OnHide", "OnHide")
	end
end


function core:CallHandler(handler, ...)
	local editBox
	for i=1, NUM_CHAT_WINDOWS do 
		editBox = _G["ChatFrame"..i.."EditBox"]
		editBox[handler](editBox, ...)
	end
end

function core:SetAttribute(frame, attribute, value)
	if attribute == "chatType" then
		if value:find("BN_") then --BN_CONVERSATION, BN_WHISPER
			frame:SetMaxLetters(defaultMaxLetters)
			frame:SetMaxBytes(defaultMaxBytes)
--~ 			print("SetAttribute A", attribute, value, "|| Setting default limits")
		else
			frame:SetMaxLetters(0)--0=unlimited
			frame:SetMaxBytes(0)--0=unlimited
--~ 			print("SetAttribute B", attribute, value, "|| Setting to unlimited")
		end
	end
end

function core:ChatEdit_OnTextChanged(...)
	local this, userInput = ...;
	local text = this:GetText();

	
	if userInput then
		if P.slashMultiLine == true then
			if text:len() > 0 and text:lower() == "/ml " then
				print(L["Editbox temporarily set to multiline."]);
				tempMultiLine = true;
				this:SetMultiLine(true)
				this:SetText("");
				return;
			end
		end
	else
--~ 		print("ChatEdit_OnTextChanged", userInput, this:IsMultiLine(), tempMultiLine)
		if this:IsMultiLine() and tempMultiLine == false then
			this:SetMultiLine(false)
		end
	end
end

function core:OnHide(this)
	tempMultiLine = false;
end

--[[
0
	1
		2
			3
				4
					5
					
#####
#   #
# # #
#   #
#####
]]

----------------------------------------------------------------------
function core:OnProfileChanged(...)									--
-- User has reset proflie, so we reset our spell exists options.	--
----------------------------------------------------------------------
	-- Shut down anything left from previous settings
	self:Disable()
	-- Enable again with the new settings
	self:Enable()
end

function core:OnDisable()
	--return chatbox maxs to defaults.
	self:CallHandler("SetMaxLetters", defaultMaxLetters)
	self:CallHandler("SetMaxBytes", defaultMaxBytes)
	
	--reset editbox to be single line.
	self:CallHandler("SetMultiLine", false)

	-- Unregister all events and ensure our hook is removed when the addon is disabled
	coreFrame:UnregisterEvent("PLAYER_REGEN_DISABLED")
	coreFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")
	coreFrame:UnregisterEvent("CHALLENGE_MODE_START")
	coreFrame:UnregisterEvent("CHALLENGE_MODE_COMPLETED")
	coreFrame:UnregisterEvent("CHALLENGE_MODE_RESET")
	coreFrame:UnregisterEvent("PVP_MATCH_ACTIVE")
	coreFrame:UnregisterEvent("PVP_MATCH_COMPLETE")
	coreFrame:SetScript("OnEvent", nil)
	self:Unhook(C_ChatInfo, "SendChatMessage")
	
	-- Reset flags
	inCombat = false
	inMythicPlus = false
end

------------------------------------------------------------------
function core:SendChatMessage(...)								--
-- Our hook to SendChatMessage. If msg is too long we split it.	--
------------------------------------------------------------------
	local msg, chatType ,language ,channel = ...;
	
	-- Wenn im Kampf, Nachricht ignorieren (wird nicht gesendet, um Protected-Call-Fehler zu vermeiden)
	if inCombat then
		print(L["Message blocked during combat to prevent protected-call error"])
		return
	end
	
	if msg:find("\n") then
		local tSplit = { strsplit_("\n", msg) }
		local chunks = {};
		local tmpChunks = {};
		for i= 1, table_getn(tSplit) do 
			tmpChunks = UCM:SplitIntoChunks(tSplit[i], P.splitOOCTags)
			for o=1, table_getn(tmpChunks) do 
				table_insert(chunks, tmpChunks[o])
			end
		end
		
		if table_getn(chunks) > warnTooManyMsgs and P.confirmLongMsgs == true then
			for i=1, table_getn(chunks) do 
				table_insert(queuedOutgoingMsgs, {msg=chunks[i], chatType=chatType, language=language, channel=channel})
			end
			StaticPopup_Show_("UCM_CONFIRMMSG");
		else
			for i=1, table_getn(chunks) do 
				_G.ChatThrottleLib:SendChatMessage("ALERT", "UCM", chunks[i], chatType, language, channel);
			end
		end

		return;
	elseif msg:len() > defaultMaxLetters then
		local chunks = UCM:SplitIntoChunks(msg, P.splitOOCTags)

		--P.confirmLongMsgs
		if table_getn(chunks) > warnTooManyMsgs and P.confirmLongMsgs == true then
			for i=1, table_getn(chunks) do 
				table_insert(queuedOutgoingMsgs, {msg=chunks[i], chatType=chatType, language=language, channel=channel})
			end
			StaticPopup_Show_("UCM_CONFIRMMSG");
		else
			for i=1, table_getn(chunks) do
				_G.ChatThrottleLib:SendChatMessage("ALERT", "UCM", chunks[i], chatType, language, channel);
			end
		end
		return;
	end

	-- Wenn per Hook im Namespace C_ChatInfo gehooked:
	self.hooks[C_ChatInfo].SendChatMessage(msg, chatType, language, channel)
end




_G.StaticPopupDialogs["UCM_CONFIRMMSG"] = {
	text = "Send long msg?",
	button1 = YES,
	button2 = NO,
	OnAccept = function(this)
		for i=1, table_getn(queuedOutgoingMsgs) do 
			_G.ChatThrottleLib:SendChatMessage("BULK", "UCM", queuedOutgoingMsgs[i].msg, queuedOutgoingMsgs[i].chatType, queuedOutgoingMsgs[i].language, queuedOutgoingMsgs[i].channel);
		end
	end,
	
	OnHide = function(this)
		queuedOutgoingMsgs = {};
	end,
	OnShow = function(this)
		this.text:SetText(L["FloodProtection"]:format(table_getn(queuedOutgoingMsgs)))
	end,
	timeout = 0,
	hideOnEscape = 1,
};

----------------
--     UI     --
----------------
CoreOptionsTable = {
	name = titleFull,
	type = "group",
	childGroups = "tab",

	args = {
		core={
			name = L["Core"],
			type = "group",
			order = 1,
			args={}
		},
	},
}

CoreOptionsTable.args.core.args.enable = {
	type = "toggle",
	order = 1,
	width = "full",
	name = L["Enable"],
	desc = L["EnableDisableAddon"],
	set = function(info,val) 
		if val == true then
			core:Enable();
		else
			core:Disable();
		end
	end,
	get = function(info) return core:IsEnabled() end
}

CoreOptionsTable.args.core.args.confirmLongMsgs = {
	type = "toggle",
	order = 2,
	width = "full",
	name = L["ConfirmLongMessages"],
	desc = L["ShowConfirmWindow"]:format(warnTooManyMsgs),
	set = function(info,val)
		P.confirmLongMsgs = val;
	end,
	get = function(info)
		return P.confirmLongMsgs
	end
}

CoreOptionsTable.args.core.args.splitOOCTags = {
	type = "toggle",
	order = 4,
	width = "full",
	name = L["SplitEmotes"],
	desc = L["If a ((,< atc is used, a split take care of the correct emote on the next line."],
	set = function(info,val) 
		P.splitOOCTags = val;
	end,
	get = function(info)
		return P.splitOOCTags
	end
}

CoreOptionsTable.args.core.args.slashMultiLine = {
	type = "toggle",	
	order	= 4,
	name = L["/ml temp multi-line"],	
	desc = L["Typing /ml temporarily sets chatbox to multi-line."],
	set = function(info,val) 
		P.slashMultiLine = val;
	end,
	get = function(info)
		return P.slashMultiLine
	end
}

function core:BuildAboutMenu()
	CoreOptionsTable.args.about = {
		type = "group",
		name = L.about,
		order = 99,
		args = {
		}
	}

	
	CoreOptionsTable.args.about.args.title = {
		type = "description",
		name = yellow:format(L.title..": ")..title,
		order = 1,
	}
	CoreOptionsTable.args.about.args.version = {
		type = "description",
		name = yellow:format(L.version..": ")..version,
		order = 2,
	}
	CoreOptionsTable.args.about.args.notes = {
		type = "description",
		name = yellow:format(L.notes..": ")..tostring(C_AddOns.GetAddOnMetadata(folder, "Notes")),
		order = 3,
	}

	for i, field in pairs(fields) do
		local val = C_AddOns.GetAddOnMetadata(folder, field)
		if val then
			if haseditbox[field] then
				CoreOptionsTable.args.about.args[field] = {
					type = "input",
					name = fNames[field] or field,
					order = i+10,
					desc = L.clickCopy,
					width = "full",
					get = function(info)
						local key = info[#info]
						return GetAddOnMetadata(folder, key)
					end,	
				}
			else
				CoreOptionsTable.args.about.args[field] = {
					type = "description",
					name = yellow:format((fNames[field] or field)..": ")..val,
					width = "full",
					order = i+10,
				}
			end
		end
	end

	LibStub("AceConfig-3.0"):RegisterOptionsTable(title, CoreOptionsTable )
end
