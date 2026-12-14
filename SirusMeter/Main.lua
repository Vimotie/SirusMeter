--[[ Sirus Meter — Main.lua
	События, слэш-команды, запуск.
]]
local ADDON, SM = ...
local L = SM.L

local f = CreateFrame("Frame")
local shift

f:SetScript("OnEvent", function(self, event, ts, sub, p3, ...)
	if event == "COMBAT_LOG_EVENT_UNFILTERED" then
		-- На Sirus (3.3.5) hideCaster отсутствует. Если он вдруг есть (булево 3-е значение) — отбрасываем.
		if shift == nil then shift = (type(p3) == "boolean") end
		if shift then return SM.OnCLEU(ts, sub, ...) end
		return SM.OnCLEU(ts, sub, p3, ...)
	end
	if SM[event] then return SM[event](SM, event, ts, sub, p3, ...) end
end)

-- таймер боя живёт в этом (всегда видимом) фрейме, чтобы работать и при скрытом окне
f:SetScript("OnUpdate", function(_, elapsed) if SM.db then SM:CombatTick(elapsed) end end)

local function Reg(ev) pcall(f.RegisterEvent, f, ev) end

function SM:ADDON_LOADED(event, name)
	if name ~= ADDON then return end
	f:UnregisterEvent("ADDON_LOADED")
	self:InitDB()
	self:RebuildCustomModes()
	self:ResetAll()
	local loaded = self:LoadData()
	self:CreateWindows()
	self:UpdateRoster()
	if self.db.hideOutOfCombat then self:HideWindow() end
	Reg("COMBAT_LOG_EVENT_UNFILTERED")
	Reg("PLAYER_REGEN_DISABLED")
	Reg("PLAYER_ENTERING_WORLD")
	Reg("GROUP_ROSTER_UPDATE")
	Reg("RAID_ROSTER_UPDATE")
	Reg("PARTY_MEMBERS_CHANGED")
	Reg("UNIT_PET")
	for _, ev in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
		"UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED" }) do
		Reg(ev)
		SM[ev] = function(self, event, unit, spell, rank, a4, a5) self:UnitCastEvent(event, unit, spell, a4, a5) end
	end
	Reg("PLAYER_LOGIN")
	Reg("PLAYER_LOGOUT")
	DEFAULT_CHAT_FRAME:AddMessage(L.loaded:format(self.version))
	if loaded > 0 then DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.saved_loaded:format(loaded)) end
end

