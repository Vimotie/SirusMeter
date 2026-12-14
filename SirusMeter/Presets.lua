--[[ Sirus Meter — Presets.lua
	Пресеты окон: сохраняют, какие окна открыты, где они стоят, какого размера и что показывают
	(режим + бой). Пресет можно применить из меню (треугольник → «Пресеты окон») или командой
	/sm preset Название. Для каждого типа места можно назначить пресет, который откроется сам:
	подземелье (5 чел.), рейд, поле боя, арена, открытый мир.
	Если при выходе в открытый мир пресет для него не назначен, возвращается расположение окон,
	которое было до входа в подземелье.
]]
local ADDON, SM = ...
local L = SM.L
local Window = SM.Window
local max = math.max
local format = string.format

-- какие поля окна входят в пресет
local KEYS = { "mode", "view", "point", "relPoint", "x", "y", "width", "height" }

-- типы мест (порядок = порядок в меню)
local CONTEXTS = {
	{ key = "party", label = "auto_party" },
	{ key = "raid",  label = "auto_raid" },
	{ key = "pvp",   label = "auto_pvp" },
	{ key = "arena", label = "auto_arena" },
	{ key = "world", label = "auto_world" },
}

local function Say(text)
	DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. text)
end

-- ---------------------------------------------------------------------
-- Снимок текущих окон
-- ---------------------------------------------------------------------
function SM:CaptureWindows()
	local list = {}
	for id, cfg in ipairs(self.db.windows) do
		if not cfg.closed then
			local e = {}
			for _, k in ipairs(KEYS) do e[k] = cfg[k] end
			-- свежие значения прямо из окна (cfg обновляется только после перетаскивания)
			local w = self.windows[id]
			if w and w.frame then
				local p, _, rp, x, y = w.frame:GetPoint(1)
				if p then e.point, e.relPoint, e.x, e.y = p, rp, x, y end
				e.width, e.height = w.frame:GetWidth(), w.frame:GetHeight()
			end
			list[#list + 1] = e
		end
	end
	return list
end

-- Привести окна к списку описаний (список вида CaptureWindows)
function SM:ApplyWindows(list)
	local db = self.db
	self:CloseBreakdown()
	self:HideMenu()
	local n = max(#db.windows, #list)
	for id = 1, n do
		local src = list[id]
		local cfg = db.windows[id]
		if src then
			if not cfg then cfg = self:NewWindowConfig(id); db.windows[id] = cfg end
			-- таблицу cfg НЕ заменяем: на неё замкнуты обработчики окна — меняем содержимое
			wipe(cfg)
			local def = self:NewWindowConfig(id)
			for _, k in ipairs(KEYS) do
				if src[k] ~= nil then cfg[k] = src[k] else cfg[k] = def[k] end
			end
			local w = self.windows[id]
			if w then
				w.viewSeg = nil
				w.scrollOffset = 0
				w.frame:SetSize(cfg.width, cfg.height)
				w.frame:Show()
				w:ApplyLayout()
			else
				self.MakeWindow(id)
			end
		elseif cfg and not cfg.closed then
			cfg.closed = true
			if self.windows[id] then self.windows[id].frame:Hide() end
		end
	end
	if db.hideOutOfCombat and not self.inCombat then self:HideWindow() end
	self:RefreshAll(true)
end

-- ---------------------------------------------------------------------
-- Пресеты
-- ---------------------------------------------------------------------
local function CleanName(name)
	name = (name or ""):gsub("|", ""):match("^%s*(.-)%s*$")
	if #name > 40 then name = name:sub(1, 40) end
	return name
end

function SM:PresetNames()
	local t = {}
	for k in pairs(self.db.presets) do t[#t + 1] = k end
	table.sort(t, function(a, b) return SM.Lower(a) < SM.Lower(b) end)
	return t
end

function SM:SavePreset(name)
	name = CleanName(name)
	if name == "" then return false end
	local list = self:CaptureWindows()
	if #list == 0 then Say(L.preset_empty); return false end
	self.db.presets[name] = { windows = list }
	self.db.activePreset = name
	Say(L.preset_saved:format(name, #list))
	return true
end

function SM:ApplyPreset(name, quiet)
	name = CleanName(name)
	local p = self.db.presets[name]
	if not p or not p.windows or #p.windows == 0 then
		if not quiet then Say(L.preset_missing:format(name)) end
		return false
	end
	self:ApplyWindows(p.windows)
	self.db.activePreset = name
	if not quiet then Say(L.preset_applied:format(name)) end
	return true
end

function SM:DeletePreset(name)
	local db = self.db
	if not db.presets[name] then Say(L.preset_missing:format(name)); return end
	db.presets[name] = nil
	if db.activePreset == name then db.activePreset = nil end
	for k, v in pairs(db.autoPreset) do if v == name then db.autoPreset[k] = nil end end
	Say(L.preset_deleted:format(name))
end

-- ---------------------------------------------------------------------
-- Автоприменение при смене места
-- ---------------------------------------------------------------------
function SM:CurrentContext()
	local _, itype = IsInInstance()
	if itype == "party" or itype == "raid" or itype == "pvp" or itype == "arena" then return itype end
	return "world"
end

-- вызывается из PLAYER_ENTERING_WORLD; first = первый вход после загрузки аддона
function SM:AutoPresetOnZone(first)
	local db = self.db
	local ctx = self:CurrentContext()
	local zone = (ctx ~= "world" and GetRealZoneText and GetRealZoneText()) or ""
	local ckey = ctx .. ":" .. zone
	local changed
	if first then changed = (db.lastCtxKey ~= ckey) else changed = (self.ctxKey ~= ckey) end
	self.ctxKey = ckey
	db.lastCtxKey = ckey
	if not changed then return end

	local prevCtx = self.ctxPrev or "world"
	self.ctxPrev = ctx

	local name = db.autoPreset[ctx]
	if name and db.presets[name] then
		-- запоминаем расположение «до подземелья», чтобы вернуть его при выходе
		if ctx ~= "world" and prevCtx == "world" and not db.layoutBackup then
			db.layoutBackup = self:CaptureWindows()
		end
		self:ApplyPreset(name, true)
	elseif ctx == "world" and db.layoutBackup then
		local backup = db.layoutBackup
		db.layoutBackup = nil
		if #backup > 0 then
			self:ApplyWindows(backup)
			Say(L.preset_restored)
		end
	end
	if ctx == "world" and db.autoPreset.world then db.layoutBackup = nil end
end

-- ---------------------------------------------------------------------
-- Ввод названия
-- ---------------------------------------------------------------------
local function PopupEditBox(dialog)
	return (dialog.GetName and _G[dialog:GetName() .. "EditBox"]) or dialog.editBox
end

StaticPopupDialogs["SIRUSMETER_PRESET_NAME"] = {
	text = L.preset_name_ask,
	button1 = ACCEPT or "OK", button2 = CANCEL or "Cancel",
	hasEditBox = 1, maxLetters = 40,
	OnShow = function(self)
		local eb = PopupEditBox(self)
		if eb then eb:SetText(SM.db.activePreset or ""); eb:HighlightText(); eb:SetFocus() end
	end,
	OnAccept = function(self)
		local eb = PopupEditBox(self)
		if eb then SM:SavePreset(eb:GetText()) end
	end,
	EditBoxOnEnterPressed = function(self)
		local parent = self:GetParent()
		SM:SavePreset(self:GetText())
		parent:Hide()
	end,
	EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
	timeout = 0, whileDead = 1, hideOnEscape = 1,
}

-- ---------------------------------------------------------------------
-- Меню
-- ---------------------------------------------------------------------
function Window:PresetItems()
	local w, db = self, SM.db
	local anchor = w.frame.btnMode
	local names = SM:PresetNames()
	local items = {
		{ text = L.menu_back, nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:MainMenuItems() end)
		end },
		{ text = L.menu_presets, header = true },
	}
	if #names == 0 then
		items[#items + 1] = { text = L.preset_none, header = true }
	end
	for _, name in ipairs(names) do
		items[#items + 1] = { text = name, checked = (db.activePreset == name), func = function() SM:ApplyPreset(name) end }
	end
	items[#items + 1] = { sep = true }
	items[#items + 1] = { text = L.preset_save, func = function() StaticPopup_Show("SIRUSMETER_PRESET_NAME") end }
	if db.activePreset and db.presets[db.activePreset] then
		local cur = db.activePreset
		items[#items + 1] = { text = L.preset_update:format(cur), func = function() SM:SavePreset(cur) end }
	end
	items[#items + 1] = { text = L.preset_auto, nav = true, func = function()
		SM:ShowMenu(anchor, nil, function() return w:PresetAutoItems() end)
	end }
	if #names > 0 then
		items[#items + 1] = { text = L.preset_delete, nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:PresetDeleteItems() end)
		end }
	end
	return items
end

function Window:PresetAutoItems()
	local w, db = self, SM.db
	local anchor = w.frame.btnMode
	local items = {
		{ text = L.menu_back, nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:PresetItems() end)
		end },
		{ text = L.preset_auto, header = true },
	}
	for _, c in ipairs(CONTEXTS) do
		local cur = db.autoPreset[c.key]
		if cur and not db.presets[cur] then cur = nil end
		items[#items + 1] = { text = L.preset_auto_set:format(L[c.label], cur or L.preset_off), nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:PresetPickItems(c) end)
		end }
	end
	return items
end

function Window:PresetPickItems(ctx)
	local w, db = self, SM.db
	local anchor = w.frame.btnMode
	local cur = db.autoPreset[ctx.key]
	local function choose(name)
		db.autoPreset[ctx.key] = name
		-- если мы прямо сейчас в этом месте — применяем сразу
		if name and SM:CurrentContext() == ctx.key then SM:ApplyPreset(name) end
	end
	local items = {
		{ text = L.menu_back, nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:PresetAutoItems() end)
		end },
		{ text = L[ctx.label], header = true },
		{ text = L.preset_off, checked = (cur == nil), func = function() choose(nil) end },
	}
	for _, name in ipairs(SM:PresetNames()) do
		items[#items + 1] = { text = name, checked = (cur == name), func = function() choose(name) end }
	end
	return items
end

function Window:PresetDeleteItems()
	local w = self
	local anchor = w.frame.btnMode
	local items = {
		{ text = L.menu_back, nav = true, func = function()
			SM:ShowMenu(anchor, nil, function() return w:PresetItems() end)
		end },
		{ text = L.preset_delete, header = true },
	}
	for _, name in ipairs(SM:PresetNames()) do
		items[#items + 1] = { text = name, func = function() SM:DeletePreset(name) end }
	end
	return items
end

-- ---------------------------------------------------------------------
-- /sm preset ...
-- ---------------------------------------------------------------------
function SM:PresetCommand(arg)
	arg = (arg or ""):match("^%s*(.-)%s*$")
	local low = arg:lower()
	if arg == "" then
		local names = self:PresetNames()
		Say(L.preset_list .. (#names > 0 and table.concat(names, ", ") or L.preset_none))
		Say(L.preset_cmds)
	elseif low:match("^save%s") then
		self:SavePreset(arg:match("^%S+%s+(.+)$"))
	elseif low:match("^del%s") or low:match("^delete%s") then
		self:DeletePreset(CleanName(arg:match("^%S+%s+(.+)$")))
	else
		self:ApplyPreset(arg)
	end
end
