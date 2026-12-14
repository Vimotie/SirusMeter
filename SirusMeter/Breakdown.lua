--[[ Sirus Meter — Breakdown.lua
	Окно разбора по игроку (аналог окна подробностей Details): вкладки из описания режима,
	суммы / % / удары / крит / средний, подробная статистика при наведении,
	аптайм аур, лог смерти. Работает с любым из окон Sirus Meter.
]]
local ADDON, SM = ...
local L = SM.L
local floor, max, min = math.floor, math.max, math.min
local sort = table.sort
local format = string.format

local TEX = "Interface\\AddOns\\SirusMeter\\textures\\"
local FONT = STANDARD_TEXT_FONT
local ROW_H = 20
local HEAD_H = 28 + 30

local bd
local rows = {}

local function RowEnter(self)
	local e = self.data
	if not e or not e.raw then return end
	local s = e.raw
	if not s.hits then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(e.name, 1, 0.82, 0)
	local normalHits = s.hits - s.crits
	if normalHits > 0 then
		GameTooltip:AddLine(L.hit_normal:format(normalHits, SM.Num((s.total - s.tickTotal - s.critTotal) / normalHits)), 1, 1, 1)
	end
	if s.crits > 0 then
		GameTooltip:AddLine(L.hit_crit:format(s.crits, SM.Pct(s.crits / max(s.hits, 1) * 100), SM.Num(s.critTotal / s.crits)), 1, 1, 1)
	end
	if s.ticks and s.ticks > 0 then
		GameTooltip:AddLine(L.hit_tick:format(s.ticks, SM.Num(s.tickTotal)), 1, 1, 1)
	end
	if s.min and s.max and s.max > 0 then
		GameTooltip:AddLine(L.hit_minmax:format(SM.Num(s.min), SM.Num(s.max)), 0.8, 0.8, 0.8)
	end
	if s.over and s.over > 0 then
		GameTooltip:AddLine(L.hit_over:format(SM.Num(s.over)), 0.8, 0.8, 0.8)
	end
	if s.miss then
		local parts, n = {}, 0
		for t, cnt in pairs(s.miss) do parts[#parts + 1] = SM.MissName(t) .. " " .. cnt; n = n + cnt end
		GameTooltip:AddLine(L.hit_miss:format(n, table.concat(parts, ", ")), 1, 0.6, 0.5)
	end
	GameTooltip:Show()
end

local function CreateRow(i)
	local r = CreateFrame("Frame", nil, bd)
	r:SetHeight(ROW_H)
	r:EnableMouse(true)
	r:EnableMouseWheel(true)
	r:SetScript("OnMouseWheel", function(_, d) SM:BreakdownScroll(d) end)
	r:SetScript("OnEnter", RowEnter)
	r:SetScript("OnLeave", function() GameTooltip:Hide() end)
	r.sb = CreateFrame("StatusBar", nil, r)
	r.sb:SetAllPoints()
	r.sb:SetStatusBarTexture(TEX .. "bar")
	r.sb:SetMinMaxValues(0, 1)
	r.icon = r:CreateTexture(nil, "OVERLAY")
	r.icon:SetSize(ROW_H - 2, ROW_H - 2)
	r.icon:SetPoint("LEFT", 1, 0)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local function fs(just)
		local s = r.sb:CreateFontString(nil, "OVERLAY")
		s:SetFont(FONT, 11, "OUTLINE"); s:SetJustifyH(just)
		return s
	end
	r.name = fs("LEFT")
	r.total = fs("RIGHT"); r.pct = fs("RIGHT"); r.hits = fs("RIGHT"); r.crit = fs("RIGHT"); r.avg = fs("RIGHT")
	r.avg:SetPoint("RIGHT", -4, 0);   r.avg:SetWidth(46)
	r.crit:SetPoint("RIGHT", r.avg, "LEFT", -4, 0);  r.crit:SetWidth(36)
	r.hits:SetPoint("RIGHT", r.crit, "LEFT", -4, 0); r.hits:SetWidth(34)
	r.pct:SetPoint("RIGHT", r.hits, "LEFT", -4, 0);  r.pct:SetWidth(38)
	r.total:SetPoint("RIGHT", r.pct, "LEFT", -4, 0); r.total:SetWidth(54)
	rows[i] = r
	return r
end

local function CreateWindow()
	bd = CreateFrame("Frame", "SirusMeterBreakdown", UIParent)
	bd:SetSize(440, 330)
	bd:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	bd:SetFrameStrata("FULLSCREEN_DIALOG")
	bd:SetMovable(true); bd:SetClampedToScreen(true)
	bd:EnableMouse(true); bd:EnableMouseWheel(true)
	bd:RegisterForDrag("LeftButton")
	bd:SetScript("OnDragStart", bd.StartMoving)
	bd:SetScript("OnDragStop", bd.StopMovingOrSizing)
	bd:SetScript("OnMouseWheel", function(_, d) SM:BreakdownScroll(d) end)
	SM.Skin(bd, 0.04, 0.04, 0.05, 0.95, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterBreakdown")

	local title, close, hdr = SM.MakeHeader(bd, function() bd:Hide() end)
	bd.title = title
	local cmp = CreateFrame("Button", nil, hdr)
	cmp:SetSize(92, 20)
	SM.Skin(cmp, 0.21, 0.21, 0.21, 1, { 0.40, 0.37, 0.32, 1 }, 5)
	cmp.text = cmp:CreateFontString(nil, "OVERLAY")
	cmp.text:SetFont(FONT, 11); cmp.text:SetPoint("CENTER"); cmp.text:SetText(L.menu_compare_btn)
	cmp.text:SetTextColor(1, 0.82, 0)
	cmp:SetPoint("RIGHT", close, "LEFT", -6, 0)
	title:SetPoint("RIGHT", cmp, "LEFT", -6, 0)
	cmp:SetScript("OnClick", function(self)
		if not bd.window or not bd.actor then return end
		SM:ShowMenu(self, nil, function() return bd.window:CompareItems(bd.actor) end)
	end)
	bd.cmpBtn = cmp

	bd.tabs = {}
	for i = 1, 2 do
		local t = CreateFrame("Button", nil, bd)
		t:SetSize(120, 20)
		SM.Skin(t, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 5)
		t.text = t:CreateFontString(nil, "OVERLAY")
		t.text:SetFont(FONT, 12); t.text:SetPoint("CENTER")
		t:SetPoint("TOPLEFT", 10 + (i - 1) * 124, -36)
		t:SetScript("OnClick", function(self) bd.tabIndex = self.index; bd.offset = 0; SM:RefreshBreakdown(true) end)
		t.index = i
		bd.tabs[i] = t
	end

	local function head(txt)
		local s = bd:CreateFontString(nil, "OVERLAY")
		s:SetFont(FONT, 10); s:SetTextColor(0.7, 0.7, 0.7); s:SetText(txt)
		return s
	end
	bd.hTotal = head(L.col_total); bd.hHits = head(L.col_hits); bd.hCrit = head(L.col_crit); bd.hAvg = head(L.col_avg)
	bd.hAvg:SetPoint("TOPRIGHT", bd, "TOPRIGHT", -12, -40)
	bd.hCrit:SetPoint("RIGHT", bd.hAvg, "LEFT", -24, 0)
	bd.hHits:SetPoint("RIGHT", bd.hCrit, "LEFT", -14, 0)
	bd.hTotal:SetPoint("RIGHT", bd.hHits, "LEFT", -48, 0)

	bd.offset = 0
	bd.tabIndex = 1
	bd:Hide()
end

local function CollectRows(a, tab, det, seg)
	local src = tab[1](a)
	local aura = (tab[3] == "aura")
	local out, total = {}, 0
	if not src then return out, 0 end
	local now = GetTime()
	local live = seg.live or (seg.isOverall and SM.inCombat)
	for k, v in pairs(src) do
		local row
		if type(v) == "table" then
			local value
			if aura then
				value = v.uptime + ((live and v.applied) and (now - v.applied) or 0)
			elseif det.overheal then
				value = v.over or 0
			elseif det.absorbOnly then
				value = v.absorb or 0
			else
				value = v.total
			end
			local count = (v.hits or 0) + (v.ticks or 0)
			row = { name = v.name or k, id = v.id, value = value, raw = v, aura = aura,
				count = aura and v.count or count,
				crit = (not aura and (v.hits or 0) > 0) and ((v.crits or 0) / v.hits * 100) or nil,
				avg = (not aura and count > 0) and (value / count) or nil }
		else
			row = { name = k, value = v }
		end
		if row.value > 0 then
			out[#out + 1] = row
			total = total + row.value
		end
	end
	sort(out, function(x, y) return x.value > y.value end)
	return out, total
end

local function CollectDeathLog(seg, a)
	local d
	for i = #seg.deaths, 1, -1 do
		if seg.deaths[i].guid == a.key then d = seg.deaths[i]; break end
	end
	local out = {}
	if d then
		for _, e in ipairs(d.log) do
			local txt = format("%+.1fs  %s%s", e.dt, e.src and (e.src .. ": ") or "", e.text or "")
			if e.hp then txt = txt .. format("  [%d%%]", e.hp) end
			out[#out + 1] = { name = txt, value = e.amount or 0, heal = (e.kind == "heal") }
		end
	end
	return out
end

local function IconFor(row)
	if row.id and row.id > 0 and GetSpellInfo then
		local _, _, icon = GetSpellInfo(row.id)
		if icon then return icon end
	end
	if row.id == 0 then return "Interface\\Icons\\INV_Sword_04" end
	return "Interface\\Icons\\INV_Misc_QuestionMark"
end

function SM:RefreshBreakdown(force)
	if not bd or not bd:IsShown() or not bd.actor or not bd.window then return end
	local w = bd.window
	if w.cfg.closed then bd:Hide(); return end
	local seg, mode = w:GetView(), w:GetMode()
	local src = mode.pseudo and mode.pseudo(seg) or seg.actors
	local a = src[bd.actor.key]
	if not a then return end
	local det = mode.detail
	local r, g, b = SM:ClassColor(a.class)

	bd.title:SetText(format("|cff%02x%02x%02x%s|r — %s", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5), a.name, mode.title))

	local list, total = {}, 0
	local tab
	if det.deathLog then
		list = CollectDeathLog(seg, a)
		for _, t in ipairs(bd.tabs) do t:Hide() end
		bd.hTotal:Hide(); bd.hHits:Hide(); bd.hCrit:Hide(); bd.hAvg:Hide()
	else
		bd.hTotal:Show(); bd.hHits:Show(); bd.hCrit:Show(); bd.hAvg:Show()
		if bd.tabIndex > #det.tabs then bd.tabIndex = 1 end
		tab = det.tabs[bd.tabIndex]
		for i, t in ipairs(bd.tabs) do
			local def = det.tabs[i]
			if def and #det.tabs > 1 then
				t.text:SetText(def[2]); t:Show()
				local active = (bd.tabIndex == i)
				t:SetBackdropBorderColor(active and 1 or 0.5, active and 0.82 or 0.38, active and 0.2 or 0.1, 1)
				t.text:SetTextColor(active and 1 or 0.7, active and 0.82 or 0.7, active and 0 or 0.7)
			else
				t:Hide()
			end
		end
		bd.hTotal:SetText(tab[3] == "aura" and L.col_uptime or L.col_total)
		bd.hHits:SetText(tab[3] == "aura" and L.col_count or L.col_hits)
		list, total = CollectRows(a, tab, det, seg)
	end

	local visible = floor((bd:GetHeight() - HEAD_H - 28 - 6) / (ROW_H + 1))
	local maxOff = max(0, #list - visible)
	if bd.offset > maxOff then bd.offset = maxOff end
	local top = (list[1] and list[1].value or 0)
	local startY = HEAD_H + 12
	local dur = max(SM:SegDuration(seg), 1)

	for i = 1, visible do
		local row = rows[i] or CreateRow(i)
		local e = list[bd.offset + i]
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", bd, "TOPLEFT", 6, -(startY + (i - 1) * (ROW_H + 1)))
		row:SetPoint("RIGHT", bd, "RIGHT", -6, 0)
		row.data = e
		if e then
			row:Show()
			if det.deathLog then
				row.sb:SetStatusBarColor(e.heal and 0.1 or 0.6, e.heal and 0.6 or 0.12, 0.1, 0.8)
				row.sb:SetValue(1)
				row.icon:Hide()
				row.name:ClearAllPoints()
				row.name:SetPoint("LEFT", 6, 0); row.name:SetPoint("RIGHT", row.total, "LEFT", -4, 0)
				row.name:SetText(e.name)
				row.total:SetText((e.heal and "+" or "-") .. SM.Num(e.value))
				row.pct:SetText(""); row.hits:SetText(""); row.crit:SetText(""); row.avg:SetText("")
			else
				row.sb:SetStatusBarColor(r, g, b, 0.85)
				row.sb:SetValue(top > 0 and e.value / top or 0)
				row.icon:Show()
				row.name:ClearAllPoints()
				row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0); row.name:SetPoint("RIGHT", row.total, "LEFT", -4, 0)
				if e.raw then row.icon:SetTexture(IconFor(e)) else row.icon:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot") end
				row.name:SetText(e.name)
				if e.aura then
					row.total:SetText(SM.Time(e.value))
					row.pct:SetText(SM.Pct(e.value / dur * 100))
				else
					row.total:SetText(det.deathLog and "" or (mode.count and tostring(e.value) or SM.Num(e.value)))
					row.pct:SetText(SM.Pct(total > 0 and e.value / total * 100 or 0))
				end
				row.hits:SetText(e.count and tostring(e.count) or "")
				row.crit:SetText(e.crit and SM.Pct(e.crit) or "")
				row.avg:SetText(e.avg and SM.Num(e.avg) or "")
			end
		else
			row:Hide()
		end
	end
	for i = visible + 1, #rows do rows[i]:Hide() end
end

function SM:BreakdownScroll(d)
	if not bd then return end
	bd.offset = max(0, bd.offset - d * 2)
	self:RefreshBreakdown(true)
end

function SM:ShowBreakdown(window, actor)
	if not bd then CreateWindow() end
	bd.window, bd.actor = window, actor
	bd.tabIndex = 1
	bd.offset = 0
	bd:Show()
	self:RefreshBreakdown(true)
end

function SM:ToggleBreakdown(window, actor)
	if bd and bd:IsShown() and bd.actor and bd.actor.key == actor.key and bd.window == window then
		bd:Hide()
	else
		self:ShowBreakdown(window, actor)
	end
end

function SM:CloseBreakdown()
	if bd then bd:Hide() end
end
