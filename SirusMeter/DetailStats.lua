--[[ Sirus Meter — DetailStats.lua (0.7.0)
	«Детальная статистика» — одно большое окно, две вкладки, без подвкладок:
	  • «Персонаж» — слева модель (танцует) и карточки показателей, справа график с полосой ротации,
	    ниже рядом: способности, аптаймы, ресурсы, выживаемость, питомцы;
	  • «Группа и рейд» — рейтинги урона, лечения, полученного урона, прерывания, диспелы, огонь по своим,
	    смерти и общий график.
	Дизайн рассчитан на фиксированный размер DW x DH и масштабируется под экран.
]]
local ADDON, SM = ...
local L = SM.L
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil
local sort, format = table.sort, string.format

local FONT = STANDARD_TEXT_FONT
local TFONT = "Fonts\\ARIALN.TTF"

local DW, DH = 1180, 700                 -- расчётный размер окна
local PX, PY = 14, 70                    -- левый верхний угол страницы
local PW, PH = DW - 28, DH - PY - 14     -- размер страницы (1152 x 616)
local ROW_H = 16
local DANCE = 69                         -- номер анимации «танец» (можно изменить: /sm anim N)

local ds

local function SetF(fs, size, flags)
	if not fs:SetFont(TFONT, size, flags) then fs:SetFont(FONT, size, flags) end
end
local function FS(parent, size, r, g, b)
	local f = parent:CreateFontString(nil, "OVERLAY")
	SetF(f, size)
	if r then f:SetTextColor(r, g, b) end
	return f
end

local function Clock(t)
	t = max(t or 0, 0)
	return format("%d:%02d", floor(t / 60), floor(t % 60))
end

local function NiceMax(m)
	if m <= 0 then return 1 end
	local p = 10 ^ floor(math.log10(m))
	for _, k in ipairs({ 1, 2, 2.5, 5, 10 }) do
		if m <= p * k then return p * k end
	end
	return p * 10
end

local iconCache = {}
local function SpellIcon(id, name)
	if id and id > 0 then
		local ic = iconCache[id]
		if not ic then
			ic = select(3, GetSpellInfo(id)) or "Interface\\Icons\\INV_Misc_QuestionMark"
			iconCache[id] = ic
		end
		return ic
	end
	if name then
		local ic = select(3, GetSpellInfo(name))
		if not ic then
			-- «Питомец: Способность» — пробуем часть после префикса
			local tail = name:match("^.-: (.+)$")
			if tail then ic = select(3, GetSpellInfo(tail)) end
		end
		if ic then return ic end
	end
	if id == 0 and (not name or name == L.melee or name == "Ближний бой" or name == "Melee") then
		return "Interface\\Icons\\INV_Sword_04"
	end
	return "Interface\\Icons\\INV_Misc_QuestionMark"
end

-- колонка таблицы: заголовок и пояснение берутся из локализации (ds_c_*, ds_h_*)
local function C(key, w, align, icon, title)
	return { title = title or L["ds_c_" .. key], tip = L["ds_h_" .. key], w = w, align = align, icon = icon }
end

local function IsPlayerActor(a)
	return a and not a.enemy and a.class ~= "PET" and a.class ~= "ENEMY"
end

-- ---------------------------------------------------------------------
-- Элементы оформления
-- ---------------------------------------------------------------------
local function Edge(frame, a)
	a = a or 0.9
	local function e(p1, p2, w, h)
		local t = frame:CreateTexture(nil, "OVERLAY")
		t:SetTexture(0.62, 0.50, 0.30, a)
		t:SetPoint(p1, frame, p1, 0, 0); t:SetPoint(p2, frame, p2, 0, 0)
		if w then t:SetWidth(w) end
		if h then t:SetHeight(h) end
	end
	e("TOPLEFT", "TOPRIGHT", nil, 1); e("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
	e("TOPLEFT", "BOTTOMLEFT", 1, nil); e("TOPRIGHT", "BOTTOMRIGHT", 1, nil)
end

local function Recess(parent)
	local f = CreateFrame("Frame", nil, parent)
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(); bg:SetTexture(0, 0, 0, 0.38)
	Edge(f)
	return f
end

local function SetActive(btn, on)
	btn:SetBackdropBorderColor(on and 1 or 0.62, on and 0.82 or 0.50, on and 0.2 or 0.30, 1)
	btn.text:SetTextColor(on and 1 or 0.78, on and 0.82 or 0.78, on and 0 or 0.78)
end

local function MakeButton(parent, w, h, text, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, h)
	SM.Skin(b, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 5)
	b.text = FS(b, 11)
	b.text:SetPoint("CENTER"); b.text:SetText(text or "")
	b:SetScript("OnClick", onClick)
	SetActive(b, false)
	return b
end

-- панель с заголовком
local function Panel(parent, title, w, h, x, y)
	local p = Recess(parent)
	p:SetSize(w, h)
	p:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
	p.title = FS(p, 11, 1, 0.82, 0)
	p.title:SetPoint("TOPLEFT", 6, -4)
	p.title:SetText(title or "")
	return p
end

-- ---------------------------------------------------------------------
-- Таблица (колонки задаются весами, поэтому всегда помещаются в панель)
-- ---------------------------------------------------------------------
local function CreateTable(parent, top)
	local tv = CreateFrame("Frame", nil, parent)
	tv:SetPoint("TOPLEFT", parent, "TOPLEFT", 3, -(top or 20))
	tv:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -3, 3)
	tv.rows, tv.heads, tv.offset = {}, {}, 0
	tv:EnableMouseWheel(true)
	tv.thumb = tv:CreateTexture(nil, "OVERLAY")
	tv.thumb:SetTexture(0.62, 0.50, 0.30, 0.7)
	tv.thumb:SetWidth(3)
	tv:SetScript("OnMouseWheel", function(self, d)
		self.offset = max(0, min(self.maxOffset or 0, self.offset - d * 2))
		SM.RenderTable(self)
	end)
	return tv
end

local function GetRow(tv, i)
	local r = tv.rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, tv)
	r:SetHeight(ROW_H)
	r:SetPoint("TOPLEFT", tv, "TOPLEFT", 0, -(i * ROW_H))
	r:SetPoint("RIGHT", tv, "RIGHT", -6, 0)
	r.bar = r:CreateTexture(nil, "BACKGROUND")
	r.bar:SetPoint("TOPLEFT", 0, 0); r.bar:SetPoint("BOTTOMLEFT", 0, 0)
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetSize(ROW_H - 2, ROW_H - 2)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.cells = {}
	for c = 1, 9 do
		local fs = FS(r, 11)
		fs:SetHeight(ROW_H)
		r.cells[c] = fs
	end
	r.hl = r:CreateTexture(nil, "HIGHLIGHT")
	r.hl:SetAllPoints(); r.hl:SetTexture(1, 1, 1, 0.08)
	r:SetScript("OnEnter", function(self)
		local d = self.data
		if not d or (d.header and not d.tip and not d.desc) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:ClearLines()
		local shown = false
		if d.spellId and d.spellId > 0 then
			-- родная подсказка игры: описание заклинания/эффекта
			local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, "spell:" .. d.spellId)
			shown = ok and (GameTooltip:NumLines() or 0) > 0
			if not shown then GameTooltip:ClearLines() end
		end
		if not shown and not d.noTitle then
			GameTooltip:AddLine(d.fullName or (d.cells and d.cells[1]) or "?", 1, 1, 1, true)
		end
		if d.tip then
			if shown then GameTooltip:AddLine(" ") end
			d.tip(GameTooltip)
		end
		if d.desc then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine(d.desc, 0.75, 0.85, 1, true)
		end
		GameTooltip:Show()
	end)
	r:SetScript("OnLeave", function() GameTooltip:Hide() end)
	r:SetScript("OnClick", function(self) if self.data and self.data.onClick then self.data.onClick() end end)
	tv.rows[i] = r
	return r
end

