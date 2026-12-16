--[[ Sirus Meter — UI.lua
	Внешний вид — по скриншоту заказчика: тёмная плашка, тонкая золотая рамка,
	заголовок золотым, справа три квадратные кнопки (отчёт «T», шестерёнка, красный сброс),
	слева кнопка-треугольник, полосы цвета класса с иконкой и «1. Имя ... 186 (7,4)».
	Окон может быть несколько (как «экземпляры» Details): у каждого свой режим и свой бой.
]]
local ADDON, SM = ...
local L = SM.L
local floor, max, min = math.floor, math.max, math.min
local format = string.format

local TEX = "Interface\\AddOns\\SirusMeter\\textures\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local CLASS_TEX = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local FONT = STANDARD_TEXT_FONT

SM.UI = true
SM.windows = {}

local GOLD = { 1.00, 0.82, 0.00 }
local LINE_GOLD = { 0.62, 0.50, 0.20, 0.95 }
local RING_GRAY = { 0.40, 0.37, 0.32, 1 }
local RING_HI = { 1.00, 0.82, 0.20, 1 }
local PANEL = { 0.03, 0.03, 0.04 }
local BAND = { 0.26, 0.20, 0.09, 0.72 }
local BTN_FILL = { 0.21, 0.21, 0.21, 1 }
local RED_FILL = { 0.55, 0.17, 0.12, 1 }
local RED_RING = { 0.36, 0.20, 0.14, 1 }

-- 9-slice из текстуры 64x64 с углами по 16 px (скруглённые края)
local function Slice(frame, layer, file, R)
	local o = { t = {} }
	local function mk(l, r, t, b)
		local x = frame:CreateTexture(nil, layer)
		x:SetTexture(TEX .. file)
		x:SetTexCoord(l, r, t, b)
		o.t[#o.t + 1] = x
		return x
	end
	o.TL = mk(0, .25, 0, .25);   o.TR = mk(.75, 1, 0, .25)
	o.BL = mk(0, .25, .75, 1);   o.BR = mk(.75, 1, .75, 1)
	o.T = mk(.25, .75, 0, .25);  o.B = mk(.25, .75, .75, 1)
	o.L = mk(0, .25, .25, .75);  o.Rt = mk(.75, 1, .25, .75)
	o.C = mk(.25, .75, .25, .75)
	function o:Layout(r, inset)
		inset = inset or 0
		self.TL:ClearAllPoints(); self.TL:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset); self.TL:SetSize(r, r)
		self.TR:ClearAllPoints(); self.TR:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -inset); self.TR:SetSize(r, r)
		self.BL:ClearAllPoints(); self.BL:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", inset, inset); self.BL:SetSize(r, r)
		self.BR:ClearAllPoints(); self.BR:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset); self.BR:SetSize(r, r)
		self.T:ClearAllPoints(); self.T:SetPoint("TOPLEFT", self.TL, "TOPRIGHT"); self.T:SetPoint("BOTTOMRIGHT", self.TR, "BOTTOMLEFT")
		self.B:ClearAllPoints(); self.B:SetPoint("TOPLEFT", self.BL, "TOPRIGHT"); self.B:SetPoint("BOTTOMRIGHT", self.BR, "BOTTOMLEFT")
		self.L:ClearAllPoints(); self.L:SetPoint("TOPLEFT", self.TL, "BOTTOMLEFT"); self.L:SetPoint("BOTTOMRIGHT", self.BL, "TOPRIGHT")
		self.Rt:ClearAllPoints(); self.Rt:SetPoint("TOPLEFT", self.TR, "BOTTOMLEFT"); self.Rt:SetPoint("BOTTOMRIGHT", self.BR, "TOPRIGHT")
		self.C:ClearAllPoints(); self.C:SetPoint("TOPLEFT", self.TL, "BOTTOMRIGHT"); self.C:SetPoint("BOTTOMRIGHT", self.BR, "TOPLEFT")
	end
	function o:Color(r, g, b, a)
		for _, x in ipairs(self.t) do x:SetVertexColor(r, g, b, a or 1) end
	end
	o:Layout(R)
	return o
end
SM.Slice = Slice

-- скруглённая «плашка»: заливка + кольцо; совместима со старым SetBackdropColor / SetBackdropBorderColor
local function Round(frame, R, fillFile, ringFile)
	local rnd = { R = R }
	rnd.fill = Slice(frame, "BACKGROUND", fillFile or "rnd-fill", R)
	if ringFile ~= false then rnd.ring = Slice(frame, "BORDER", ringFile or "rnd-ring", R) end
	function rnd:Fill(r, g, b, a) self.fill:Color(r, g, b, a) end
	function rnd:Ring(r, g, b, a) if self.ring then self.ring:Color(r, g, b, a) end end
	frame.rnd = rnd
	frame.SetBackdropColor = function(self, r, g, b, a) self.rnd:Fill(r, g, b, a) end
	frame.SetBackdropBorderColor = function(self, r, g, b, a) self.rnd:Ring(r, g, b, a) end
	return rnd
end
SM.Round = Round

-- совместимость: Skin(frame, r,g,b,a [, borderTable [, radius]])
local MetalPanel   -- задаётся ниже (нужен Frame9)
local function Skin(frame, r, g, b, a, border, R)
	if (R or 6) >= 6 and MetalPanel then MetalPanel(frame, R); return end
	-- мелкие кнопки и вкладки: тёмная бронза в тон металлической рамки
	if border then r, g, b, a, border = 0.23, 0.20, 0.16, 0.95, { 0.62, 0.50, 0.30, 1 } end
	local rnd = frame.rnd or Round(frame, R or 6, "rnd-fill", "rnd-ring-thin")
	rnd:Fill(r, g, b, a)
	border = border or LINE_GOLD
	rnd:Ring(border[1], border[2], border[3], border[4] or 1)
