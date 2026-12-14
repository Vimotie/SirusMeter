--[[ Sirus Meter — Custom.lua
	Пользовательские режимы (аналог Custom Displays в Details):
	«что считать» (урон / лечение / полученный урон / полученное лечение) + фильтр
	по названию способности или цели. В фильтре можно несколько слов через «;».
	Открытый API для продвинутых: SirusMeter:RegisterMode{ key=, title=, value=function(seg,a), text=function(seg,a,v,pct), detail={tabs={}} }
]]
local ADDON, SM = ...
local L = SM.L
local FONT = STANDARD_TEXT_FONT
local floor, max = math.floor, math.max
local tinsert = table.insert

-- ---------------------------------------------------------------------
-- Нижний регистр с поддержкой кириллицы (UTF-8) — string.lower в клиенте её не знает
-- ---------------------------------------------------------------------
function SM.Lower(s)
	s = s:lower()
	s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)
	s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)
	s = s:gsub("\208\129", "\209\145")
	return s
end

local BASES = {
	damage    = { spells = "spells",          targets = "targets",       label = "base_damage" },
	healing   = { spells = "hspells",         targets = "htargets",      label = "base_healing" },
	taken     = { spells = "takenSpells",     targets = "takenFrom",     label = "base_taken" },
	healtaken = { spells = "healTakenSpells", targets = "healTakenFrom", label = "base_healtaken" },
}
local BASE_ORDER = { "damage", "healing", "taken", "healtaken" }