function SM.RenderTable(tv)
	local d = tv.data
	if not d then return end
	local cols, rows = d.cols, d.rows
	local height, width = tv:GetHeight(), tv:GetWidth()
	local vis = max(floor(height / ROW_H) - 1, 1)
	tv.maxOffset = max(#rows - vis, 0)
	if tv.offset > tv.maxOffset then tv.offset = tv.maxOffset end
	-- ширины колонок из весов
	local sum, gaps, iconW = 0, 0, 0
	for _, c in ipairs(cols) do sum = sum + (c.w or 1); gaps = gaps + 4; if c.icon then iconW = ROW_H end end
	local avail = max(width - 12 - gaps - iconW, 40)
	local xs, ws, x = {}, {}, 3
	for i, c in ipairs(cols) do
		ws[i] = max(floor(avail * (c.w or 1) / sum), 10)
		xs[i] = x + (c.icon and ROW_H or 0)
		x = xs[i] + ws[i] + 4
	end
	for i, c in ipairs(cols) do
		local hb = tv.heads[i]
		if not hb then
			hb = CreateFrame("Button", nil, tv)
			hb:SetHeight(ROW_H)
			hb.text = FS(hb, 10, 0.85, 0.7, 0.3)
			hb.text:SetAllPoints()
			hb:SetScript("OnEnter", function(self)
				local col = self.col
				if not col or not (col.tip or col.title) then return end
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:SetText(col.title or "", 1, 0.82, 0)
				if col.tip then GameTooltip:AddLine(col.tip, 0.9, 0.9, 0.9, true) end
				GameTooltip:Show()
			end)
			hb:SetScript("OnLeave", function() GameTooltip:Hide() end)
			tv.heads[i] = hb
		end
		hb.col = c
		hb:ClearAllPoints()
		hb:SetWidth(ws[i])
		hb.text:SetJustifyH(c.align or "LEFT")
		hb:SetPoint("TOPLEFT", tv, "TOPLEFT", xs[i], 0)
		hb.text:SetText(c.title or ""); hb:Show()
	end
	for i = #cols + 1, #tv.heads do tv.heads[i]:Hide() end
	for i = 1, vis do
		local r = GetRow(tv, i)
		local data = rows[tv.offset + i]
		if not data then
			r.data = nil; r:Hide()
		else
			r.data = data
			r:Show()
			if data.icon then
				r.icon:SetTexture(data.icon); r.icon:Show()
				r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", r, "LEFT", 1, 0)
			else
				r.icon:Hide()
			end
			if data.frac and data.frac > 0 and not data.header then
				local c = data.color or { 0.55, 0.45, 0.25 }
				r.bar:SetTexture(c[1], c[2], c[3], 0.32)
				r.bar:SetWidth(max((width - 8) * min(data.frac, 1), 1)); r.bar:Show()
			else
				r.bar:Hide()
			end
			for c = 1, #cols do
				local fs = r.cells[c]
				fs:ClearAllPoints()
				fs:SetWidth(ws[c]); fs:SetJustifyH(cols[c].align or "LEFT")
				fs:SetPoint("LEFT", r, "LEFT", xs[c], 0)
				local txt = data.cells and data.cells[c]
				fs:SetText(txt ~= nil and txt or "")
				if data.header then fs:SetTextColor(1, 0.82, 0)
				elseif c == 1 and data.color and data.nameColor then fs:SetTextColor(data.color[1], data.color[2], data.color[3])
				else fs:SetTextColor(0.93, 0.93, 0.93) end
				fs:Show()
			end
			for c = #cols + 1, 9 do r.cells[c]:Hide() end
		end
	end
	for i = vis + 1, #tv.rows do tv.rows[i]:Hide() end
	if tv.maxOffset > 0 then
		local th = max((height - 4) * vis / #rows, 12)
		tv.thumb:ClearAllPoints()
		tv.thumb:SetHeight(th)
		tv.thumb:SetPoint("TOPRIGHT", tv, "TOPRIGHT", -1, -2 - (height - 4 - th) * (tv.offset / tv.maxOffset))
		tv.thumb:Show()
	else
		tv.thumb:Hide()
	end
end

local function SetTable(tv, cols, rows)
	tv.data = { cols = cols, rows = rows }
	SM.RenderTable(tv)
end

-- ---------------------------------------------------------------------
-- График (+ полоса ротации)
-- ---------------------------------------------------------------------
local BINS = 160
local MAX_ICONS = 90
local MAX_TICKS = 260
local MAX_MARKS = 80

local function CreateChart(parent, top, stripH)
	local ch = CreateFrame("Frame", nil, parent)
	ch:SetPoint("TOPLEFT", parent, "TOPLEFT", 5, -top)
	ch:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -5, 4)
	ch.left = 44
	ch.stripH = stripH or 0
	ch:EnableMouse(true)
	ch:EnableMouseWheel(true)
	ch.area = Recess(ch)
	ch.area:SetPoint("TOPLEFT", ch, "TOPLEFT", ch.left, 0)
	ch.area:SetPoint("RIGHT", ch, "RIGHT", 0, 0)
	ch.area:SetPoint("BOTTOM", ch, "BOTTOM", 0, ch.stripH > 0 and (ch.stripH + 36) or 16)
	ch.bars, ch.marks, ch.icons, ch.ticks = {}, {}, {}, {}
	ch.grid, ch.ylabels, ch.xlabels = {}, {}, {}
	for i = 1, 4 do
		local ln = ch.area:CreateTexture(nil, "BORDER")
		ln:SetTexture(0.6, 0.5, 0.2, 0.2)
		ln:SetHeight(1)
		ch.grid[i] = ln
		ch.ylabels[i] = FS(ch, 9, 0.75, 0.75, 0.75)
		ch.ylabels[i]:SetWidth(ch.left - 4); ch.ylabels[i]:SetJustifyH("RIGHT")
	end
	for i = 0, 4 do ch.xlabels[i] = FS(ch, 9, 0.75, 0.75, 0.75) end
	ch.msg = FS(ch, 12, 0.8, 0.8, 0.8)
	ch.msg:SetPoint("CENTER", ch.area, "CENTER", 0, 0)
	ch.cursor = ch.area:CreateTexture(nil, "OVERLAY")
	ch.cursor:SetTexture(1, 1, 1, 0.5); ch.cursor:SetWidth(1); ch.cursor:Hide()
	if ch.stripH > 0 then
		ch.strip = Recess(ch)
		ch.strip:SetPoint("BOTTOMLEFT", ch, "BOTTOMLEFT", ch.left, 0)
		ch.strip:SetPoint("BOTTOMRIGHT", ch, "BOTTOMRIGHT", 0, 0)
		ch.strip:SetHeight(ch.stripH)
		ch.striplabel = FS(ch, 10, 0.85, 0.7, 0.3)
		ch.striplabel:SetPoint("RIGHT", ch.strip, "LEFT", -4, 0)
		ch.striplabel:SetText(L.ds_rotation)
	end
	return ch
end

local function ChartGeom(ch)
	ch.cw = max(ch.area:GetWidth(), 50)
	ch.ch = max(ch.area:GetHeight(), 20)
	for i = 1, 4 do
		ch.grid[i]:ClearAllPoints()
		ch.grid[i]:SetPoint("LEFT", ch.area, "LEFT", 1, 0); ch.grid[i]:SetPoint("RIGHT", ch.area, "RIGHT", -1, 0)
		ch.grid[i]:SetPoint("BOTTOM", ch.area, "BOTTOM", 0, ch.ch * i / 4 - 1)
		ch.ylabels[i]:ClearAllPoints()
		ch.ylabels[i]:SetPoint("RIGHT", ch.area, "LEFT", -4, 0)
		ch.ylabels[i]:SetPoint("TOP", ch.area, "BOTTOM", 0, ch.ch * i / 4 + 5)
	end
	for i = 0, 4 do
		ch.xlabels[i]:ClearAllPoints()
		ch.xlabels[i]:SetPoint("TOP", ch.area, "BOTTOMLEFT", ch.cw * i / 4, -2)
	end
end

local function GetBar(ch, i)
	local b = ch.bars[i]
	if not b then b = ch.area:CreateTexture(nil, "ARTWORK"); ch.bars[i] = b end
	return b
end
local function GetMark(ch, i)
	local m = ch.marks[i]
	if not m then
		m = ch.area:CreateTexture(nil, "OVERLAY")
		m:SetTexture(1, 0.82, 0.1, 0.85); m:SetWidth(2)
		ch.marks[i] = m
	end
	return m
end
local function GetTick(ch, i)
	local t = ch.ticks[i]
	if not t then
		t = ch.strip:CreateTexture(nil, "ARTWORK")
		t:SetTexture(0.85, 0.7, 0.3, 0.6); t:SetWidth(1); t:SetHeight(6)
		ch.ticks[i] = t
	end
	return t
end
local KIND_COLOR = {
	[0] = { 0.55, 0.55, 0.55, 0.25 }, [1] = { 0.25, 0.45, 0.85, 0.55 },
	[2] = { 0.20, 0.70, 0.60, 0.55 }, [3] = { 0.85, 0.25, 0.25, 0.60 },
}
local function GetIcon(ch, i)   -- блок ротации: иконка + полоса по длительности каста
	local b = ch.icons[i]
	if not b then
		b = CreateFrame("Button", nil, ch.strip)
		b:SetHeight(28)
		b.bg = b:CreateTexture(nil, "BACKGROUND")
		b.bg:SetAllPoints()
		b.tex = b:CreateTexture(nil, "ARTWORK")
		b.tex:SetSize(24, 24); b.tex:SetPoint("LEFT", 2, 0)
		b.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		b.txt = FS(b, 10, 1, 1, 1)
		b.txt:SetPoint("LEFT", b.tex, "RIGHT", 3, 0); b.txt:SetPoint("RIGHT", b, "RIGHT", -2, 0)
		b.txt:SetJustifyH("LEFT"); b.txt:SetHeight(14)
		b:EnableMouseWheel(true)
		b:SetScript("OnMouseWheel", function(_, d) ch.OnWheel(d) end)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.name or "?", 1, 1, 1)
			GameTooltip:AddDoubleLine(L.ds_cast_target, self.target or "—", 1, 0.82, 0, 1, 1, 1)
			GameTooltip:AddDoubleLine(L.ds_cast_start, Clock(self.t or 0), 1, 0.82, 0, 1, 1, 1)
			if (self.dur or 0) > 0 then GameTooltip:AddDoubleLine(L.ds_cast_dur, format("%.1f %s", self.dur, L.ds_sec), 1, 0.82, 0, 1, 1, 1) end
			GameTooltip:AddLine(L["ds_cast_k" .. (self.kind or 0)] or "", 0.7, 0.8, 1)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		ch.icons[i] = b
	end
	return b
end

local function ChartRange(ch)
	local total = ch.total or 1
	local t0, t1 = 0, total
	if ch.view then t0, t1 = ch.view[1], ch.view[2] end
	t0 = max(0, min(t0, total)); t1 = max(t0 + 1, min(t1, total))
	return t0, t1, total
end

local function HideAll(ch, msg)
	for _, b in ipairs(ch.bars) do b:Hide() end
	for _, m in ipairs(ch.marks) do m:Hide() end
	for _, i in ipairs(ch.icons) do i:Hide() end
	for _, t in ipairs(ch.ticks) do t:Hide() end
	for i = 1, 4 do ch.ylabels[i]:SetText("") end
	for i = 0, 4 do ch.xlabels[i]:SetText("") end
	ch.msg:SetText(msg or ""); ch.msg:Show()
	ch.drawn = false
	ch.vals = nil
end

