--[[ Sirus Meter — Graph.lua
	Графики и хронология боя (аналог Time Data / Timeline в Details):
	  • линии «урон/лечение/полученный урон в секунду» по игрокам, сглаживание, подсказка под курсором;
	  • хронология: смерти, кулдауны, воскрешения, прерывания, рассеивания, срывы контроля, убийства.
	Линии рисуются узкими вертикальными текстурами (в 3.3.5 нет объекта Line).
]]
local ADDON, SM = ...
local L = SM.L
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil
local sort = table.sort
local format = string.format

local TEX = "Interface\\AddOns\\SirusMeter\\textures\\"
local FONT = STANDARD_TEXT_FONT

local COLS = 240            -- столбцов на графике
local COLW = 2              -- ширина столбца в пикселях
local CW = COLS * COLW      -- ширина области графика
local CH = 170              -- высота области графика
local LEFT = 104            -- поле под подписи оси Y и названия линий хронологии
local MAX_SERIES = 6
local LANE_H = 22

local g                     -- окно
local lines = {}            -- lines[s][col] = texture
local legend = {}
local markers = {}          -- пул маркеров хронологии

local KINDS = {
	{ "dmg",   "g_dmg" },
	{ "heal",  "g_heal" },
	{ "taken", "g_taken" },
	{ "timeline", "g_timeline" },
}

local LANES = {
	{ "death",  "lane_death",  { 0.90, 0.20, 0.20 } },
	{ "cd",     "lane_cd",     { 1.00, 0.82, 0.10 } },
	{ "ress",   "lane_ress",   { 0.25, 0.85, 0.35 } },
	{ "int",    "lane_int",    { 0.30, 0.80, 0.95 } },
	{ "dispel", "lane_dispel", { 0.45, 0.55, 1.00 } },
	{ "cc",     "lane_cc",     { 1.00, 0.55, 0.15 } },
	{ "frag",   "lane_frag",   { 0.90, 0.90, 0.90 } },
}

local function NiceMax(m)
	if m <= 0 then return 1 end
	local p = 10 ^ floor(math.log10(m))
	for _, k in ipairs({ 1, 2, 2.5, 5, 10 }) do
		if m <= p * k then return p * k end
	end
	return p * 10
end

local function SeriesColor(class, used)
	local r, gc, b = SM:ClassColor(class)
	local n = used[class or "?"] or 0
	used[class or "?"] = n + 1
	if n > 0 then
		local k = min(0.35 * n, 0.7)
		r, gc, b = r + (1 - r) * k, gc + (1 - gc) * k, b + (1 - b) * k
	end
	return r, gc, b
end