end
SM.Skin = Skin

-- квадратная/широкая кнопка в стиле макета: тёмная, скруглённая, светлая рамка
local function MakeIconButton(parent, iconFile, w, h, tip, style)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, h)
	local red = (style == "red")
	local fill, ring = red and RED_FILL or BTN_FILL, red and RED_RING or RING_GRAY
	local rnd = Round(b, max(4, floor(h * 0.18)), "rnd-grad", "rnd-ring")
	rnd:Fill(fill[1], fill[2], fill[3], fill[4])
	rnd:Ring(ring[1], ring[2], ring[3], ring[4])
	b.ringColor = ring
	local t = b:CreateTexture(nil, "ARTWORK")
	t:SetTexture(TEX .. iconFile)
	t:SetPoint("CENTER")
	local isz = floor(h * 0.86)
	t:SetSize(isz, isz)
	b.icon = t
	b:SetScript("OnEnter", function(self)
		self.rnd:Ring(RING_HI[1], RING_HI[2], RING_HI[3], 1)
		if tip then
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetText(tip, 1, 1, 1)
			GameTooltip:Show()
		end
	end)
	b:SetScript("OnLeave", function(self)
		local c = self.ringColor
		self.rnd:Ring(c[1], c[2], c[3], c[4])
		GameTooltip:Hide()
	end)
	b:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", 1, -1) end)
	b:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER", 0, 0) end)
	return b
end
SM.MakeIconButton = MakeIconButton

-- круглая кнопка нового вида: текстура с вшитым значком (потёртый металл), золотое кольцо при наведении
local function MakeRoundButton(parent, file, size, tip)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(size, size)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetAllPoints()
	b.icon:SetTexture(TEX .. file)
	b.hi = b:CreateTexture(nil, "OVERLAY")
	b.hi:SetAllPoints()
	b.hi:SetTexture(TEX .. "btn-hi")
	b.hi:SetBlendMode("ADD")
	b.hi:SetVertexColor(1, 0.82, 0.25)
	b.hi:Hide()
	b:SetScript("OnEnter", function(self)
		self.hi:Show()
		if tip then
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetText(tip, 1, 1, 1)
			GameTooltip:Show()
		end
	end)
	b:SetScript("OnLeave", function(self) self.hi:Hide(); self.icon:SetVertexColor(1, 1, 1); GameTooltip:Hide() end)
	b:SetScript("OnMouseDown", function(self) self.icon:SetVertexColor(0.65, 0.65, 0.65) end)
	b:SetScript("OnMouseUp", function(self) self.icon:SetVertexColor(1, 1, 1) end)
	return b
end
SM.MakeRoundButton = MakeRoundButton

-- рамка из 8 частей (текстура 128x128: угол 40, ребро 48), C = размер угла на экране
local function Frame9(frame, layer, file, C)
	local a, b = 40 / 128, 88 / 128
	local function mk(l, r, t, bt)
		local x = frame:CreateTexture(nil, layer)
		x:SetTexture(TEX .. file)
		x:SetTexCoord(l, r, t, bt)
		return x
	end
	local TL, TR, BL, BR = mk(0, a, 0, a), mk(b, 1, 0, a), mk(0, a, b, 1), mk(b, 1, b, 1)
	local T, B, Lf, Rt = mk(a, b, 0, a), mk(a, b, b, 1), mk(0, a, a, b), mk(b, 1, a, b)
	TL:SetPoint("TOPLEFT"); TL:SetSize(C, C)
	TR:SetPoint("TOPRIGHT"); TR:SetSize(C, C)
	BL:SetPoint("BOTTOMLEFT"); BL:SetSize(C, C)
	BR:SetPoint("BOTTOMRIGHT"); BR:SetSize(C, C)
	T:SetPoint("TOPLEFT", TL, "TOPRIGHT"); T:SetPoint("BOTTOMRIGHT", TR, "BOTTOMLEFT")
	B:SetPoint("TOPLEFT", BL, "TOPRIGHT"); B:SetPoint("BOTTOMRIGHT", BR, "BOTTOMLEFT")
	Lf:SetPoint("TOPLEFT", TL, "BOTTOMLEFT"); Lf:SetPoint("BOTTOMRIGHT", BL, "TOPRIGHT")
	Rt:SetPoint("TOPLEFT", TR, "BOTTOMLEFT"); Rt:SetPoint("BOTTOMRIGHT", BR, "TOPRIGHT")
end