local function DrawChart(ch, seg, key, kind, color, rot)
	ch.seg, ch.key, ch.kind, ch.color, ch.rot = seg, key, kind, color, rot
	ChartGeom(ch)
	if not seg then HideAll(ch, L.ds_empty); return end
	if seg.isOverall then HideAll(ch, L.ds_overall_nodata); return end
	local ser = seg.series and seg.series[kind]
	local arr = ser and ser[key]
	ch.total = max(SM:SegDuration(seg), 1)
	local log = rot and seg.castLog and seg.castLog[key]
	if not arr and not (log and log.n > 0) then
		HideAll(ch, seg.series and L.ds_empty or L.ds_no_series); return
	end
	ch.msg:Hide()
	ch.drawn = true
	local t0, t1 = ChartRange(ch)
	local span = t1 - t0
	local binSec = span / BINS
	local bw = ch.cw / BINS
	local vals, vmax = {}, 0
	if arr then
		for b = 1, BINS do
			local s0 = t0 + (b - 1) * binSec
			local s1 = s0 + binSec
			local sum = 0
			for i = max(floor(s0) + 1, 1), floor(s1 - 1e-9) + 1 do
				local v = arr[i]
				if v then
					local ov = min(s1, i) - max(s0, i - 1)
					if ov > 0 then sum = sum + v * ov end
				end
			end
			local rate = sum / binSec
			vals[b] = rate
			if rate > vmax then vmax = rate end
		end
	end
	local top = NiceMax(vmax)
	ch.top, ch.vals, ch.binSec, ch.t0, ch.t1 = top, vals, binSec, t0, t1
	for b = 1, BINS do
		local bar = GetBar(ch, b)
		local v = vals[b] or 0
		if v > 0 then
			bar:ClearAllPoints()
			bar:SetPoint("BOTTOMLEFT", ch.area, "BOTTOMLEFT", (b - 1) * bw, 0)
			bar:SetSize(max(bw - 0.5, 1), min(max(ch.ch * v / top, 1), ch.ch))
			bar:SetTexture(color[1], color[2], color[3], 0.9)
			bar:Show()
		else
			bar:Hide()
		end
	end
	for i = 1, 4 do ch.ylabels[i]:SetText(SM.Num(top * i / 4)) end
	for i = 0, 4 do ch.xlabels[i]:SetText(Clock(t0 + span * i / 4)) end
	local n = 0
	for _, ev in ipairs(seg.events or {}) do
		if ev.ty == "cd" and (key == "*" or ev.key == key) and ev.t >= t0 and ev.t <= t1 and n < MAX_MARKS then
			n = n + 1
			local m = GetMark(ch, n)
			m:ClearAllPoints()
			m:SetPoint("BOTTOMLEFT", ch.area, "BOTTOMLEFT", (ev.t - t0) / span * ch.cw - 1, 0)
			m:SetHeight(ch.ch); m:Show()
		end
	end
	for i = n + 1, #ch.marks do ch.marks[i]:Hide() end
	for _, i in ipairs(ch.icons) do i:Hide() end
	for _, t in ipairs(ch.ticks) do t:Hide() end
	if ch.strip and log and log.n > 0 then
		local sw = ch.strip:GetWidth()
		if not sw or sw < 10 then sw = ch.cw end
		local lastRight, ni, nt = -100, 0, 0
		for i = 1, log.n do
			local t = log.t[i]
			local d = log.d and log.d[i] or 0
			local k = log.k and log.k[i] or 0
			if t + d >= t0 and t <= t1 then
				local x0 = (t - t0) / span * sw
				local w = d / span * sw
				local left, bw = x0, max(w, 24)
				if x0 < 0 then left = 0; bw = max(w + x0, 24) end
				if k ~= 4 and left >= lastRight - 0.5 and ni < MAX_ICONS then
					bw = min(bw, sw - left)
					ni = ni + 1
					local b = GetIcon(ch, ni)
					local id = log.id[i]
					local nm = log.nm and log.nm[i]
					b.tex:SetTexture(SpellIcon(id, nm))
					b.name = nm or ((id and id ~= 0 and (GetSpellInfo(id))) or L.melee)
					b.t, b.dur, b.kind = t, d, k
					b.target = log.tg and log.tg[i] or nil
					local col = KIND_COLOR[k] or KIND_COLOR[0]
					b.bg:SetTexture(col[1], col[2], col[3], col[4])
					b.txt:SetText(bw > 90 and b.name or "")
					b:ClearAllPoints()
					b:SetPoint("LEFT", ch.strip, "LEFT", left, 0)
					b:SetWidth(max(bw, 8))
					b:Show()
					lastRight = left + bw
				elseif nt < MAX_TICKS and x0 >= 0 then
					nt = nt + 1
					local tk = GetTick(ch, nt)
					tk:ClearAllPoints()
					tk:SetPoint("BOTTOMLEFT", ch.strip, "BOTTOMLEFT", x0, 1)
					tk:Show()
				end
			end
		end
	end
end

local function ChartRedraw(ch)
	if ch.seg then DrawChart(ch, ch.seg, ch.key, ch.kind, ch.color, ch.rot) end
end

local function CursorFrac(ch)
	local scale = ch.area:GetEffectiveScale()
	local cx = GetCursorPosition() / scale
	local left = ch.area:GetLeft()
	if not left then return nil end
	return (cx - left) / ch.cw, cx
end

local function SetupChartInput(ch)
	ch.OnWheel = function(delta)
		if not ch.drawn then return end
		local t0, t1, total = ChartRange(ch)
		local span = t1 - t0
		local f = max(0, min(1, CursorFrac(ch) or 0.5))
		local tc = t0 + f * span
		local ns = max(5, min(span * (delta > 0 and 0.75 or 1.33), total))
		local nt0 = max(0, min(tc - f * ns, total - ns))
		if ns >= total - 0.01 then ch.view = nil else ch.view = { nt0, nt0 + ns } end
		ChartRedraw(ch)
	end
	ch:SetScript("OnMouseWheel", function(_, d) ch.OnWheel(d) end)
	ch:SetScript("OnMouseDown", function(self, btn)
		if btn ~= "LeftButton" or not self.drawn then return end
		local t0, t1 = ChartRange(self)
		local _, cx = CursorFrac(self)
		self.drag = { x = cx, t0 = t0, span = t1 - t0 }
	end)
	ch:SetScript("OnMouseUp", function(self) self.drag = nil end)
	local acc = 0
	ch:SetScript("OnUpdate", function(self, el)
		if not self.drawn then return end
		acc = acc + el
		if acc < 0.03 then return end
		acc = 0
		if self.drag and self.view then
			local _, cx = CursorFrac(self)
			local dt = -(cx - self.drag.x) / self.cw * self.drag.span
			local nt0 = max(0, min(self.drag.t0 + dt, (self.total or 1) - self.drag.span))
			self.view = { nt0, nt0 + self.drag.span }
			ChartRedraw(self)
		end
		if self.area:IsMouseOver() and self.vals and not self.drag then
			local f = CursorFrac(self)
			if f and f >= 0 and f <= 1 then
				local b = max(1, min(BINS, floor(f * BINS) + 1))
				local t = self.t0 + f * (self.t1 - self.t0)
				self.cursor:ClearAllPoints()
				self.cursor:SetPoint("BOTTOM", self.area, "BOTTOMLEFT", f * self.cw, 0)
				self.cursor:SetHeight(self.ch); self.cursor:Show()
				GameTooltip:SetOwner(self.area, "ANCHOR_CURSOR")
				GameTooltip:ClearLines()
				GameTooltip:AddLine(Clock(t), 1, 1, 1)
				GameTooltip:AddDoubleLine(L.ds_c_value, SM.Rate(self.vals[b] or 0), 1, 0.82, 0, 1, 1, 1)
				for _, ev in ipairs(self.seg.events or {}) do
					if ev.ty == "cd" and (self.key == "*" or ev.key == self.key) and math.abs(ev.t - t) <= (self.binSec * 1.5) then
						GameTooltip:AddLine(L.ds_burst .. ": " .. (ev.text or "?") .. (self.key == "*" and (" (" .. (ev.name or "?") .. ")") or ""), 1, 0.82, 0.1)
					end
				end
				GameTooltip:Show()
			else
				self.cursor:Hide(); GameTooltip:Hide()
			end
		else
			self.cursor:Hide()
			if not self.drag and GameTooltip:IsShown() and GameTooltip:GetOwner() == self.area then GameTooltip:Hide() end
		end
	end)
	ch:SetScript("OnLeave", function(self) self.cursor:Hide(); self.drag = nil; GameTooltip:Hide() end)
end

-- ---------------------------------------------------------------------
-- Выбор боя и игрока
-- ---------------------------------------------------------------------
local function SegExists(seg)
	if seg == SM.overall or seg == SM.current then return true end
	for _, h in ipairs(SM.history) do if h == seg then return true end end
	return false
end

local function CurSeg()
	if not ds then return nil end
	if ds.seg and SegExists(ds.seg) then return ds.seg end
	ds.seg = nil
	if ds.window and ds.window.GetView then return ds.window:GetView() end
	if SM.cleared and not SM.current then return SM.overall end
	return SM.current or SM.history[1] or SM.overall
end