function SM:PLAYER_ENTERING_WORLD()
	self:UpdateRoster(); self:BuildCooldownNames()
	-- вход в подземелье: предложить начать статистику заново
	local _, itype = IsInInstance()
	local key = (itype == "party" or itype == "raid") and (GetRealZoneText and GetRealZoneText() or itype) or nil
	if self.worldSeen and key and key ~= self.instanceKey and self.db.askResetInstance and (self.current or #self.history > 0) then
		StaticPopup_Show("SIRUSMETER_INSTANCE")
	end
	self.instanceKey = key
	self:AutoPresetOnZone(not self.worldSeen)
	self.worldSeen = true
end
function SM:PLAYER_LOGIN() self:BuildCooldownNames() end
function SM:PLAYER_LOGOUT() self:SaveData() end
function SM:GROUP_ROSTER_UPDATE() self:UpdateRoster() end
function SM:RAID_ROSTER_UPDATE() self:UpdateRoster() end
function SM:PARTY_MEMBERS_CHANGED() self:UpdateRoster() end
function SM:UNIT_PET() self:UpdateRoster() end
function SM:PLAYER_REGEN_DISABLED() self:StartCombat() end

f:RegisterEvent("ADDON_LOADED")

-- ---------------------------------------------------------------------
-- Команды
-- ---------------------------------------------------------------------
SLASH_SIRUSMETER1 = "/sm"
SLASH_SIRUSMETER2 = "/sirusmeter"
SlashCmdList["SIRUSMETER"] = function(rawmsg)
	local msg = (rawmsg or ""):lower():match("^%s*(.-)%s*$")
	if msg == "" then
		SM:ToggleWindow()
	elseif msg == "new" then SM:NewWindow()
	elseif msg:sub(1, 5) == "avoid" then
		local raw = (rawmsg or ""):match("^%s*%S+%s*(.-)%s*$")
		SM:AvoidCommand(raw)
	elseif msg:sub(1, 4) == "anim" then
		SM:SetDetailAnim(msg:match("^anim%s+(%d+)"))
	elseif msg:sub(1, 6) == "preset" then
		SM:PresetCommand((rawmsg or ""):match("^%s*%S+%s*(.-)%s*$"))
	elseif msg == "graph" or msg == "stats" or msg == "detail" then SM:ShowDetail(SM.windows[1] or select(2, next(SM.windows)))
	elseif msg == "custom" then SM:OpenCustomEditor()
	elseif msg == "show" then SM:ShowWindow()
	elseif msg == "hide" then SM:HideWindow()
	elseif msg == "config" or msg == "options" then SM:ToggleOptions()
	elseif msg == "reset" then StaticPopup_Show("SIRUSMETER_RESET")
	elseif msg == "lock" then
		SM.db.locked = not SM.db.locked; SM:ApplyLayout()
	elseif msg == "debug" then
		if SM.debugging then
			SM.debugging = false
			DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.debug_off:format(#(SM.db.debugLog or {})))
		else
			SM.db.debugLog = {}
			SM.debugging = true
			DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.debug_on:format(SM.debugMax))
		end
	elseif msg == "dump" then
		SM:ShowCopy(table.concat(SM.db.debugLog or {}, "\n"))
	else
		DEFAULT_CHAT_FRAME:AddMessage(L.help)
	end
end

-- окно копирования (для /sm dump)
local copy
function SM:ShowCopy(text)
	if not copy then
		copy = CreateFrame("Frame", "SirusMeterCopy", UIParent)
		copy:SetSize(560, 360); copy:SetPoint("CENTER")
		copy:SetFrameStrata("FULLSCREEN_DIALOG"); copy:SetMovable(true); copy:EnableMouse(true)
		copy:RegisterForDrag("LeftButton")
		copy:SetScript("OnDragStart", copy.StartMoving); copy:SetScript("OnDragStop", copy.StopMovingOrSizing)
		SM.Skin(copy, 0.04, 0.04, 0.05, 0.97, nil, 8)
		tinsert(UISpecialFrames, "SirusMeterCopy")
		local h = copy:CreateFontString(nil, "OVERLAY")
		h:SetFont(STANDARD_TEXT_FONT, 12); h:SetPoint("TOPLEFT", 10, -8); h:SetTextColor(1, 0.82, 0)
		h:SetText(L.copy_hint)
		local sf = CreateFrame("ScrollFrame", "SirusMeterCopyScroll", copy, "UIPanelScrollFrameTemplate")
		sf:SetPoint("TOPLEFT", 10, -30); sf:SetPoint("BOTTOMRIGHT", -30, 10)
		local eb = CreateFrame("EditBox", nil, sf)
		eb:SetMultiLine(true); eb:SetFontObject(ChatFontNormal); eb:SetWidth(510)
		eb:SetAutoFocus(false)
		eb:SetScript("OnEscapePressed", function() copy:Hide() end)
		sf:SetScrollChild(eb)
		copy.eb = eb
	end
	copy.eb:SetText(text or "")
	copy:Show()
	copy.eb:HighlightText()
	copy.eb:SetFocus()
end


StaticPopupDialogs["SIRUSMETER_INSTANCE"] = {
	text = L.instance_ask,
	button1 = YES, button2 = NO,
	OnAccept = function() SM:ResetAll(); SM:CloseBreakdown(); DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.data_reset) end,
	timeout = 0, whileDead = 1, hideOnEscape = 1,
}

-- /sm avoid [название способности] — список или переключение «избегаемой» способности
function SM:AvoidCommand(name)
	name = (name or ""):match("^%s*(.-)%s*$")
	if name == "" then
		local list = {}
		for k in pairs(self.db.avoid) do list[#list + 1] = k end
		table.sort(list)
		DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.avoid_list .. (#list > 0 and table.concat(list, ", ") or L.avoid_empty))
	else
		if self.db.avoid[name] then self.db.avoid[name] = nil; DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.avoid_removed:format(name))
		else self.db.avoid[name] = true; DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.avoid_added:format(name)) end
		self:RefreshAll(true)
	end
end