-- общая «металлическая» плашка для меню и всех окон: рамка + полупрозрачная заливка той же прозрачности, что у главного окна
local metalFills = {}
MetalPanel = function(frame, R)
	if frame.metalFill then return end
	local C = (R and R <= 6) and 14 or 18
	local inset = floor(C * 0.3)
	local fill = frame:CreateTexture(nil, "BACKGROUND")
	fill:SetTexture(TEX .. "metal")
	fill:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
	fill:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
	Frame9(frame, "BORDER", "body", C)
	frame.metalFill = fill
	metalFills[#metalFills + 1] = fill
	fill:SetVertexColor(0.3, 0.3, 0.3, min(1, (SM.db and SM.db.bgAlpha or 0.3) + 0.45))
	frame.SetBackdropColor = function() end
	frame.SetBackdropBorderColor = function() end
end
function SM:UpdateMetalAlpha()
	local a = self.db.bgAlpha
	-- дополнительные окна и меню темнее и плотнее главного окна
	for _, f in ipairs(metalFills) do f:SetVertexColor(0.3, 0.3, 0.3, min(1, a + 0.45)) end
end


-- ---------------------------------------------------------------------
-- Всплывающее меню в стиле плашки (с подменю)
-- items: { {text=, header=true} | {sep=true} | {text=, checked=, func=, keepOpen=, nav=} }
-- ---------------------------------------------------------------------
local menu, menuCatcher
local menuRows = {}

local function EnsureMenu()
	if menu then return end
	menuCatcher = CreateFrame("Button", nil, UIParent)
	menuCatcher:SetAllPoints(UIParent)
	menuCatcher:SetFrameStrata("TOOLTIP")
	menuCatcher:RegisterForClicks("AnyUp")
	menuCatcher:Hide()
	menu = CreateFrame("Frame", "SirusMeterMenu", UIParent)
	menu:SetFrameStrata("TOOLTIP")
	menu:SetClampedToScreen(true)
	Skin(menu, 0.05, 0.05, 0.06, 0.97, nil, 6)
	menu:Hide()
	menuCatcher:SetScript("OnClick", function() SM:HideMenu() end)
end

function SM:HideMenu()
	if menu then menu:Hide() end
	if menuCatcher then menuCatcher:Hide() end
end

local function GetMenuRow(i)
	local r = menuRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, menu)
	r:SetHeight(18)
	r.hl = r:CreateTexture(nil, "BACKGROUND")
	r.hl:SetAllPoints()
	r.hl:SetTexture(1, 0.82, 0, 0.18)
	r.hl:Hide()
	r.check = r:CreateTexture(nil, "ARTWORK")
	r.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	r.check:SetSize(16, 16)
	r.check:SetPoint("LEFT", 2, 0)
	r.text = r:CreateFontString(nil, "OVERLAY")
	r.text:SetFont(FONT, 12, SM.db.outline and "OUTLINE" or nil)
	r.text:SetShadowColor(0, 0, 0, 1); r.text:SetShadowOffset(1, -1)
	r.text:SetJustifyH("LEFT")
	r.arrow = r:CreateFontString(nil, "OVERLAY")
	r.arrow:SetFont(FONT, 12)
	r.arrow:SetPoint("RIGHT", -6, 0)
	r.arrow:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	r.line = r:CreateTexture(nil, "ARTWORK")
	r.line:SetTexture(LINE_GOLD[1], LINE_GOLD[2], LINE_GOLD[3], 0.7)
	r.line:SetHeight(1)
	r:SetScript("OnEnter", function(self) if self.func then self.hl:Show() end end)
	r:SetScript("OnLeave", function(self) self.hl:Hide() end)
	r:SetScript("OnClick", function(self)
		if not self.func then return end
		if self.nav then self.func(); return end
		if not self.keepOpen then SM:HideMenu() end
		self.func()
		if self.keepOpen and self.owner then SM:ShowMenu(self.owner, self.items, self.itemsFn) end
	end)
	menuRows[i] = r
	return r
end

function SM:ShowMenu(anchor, items, itemsFn)
	EnsureMenu()
	if itemsFn then items = itemsFn() end
	local width, y = 130, 9
	for i, it in ipairs(items) do
		local r = GetMenuRow(i)
		r:Show()
		r.func, r.keepOpen, r.nav = it.func, it.keepOpen, it.nav
		r.owner, r.items, r.itemsFn = anchor, items, itemsFn
		r.hl:Hide(); r.arrow:SetText("")
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", menu, "TOPLEFT", 9, -y)
		r.line:Hide(); r.check:Hide()
		if it.sep then
			r:SetHeight(7); r.text:SetText(""); r.func = nil
			r.line:ClearAllPoints(); r.line:SetPoint("LEFT", 4, 0); r.line:SetPoint("RIGHT", -4, 0); r.line:Show()
			y = y + 7
		else
			r:SetHeight(18)
			r.text:ClearAllPoints()
			if it.header then
				r.text:SetPoint("LEFT", 6, 0)
				r.text:SetTextColor(GOLD[1], GOLD[2], GOLD[3]); r.func = nil
			else
				r.text:SetPoint("LEFT", 20, 0)
				r.text:SetTextColor(1, 1, 1)
				if it.checked then r.check:Show() end
				if it.nav then r.arrow:SetText(">") end
			end
			r.text:SetText(it.text or "")
			local w = r.text:GetStringWidth() + 44
			if w > width then width = w end
			y = y + 18
		end
	end
	for i = #items + 1, #menuRows do menuRows[i]:Hide() end
	menu:SetSize(width + 18, y + 9)
	for i = 1, #items do menuRows[i]:SetWidth(width) end
	menu:ClearAllPoints()
	local x = anchor:GetCenter() or 0
	local rightHalf = x * anchor:GetEffectiveScale() > (UIParent:GetWidth() * UIParent:GetEffectiveScale() / 2)
	if rightHalf then
		menu:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
	else
		menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
	end
	menuCatcher:Show()
	menu:Show()
end

-- ---------------------------------------------------------------------
-- Окно (класс)
-- ---------------------------------------------------------------------
local Window = {}
Window.__index = Window
SM.Window = Window

local TITLE_H = 40
local PAD = 9        -- толщина металлической рамки по бокам и снизу
local BODY_TOP = 7   -- отступ полос от нижней кромки шапки
local BAR_GAP = 1

function Window:GetMode()
	return SM.modeByKey[self.cfg.mode] or SM.modes[1]
end