-- ---------------------------------------------------------------------
-- Сбор рядов
-- ---------------------------------------------------------------------
local function Collect(seg, kind)
	local ser = seg.series and seg.series[kind]
	local list = {}
	if not ser then return list, nil end
	for key, arr in pairs(ser) do
		if key ~= "*" then
			local total = 0
			for _, v in pairs(arr) do total = total + v end
			local a = seg.actors[key]
			list[#list + 1] = { key = key, name = a and a.name or tostring(key), class = a and a.class, arr = arr, total = total }
		end
	end
	sort(list, function(x, y) return x.total > y.total end)
	local all = ser["*"]
	return list, all
end

local function RateAt(arr, sec, k, maxSec)
	local sum, n = 0, 0
	for s = sec - k, sec + k do
		if s >= 1 and s <= maxSec then
			sum = sum + (arr[s] or 0)
			n = n + 1
		end
	end
	return n > 0 and sum / n or 0
end

-- ---------------------------------------------------------------------
-- Окно
-- ---------------------------------------------------------------------
local function GetLine(s, col)
	local row = lines[s]
	if not row then row = {}; lines[s] = row end
	local t = row[col]
	if not t then
		t = g.chart:CreateTexture(nil, "ARTWORK")
		row[col] = t
	end
	return t
end

local function GetMarker(i)
	local m = markers[i]
	if m then return m end
	m = CreateFrame("Button", nil, g.chart)
	m:SetSize(5, LANE_H - 6)
	m.tex = m:CreateTexture(nil, "ARTWORK")
	m.tex:SetAllPoints()
	m:SetScript("OnEnter", function(self)
		local e = self.ev
		if not e then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local r, gc, b = SM:ClassColor(e.class)
		GameTooltip:AddLine(e.name or "?", r, gc, b)
		GameTooltip:AddLine(SM.Time(e.t), 1, 0.82, 0)
		if e.text then GameTooltip:AddLine(e.text, 1, 1, 1) end
		GameTooltip:Show()
	end)
	m:SetScript("OnLeave", function() GameTooltip:Hide() end)
	markers[i] = m
	return m
end

local function GetLegend(i)
	local row = legend[i]
	if row then return row end
	row = CreateFrame("Button", nil, g)
	row:SetSize(CW, 16)
	row.sw = row:CreateTexture(nil, "ARTWORK")
	row.sw:SetSize(10, 10); row.sw:SetPoint("LEFT", LEFT, 0)
	row.name = row:CreateFontString(nil, "OVERLAY")
	row.name:SetFont(FONT, 11); row.name:SetPoint("LEFT", row.sw, "RIGHT", 6, 0)
	row.name:SetJustifyH("LEFT")
	row.total = row:CreateFontString(nil, "OVERLAY")
	row.total:SetFont(FONT, 11); row.total:SetPoint("RIGHT", -2, 0)
	row.total:SetJustifyH("RIGHT")
	row:SetScript("OnClick", function(self)
		if self.key then
			g.hidden[self.key] = not g.hidden[self.key]
			SM:RefreshGraph(true)
		end
	end)
	row:SetScript("OnEnter", function(self) self.name:SetTextColor(1, 1, 1) end)
	row:SetScript("OnLeave", function(self) SM:RefreshGraph(true) end)
	legend[i] = row
	return row
end

local function HideAll(startSeries)
	for s = startSeries, #lines do
		for _, t in pairs(lines[s]) do t:Hide() end
	end
end

local function CreateGraph()
	g = CreateFrame("Frame", "SirusMeterGraph", UIParent)
	g:SetSize(LEFT + CW + 24, 416)
	g:SetPoint("CENTER", UIParent, "CENTER", 40, 0)
	g:SetFrameStrata("FULLSCREEN_DIALOG")
	g:SetMovable(true); g:SetClampedToScreen(true)
	g:EnableMouse(true)
	g:RegisterForDrag("LeftButton")
	g:SetScript("OnDragStart", g.StartMoving)
	g:SetScript("OnDragStop", g.StopMovingOrSizing)
	SM.Skin(g, 0.04, 0.04, 0.05, 0.95, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterGraph")

	g.title = SM.MakeHeader(g, function() g:Hide() end)

	-- вкладки
	g.tabs = {}
	for i, k in ipairs(KINDS) do
		local t = CreateFrame("Button", nil, g)
		t:SetSize(({ 118, 128, 128, 92 })[i], 20)
		SM.Skin(t, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 5)
		t.text = t:CreateFontString(nil, "OVERLAY")
		t.text:SetFont(FONT, 11); t.text:SetPoint("CENTER")
		t.text:SetText(L[k[2]])
		t.kind = k[1]
		t:SetScript("OnClick", function(self) g.kind = self.kind; SM:RefreshGraph(true) end)
		g.tabs[i] = t
	end
	g.tabs[1]:SetPoint("TOPLEFT", 14, -40)
	for i = 2, 4 do g.tabs[i]:SetPoint("LEFT", g.tabs[i - 1], "RIGHT", 4, 0) end

	-- сглаживание
	g.smoothBtns = {}
	for i, v in ipairs({ 1, 3, 5, 10 }) do
		local b = CreateFrame("Button", nil, g)
		b:SetSize(26, 18)
		SM.Skin(b, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 4)
		b.text = b:CreateFontString(nil, "OVERLAY")
		b.text:SetFont(FONT, 10); b.text:SetPoint("CENTER"); b.text:SetText(v .. "с")
		b.value = v
		b:SetScript("OnClick", function(self) g.smooth = self.value; SM:RefreshGraph(true) end)
		g.smoothBtns[i] = b
	end
	g.smoothBtns[4]:SetPoint("TOPRIGHT", -16, -64)
	for i = 3, 1, -1 do g.smoothBtns[i]:SetPoint("RIGHT", g.smoothBtns[i + 1], "LEFT", -3, 0) end
	g.smoothLabel = g:CreateFontString(nil, "OVERLAY")
	g.smoothLabel:SetFont(FONT, 10); g.smoothLabel:SetTextColor(0.7, 0.7, 0.7)
	g.smoothLabel:SetText(L.g_smooth)
	g.smoothLabel:SetPoint("RIGHT", g.smoothBtns[1], "LEFT", -6, 0)

	-- область графика
	g.chart = CreateFrame("Frame", nil, g)
	g.chart:SetSize(CW, CH)
	g.chart:SetPoint("TOPLEFT", LEFT, -88)
	g.chart:EnableMouse(true)
	local bg = g.chart:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(); bg:SetTexture(0, 0, 0, 0.5)
	-- тонкая бронзовая окантовка области графика
	local function edge(p1, p2, w, h)
		local e = g.chart:CreateTexture(nil, "OVERLAY")
		e:SetTexture(0.62, 0.50, 0.30, 0.9)
		e:SetPoint(p1, g.chart, p1, 0, 0); e:SetPoint(p2, g.chart, p2, 0, 0)
		if w then e:SetWidth(w) end
		if h then e:SetHeight(h) end
	end
	edge("TOPLEFT", "TOPRIGHT", nil, 1); edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
	edge("TOPLEFT", "BOTTOMLEFT", 1, nil); edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
	g.grid = {}
	g.ylabels = {}
	for i = 1, 4 do
		local ln = g.chart:CreateTexture(nil, "BORDER")
		ln:SetTexture(0.6, 0.5, 0.2, i == 4 and 0.5 or 0.22)
		ln:SetHeight(1)
		ln:SetPoint("BOTTOMLEFT", g.chart, "BOTTOMLEFT", 0, floor(CH * i / 4) - 1)
		ln:SetPoint("BOTTOMRIGHT", g.chart, "BOTTOMRIGHT", 0, floor(CH * i / 4) - 1)
		g.grid[i] = ln
		local lb = g:CreateFontString(nil, "OVERLAY")
		lb:SetFont(FONT, 10); lb:SetTextColor(0.75, 0.75, 0.75)
		lb:SetPoint("RIGHT", g.chart, "BOTTOMLEFT", -4, floor(CH * i / 4) - 1)
		lb:SetJustifyH("RIGHT")
		g.ylabels[i] = lb
	end
	g.xlabels = {}
	for i = 0, 4 do
		local lb = g:CreateFontString(nil, "OVERLAY")
		lb:SetFont(FONT, 10); lb:SetTextColor(0.75, 0.75, 0.75)
		lb:SetPoint("TOP", g.chart, "BOTTOMLEFT", floor(CW * i / 4), -3)
		g.xlabels[i] = lb
	end
	g.lanelabels = {}
	for i, ln in ipairs(LANES) do
		local lb = g:CreateFontString(nil, "OVERLAY")
		lb:SetFont(FONT, 10); lb:SetTextColor(ln[3][1], ln[3][2], ln[3][3])
		lb:SetText(L[ln[2]]); lb:SetPoint("RIGHT", g.chart, "TOPLEFT", -4, -(i - 1) * LANE_H - LANE_H / 2)
		lb:SetJustifyH("RIGHT")
		g.lanelabels[i] = lb
	end
	g.lanebg = {}
	for i = 1, #LANES do
		local t = g.chart:CreateTexture(nil, "BORDER")
		t:SetTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0.0)
		t:SetPoint("TOPLEFT", g.chart, "TOPLEFT", 0, -(i - 1) * LANE_H)
		t:SetPoint("TOPRIGHT", g.chart, "TOPRIGHT", 0, -(i - 1) * LANE_H)
		t:SetHeight(LANE_H)
		g.lanebg[i] = t
	end

	-- курсор и подсказка
	g.cursor = g.chart:CreateTexture(nil, "OVERLAY")
	g.cursor:SetTexture(1, 1, 1, 0.45); g.cursor:SetWidth(1); g.cursor:SetHeight(CH)
	g.cursor:Hide()
	g.chart:SetScript("OnEnter", function() g.hover = true end)
	g.chart:SetScript("OnLeave", function() g.hover = false; g.cursor:Hide(); GameTooltip:Hide() end)
	g.chart:SetScript("OnUpdate", function(self)
		if not g.hover or g.kind == "timeline" or not g.drawn or not g.dur then return end
		local x = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
		local col = floor(x / COLW)
		if col < 0 or col >= COLS then g.cursor:Hide(); GameTooltip:Hide(); return end
		g.cursor:ClearAllPoints()
		g.cursor:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", col * COLW, 0)
		g.cursor:Show()
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:AddLine(SM.Time((col + 0.5) / COLS * g.dur), 1, 0.82, 0)
		for _, s in ipairs(g.shown) do
			local r, gc, b = s.r, s.g, s.b
			GameTooltip:AddDoubleLine(s.name, SM.Rate(s.values[col + 1] or 0), r, gc, b, 1, 1, 1)
		end
		GameTooltip:Show()
	end)

	g.msg = g:CreateFontString(nil, "OVERLAY")
	g.msg:SetFont(FONT, 12); g.msg:SetTextColor(0.8, 0.8, 0.8)
	g.msg:SetPoint("CENTER", g.chart, "CENTER")
	g.msg:SetWidth(CW - 40)

	g.drawn = false
	g.kind = "dmg"
	g.smooth = 5
	g.hidden = {}
	g.shown = {}
	g:Hide()
end

-- ---------------------------------------------------------------------
-- Отрисовка
-- ---------------------------------------------------------------------
local function DrawSeries(seg)
	local kind = g.kind
	local list, all = Collect(seg, kind)
	local dur = max(SM:SegDuration(seg), 1)
	g.dur = dur
	local maxSec = max(ceil(dur), 1)
	local k = floor(g.smooth / 2)
	local picks = {}
	local used = {}

	-- отбор: топ-N + выбранный игрок
	for i = 1, min(#list, MAX_SERIES) do picks[#picks + 1] = list[i] end
	if g.focus then
		local has = false
		for _, p in ipairs(picks) do if p.key == g.focus then has = true end end
		if not has then
			for _, e in ipairs(list) do
				if e.key == g.focus then picks[min(#picks + (#picks < MAX_SERIES and 1 or 0), MAX_SERIES)] = e; break end
			end
		end
	end
	if all then
		local total = 0
		for _, v in pairs(all) do total = total + v end
		picks[#picks + 1] = { key = "*", name = L.g_group, class = nil, arr = all, total = total, isGroup = true }
	end

	-- значения по столбцам
	g.shown = {}
	local peak = 0
	local entries = {}
	for _, p in ipairs(picks) do
		local r, gc, b
		if p.isGroup then r, gc, b = 1, 1, 1 else r, gc, b = SeriesColor(p.class, used) end
		local vals = {}
		for c = 1, COLS do
			local sec = floor((c - 0.5) / COLS * dur) + 1
			vals[c] = RateAt(p.arr, sec, k, maxSec)
		end
		local visible = not g.hidden[p.key]
		if p.isGroup and g.hidden[p.key] == nil then visible = false end
		p.r, p.g, p.b, p.values, p.visible, p.name = r, gc, b, vals, visible, p.name
		entries[#entries + 1] = p
		if visible then
			g.shown[#g.shown + 1] = p
			for c = 1, COLS do if vals[c] > peak then peak = vals[c] end end
		end
	end
	local top = NiceMax(peak)

	for i = 1, 4 do g.ylabels[i]:SetText(SM.Num(top * i / 4)) end

	local si = 0
	for _, p in ipairs(entries) do
		if p.visible then
			si = si + 1
			local prevH
			for c = 1, COLS do
				local h = floor(p.values[c] / top * CH + 0.5)
				local lo, hi = h, h
				if prevH then lo, hi = min(prevH, h), max(prevH, h) end
				local t = GetLine(si, c)
				t:ClearAllPoints()
				t:SetPoint("BOTTOMLEFT", g.chart, "BOTTOMLEFT", (c - 1) * COLW, max(lo - 1, 0))
				t:SetSize(COLW, max(hi - lo + 2, 2))
				t:SetTexture(p.r, p.g, p.b, p.isGroup and 0.7 or 0.95)
				t:Show()
				prevH = h
			end
			for c = COLS + 1, #lines[si] do if lines[si][c] then lines[si][c]:Hide() end end
		end
	end
	HideAll(si + 1)

	-- подписи времени
	for i = 0, 4 do g.xlabels[i]:SetText(SM.Time(dur * i / 4)); g.xlabels[i]:Show() end

	-- легенда (клик — спрятать / показать)
	for i, p in ipairs(entries) do
		local row = GetLegend(i)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", g, "TOPLEFT", 0, -(88 + CH + 22 + (i - 1) * 16))
		row.key = p.key
		row.sw:SetTexture(p.r, p.g, p.b, p.visible and 1 or 0.25)
		row.name:SetText(p.name)
		if p.visible then row.name:SetTextColor(1, 1, 1) else row.name:SetTextColor(0.5, 0.5, 0.5) end
		row.total:SetText(SM.Num(p.total))
		row.total:SetTextColor(0.8, 0.8, 0.8)
		row:Show()
	end
	for i = #entries + 1, #legend do legend[i]:Hide() end
	g.msg:SetText(#list == 0 and L.g_nodata or "")
end

local function DrawTimeline(seg)
	local dur = max(SM:SegDuration(seg), 1)
	g.dur = dur
	HideAll(1)
	for i = 1, 4 do g.ylabels[i]:SetText("") end
	for i = 0, 4 do g.xlabels[i]:SetText(SM.Time(dur * i / 4)); g.xlabels[i]:Show() end
	for i = 1, #legend do legend[i]:Hide() end
	local laneIndex = {}
	for i, ln in ipairs(LANES) do laneIndex[ln[1]] = i end
	local n = 0
	for _, e in ipairs(seg.events or {}) do
		local li = laneIndex[e.ty]
		if li and e.t <= dur + 1 then
			n = n + 1
			local m = GetMarker(n)
			m.ev = e
			local c = LANES[li][3]
			m.tex:SetTexture(c[1], c[2], c[3], (g.focus and e.key ~= g.focus) and 0.35 or 1)
			m:ClearAllPoints()
			m:SetPoint("TOPLEFT", g.chart, "TOPLEFT", min(floor(e.t / dur * CW), CW - 5), -(li - 1) * LANE_H - 3)
			m:Show()
		end
	end
	for i = n + 1, #markers do markers[i]:Hide() end
	g.msg:SetText(n == 0 and L.g_noevents or "")
end

function SM:RefreshGraph(force)
	if not g or not g:IsShown() or not g.window then return end
	local now = GetTime()
	if not force then
		if g.lastDraw and (now - g.lastDraw) < (SM.inCombat and 1.0 or 2.0) then return end
	end
	g.lastDraw = now
	local seg = g.window:GetView()
	local timeline = (g.kind == "timeline")

	for _, t in ipairs(g.tabs) do
		local on = (t.kind == g.kind)
		t:SetBackdropBorderColor(on and 1 or 0.40, on and 0.82 or 0.37, on and 0.2 or 0.32, 1)
		t.text:SetTextColor(on and 1 or 0.7, on and 0.82 or 0.7, on and 0 or 0.7)
	end
	for _, b in ipairs(g.smoothBtns) do
		local on = (b.value == g.smooth)
		b:SetBackdropBorderColor(on and 1 or 0.40, on and 0.82 or 0.37, on and 0.2 or 0.32, 1)
		b.text:SetTextColor(on and 1 or 0.7, on and 0.82 or 0.7, on and 0 or 0.7)
		if timeline then b:Hide() else b:Show() end
	end
	if timeline then g.smoothLabel:Hide() else g.smoothLabel:Show() end
	for i, gr in ipairs(g.grid) do if timeline then gr:Hide() else gr:Show() end end
	for i, lb in ipairs(g.lanelabels) do if timeline then lb:Show() else lb:Hide() end end
	for i, lb in ipairs(g.lanebg) do if timeline then lb:Show() else lb:Hide() end end

	local who = g.focus and seg.actors[g.focus] and seg.actors[g.focus].name
	g.title:SetText(L.graph_title .. " — " .. SM:SegmentName(seg) .. (who and (" · " .. who) or ""))

	if seg == SM.overall or not seg.series then
		g.drawn = false
		g.cursor:Hide()
		HideAll(1)
		for i = 1, #markers do markers[i]:Hide() end
		for i = 1, #legend do legend[i]:Hide() end
		for i = 0, 4 do g.xlabels[i]:SetText("") end
		for i = 1, 4 do g.ylabels[i]:SetText("") end
		g.msg:SetText(seg == SM.overall and L.g_overall or L.g_noseries)
		return
	end
	g.drawn = true
	if timeline then DrawTimeline(seg) else
		for i = 1, #markers do markers[i]:Hide() end
		DrawSeries(seg)
	end
end

function SM:ShowGraph(window, actor)
	if not g then CreateGraph() end
	g.window = window
	g.focus = actor and actor.key or nil
	g.hidden = {}
	local m = window:GetMode().key
	if m == "healing" or m == "hps" or m == "overheal" or m == "absorbs" then g.kind = "heal"
	elseif m == "taken" or m == "healtaken" then g.kind = "taken"
	else g.kind = "dmg" end
	g:Show()
	self:RefreshGraph(true)
end

function SM:CloseGraph() if g then g:Hide() end end