local function Tokens(text)
	local t = {}
	for part in (text or ""):gmatch("[^;]+") do
		part = part:match("^%s*(.-)%s*$")
		if part ~= "" then t[#t + 1] = SM.Lower(part) end
	end
	return t
end

local function Match(name, tokens)
	if #tokens == 0 then return true end
	local ln = SM.Lower(name)
	for _, tk in ipairs(tokens) do
		if ln:find(tk, 1, true) then return true end
	end
	return false
end

-- таблица записей актора, отфильтрованная по токенам
local function Filtered(src, tokens)
	local out = {}
	for k, v in pairs(src or {}) do
		local name = type(v) == "table" and (v.name or k) or k
		if Match(name, tokens) then out[k] = v end
	end
	return out
end

local function Sum(tbl)
	local total = 0
	for _, v in pairs(tbl) do total = total + (type(v) == "table" and v.total or v) end
	return total
end

local function BuildMode(def)
	local base = BASES[def.base] or BASES.damage
	local field = (def.kind == "target") and base.targets or base.spells
	local tokens = Tokens(def.text)
	local label = (def.kind == "target") and L.tab_targets or L.tab_spells
	local mode = {
		key = "c:" .. def.id, cat = "custom", title = def.name, custom = true, builder = true, def = def,
		value = function(seg, a)
			local src = a[field]
			if not src then return 0 end
			local total = 0
			for k, v in pairs(src) do
				local name = type(v) == "table" and (v.name or k) or k
				if Match(name, tokens) then total = total + (type(v) == "table" and v.total or v) end
			end
			return total
		end,
		text = function(seg, a, v, pct) return SM.Join(SM.Num(v), SM.Rate(v / SM.Dur(seg)), pct) end,
		detail = { tabs = { { function(a) return Filtered(a[field], tokens) end, label } } },
	}
	mode.tip = SM.DefaultTip
	return mode
end

function SM:RebuildCustomModes()
	for i = #self.modes, 1, -1 do
		local m = self.modes[i]
		if m.builder then
			self.modeByKey[m.key] = nil
			table.remove(self.modes, i)
		end
	end
	for _, def in ipairs(self.db.custom) do
		local m = BuildMode(def)
		self.modes[#self.modes + 1] = m
		self.modeByKey[m.key] = m
	end
	for i, m in ipairs(self.modes) do m.index = i end
end

-- API для других аддонов / макросов
function SM:RegisterMode(def)
	assert(type(def) == "table" and def.key and def.title and def.value, "RegisterMode: key, title, value are required")
	def.cat = def.cat or "custom"
	def.custom = true
	def.text = def.text or function(seg, a, v, pct) return SM.Join(SM.Num(v), nil, pct) end
	def.detail = def.detail or { tabs = {} }
	def.tip = def.tip or SM.DefaultTip
	self.modes[#self.modes + 1] = def
	self.modeByKey[def.key] = def
end

-- ---------------------------------------------------------------------
-- Редактор
-- ---------------------------------------------------------------------
local ed

local function Cycle(list, cur)
	for i, v in ipairs(list) do
		if v == cur then return list[(i % #list) + 1] end
	end
	return list[1]
end

local function SkinButton(b, text, w)
	b:SetSize(w, 22)
	SM.Skin(b, 0.21, 0.21, 0.21, 1, { 0.40, 0.37, 0.32, 1 }, 5)
	b.text = b:CreateFontString(nil, "OVERLAY")
	b.text:SetFont(FONT, 12); b.text:SetPoint("CENTER"); b.text:SetText(text or "")
	b.text:SetTextColor(1, 0.82, 0)
	b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(1, 0.82, 0.2, 1) end)
	b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.40, 0.37, 0.32, 1) end)
end

local function EditorRefresh()
	local list = SM.db.custom
	for i = 1, 8 do
		local row = ed.rows[i]
		local def = list[i]
		if def then
			row.def = def
			row.text:SetText(def.name)
			row:Show()
			row.text:SetTextColor(ed.editing == def and 1 or 0.85, ed.editing == def and 0.82 or 0.85, ed.editing == def and 0.1 or 0.85)
		else
			row:Hide()
		end
	end
	ed.baseBtn.text:SetText(L.custom_base .. ": " .. L[BASES[ed.base].label])
	ed.kindBtn.text:SetText(L.custom_kind .. ": " .. (ed.kind == "target" and L.kind_target or L.kind_spell))
	ed.delBtn:SetShown(ed.editing ~= nil)
end

local function Load(def)
	ed.editing = def
	if def then
		ed.name:SetText(def.name); ed.text:SetText(def.text or "")
		ed.base, ed.kind = def.base, def.kind
	else
		ed.name:SetText(""); ed.text:SetText("")
		ed.base, ed.kind = "damage", "spell"
	end
	EditorRefresh()
end

local function Save()
	local name = ed.name:GetText():match("^%s*(.-)%s*$")
	local text = ed.text:GetText():match("^%s*(.-)%s*$")
	if text == "" then ed.hint:SetText(L.custom_err_text); return end
	if name == "" then name = text end
	local list = SM.db.custom
	local def = ed.editing
	if not def then
		local id = 1
		for _, d in ipairs(list) do if d.id >= id then id = d.id + 1 end end
		if #list >= 8 then ed.hint:SetText(L.custom_err_max); return end
		def = { id = id }
		list[#list + 1] = def
	end
	def.name, def.text, def.base, def.kind = name, text, ed.base, ed.kind
	SM:RebuildCustomModes()
	SM:RefreshAll(true)
	ed.hint:SetText(L.custom_saved)
	Load(def)
end

local function Delete()
	local def = ed.editing
	if not def then return end
	for i, d in ipairs(SM.db.custom) do
		if d == def then table.remove(SM.db.custom, i); break end
	end
	SM:RebuildCustomModes()
	SM:RefreshAll(true)
	Load(nil)
end

local function CreateEditor()
	ed = CreateFrame("Frame", "SirusMeterCustom", UIParent)
	ed:SetSize(400, 372)
	ed:SetPoint("CENTER")
	ed:SetFrameStrata("FULLSCREEN_DIALOG")
	ed:SetMovable(true); ed:SetClampedToScreen(true); ed:EnableMouse(true)
	ed:RegisterForDrag("LeftButton")
	ed:SetScript("OnDragStart", ed.StartMoving); ed:SetScript("OnDragStop", ed.StopMovingOrSizing)
	SM.Skin(ed, 0.04, 0.04, 0.05, 0.96, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterCustom")
	local title = SM.MakeHeader(ed, function() ed:Hide() end)
	title:SetText(L.custom_title)

	local lab = ed:CreateFontString(nil, "OVERLAY")
	lab:SetFont(FONT, 11); lab:SetTextColor(0.75, 0.75, 0.75); lab:SetText(L.custom_mine)
	lab:SetPoint("TOPLEFT", 14, -40)

	ed.rows = {}
	for i = 1, 8 do
		local b = CreateFrame("Button", nil, ed)
		b:SetSize(372, 18)
		b:SetPoint("TOPLEFT", 14, -56 - (i - 1) * 18)
		b.hl = b:CreateTexture(nil, "BACKGROUND"); b.hl:SetAllPoints(); b.hl:SetTexture(1, 0.82, 0, 0.15); b.hl:Hide()
		b.text = b:CreateFontString(nil, "OVERLAY"); b.text:SetFont(FONT, 12)
		b.text:SetPoint("LEFT", 6, 0)
		b:SetScript("OnEnter", function(self) self.hl:Show() end)
		b:SetScript("OnLeave", function(self) self.hl:Hide() end)
		b:SetScript("OnClick", function(self) Load(self.def) end)
		ed.rows[i] = b
	end

	local y = -208
	local function label(t, yy)
		local f = ed:CreateFontString(nil, "OVERLAY")
		f:SetFont(FONT, 11); f:SetTextColor(0.75, 0.75, 0.75); f:SetText(t)
		f:SetPoint("TOPLEFT", 14, yy)
	end
	label(L.custom_name, y)
	ed.name = CreateFrame("EditBox", "SirusMeterCustomName", ed, "InputBoxTemplate")
	ed.name:SetSize(270, 20); ed.name:SetPoint("TOPLEFT", 112, y + 4)
	ed.name:SetAutoFocus(false); ed.name:SetMaxLetters(40)
	ed.name:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	ed.name:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

	y = y - 28
	ed.baseBtn = CreateFrame("Button", nil, ed)
	SkinButton(ed.baseBtn, "", 180); ed.baseBtn:SetPoint("TOPLEFT", 14, y)
	ed.baseBtn:SetScript("OnClick", function() ed.base = Cycle(BASE_ORDER, ed.base); EditorRefresh() end)
	ed.kindBtn = CreateFrame("Button", nil, ed)
	SkinButton(ed.kindBtn, "", 180); ed.kindBtn:SetPoint("LEFT", ed.baseBtn, "RIGHT", 8, 0)
	ed.kindBtn:SetScript("OnClick", function() ed.kind = (ed.kind == "target") and "spell" or "target"; EditorRefresh() end)

	y = y - 32
	label(L.custom_text, y)
	ed.text = CreateFrame("EditBox", "SirusMeterCustomText", ed, "InputBoxTemplate")
	ed.text:SetSize(270, 20); ed.text:SetPoint("TOPLEFT", 112, y + 4)
	ed.text:SetAutoFocus(false); ed.text:SetMaxLetters(120)
	ed.text:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	ed.text:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

	ed.hint = ed:CreateFontString(nil, "OVERLAY")
	ed.hint:SetFont(FONT, 11); ed.hint:SetTextColor(1, 0.82, 0)
	ed.hint:SetPoint("TOPLEFT", 14, y - 26); ed.hint:SetWidth(372); ed.hint:SetJustifyH("LEFT")
	ed.hint:SetText(L.custom_hint)

	ed.saveBtn = CreateFrame("Button", nil, ed); SkinButton(ed.saveBtn, L.custom_save, 110)
	ed.saveBtn:SetPoint("BOTTOMLEFT", 14, 14); ed.saveBtn:SetScript("OnClick", Save)
	ed.newBtn = CreateFrame("Button", nil, ed); SkinButton(ed.newBtn, L.custom_newbtn, 110)
	ed.newBtn:SetPoint("LEFT", ed.saveBtn, "RIGHT", 8, 0); ed.newBtn:SetScript("OnClick", function() Load(nil) end)
	ed.delBtn = CreateFrame("Button", nil, ed); SkinButton(ed.delBtn, L.custom_delete, 110)
	ed.delBtn:SetPoint("LEFT", ed.newBtn, "RIGHT", 8, 0); ed.delBtn:SetScript("OnClick", Delete)
	ed.delBtn.text:SetTextColor(1, 0.45, 0.35)

	ed:Hide()
end

function SM:OpenCustomEditor(manage)
	if not ed then CreateEditor() end
	ed:Show()
	Load(manage and self.db.custom[1] or nil)
	ed.hint:SetText(L.custom_hint)
end