local function GroupActors(seg)
	local list = {}
	for _, a in pairs(seg.actors) do
		if IsPlayerActor(a) then list[#list + 1] = a end
	end
	sort(list, function(x, y)
		local vx, vy = x.damage + x.healing, y.damage + y.healing
		if vx ~= vy then return vx > vy end
		return (x.name or "") < (y.name or "")
	end)
	return list
end

local function CurActor(seg)
	local a = ds.actorKey and seg.actors[ds.actorKey]
	if a then return a end
	local me = SM:PlayerGUID()
	a = me and seg.actors[me]
	if not a then a = GroupActors(seg)[1] end
	if a then ds.actorKey = a.key end
	return a
end

local function UnitForGUID(guid)
	if not guid then return nil end
	if UnitGUID("player") == guid then return "player" end
	for i = 1, 4 do if UnitGUID("party" .. i) == guid then return "party" .. i end end
	for i = 1, 40 do if UnitGUID("raid" .. i) == guid then return "raid" .. i end end
	return nil
end

local function ColorOf(a)
	local r, g, b = SM:ClassColor(a and a.class)
	return { r, g, b }
end

local function GoToChar(key)
	ds.actorKey = key
	ds.tab = "char"
	ds.cChar.view = nil
	SM:RefreshDetail(true)
end

-- ---------------------------------------------------------------------
-- Показатели персонажа
-- ---------------------------------------------------------------------
local IDLE_GAP = 2.0   -- если ничего не происходит дольше этого — это простой
local GCD = 1.5        -- мгновенное заклинание занимает глобальный кулдаун

-- Простой: время боя, когда персонаж ничего не делал. «Занятое» время — касты (с их длительностью,
-- мгновенные = 1,5 с), каналы и автоатака. Простоем считается каждая пауза длиннее IDLE_GAP.
local function IdleStats(seg, a, dur)
	local log = seg.castLog and seg.castLog[a.key]
	if not log or log.n == 0 or seg.isOverall then return nil end
	local iv = {}
	for i = 1, log.n do
		local d = log.d and log.d[i] or 0
		local k = log.k and log.k[i] or 0
		local t = log.t[i]
		iv[#iv + 1] = { t, t + (d > 0 and d or (k == 4 and 0.6 or GCD)) }
	end
	sort(iv, function(x, y) return x[1] < y[1] end)
	local idle, longest, longestAt, cur = 0, 0, 0, 0
	local function gap(from, to)
		local g = to - from
		if g > IDLE_GAP then
			idle = idle + g
			if g > longest then longest, longestAt = g, from end
		end
	end
	for _, v in ipairs(iv) do
		if v[1] > cur then gap(cur, v[1]) end
		if v[2] > cur then cur = v[2] end
	end
	gap(cur, dur)
	return min(idle / dur * 100, 100), longest, longestAt
end

local function CharStats(seg, a)
	local dur = max(SM:SegDuration(seg), 1)
	local td, th = SM:ActorTime(seg, a, "d"), SM:ActorTime(seg, a, "h")
	local s = { dur = dur }
	s.dps = a.damage / td
	s.hps = a.healing / th
	s.active = min(max(a.damage > 0 and td or 0, a.healing > 0 and th or 0) / dur * 100, 100)
	local casts = 0
	for _, c in pairs(a.casts or {}) do casts = casts + c.n end
	s.casts = casts
	s.cpm = casts / (dur / 60)
	local hits, crits = 0, 0
	for _, sp in pairs(a.spells) do hits = hits + sp.hits; crits = crits + sp.crits end
	for _, sp in pairs(a.hspells) do hits = hits + sp.hits; crits = crits + sp.crits end
	s.crit = hits > 0 and crits / hits * 100 or nil
	s.idle, s.longest, s.longestAt = IdleStats(seg, a, dur)
	local attacks = (a.hitsTaken or 0) + (a.avoidCount or 0)
	s.avoid = attacks > 0 and (a.avoidCount or 0) / attacks * 100 or nil
	return s
end

local CARDS = {
	{ id = "damage", label = "ds_k_damage", val = function(a, s) return SM.Num(a.damage) end,
	  tip = function(t, a, s) t:AddDoubleLine(L.ds_k_dps, SM.Rate(s.dps), 1, 0.82, 0, 1, 1, 1) end },
	{ id = "dps", label = "ds_k_dps", val = function(a, s) return SM.Rate(s.dps) end },
	{ id = "heal", label = "ds_k_heal2", val = function(a, s) return SM.Num(a.healing) end,
	  tip = function(t, a, s) t:AddDoubleLine(L.overheal_short, SM.Num(a.overheal or 0), 1, 0.82, 0, 1, 1, 1) end },
	{ id = "hps", label = "ds_k_hps", val = function(a, s) return SM.Rate(s.hps) end },
	{ id = "active", label = "ds_k_active", val = function(a, s) return SM.Pct(s.active) end,
	  tip = function(t, a, s) t:AddLine(L.ds_k_active_tip, 0.9, 0.9, 0.9, true) end },
	{ id = "idle", label = "ds_k_idle", val = function(a, s) return s.idle and SM.Pct(s.idle) or "-" end,
	  color = function(a, s)
		if not s.idle then return 0.7, 0.7, 0.7 end
		if s.idle < 10 then return 0.4, 1, 0.4 elseif s.idle < 25 then return 1, 0.82, 0.2 else return 1, 0.4, 0.3 end
	  end,
	  tip = function(t, a, s)
		t:AddLine(L.ds_k_idle_tip, 0.9, 0.9, 0.9, true)
		if s.longest and s.longest > 0 then t:AddDoubleLine(L.ds_k_longest, format("%.1f %s @ %s", s.longest, L.ds_sec, Clock(s.longestAt)), 1, 0.82, 0, 1, 1, 1) end
	  end },
	{ id = "cpm", label = "ds_k_cpm", val = function(a, s) return s.casts > 0 and format("%.1f", s.cpm) or "-" end,
	  tip = function(t, a, s) t:AddDoubleLine(L.ds_c_casts, s.casts, 1, 0.82, 0, 1, 1, 1) end },
	{ id = "crit", label = "ds_c_crit", val = function(a, s) return s.crit and SM.Pct(s.crit) or "-" end },
	{ id = "taken", label = "ds_g_taken", val = function(a, s) return SM.Num(a.dmgTaken or 0) end,
	  tip = function(t, a, s) t:AddDoubleLine(L.ds_k_dps, SM.Rate((a.dmgTaken or 0) / s.dur), 1, 0.82, 0, 1, 1, 1) end },
	{ id = "avoid", label = "ds_k_avoid", val = function(a, s) return s.avoid and SM.Pct(s.avoid) or "-" end,
	  tip = function(t, a, s) t:AddDoubleLine(L.ds_g_deaths, a.deaths or 0, 1, 0.82, 0, 1, 1, 1) end },
}

-- ---------------------------------------------------------------------
-- Таблицы персонажа
-- ---------------------------------------------------------------------
local function SumMiss(s)
	local n = 0
	if s.miss then for _, v in pairs(s.miss) do n = n + v end end
	return n
end

local function RowsAbilities(seg, a)
	local mode = ds.abMode or "dmg"
	local dur = max(SM:SegDuration(seg), 1)
	local rows, cols = {}, nil
	if mode == "casts" then
		cols = { C("spell", 5, nil, true), C("casts", 1.2, "RIGHT"), C("cpm", 1.6, "RIGHT") }
		local list = {}
		for _, c in pairs(a.casts or {}) do list[#list + 1] = c end
		sort(list, function(x, y) return x.n > y.n end)
		local topn = list[1] and list[1].n or 1
		for _, c in ipairs(list) do
			rows[#rows + 1] = { cells = { c.name, c.n, format("%.1f", c.n / (dur / 60)) }, icon = SpellIcon(c.id, c.name), spellId = c.id, frac = c.n / topn }
		end
		if #rows == 0 then rows[1] = { cells = { L.ds_empty } } end
		return cols, rows
	end
	local src = (mode == "heal") and a.hspells or a.spells
	cols = {
		C("spell", 4.4, nil, true), C("casts", 1, "RIGHT"), C("hits", 1, "RIGHT"),
		mode == "heal" and C("overheal", 1.4, "RIGHT", nil, L.overheal_short) or C("miss", 1.4, "RIGHT"),
		C("crit", 1.1, "RIGHT"), C("min", 1.2, "RIGHT"), C("avg", 1.2, "RIGHT"), C("max", 1.2, "RIGHT"), C("total", 1.5, "RIGHT"),
	}
	local list, grand = {}, 0
	for _, s in pairs(src) do
		if s.total > 0 then list[#list + 1] = s; grand = grand + s.total end
	end
	sort(list, function(x, y) return x.total > y.total end)
	local topv = list[1] and list[1].total or 1
	local sc, sh, sm = 0, 0, 0
	for _, s in ipairs(list) do
		local c = a.casts and a.casts[s.name]
		local n = c and c.n or 0
		local hits = s.hits + (s.ticks or 0)
		local direct = s.total - (s.tickTotal or 0)
		local avg = (s.hits > 0 and direct / s.hits) or ((s.ticks or 0) > 0 and (s.tickTotal or 0) / s.ticks) or 0
		local miss
		if mode == "heal" then
			local all = s.total + (s.over or 0)
			miss = all > 0 and SM.Pct((s.over or 0) / all * 100) or "-"
		else
			local m = SumMiss(s); sm = sm + m; miss = m > 0 and m or "-"
		end
		sc = sc + n; sh = sh + hits
		rows[#rows + 1] = {
			cells = { s.name, n > 0 and n or "-", hits, miss, s.hits > 0 and SM.Pct(s.crits / s.hits * 100) or "-",
				SM.Num(s.min or 0), SM.Num(avg), SM.Num(s.max or 0), SM.Num(s.total) },
			icon = SpellIcon(s.id, s.name), spellId = s.id, frac = s.total / topv,
			tip = function(tip)
				tip:AddDoubleLine(L.ds_c_total, SM.Num(s.total) .. " (" .. SM.Pct(s.total / max(grand, 1) * 100) .. ")", 1, 0.82, 0, 1, 1, 1)
				tip:AddDoubleLine(L.ds_c_dps, SM.Rate(s.total / dur), 1, 0.82, 0, 1, 1, 1)
				if s.miss then for t, v in pairs(s.miss) do tip:AddDoubleLine(t, v, 0.8, 0.8, 0.8, 1, 1, 1) end end
			end,
		}
	end
	if #rows > 0 then
		rows[#rows + 1] = { header = true, desc = L.ds_d_total_row, cells = { L.ds_total_row, sc, sh, mode == "heal" and "" or sm, "", "", "", "", SM.Num(grand) } }
	else
		rows[1] = { cells = { L.ds_empty } }
	end
	return cols, rows
end

local function AuraRows(seg, tbl, dur, rows, descAura)
	local now = GetTime()
	local live = seg.live or (seg.isOverall and SM.inCombat)
	local list = {}
	for name, b in pairs(tbl) do
		local up = b.uptime
		if live and b.applied then up = up + (now - b.applied) end
		if up > 0 then list[#list + 1] = { name = name, id = b.id, up = up, count = b.count or 0 } end
	end
	sort(list, function(x, y) return x.up > y.up end)
	for _, e in ipairs(list) do
		local pct = min(e.up / dur * 100, 100)
		rows[#rows + 1] = { cells = { e.name, SM.Pct(pct), Clock(e.up) }, icon = SpellIcon(e.id, e.name), spellId = e.id, frac = pct / 100, color = { 0.3, 0.6, 0.35 }, desc = descAura,
			tip = function(tip) tip:AddDoubleLine(L.ds_c_uptime, SM.Pct(pct) .. " (" .. Clock(e.up) .. ")", 1, 0.82, 0, 1, 1, 1); tip:AddDoubleLine(L.ds_c_count, e.count, 1, 0.82, 0, 1, 1, 1) end }
	end
	return #list
end

local function RowsUptimes(seg, a)
	local dur = max(SM:SegDuration(seg), 1)
	local cols = { C("name", 4, nil, true), C("uptime", 1.4, "RIGHT"), C("time", 1.2, "RIGHT") }
	local rows = { { header = true, desc = L.ds_d_buffs, cells = { L.ds_buffs } } }
	if AuraRows(seg, a.buffs, dur, rows, L.ds_d_aura_buff) == 0 then rows[#rows + 1] = { cells = { L.ds_empty } } end
	rows[#rows + 1] = { header = true, desc = L.ds_d_debuffs, cells = { L.ds_debuffs } }
	if AuraRows(seg, a.debuffs, dur, rows, L.ds_d_aura_debuff) == 0 then rows[#rows + 1] = { cells = { L.ds_empty } } end
	return cols, rows
end

local RES = { { "mana", "ds_r_mana" }, { "rage", "ds_r_rage" }, { "energy", "ds_r_energy" }, { "runic", "ds_r_runic" } }

local function RowsResources(seg, a)
	local cols = { C("name", 3), C("gained", 1.5, "RIGHT"), C("spent", 1.5, "RIGHT"), C("capped", 1.4, "RIGHT") }
	local rows = {}
	local mine = (a.key == SM:PlayerGUID())
	for _, r in ipairs(RES) do
		local k = r[1]
		local gained = a.res and a.res[k] or 0
		local used = a.resUsed and a.resUsed[k] or 0
		local cap = a.resCap and a.resCap[k] or 0
		if gained > 0 or used > 0 or cap > 0 then
			rows[#rows + 1] = { header = true, desc = L.ds_d_res_head, cells = { L[r[2]], SM.Num(gained), mine and SM.Num(used) or "-", (mine and cap > 0) and format("%.1f%s", cap, L.ds_sec) or "-" } }
			local list = {}
			for name, v in pairs(a.resSpells and a.resSpells[k] or {}) do list[#list + 1] = { name = name, v = type(v) == "table" and v.total or v } end
			sort(list, function(x, y) return x.v > y.v end)
			for i = 1, min(#list, 5) do
				rows[#rows + 1] = { cells = { "  " .. list[i].name, SM.Num(list[i].v), "", "" }, fullName = list[i].name, spellId = a.resIds and a.resIds[list[i].name], desc = L.ds_d_res_src, frac = list[i].v / max(gained, 1), color = { 0.3, 0.45, 0.7 } }
			end
		end
	end
	if #rows == 0 then rows[1] = { cells = { L.ds_empty } } end
	return cols, rows
end

local function RowsSurvival(seg, a)
	local cols = { C("name", 4, nil, true), C("count", 1, "RIGHT"), C("total", 1.5, "RIGHT"), C("pct", 1.2, "RIGHT") }
	local rows = {}
	rows[#rows + 1] = { header = true, desc = L.ds_d_avoid, cells = { L.ds_avoid } }
	local attacks = (a.hitsTaken or 0) + (a.avoidCount or 0)
	local any = false
	for t, v in pairs(a.avoid or {}) do
		any = true
		rows[#rows + 1] = { cells = { L["ds_av_" .. t:lower()] or t, v, "", attacks > 0 and SM.Pct(v / attacks * 100) or "" }, desc = L["ds_d_av_" .. t:lower()], frac = attacks > 0 and v / attacks or 0, color = { 0.3, 0.6, 0.35 } }
	end
	if not any then rows[#rows + 1] = { cells = { L.ds_empty } } end
	rows[#rows + 1] = { header = true, desc = L.ds_d_cds, cells = { L.ds_cds } }
	local cds = {}
	for _, s in pairs(a.cdSpells or {}) do cds[#cds + 1] = s end
	sort(cds, function(x, y) return x.total > y.total end)
	for _, s in ipairs(cds) do rows[#rows + 1] = { cells = { s.name, s.total, "", "" }, icon = SpellIcon(s.id, s.name), spellId = s.id } end
	for _, ev in ipairs(seg.events or {}) do
		if ev.ty == "cd" and ev.key == a.key then rows[#rows + 1] = { cells = { "  " .. Clock(ev.t) .. "  " .. (ev.text or "?"), "", "", "" } } end
	end
	if #cds == 0 then rows[#rows + 1] = { cells = { L.ds_empty } } end
	local dt = max(a.dmgTaken or 0, 1)
	rows[#rows + 1] = { header = true, desc = L.ds_d_taken_src, cells = { L.ds_taken_src, "", SM.Num(a.dmgTaken or 0), "" } }
	local list = {}
	for _, s in pairs(a.takenSpells or {}) do list[#list + 1] = s end
	sort(list, function(x, y) return x.total > y.total end)
	for i = 1, min(#list, 8) do
		local s = list[i]
		rows[#rows + 1] = { cells = { s.name, s.hits, SM.Num(s.total), SM.Pct(s.total / dt * 100) }, icon = SpellIcon(s.id, s.name), spellId = s.id, frac = s.total / dt, color = { 0.7, 0.3, 0.3 }, desc = L.ds_d_taken_row }
	end
	rows[#rows + 1] = { header = true, desc = L.ds_d_taken_from, cells = { L.ds_taken_from } }
	local from = {}
	for name, v in pairs(a.takenFrom or {}) do from[#from + 1] = { name = name, v = v } end
	sort(from, function(x, y) return x.v > y.v end)
	for i = 1, min(#from, 6) do
		rows[#rows + 1] = { cells = { from[i].name, "", SM.Num(from[i].v), SM.Pct(from[i].v / dt * 100) }, frac = from[i].v / dt, color = { 0.7, 0.3, 0.3 }, desc = L.ds_d_from_row }
	end
	return cols, rows
end

local function RowsPets(seg, a)
	local cols = { C("spell", 4), C("total", 1.6, "RIGHT"), C("pct", 1.2, "RIGHT") }
	local rows = {}
	local mine = max(a.damage, 1)
	local pets = {}
	-- питомцы, объединённые с владельцем: у строки способности есть метка pet
	for _, s in pairs(a.spells) do
		if s.pet and s.total > 0 then
			local p = pets[s.pet]
			if not p then p = { name = s.pet, total = 0, list = {} }; pets[s.pet] = p end
			p.total = p.total + s.total
			local short = s.name
			if short:sub(1, #s.pet + 2) == s.pet .. ": " then short = short:sub(#s.pet + 3) end
			p.list[#p.list + 1] = { name = short, s = s }
		end
	end
	-- отдельные питомцы (если «питомцев владельцу» выключено)
	for _, pa in pairs(seg.actors) do
		if pa.class == "PET" and pa.name and a.name and pa.name:find("<" .. a.name .. ">", 1, true) and pa.damage > 0 then
			local pn = pa.name:match("^(.-) <") or pa.name
			local p = pets[pn] or { name = pn, total = 0, list = {} }
			pets[pn] = p
			for key, s in pairs(pa.spells) do
				if s.total > 0 then p.total = p.total + s.total; p.list[#p.list + 1] = { name = key, s = s } end
			end
		end
	end
	local order = {}
	for _, p in pairs(pets) do order[#order + 1] = p end
	sort(order, function(x, y) return x.total > y.total end)
	for _, p in ipairs(order) do
		rows[#rows + 1] = { header = true, desc = L.ds_d_pet, cells = { p.name, SM.Num(p.total), SM.Pct(p.total / mine * 100) } }
		sort(p.list, function(x, y) return x.s.total > y.s.total end)
		for i = 1, min(#p.list, 6) do
			local e = p.list[i]
			rows[#rows + 1] = { cells = { "  " .. e.name, SM.Num(e.s.total), SM.Pct(e.s.total / mine * 100) }, frac = e.s.total / max(p.total, 1), color = { 0.55, 0.45, 0.30 } }
		end
	end
	if #rows == 0 then rows[1] = { cells = { L.ds_pets_none } } end
	return cols, rows
end

-- ---------------------------------------------------------------------
-- Таблицы группы
-- ---------------------------------------------------------------------
local function RowsRank(seg, modeKey)
	local cols = { C("player", 2.4), C("value", 4) }
	local rows = {}
	local mode = SM.modeByKey[modeKey]
	if not mode then return cols, rows end
	local list, total, top = SM:BuildList(seg, mode)
	local copy = {}
	for i, e in ipairs(list) do copy[i] = { actor = e.actor, value = e.value } end
	for i, e in ipairs(copy) do
		local a = e.actor
		rows[#rows + 1] = {
			cells = { i .. ". " .. (a.name or "?"), mode.text(seg, a, e.value, total > 0 and e.value / total * 100 or nil) },
			color = ColorOf(a), nameColor = true, frac = top > 0 and e.value / top or 0, desc = L.ds_d_rank,
			onClick = function() GoToChar(a.key) end,
		}
	end
	if #rows == 0 then rows[1] = { cells = { L.ds_empty } } end
	return cols, rows
end

local function RowsDeaths(seg)
	local cols = { C("player", 2), C("time", 1, "RIGHT"), C("killer", 3.5) }
	local rows = {}
	for _, d in ipairs(seg.deaths or {}) do
		local r, g, b = SM:ClassColor(d.class)
		rows[#rows + 1] = {
			cells = { d.name or "?", Clock(d.time), (d.killer or "?") .. (d.spell and (": " .. d.spell) or "") },
			color = { r, g, b }, nameColor = true, noTitle = true, desc = L.ds_d_death,
			tip = function(tip)
				tip:AddLine(d.name or "?", r, g, b)
				for _, e in ipairs(d.log or {}) do
					local c = (e.kind == "heal") and { 0.3, 0.9, 0.3 } or { 1, 0.4, 0.4 }
					tip:AddDoubleLine(format("%.1f  %s", e.dt or 0, e.text or "?"), (e.amount and SM.Num(e.amount) or "") .. (e.src and ("  " .. e.src) or ""), c[1], c[2], c[3], 0.9, 0.9, 0.9)
				end
			end,
			onClick = function() GoToChar(d.guid) end,
		}
	end
	if #rows == 0 then rows[1] = { cells = { L.ds_deaths_none } } end
	return cols, rows
end

-- ---------------------------------------------------------------------
-- Обновление
-- ---------------------------------------------------------------------
local function UpdateModel(a)
	local m = ds.model
	local unit = a and UnitForGUID(a.key)
	if unit then
		m:Show(); ds.noModel:Hide()
		if ds.modelGuid ~= a.key then
			ds.modelGuid = a.key
			pcall(m.SetUnit, m, unit)
			if m.SetCamera then pcall(m.SetCamera, m, 0) end
			ds.animWait = 0   -- модель грузится не сразу: включаем танец чуть позже
		end
	else
		ds.modelGuid = nil
		if m.ClearModel then m:ClearModel() end
		m:Hide(); ds.noModel:Show()
	end
end

local function GroupSummary(seg)
	local dmg, heal, n = 0, 0, 0
	for _, a in pairs(seg.actors) do
		if IsPlayerActor(a) then dmg = dmg + a.damage; heal = heal + a.healing; n = n + 1 end
	end
	local dur = max(SM:SegDuration(seg), 1)
	return format(L.ds_summary, n, Clock(dur), SM.Num(dmg), SM.Rate(dmg / dur), SM.Num(heal), SM.Rate(heal / dur))
end


-- ---------------------------------------------------------------------
-- «Графики по игрокам»: линии каждого игрока внутри панели графика
-- (раньше это было отдельное окно)
-- ---------------------------------------------------------------------
local LN_MAX = 6          -- сколько игроков рисуется линиями
local LN_COLW = 2         -- ширина столбца линии в пикселях
local LN_LEGW = 190       -- ширина легенды справа

local function LineColor(class, used)
	local r, g, b = SM:ClassColor(class)
	local k = class or "?"
	local n = used[k] or 0
	used[k] = n + 1
	if n > 0 then
		local f = min(0.35 * n, 0.7)
		r, g, b = r + (1 - r) * f, g + (1 - g) * f, b + (1 - b) * f
	end
	return r, g, b
end

local function CreateLines(parent)
	local lf = CreateFrame("Frame", nil, parent)
	lf:SetPoint("TOPLEFT", parent, "TOPLEFT", 5, -24)
	lf:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -5, 4)
	lf:EnableMouse(true)
	lf.left = 44
	lf.area = Recess(lf)
	lf.area:SetPoint("TOPLEFT", lf, "TOPLEFT", lf.left, 0)
	lf.area:SetPoint("BOTTOM", lf, "BOTTOM", 0, 16)
	lf.area:SetPoint("RIGHT", lf, "RIGHT", -(LN_LEGW + 8), 0)
	lf.tex, lf.legend, lf.hidden, lf.shown = {}, {}, {}, {}
	lf.grid, lf.ylabels, lf.xlabels = {}, {}, {}
	for i = 1, 4 do
		local ln = lf.area:CreateTexture(nil, "BORDER")
		ln:SetTexture(0.6, 0.5, 0.2, 0.2); ln:SetHeight(1)
		lf.grid[i] = ln
		lf.ylabels[i] = FS(lf, 9, 0.75, 0.75, 0.75)
		lf.ylabels[i]:SetWidth(lf.left - 4); lf.ylabels[i]:SetJustifyH("RIGHT")
	end
	for i = 0, 4 do lf.xlabels[i] = FS(lf, 9, 0.75, 0.75, 0.75) end
	lf.msg = FS(lf, 12, 0.8, 0.8, 0.8)
	lf.msg:SetPoint("CENTER", lf.area, "CENTER", 0, 0)
	lf.cursor = lf.area:CreateTexture(nil, "OVERLAY")
	lf.cursor:SetTexture(1, 1, 1, 0.45); lf.cursor:SetWidth(1); lf.cursor:Hide()

	-- подсказка под курсором
	lf.area:EnableMouse(true)
	lf.area:SetScript("OnLeave", function() lf.cursor:Hide(); GameTooltip:Hide() end)
	lf.area:SetScript("OnUpdate", function(self)
		if not self:IsMouseOver() or not lf.drawn or not lf.cols then lf.cursor:Hide(); return end
		local x = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
		local col = floor(x / LN_COLW)
		if col < 0 or col >= lf.cols then lf.cursor:Hide(); GameTooltip:Hide(); return end
		lf.cursor:ClearAllPoints()
		lf.cursor:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", col * LN_COLW, 0)
		lf.cursor:SetPoint("TOPLEFT", self, "TOPLEFT", col * LN_COLW, 0)
		lf.cursor:Show()
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:AddLine(Clock((col + 0.5) / lf.cols * lf.dur), 1, 0.82, 0)
		for _, e in ipairs(lf.shown) do
			GameTooltip:AddDoubleLine(e.name, SM.Rate(e.values[col + 1] or 0), e.r, e.g, e.b, 1, 1, 1)
		end
		GameTooltip:Show()
	end)
	lf:Hide()
	return lf
end

local function LegendRow(lf, i)
	local row = lf.legend[i]
	if row then return row end
	row = CreateFrame("Button", nil, lf)
	row:SetHeight(16)
	row:SetPoint("TOPRIGHT", lf, "TOPRIGHT", 0, -(i - 1) * 17)
	row:SetPoint("TOPLEFT", lf, "TOPRIGHT", -LN_LEGW, -(i - 1) * 17)
	row.sw = row:CreateTexture(nil, "ARTWORK")
	row.sw:SetSize(10, 10); row.sw:SetPoint("LEFT", 2, 0)
	row.name = FS(row, 11)
	row.name:SetPoint("LEFT", row.sw, "RIGHT", 5, 0); row.name:SetJustifyH("LEFT")
	row.total = FS(row, 11, 0.8, 0.8, 0.8)
	row.total:SetPoint("RIGHT", -2, 0); row.total:SetJustifyH("RIGHT")
	row.name:SetPoint("RIGHT", row.total, "LEFT", -4, 0)
	row:SetScript("OnClick", function(self)
		if self.key then
			lf.hidden[self.key] = not lf.hidden[self.key]
			SM:RefreshDetail(true)
		end
	end)
	lf.legend[i] = row
	return row
end

local function HideLineTex(from)
	local lf = ds.lines
	for si = from, #lf.tex do
		for _, t in pairs(lf.tex[si]) do t:Hide() end
	end
end

local function DrawLines(seg)
	local lf = ds.lines
	local kind = ds.kind
	lf.shown = {}
	local function clear(msg)
		lf.drawn = false
		HideLineTex(1)
		for _, r in ipairs(lf.legend) do r:Hide() end
		for i = 1, 4 do lf.ylabels[i]:SetText("") end
		for i = 0, 4 do lf.xlabels[i]:SetText("") end
		lf.msg:SetText(msg or "")
	end
	if seg == SM.overall or not seg.series then
		return clear(seg == SM.overall and L.g_overall or L.g_noseries)
	end
	local ser = seg.series[kind]
	local list, all = {}, ser and ser["*"]
	if ser then
		for key, arr in pairs(ser) do
			if key ~= "*" then
				local total = 0
				for _, v in pairs(arr) do total = total + v end
				local a = seg.actors[key]
				list[#list + 1] = { key = key, name = a and a.name or tostring(key), class = a and a.class, arr = arr, total = total }
			end
		end
	end
	table.sort(list, function(x, y) return x.total > y.total end)
	if #list == 0 then return clear(L.g_nodata) end

	local picks = {}
	for i = 1, min(#list, LN_MAX) do picks[#picks + 1] = list[i] end
	if all then
		local total = 0
		for _, v in pairs(all) do total = total + v end
		picks[#picks + 1] = { key = "*", name = L.g_group, arr = all, total = total, isGroup = true }
	end

	local dur = max(SM:SegDuration(seg), 1)
	local maxSec = max(ceil(dur), 1)
	local cw = max(lf.area:GetWidth(), 50)
	local chh = max(lf.area:GetHeight(), 20)
	local cols = max(floor(cw / LN_COLW), 10)
	lf.cols, lf.dur, lf.drawn = cols, dur, true
	local k = 2   -- сглаживание ±2 с
	local used, peak = {}, 0
	for _, p in ipairs(picks) do
		if p.isGroup then p.r, p.g, p.b = 1, 1, 1 else p.r, p.g, p.b = LineColor(p.class, used) end
		p.values = {}
		for c = 1, cols do
			local sec = floor((c - 0.5) / cols * dur) + 1
			local sum, n = 0, 0
			for q = sec - k, sec + k do
				if q >= 1 and q <= maxSec then sum = sum + (p.arr[q] or 0); n = n + 1 end
			end
			p.values[c] = n > 0 and sum / n or 0
		end
		-- группа по умолчанию скрыта (как в прежнем окне)
		if p.isGroup then p.visible = (lf.hidden["*"] == false) else p.visible = not lf.hidden[p.key] end
		if p.visible then
			lf.shown[#lf.shown + 1] = p
			for c = 1, cols do if p.values[c] > peak then peak = p.values[c] end end
		end
	end
	local top = NiceMax(peak)
	lf.msg:SetText("")

	for i = 1, 4 do
		lf.grid[i]:ClearAllPoints()
		lf.grid[i]:SetPoint("BOTTOMLEFT", lf.area, "BOTTOMLEFT", 0, floor(chh * i / 4) - 1)
		lf.grid[i]:SetPoint("BOTTOMRIGHT", lf.area, "BOTTOMRIGHT", 0, floor(chh * i / 4) - 1)
		lf.ylabels[i]:ClearAllPoints()
		lf.ylabels[i]:SetPoint("RIGHT", lf.area, "BOTTOMLEFT", -4, floor(chh * i / 4) - 1)
		lf.ylabels[i]:SetText(SM.Num(top * i / 4))
	end
	for i = 0, 4 do
		lf.xlabels[i]:ClearAllPoints()
		lf.xlabels[i]:SetPoint("TOP", lf.area, "BOTTOMLEFT", floor(cw * i / 4), -3)
		lf.xlabels[i]:SetText(Clock(dur * i / 4))
	end

	local si = 0
	for _, p in ipairs(picks) do
		if p.visible then
			si = si + 1
			local row = lf.tex[si]
			if not row then row = {}; lf.tex[si] = row end
			local prevH
			for c = 1, cols do
				local h = floor(p.values[c] / top * chh + 0.5)
				local lo, hi = h, h
				if prevH then lo, hi = min(prevH, h), max(prevH, h) end
				local t = row[c]
				if not t then t = lf.area:CreateTexture(nil, "ARTWORK"); row[c] = t end
				t:ClearAllPoints()
				t:SetPoint("BOTTOMLEFT", lf.area, "BOTTOMLEFT", (c - 1) * LN_COLW, max(lo - 1, 0))
				t:SetSize(LN_COLW, max(hi - lo + 2, 2))
				t:SetTexture(p.r, p.g, p.b, p.isGroup and 0.7 or 0.95)
				t:Show()
				prevH = h
			end
			for c = cols + 1, #row do if row[c] then row[c]:Hide() end end
		end
	end
	HideLineTex(si + 1)

	for i, p in ipairs(picks) do
		local r = LegendRow(lf, i)
		r.key = p.key
		r.sw:SetTexture(p.r, p.g, p.b, p.visible and 1 or 0.25)
		r.name:SetText(p.name)
		if p.visible then r.name:SetTextColor(1, 1, 1) else r.name:SetTextColor(0.5, 0.5, 0.5) end
		r.total:SetText(SM.Num(p.total))
		r:Show()
	end
	for i = #picks + 1, #lf.legend do lf.legend[i]:Hide() end
end

-- переключение между общим графиком и линиями по игрокам
local function UpdateLinesMode()
	local on = ds.linesMode and true or false
	ds.cGroup:SetShown(not on)
	ds.lines:SetShown(on)
	SetActive(ds.linesBtn, on)
end

function SM:RefreshDetail(force)
	if not ds or not ds:IsShown() then return end
	local seg = CurSeg()
	if not seg then return end
	local now = GetTime()
	if not force and ds.lastDraw and now - ds.lastDraw < 1 then return end
	ds.lastDraw = now

	ds.title:SetText(L.ds_title .. " — " .. SM:SegmentName(seg))
	ds.segBtn.text:SetText(SM:SegmentName(seg))
	SetActive(ds.tabs.group, ds.tab == "group"); SetActive(ds.tabs.char, ds.tab == "char")
	ds.groupPage:SetShown(ds.tab == "group"); ds.charPage:SetShown(ds.tab == "char")

	if ds.tab == "char" then
		local a = CurActor(seg)
		for _, b in ipairs(ds.abBtns) do SetActive(b, b.mode == ds.abMode) end
		for _, b in ipairs(ds.kindBtns) do SetActive(b, b.kind == ds.kind) end
		if not a then
			ds.whoBtn.text:SetText("-"); UpdateModel(nil)
			for _, c in ipairs(ds.cards) do c.val:SetText("-") end
			return
		end
		local r, g, b = SM:ClassColor(a.class)
		ds.whoBtn.text:SetText(a.name or "?")
		ds.whoBtn.text:SetTextColor(r, g, b)
		ds.charName:SetText(a.name or "?"); ds.charName:SetTextColor(r, g, b)
		ds.charClass:SetText((LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[a.class]) or a.class or "")
		UpdateModel(a)
		local st = CharStats(seg, a)
		for _, c in ipairs(ds.cards) do
			local def = c.def
			c.stats, c.actor = st, a
			c.val:SetText(def.val(a, st))
			if def.color then c.val:SetTextColor(def.color(a, st)) else c.val:SetTextColor(1, 1, 1) end
		end
		DrawChart(ds.cChar, seg, a.key, ds.kind, ColorOf(a), true)
		SetTable(ds.tAb, RowsAbilities(seg, a))
		SetTable(ds.tUp, RowsUptimes(seg, a))
		SetTable(ds.tRes, RowsResources(seg, a))
		SetTable(ds.tSurv, RowsSurvival(seg, a))
		SetTable(ds.tPets, RowsPets(seg, a))
	else
		ds.summary:SetText(GroupSummary(seg))
		for _, b in ipairs(ds.kindBtns2) do SetActive(b, b.kind == ds.kind) end
		SetTable(ds.tDmg, RowsRank(seg, "damage"))
		SetTable(ds.tHeal, RowsRank(seg, "healing"))
		SetTable(ds.tTaken, RowsRank(seg, "taken"))
		SetTable(ds.tInt, RowsRank(seg, "interrupts"))
		SetTable(ds.tDisp, RowsRank(seg, "dispels"))
		SetTable(ds.tFF, RowsRank(seg, "friendly"))
		SetTable(ds.tDeaths, RowsDeaths(seg))
		UpdateLinesMode()
		if ds.linesMode then
			DrawLines(seg)
		else
			DrawChart(ds.cGroup, seg, "*", ds.kind, { 0.90, 0.75, 0.30 }, false)
		end
	end
end

local function SegmentMenu(anchor)
	local items = { { text = L.menu_lastfights, header = true } }
	local cur = CurSeg()
	local function add(seg)
		items[#items + 1] = { text = SM:SegmentName(seg), checked = (seg == cur), func = function()
			ds.seg = seg; ds.cChar.view = nil; ds.cGroup.view = nil; SM:RefreshDetail(true)
		end }
	end
	local n = 0
	if SM.current then add(SM.current); n = n + 1 end
	for _, h in ipairs(SM.history) do
		if n >= SM.MAX_FIGHTS then break end
		add(h); n = n + 1
	end
	SM:ShowMenu(anchor, items)
end

local function WhoMenu(anchor)
	local seg = CurSeg()
	if not seg then return end
	local items = { { text = L.ds_who, header = true } }
	for _, a in ipairs(GroupActors(seg)) do
		local r, g, b = SM:ClassColor(a.class)
		items[#items + 1] = {
			text = format("|cff%02x%02x%02x%s|r", r * 255, g * 255, b * 255, a.name or "?"),
			checked = (a.key == ds.actorKey),
			func = function() GoToChar(a.key) end,
		}
	end
	SM:ShowMenu(anchor, items)
end

-- ---------------------------------------------------------------------
-- Построение окна
-- ---------------------------------------------------------------------
local function KindButtons(panel, store, x0)
	-- кнопки «Урон / Лечение / Получено» в строке заголовка панели графика
	local defs = { { "dmg", L.ds_t_dmg }, { "heal", L.ds_t_heal }, { "taken", L.ds_g_taken } }
	for i, m in ipairs(defs) do
		local b = MakeButton(panel, 86, 16, m[2], function(self)
			ds.kind = self.kind; ds.cChar.view = nil; ds.cGroup.view = nil; SM:RefreshDetail(true)
		end)
		b.kind = m[1]
		b:SetPoint("TOPLEFT", panel, "TOPLEFT", x0 + (i - 1) * 90, -3)
		store[i] = b
	end
	local z = MakeButton(panel, 80, 16, L.ds_reset_zoom, function() ds.cChar.view = nil; ds.cGroup.view = nil; SM:RefreshDetail(true) end)
	z:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -5, -3)
	local hint = FS(panel, 9, 0.65, 0.65, 0.65)
	hint:SetPoint("RIGHT", z, "LEFT", -8, 0)
	hint:SetText(L.ds_zoom_hint)
end

local function BuildCharPage()
	local pg = CreateFrame("Frame", nil, ds)
	pg:SetPoint("TOPLEFT", ds, "TOPLEFT", PX, -PY)
	pg:SetSize(PW, PH)
	ds.charPage = pg

	-- левая колонка: кто, модель, карточки
	local LW = 236
	ds.whoBtn = MakeButton(pg, LW, 22, "", function(self) WhoMenu(self) end)
	ds.whoBtn:SetPoint("TOPLEFT", 0, 0)
	local mp = Recess(pg)
	mp:SetSize(LW, 330)
	mp:SetPoint("TOPLEFT", pg, "TOPLEFT", 0, -26)
	ds.model = CreateFrame("PlayerModel", nil, mp)
	ds.model:SetPoint("TOPLEFT", 4, -4); ds.model:SetPoint("BOTTOMRIGHT", -4, 44)
	ds.model:EnableMouse(true)
	ds.noModel = FS(mp, 12, 0.7, 0.7, 0.7)
	ds.noModel:SetPoint("CENTER", 0, 20); ds.noModel:SetWidth(LW - 30); ds.noModel:SetText(L.ds_no_model)
	ds.charName = FS(mp, 15); ds.charName:SetPoint("BOTTOM", 0, 24)
	ds.charClass = FS(mp, 11, 0.8, 0.8, 0.8); ds.charClass:SetPoint("BOTTOM", 0, 8)
	ds.rot = 0.4
	ds.model:SetScript("OnMouseDown", function() ds.dragX = GetCursorPosition() end)
	ds.model:SetScript("OnMouseUp", function() ds.dragX = nil end)
	ds.model:SetScript("OnUpdate", function(self, el)
		if ds.dragX then
			local x = GetCursorPosition()
			ds.rot = ds.rot + (x - ds.dragX) * 0.012
			ds.dragX = x
		end
		if self.SetRotation then self:SetRotation(ds.rot) end
		-- танец: модель грузится не сразу — повторно выставляем анимацию и сами ведём её время
		if ds.animWait and self.SetSequence then
			ds.animWait = ds.animWait + el
			local id = (SM.db and SM.db.danceAnim) or DANCE
			if ds.animWait >= 0.3 then
				ds.seqTimer = (ds.seqTimer or 0) + el
				if ds.animWait < 3 and ds.seqTimer > 0.4 then
					ds.seqTimer = 0
					pcall(self.SetSequence, self, id)
				end
				ds.animMs = ((ds.animMs or 0) + el * 1000) % 4000
				if self.SetSequenceTime then pcall(self.SetSequenceTime, self, id, ds.animMs) end
			end
		end
	end)

	ds.cards = {}
	local cw, chh = (LW - 6) / 2, 44
	for i, def in ipairs(CARDS) do
		local c = Recess(pg)
		c:SetSize(cw, chh)
		c:SetPoint("TOPLEFT", pg, "TOPLEFT", ((i - 1) % 2) * (cw + 6), -(362 + floor((i - 1) / 2) * (chh + 4)))
		c.val = FS(c, 15, 1, 1, 1); c.val:SetPoint("TOP", 0, -5)
		c.lab = FS(c, 10, 0.72, 0.72, 0.72); c.lab:SetPoint("BOTTOM", 0, 5); c.lab:SetText(L[def.label])
		c.def = def
		c:EnableMouse(true)
		c:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(L[def.label], 1, 1, 1)
			if def.tip and self.stats then def.tip(GameTooltip, self.actor, self.stats) end
			GameTooltip:Show()
		end)
		c:SetScript("OnLeave", function() GameTooltip:Hide() end)
		ds.cards[i] = c
	end

	-- правая часть
	local RX, RW = LW + 10, PW - LW - 10
	local cp = Panel(pg, L.ds_graph, RW, 272, RX, 0)
	ds.kindBtns = {}
	KindButtons(cp, ds.kindBtns, 110)
	ds.cChar = CreateChart(cp, 24, 34)
	SetupChartInput(ds.cChar)

	local by, bh = 278, PH - 278
	local aw = 458
	local ap = Panel(pg, L.ds_abilities, aw, bh, RX, by)
	ds.abBtns = {}
	for i, m in ipairs({ { "dmg", L.ds_t_dmg }, { "heal", L.ds_t_heal }, { "casts", L.ds_t_casts } }) do
		local b = MakeButton(ap, 70, 16, m[2], function(self) ds.abMode = self.mode; ds.tAb.offset = 0; SM:RefreshDetail(true) end)
		b.mode = m[1]; b:SetPoint("TOPRIGHT", ap, "TOPRIGHT", -5 - (3 - i) * 74, -3)
		ds.abBtns[i] = b
	end
	ds.tAb = CreateTable(ap, 22)

	local cw2 = floor((RW - aw - 12) / 2)
	local x2 = RX + aw + 6
	local x3 = x2 + cw2 + 6
	local h1 = 196
	local up = Panel(pg, L.ds_uptimes, cw2, h1, x2, by)
	ds.tUp = CreateTable(up, 20)
	local rp = Panel(pg, L.ds_resources, cw2, bh - h1 - 6, x2, by + h1 + 6)
	ds.tRes = CreateTable(rp, 20)
	local h2 = 214
	local sp = Panel(pg, L.ds_survival, cw2, h2, x3, by)
	ds.tSurv = CreateTable(sp, 20)
	local pp = Panel(pg, L.ds_pets, cw2, bh - h2 - 6, x3, by + h2 + 6)
	ds.tPets = CreateTable(pp, 20)
end

local function BuildGroupPage()
	local pg = CreateFrame("Frame", nil, ds)
	pg:SetPoint("TOPLEFT", ds, "TOPLEFT", PX, -PY)
	pg:SetSize(PW, PH)
	ds.groupPage = pg
	ds.summary = FS(pg, 12, 0.9, 0.9, 0.9)
	ds.summary:SetPoint("TOPLEFT", 2, -1)
	local w3 = floor((PW - 12) / 3)
	local function X(i) return (i - 1) * (w3 + 6) end
	local function P(title, i, y, h)
		local p = Panel(pg, title, w3, h, X(i), y)
		return CreateTable(p, 20)
	end
	ds.tDmg = P(L.ds_g_damage, 1, 22, 232)
	ds.tHeal = P(L.ds_g_heal, 2, 22, 232)
	ds.tTaken = P(L.ds_g_taken, 3, 22, 232)
	ds.tInt = P(L.ds_g_int, 1, 260, 130)
	ds.tDisp = P(L.ds_g_disp, 2, 260, 130)
	ds.tFF = P(L.ds_g_ff, 3, 260, 130)
	ds.tDeaths = P(L.ds_g_deaths, 1, 396, 220)
	local gp = Panel(pg, L.ds_g_graph, PW - w3 - 6, 220, w3 + 6, 396)
	ds.kindBtns2 = {}
	KindButtons(gp, ds.kindBtns2, 60)
	ds.linesBtn = MakeButton(gp, 170, 16, L.ds_open_lines, function()
		ds.linesMode = not ds.linesMode
		ds.cGroup.view = nil
		SM:RefreshDetail(true)
	end)
	ds.linesBtn:SetPoint("TOPLEFT", gp, "TOPLEFT", 336, -3)
	ds.cGroup = CreateChart(gp, 24, 0)
	ds.lines = CreateLines(gp)
	SetupChartInput(ds.cGroup)
end

local function Fit()
	local s = min(UIParent:GetWidth() * 0.97 / DW, UIParent:GetHeight() * 0.95 / DH, 1.3)
	ds:SetScale(max(s, 0.4))
end

local function CreateWindow()
	ds = CreateFrame("Frame", "SirusMeterDetail", UIParent)
	ds:SetSize(DW, DH)
	ds:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	ds:SetFrameStrata("FULLSCREEN_DIALOG")
	ds:SetMovable(true); ds:SetClampedToScreen(true)
	ds:EnableMouse(true)
	ds:RegisterForDrag("LeftButton")
	ds:SetScript("OnDragStart", ds.StartMoving)
	ds:SetScript("OnDragStop", ds.StopMovingOrSizing)
	SM.Skin(ds, 0.04, 0.04, 0.05, 0.95, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterDetail")
	ds.title = SM.MakeHeader(ds, function() ds:Hide() end)
	ds.tab, ds.kind, ds.abMode = "char", "dmg", "dmg"

	ds.tabs = {}
	ds.tabs.char = MakeButton(ds, 140, 22, L.ds_char, function() ds.tab = "char"; SM:RefreshDetail(true) end)
	ds.tabs.char:SetPoint("TOPLEFT", 16, -40)
	ds.tabs.group = MakeButton(ds, 170, 22, L.ds_group, function() ds.tab = "group"; SM:RefreshDetail(true) end)
	ds.tabs.group:SetPoint("LEFT", ds.tabs.char, "RIGHT", 4, 0)
	ds.segBtn = MakeButton(ds, 260, 22, "", function(self) SegmentMenu(self) end)
	ds.segBtn:SetPoint("TOPRIGHT", -16, -40)

	BuildCharPage()
	BuildGroupPage()

	local acc = 0
	ds:SetScript("OnUpdate", function(self, el)
		acc = acc + el
		if acc >= 1 then acc = 0; SM:RefreshDetail(false) end
	end)
	ds:Hide()
end

-- window — окно счётчика (его выбранный бой берётся по умолчанию); actor — показать этого игрока
function SM:ShowDetail(window, actor, tab)
	if not ds then CreateWindow() end
	ds.window = window or ds.window or self.windows[1]
	ds.seg = nil
	ds.cChar.view, ds.cGroup.view = nil, nil
	if actor then ds.actorKey = actor.key; ds.tab = tab or "char" end
	Fit()
	ds:Show()
	self:RefreshDetail(true)
end

function SM:CloseDetail() if ds then ds:Hide() end end
function SM:ToggleDetail(window)
	if ds and ds:IsShown() then ds:Hide() else self:ShowDetail(window) end
end

-- старые вызовы «Графики» ведут в новое окно
SM.OpenOldGraph = SM.OpenOldGraph or SM.ShowGraph
local oldRefreshGraph = SM.RefreshGraph
function SM:ShowGraph(window, actor)
	self:ShowDetail(window, actor, "char")
end
function SM:RefreshGraph(force)
	if oldRefreshGraph then oldRefreshGraph(self, force) end
	self:RefreshDetail(force)
end

-- /sm anim N — другой номер анимации для модели (если «танец» отображается неверно)
function SM:SetDetailAnim(n)
	n = tonumber(n)
	if not n then return end
	self.db.danceAnim = n
	if ds then ds.modelGuid = nil; self:RefreshDetail(true) end
end