function Window:GetView()
	if self.viewSeg then return self.viewSeg end
	if self.cfg.view == "overall" then return SM.overall end
	if SM.cleared and not SM.current then return SM.overall end
	return SM.current or SM.history[1] or SM.overall
end

function Window:SetView(which)
	if which == "overall" then
		self.cfg.view = "overall"; self.viewSeg = nil
	elseif which == "current" then
		self.cfg.view = "current"; self.viewSeg = nil
	else
		self.viewSeg = which
	end
	self:Refresh(true)
end

function Window:SetMode(key)
	self.cfg.mode = key
	self.scrollOffset = 0
	SM:CloseBreakdown()
	self:Refresh(true)
end

-- отчёт
function Window:BuildReport(n)
	local seg, mode = self:GetView(), self:GetMode()
	local list, total = SM:BuildList(seg, mode)
	local lines = { format("Sirus Meter: %s — %s", mode.title, SM:SegmentName(seg)) }
	for i = 1, min(n, #list) do
		local e = list[i]
		local pct = total > 0 and e.value / total * 100 or 0
		lines[#lines + 1] = format("%d. %s  %s", i, e.actor.name, mode.text(seg, e.actor, e.value, pct))
	end
	return lines
end

function Window:SendReport(channel)
	local lines = self:BuildReport(SM.db.reportLines)
	local target
	if channel == "WHISPER" then
		if not UnitExists("target") then return end
		target = UnitName("target")
	end
	for _, line in ipairs(lines) do
		if channel == "SELF" then
			DEFAULT_CHAT_FRAME:AddMessage("|cffffd100" .. line .. "|r")
		else
			SendChatMessage(line, channel, nil, target)
		end
	end
end

function Window:ReportMenuItems()
	local items = {
		{ text = L.report_to, header = true },
		{ text = L.ch_say,     func = function() self:SendReport("SAY") end },
		{ text = L.ch_party,   func = function() self:SendReport("PARTY") end },
		{ text = L.ch_raid,    func = function() self:SendReport("RAID") end },
		{ text = L.ch_guild,   func = function() self:SendReport("GUILD") end },
		{ text = L.ch_whisper, func = function() self:SendReport("WHISPER") end },
		{ text = L.ch_self,    func = function() self:SendReport("SELF") end },
		{ sep = true },
		{ text = L.report_lines, header = true },
	}
	for _, n in ipairs({ 3, 5, 10, 15 }) do
		items[#items + 1] = { text = tostring(n), checked = (SM.db.reportLines == n), keepOpen = true,
			func = function() SM.db.reportLines = n end }
	end
	return items
end

-- главное меню: режим (по категориям) / бой / окна
function Window:MainMenuItems()
	local w = self
	local items = { { text = L.menu_mode, header = true } }
	for _, cat in ipairs(SM.categories) do
		items[#items + 1] = { text = cat.title, nav = true, func = function()
			SM:ShowMenu(w.frame.btnMode, nil, function() return w:CategoryItems(cat) end)
		end }
	end
	items[#items + 1] = { sep = true }
	items[#items + 1] = { text = L.menu_fight, nav = true, func = function()
		SM:ShowMenu(w.frame.btnMode, nil, function() return w:SegmentItems() end)
	end }
	items[#items + 1] = { sep = true }
	items[#items + 1] = { text = L.menu_presets, nav = true, func = function()
		SM:ShowMenu(w.frame.btnMode, nil, function() return w:PresetItems() end)
	end }
	items[#items + 1] = { text = L.ds_title, func = function() SM:ShowDetail(w) end }
	items[#items + 1] = { text = L.menu_new, func = function() SM:NewWindow() end }
	if SM:OpenWindowCount() > 1 then
		items[#items + 1] = { text = L.menu_close, func = function() w:Close() end }
	end
	return items
end

function Window:CategoryItems(cat)
	local w = self
	local items = { { text = L.menu_back, nav = true, func = function()
		SM:ShowMenu(w.frame.btnMode, nil, function() return w:MainMenuItems() end)
	end }, { text = cat.title, header = true } }
	for _, m in ipairs(SM.modes) do
		if m.cat == cat.key then
			items[#items + 1] = { text = m.title, checked = (w.cfg.mode == m.key), func = function() w:SetMode(m.key) end }
		end
	end
	if cat.key == "custom" then
		items[#items + 1] = { sep = true }
		items[#items + 1] = { text = L.custom_new, func = function() SM:OpenCustomEditor() end }
		if #SM.db.custom > 0 then
			items[#items + 1] = { text = L.custom_manage, func = function() SM:OpenCustomEditor("manage") end }
		end
	end
	return items
end

function Window:SegmentItems()
	local w = self
	local view = w:GetView()
	local items = { { text = L.menu_back, nav = true, func = function()
		SM:ShowMenu(w.frame.btnMode, nil, function() return w:MainMenuItems() end)
	end }, { text = L.menu_lastfights, header = true } }
	local function label(h)
		return format("#%d %s (%s)", h.number or 0, SM:SegmentName(h), SM.Time(SM:SegDuration(h)))
	end
	local n = 0
	if SM.current then
		n = n + 1
		items[#items + 1] = { text = label(SM.current), checked = (view == SM.current), func = function() w:SetView("current") end }
	end
	for _, h in ipairs(SM.history) do
		if n >= SM.MAX_FIGHTS then break end
		n = n + 1
		items[#items + 1] = { text = label(h), checked = (view == h), func = function() w:SetView(h) end }
	end
	if n == 0 then items[#items + 1] = { text = L.menu_nofights, header = true } end
	return items
end

-- общий заголовок для дополнительных окон (разбор, настройки, график, сравнение ...)
function SM.MakeHeader(frame, onClose, fontSize)
	local H = 32
	local hdr = CreateFrame("Frame", nil, frame)
	hdr:SetPoint("TOPLEFT", 0, 0); hdr:SetPoint("TOPRIGHT", 0, 0)
	hdr:SetHeight(H)
	hdr:SetFrameLevel(frame:GetFrameLevel() + 3)
	local k, vmax = H / 109, 109 / 128
	local capL = hdr:CreateTexture(nil, "BACKGROUND")
	capL:SetTexture(TEX .. "hdr"); capL:SetTexCoord(0, 29 / 128, 0, vmax)
	capL:SetPoint("TOPLEFT"); capL:SetSize(29 * k, H)
	local capR = hdr:CreateTexture(nil, "BACKGROUND")
	capR:SetTexture(TEX .. "hdr"); capR:SetTexCoord(58 / 128, 81 / 128, 0, vmax)
	capR:SetPoint("TOPRIGHT"); capR:SetSize(23 * k, H)
	local midT = hdr:CreateTexture(nil, "BACKGROUND")
	midT:SetTexture(TEX .. "hdr"); midT:SetTexCoord(29 / 128, 58 / 128, 0, vmax)
	midT:SetPoint("TOPLEFT", capL, "TOPRIGHT"); midT:SetPoint("BOTTOMRIGHT", capR, "BOTTOMLEFT")
	local t = hdr:CreateFontString(nil, "OVERLAY")
	t:SetFont(FONT, fontSize or 14)
	t:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	t:SetShadowColor(0, 0, 0, 1); t:SetShadowOffset(1, -1)
	t:SetPoint("LEFT", 12, 0)
	t:SetJustifyH("LEFT")
	local close
	if onClose then
		close = MakeRoundButton(hdr, "btn-minus", 22, nil)
		close:SetPoint("RIGHT", -7, 0)
		close:SetScript("OnClick", onClose)
		t:SetPoint("RIGHT", close, "LEFT", -6, 0)
	end
	return t, close, hdr
end

-- меню правой кнопки по полосе: разбор / сравнение / график
function Window:BarMenuItems(entry)
	local w = self
	local a = entry.actor
	local items = {
		{ text = a.name, header = true },
		{ text = L.menu_breakdown, func = function() SM:ShowBreakdown(w, a) end },
	}
	if not w:GetMode().pseudo then
		items[#items + 1] = { text = L.menu_compare, nav = true, func = function()
			SM:ShowMenu(w.frame.btnMode, nil, function() return w:CompareItems(a) end)
		end }
	end
	if not w:GetMode().pseudo then
		items[#items + 1] = { text = L.ds_title, func = function() SM:ShowDetail(w, a, "char") end }
	end
	if w:GetMode().key == "byspell" then
		local on = SM.db.avoid[a.name]
		items[#items + 1] = { text = on and L.avoid_remove or L.avoid_add, func = function()
			SM.db.avoid[a.name] = (not on) or nil
			SM:RefreshAll(true)
		end }
	end
	return items
end

function Window:CompareItems(a)
	local w = self
	local seg, mode = w:GetView(), w:GetMode()
	local list = SM:BuildList(seg, mode)
	local items = { { text = L.menu_compare_with, header = true } }
	for i, e in ipairs(list) do
		if e.actor.key ~= a.key and #items < 24 then
			local other = e.actor
			items[#items + 1] = { text = i .. ". " .. other.name, func = function() SM:ShowCompare(w, a, other) end }
		end
	end
	return items
end

function Window:Create(id)
	local cfg = self.cfg
	local f = CreateFrame("Frame", "SirusMeterFrame" .. id, UIParent)
	self.frame = f
	f.window = self
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:SetResizable(true)
	f:SetMinResize(190, 90)
	f:SetMaxResize(700, 900)
	f:EnableMouse(true)
	f:EnableMouseWheel(true)
	-- корпус: рамка из потёртого металла + полупрозрачная заливка (прозрачность — из настроек)
	local bodyF = CreateFrame("Frame", nil, f)
	bodyF:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(TITLE_H - 3))
	bodyF:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
	local fill = bodyF:CreateTexture(nil, "BACKGROUND")
	fill:SetTexture(TEX .. "metal")
	fill:SetPoint("TOPLEFT", bodyF, "TOPLEFT", PAD - 3, -(PAD - 3))
	fill:SetPoint("BOTTOMRIGHT", bodyF, "BOTTOMRIGHT", -(PAD - 3), PAD - 3)
	Frame9(bodyF, "BORDER", "body", 20)
	f.fill = fill
	f.SetBackdropColor = function(self, r, g, b, a) self.fill:SetVertexColor(r, g, b, a) end

	-- шапка: металлическая планка (левый колпак, середина, правый колпак)
	local tb = CreateFrame("Frame", nil, f)
	tb:SetPoint("TOPLEFT", 0, 0)
	tb:SetPoint("TOPRIGHT", 0, 0)
	tb:SetHeight(TITLE_H)
	tb:SetFrameLevel(f:GetFrameLevel() + 3)
	local vmax = 109 / 128
	local capL = tb:CreateTexture(nil, "BACKGROUND")
	capL:SetTexture(TEX .. "hdr"); capL:SetTexCoord(0, 29 / 128, 0, vmax)
	capL:SetPoint("TOPLEFT"); capL:SetSize(11, TITLE_H)
	local capR = tb:CreateTexture(nil, "BACKGROUND")
	capR:SetTexture(TEX .. "hdr"); capR:SetTexCoord(58 / 128, 81 / 128, 0, vmax)
	capR:SetPoint("TOPRIGHT"); capR:SetSize(9, TITLE_H)
	local midT = tb:CreateTexture(nil, "BACKGROUND")
	midT:SetTexture(TEX .. "hdr"); midT:SetTexCoord(29 / 128, 58 / 128, 0, vmax)
	midT:SetPoint("TOPLEFT", capL, "TOPRIGHT"); midT:SetPoint("BOTTOMRIGHT", capR, "BOTTOMLEFT")
	f.titleBar = tb

	local BS = 27
	f.btnMode = MakeRoundButton(tb, "btn-arrow", BS, L.btn_mode)
	f.btnMode:SetPoint("LEFT", 8, 0)
	f.btnReset = MakeRoundButton(tb, "btn-minus", BS, L.btn_reset)
	f.btnReset:SetPoint("RIGHT", -7, 0)
	f.btnConfig = MakeRoundButton(tb, "btn-gear", BS, L.btn_config)
	f.btnConfig:SetPoint("RIGHT", f.btnReset, "LEFT", -3, 0)
	f.btnReport = MakeRoundButton(tb, "btn-text", BS, L.btn_report)
	f.btnReport:SetPoint("RIGHT", f.btnConfig, "LEFT", -3, 0)

	f.title = tb:CreateFontString(nil, "OVERLAY")
	f.title:SetFont(FONT, 14)
	f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	f.title:SetShadowColor(0, 0, 0, 1)
	f.title:SetShadowOffset(1, -1)
	f.title:SetPoint("LEFT", f.btnMode, "RIGHT", 7, 0)
	f.title:SetPoint("RIGHT", f.btnReport, "LEFT", -6, 0)
	f.title:SetJustifyH("LEFT")

	local w = self
	f.btnMode:SetScript("OnClick", function(btn) SM:ShowMenu(btn, nil, function() return w:MainMenuItems() end) end)
	f.btnReport:SetScript("OnClick", function(btn) SM:ShowMenu(btn, nil, function() return w:ReportMenuItems() end) end)
	f.btnConfig:SetScript("OnClick", function() SM:ToggleOptions() end)
	f.btnReset:SetScript("OnClick", function() StaticPopup_Show("SIRUSMETER_RESET") end)

	local function StartDrag() if not SM.db.locked then f:StartMoving() end end
	local function StopDrag()
		f:StopMovingOrSizing()
		local p, _, rp, x, y = f:GetPoint()
		cfg.point, cfg.relPoint, cfg.x, cfg.y = p, rp, x, y
	end
	for _, fr in ipairs({ f, tb }) do
		fr:EnableMouse(true)
		fr:RegisterForDrag("LeftButton")
		fr:SetScript("OnDragStart", StartDrag)
		fr:SetScript("OnDragStop", StopDrag)
	end
	f.StartDrag, f.StopDrag = StartDrag, StopDrag

	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(18, 18)
	grip:SetPoint("BOTTOMRIGHT", -2, 2)
	grip:SetFrameLevel(f:GetFrameLevel() + 10)
	local gt = grip:CreateTexture(nil, "OVERLAY")
	gt:SetAllPoints(); gt:SetTexture(0, 0, 0, 0)
	grip:SetScript("OnMouseDown", function() if not SM.db.locked then f:StartSizing("BOTTOMRIGHT") end end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
		cfg.width, cfg.height = f:GetWidth(), f:GetHeight()
		w:Refresh(true)
	end)
	f.grip = grip

	f:SetScript("OnSizeChanged", function() w:Refresh(true) end)
	f:SetScript("OnMouseWheel", function(_, delta) w:Scroll(delta) end)

	local acc = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		if SM.db.fadeOOC then
			local want = (SM.inCombat or f:IsMouseOver()) and 1 or 0.4
			if f.__alpha ~= want then f:SetAlpha(want); f.__alpha = want end
		elseif f.__alpha and f.__alpha ~= 1 then
			f:SetAlpha(1); f.__alpha = 1
		end
		acc = acc + elapsed
		local interval = SM.inCombat and 0.3 or 1.0
		if acc >= interval then
			acc = 0
			w:Refresh()
			if SM.RefreshExtras then SM:RefreshExtras() end
		end
	end)

	self.bars = {}
	self.scrollOffset = 0
	f:SetSize(cfg.width, cfg.height)
	self:ApplyLayout()
end

function Window:ApplyLayout()
	local f, cfg, db = self.frame, self.cfg, SM.db
	f:SetScale(db.scale)
	f:ClearAllPoints()
	f:SetPoint(cfg.point, UIParent, cfg.relPoint, cfg.x, cfg.y)
	f:SetBackdropColor(0.5, 0.5, 0.5, db.bgAlpha)
	SM:UpdateMetalAlpha()
	f.grip:EnableMouse(not db.locked)
	for _, b in ipairs(self.bars) do self:StyleBar(b) end
	self:Refresh(true)
end

function Window:ResetPosition()
	local cfg = self.cfg
	cfg.point, cfg.relPoint = "RIGHT", "RIGHT"
	cfg.x, cfg.y = -40 - 24 * (self.id - 1), -80 - 24 * (self.id - 1)
	self.frame:ClearAllPoints()
	self.frame:SetPoint(cfg.point, UIParent, cfg.relPoint, cfg.x, cfg.y)
end

function Window:Close()
	self.cfg.closed = true
	self.frame:Hide()
	SM:HideMenu()
end

-- тонкая контурная обводка текста (как просили) вместо тени; можно отключить в настройках
local function StyleText(fs, size)
	if SM.db.outline then
		fs:SetFont(FONT, size, "OUTLINE")
		fs:SetShadowOffset(0, 0)
	else
		fs:SetFont(FONT, size)
		fs:SetShadowColor(0, 0, 0, 1)
		fs:SetShadowOffset(1, -1)
	end
end

function Window:StyleBar(b)
	local db = SM.db
	b:SetHeight(db.barHeight)
	StyleText(b.text, db.fontSize)
	StyleText(b.value, db.fontSize)
	b.icon:SetSize(db.barHeight, db.barHeight)
	b.icon:SetShown(db.showIcons)
	b.back:ClearAllPoints()
	b.back:SetPoint("TOPRIGHT"); b.back:SetPoint("BOTTOMRIGHT")
	b.back:SetPoint("LEFT", db.showIcons and b.icon or b, db.showIcons and "RIGHT" or "LEFT", db.showIcons and 1 or 0, 0)
end

local function BarEnter(self)
	self.hl:Show()
	self.window:ShowBarTooltip(self)
end
local function BarLeave(self)
	self.hl:Hide()
	GameTooltip:Hide()
end

function Window:CreateBar(i)
	local f = self.frame
	local w = self
	local b = CreateFrame("Button", nil, f)
	b.window = self
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:EnableMouseWheel(true)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("LEFT", 0, 0)
	b.icon:SetTexture(CLASS_TEX)
	-- чёрный скруглённый контур как на макете, внутри — градиентная полоса
	b.back = CreateFrame("Frame", nil, b)
	local rnd = Round(b.back, 4, "rnd-fill", false)
	rnd:Fill(0.02, 0.03, 0.05, 0.92)
	b.sb = CreateFrame("StatusBar", nil, b.back)
	b.sb:SetPoint("TOPLEFT", 1.5, -1.5)
	b.sb:SetPoint("BOTTOMRIGHT", -1.5, 1.5)
	b.sb:SetStatusBarTexture(TEX .. "bar")
	b.sb:SetMinMaxValues(0, 1)
	b.track = b.sb:CreateTexture(nil, "BACKGROUND")
	b.track:SetAllPoints(); b.track:SetTexture(0.10, 0.11, 0.14, 0.95)
	b.text = b.sb:CreateFontString(nil, "OVERLAY")
	b.text:SetFont(FONT, 12)
	b.text:SetJustifyH("LEFT")
	b.text:SetShadowColor(0, 0, 0, 1); b.text:SetShadowOffset(1, -1)
	b.text:SetTextColor(1, 1, 1)
	b.text:SetPoint("LEFT", b.sb, "LEFT", 5, 0)
	b.value = b.sb:CreateFontString(nil, "OVERLAY")
	b.value:SetFont(FONT, 12)
	b.value:SetJustifyH("RIGHT")
	b.value:SetShadowColor(0, 0, 0, 1); b.value:SetShadowOffset(1, -1)
	b.value:SetTextColor(1, 1, 1)
	b.value:SetPoint("RIGHT", b.sb, "RIGHT", -5, 0)
	b.text:SetPoint("RIGHT", b.value, "LEFT", -6, 0)
	b.hl = b.sb:CreateTexture(nil, "OVERLAY")
	b.hl:SetAllPoints(); b.hl:SetTexture(1, 1, 1, 0.12); b.hl:Hide()
	b:SetScript("OnEnter", BarEnter)
	b:SetScript("OnLeave", BarLeave)
	b:SetScript("OnDragStart", function() f.StartDrag() end)
	b:SetScript("OnDragStop", function() f.StopDrag() end)
	b:SetScript("OnMouseWheel", function(_, d) w:Scroll(d) end)
	b:SetScript("OnClick", function(self, btn)
		if not self.entry or w:GetMode().noBreakdown then return end
		if btn == "LeftButton" then
			SM:ToggleBreakdown(w, self.entry.actor)
		else
			SM:ShowMenu(self, nil, function() return w:BarMenuItems(self.entry) end)
		end
	end)
	self:StyleBar(b)
	self.bars[i] = b
	return b
end

function Window:VisibleBars()
	local avail = self.frame:GetHeight() - TITLE_H - BODY_TOP - PAD
	local per = SM.db.barHeight + BAR_GAP
	return max(1, floor((avail + BAR_GAP) / per))
end

function Window:Scroll(delta)
	self.scrollOffset = max(0, self.scrollOffset - delta * 2)
	self:Refresh(true)
end

function Window:Refresh(force)
	local f = self.frame
	if not f or not f:IsShown() then return end
	local db = SM.db
	local seg, mode = self:GetView(), self:GetMode()

	local title = mode.title
	if seg == SM.overall then
		title = title .. " — " .. L.seg_overall:lower()
	elseif self.viewSeg then
		title = title .. " #" .. (seg.number or "?")
	end
	f.title:SetText(title)

	local list, total, top = SM:BuildList(seg, mode)
	local n = self:VisibleBars()
	local maxOffset = max(0, #list - n)
	if self.scrollOffset > maxOffset then self.scrollOffset = maxOffset end
	local offset = self.scrollOffset

	local pinned
	if db.pinSelf and #list > n and not mode.pseudo then
		local pg = SM:PlayerGUID()
		for rank, e in ipairs(list) do
			if e.actor.key == pg then
				if rank <= offset or rank > offset + n then pinned = rank end
				break
			end
		end
	end

	for i = 1, n do
		local b = self.bars[i] or self:CreateBar(i)
		local rank = offset + i
		if pinned and i == n then rank = pinned end
		local e = list[rank]
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(TITLE_H + BODY_TOP + (i - 1) * (db.barHeight + BAR_GAP)))
		b:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
		if e then
			local a = e.actor
			local be = b.entryData
			if not be then be = {}; b.entryData = be end
			be.actor, be.value = a, e.value
			b.entry = be
			local pct = total > 0 and e.value / total * 100 or 0
			local r, g, bl
			if db.classColors then r, g, bl = SM:ClassColor(a.barClass or a.class) else r, g, bl = 0.25, 0.45, 0.85 end
			b.sb:SetStatusBarColor(r, g, bl, 1)
			b.sb:SetValue(top > 0 and e.value / top or 0)
			b.text:SetText(db.showRank and (rank .. ". " .. a.name) or a.name)
			b.value:SetText(mode.text(seg, a, e.value, pct))
			if db.showIcons then
				local tc = a.class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[a.class]
				if tc then
					b.icon:SetTexture(CLASS_TEX); b.icon:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
				elseif mode.pseudo and a.spellId and GetSpellInfo then
					local ic
					if a.spellId == 0 then ic = "Interface\\Icons\\INV_Sword_04" else ic = select(3, GetSpellInfo(a.spellId)) end
					b.icon:SetTexture(ic or "Interface\\Icons\\INV_Misc_QuestionMark"); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
				elseif a.class == "ENEMY" then
					b.icon:SetTexture("Interface\\Icons\\Achievement_Boss_Illidan"); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
				else
					b.icon:SetTexture("Interface\\Icons\\Ability_Hunter_Pet_Bear"); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
				end
			end
			b:Show()
		else
			b.entry = nil
			b:Hide()
		end
	end
	for i = n + 1, #self.bars do self.bars[i]:Hide(); self.bars[i].entry = nil end
end

function Window:ShowBarTooltip(b)
	local e = b.entry
	if not e then return end
	local seg, mode = self:GetView(), self:GetMode()
	GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
	local a = e.actor
	local r, g, bl = SM:ClassColor(a.barClass or a.class)
	GameTooltip:AddLine(a.name, r, g, bl)
	GameTooltip:AddDoubleLine(mode.title, mode.text(seg, a, e.value, nil), 1, 0.82, 0, 1, 1, 1)
	if mode.tip then mode.tip(GameTooltip, seg, a, mode) end
	GameTooltip:Show()
end

-- ---------------------------------------------------------------------
-- Менеджер окон
-- ---------------------------------------------------------------------
function SM:NewWindowConfig(id)
	return {
		mode = "damage", view = "current",
		point = "RIGHT", relPoint = "RIGHT",
		x = -40 - 24 * (id - 1), y = -80 - 24 * (id - 1),
		width = 320, height = 190,
	}
end

local function MakeWindow(id)
	local cfg = SM.db.windows[id]
	local w = setmetatable({ id = id, cfg = cfg }, Window)
	SM.windows[id] = w
	w:Create(id)
	return w
end

SM.MakeWindow = MakeWindow

function SM:CreateWindows()
	for id = 1, #self.db.windows do
		local cfg = self.db.windows[id]
		if cfg and not cfg.closed then MakeWindow(id) end
	end
	if not next(self.windows) then
		self.db.windows[1].closed = nil
		MakeWindow(1)
	end
end

function SM:NewWindow()
	-- переиспользуем закрытый слот
	for id, cfg in ipairs(self.db.windows) do
		if cfg.closed then
			cfg.closed = nil
			local w = self.windows[id] or MakeWindow(id)
			w.frame:Show(); w:ApplyLayout()
			return w
		end
	end
	local id = #self.db.windows + 1
	self.db.windows[id] = self:NewWindowConfig(id)
	return MakeWindow(id)
end

function SM:OpenWindowCount()
	local n = 0
	for _, w in pairs(self.windows) do if not w.cfg.closed then n = n + 1 end end
	return n
end

function SM:EachWindow(fn)
	for _, w in pairs(self.windows) do
		if not w.cfg.closed then fn(w) end
	end
end

function SM:RefreshAll(force) self:EachWindow(function(w) w:Refresh(force) end) end
function SM:ApplyLayout() self:EachWindow(function(w) w:ApplyLayout() end) end

function SM:ValidateViews()
	self:EachWindow(function(w)
		local v = w.viewSeg
		if not v then return end
		if v == SM.overall or v == SM.current then return end
		for _, h in ipairs(SM.history) do if h == v then return end end
		w.viewSeg = nil
	end)
end

function SM:OnCombatStateChanged()
	if self.db.hideOutOfCombat then
		self:EachWindow(function(w) if self.inCombat then w.frame:Show() else w.frame:Hide() end end)
	end
	self:RefreshAll(true)
end

function SM:ShowWindow()
	self:EachWindow(function(w) w.frame:Show() end)
	self:RefreshAll(true)
end
function SM:HideWindow() self:EachWindow(function(w) w.frame:Hide() end) end
function SM:ToggleWindow()
	local any = false
	self:EachWindow(function(w) if w.frame:IsShown() then any = true end end)
	if any then self:HideWindow() else self:ShowWindow() end
end
function SM:ResetPosition() self:EachWindow(function(w) w:ResetPosition() end) end

StaticPopupDialogs["SIRUSMETER_RESET"] = {
	text = L.reset_confirm,
	button1 = YES, button2 = NO,
	OnAccept = function() SM:ResetAll(); SM:CloseBreakdown(); DEFAULT_CHAT_FRAME:AddMessage("|cffffd100Sirus Meter:|r " .. L.data_reset) end,
	timeout = 0, whileDead = 1, hideOnEscape = 1,
}
