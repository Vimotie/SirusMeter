--[[ Sirus Meter — Compare.lua
	Сравнение двух игроков (аналог «сравнения» в окне подробностей Details):
	по способностям / целям выбранного режима, с разницей в процентах.
]]
local ADDON, SM = ...
local L = SM.L
local floor, max, min = math.floor, math.max, math.min
local sort = table.sort
local format = string.format

local TEX = "Interface\\AddOns\\SirusMeter\\textures\\"
local FONT = STANDARD_TEXT_FONT
local ROW_H = 20
local NAME_W, BAR_W, DELTA_W = 176, 150, 60

local c
local rows = {}

local function CreateRow(i)
	local r = CreateFrame("Frame", nil, c)
	r:SetHeight(ROW_H)
	r:EnableMouseWheel(true)
	r:SetScript("OnMouseWheel", function(_, d) c.offset = max(0, c.offset - d * 2); SM:RefreshCompare(true) end)
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetSize(ROW_H - 2, ROW_H - 2); r.icon:SetPoint("LEFT", 0, 0)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.name = r:CreateFontString(nil, "OVERLAY")
	r.name:SetFont(FONT, 11); r.name:SetJustifyH("LEFT")
	r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 0); r.name:SetWidth(NAME_W - ROW_H - 4)
	local function bar(x)
		local sb = CreateFrame("StatusBar", nil, r)
		sb:SetSize(BAR_W, ROW_H - 4)
		sb:SetPoint("LEFT", r, "LEFT", x, 0)
		sb:SetStatusBarTexture(TEX .. "bar")
		sb:SetMinMaxValues(0, 1)
		local tr = sb:CreateTexture(nil, "BACKGROUND")
		tr:SetAllPoints(); tr:SetTexture(0.10, 0.11, 0.14, 0.9)
		sb.text = sb:CreateFontString(nil, "OVERLAY")
		sb.text:SetFont(FONT, 11, "OUTLINE"); sb.text:SetPoint("RIGHT", -4, 0)
		return sb
	end
	r.a = bar(NAME_W + 4)
	r.b = bar(NAME_W + BAR_W + 8)
	r.delta = r:CreateFontString(nil, "OVERLAY")
	r.delta:SetFont(FONT, 11); r.delta:SetJustifyH("RIGHT")
	r.delta:SetPoint("LEFT", r, "LEFT", NAME_W + BAR_W * 2 + 12, 0); r.delta:SetWidth(DELTA_W)
	rows[i] = r
	return r
end

local function CreateWindow()
	c = CreateFrame("Frame", "SirusMeterCompare", UIParent)
	c:SetSize(NAME_W + BAR_W * 2 + DELTA_W + 36, 380)
	c:SetPoint("CENTER", UIParent, "CENTER", -40, 20)
	c:SetFrameStrata("FULLSCREEN_DIALOG")
	c:SetMovable(true); c:SetClampedToScreen(true)
	c:EnableMouse(true); c:EnableMouseWheel(true)
	c:RegisterForDrag("LeftButton")
	c:SetScript("OnDragStart", c.StartMoving)
	c:SetScript("OnDragStop", c.StopMovingOrSizing)
	c:SetScript("OnMouseWheel", function(_, d) c.offset = max(0, c.offset - d * 2); SM:RefreshCompare(true) end)
	SM.Skin(c, 0.04, 0.04, 0.05, 0.95, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterCompare")
	c.title = SM.MakeHeader(c, function() c:Hide() end)
	c.title:SetText(L.compare_title)

	local function pick(isA)
		local b = CreateFrame("Button", nil, c)
		b:SetSize(NAME_W + BAR_W - 20, 22)
		SM.Skin(b, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 5)
		b.text = b:CreateFontString(nil, "OVERLAY")
		b.text:SetFont(FONT, 12); b.text:SetPoint("CENTER")
		b:SetScript("OnClick", function(self)
			SM:ShowMenu(self, nil, function()
				local items = { { text = L.menu_compare_with, header = true } }
				local seg, mode = c.window:GetView(), c.window:GetMode()
				local list = SM:BuildList(seg, mode)
				for i, e in ipairs(list) do
					if #items < 26 then
						local act = e.actor
						items[#items + 1] = { text = i .. ". " .. act.name, func = function()
							if isA then c.A = act else c.B = act end
							c.offset = 0
							SM:RefreshCompare(true)
						end }
					end
				end
				return items
			end)
		end)
		return b
	end
	c.btnA = pick(true); c.btnB = pick(false)
	c.btnA:SetPoint("TOPLEFT", 10, -36)
	c.btnB:SetPoint("TOPRIGHT", -10, -36)
	c.vs = c:CreateFontString(nil, "OVERLAY")
	c.vs:SetFont(FONT, 12); c.vs:SetTextColor(1, 0.82, 0); c.vs:SetText("vs")
	c.vs:SetPoint("TOP", 0, -40)

	c.tabs = {}
	for i = 1, 2 do
		local t = CreateFrame("Button", nil, c)
		t:SetSize(120, 20)
		SM.Skin(t, 0.15, 0.14, 0.13, 1, { 0.40, 0.37, 0.32, 1 }, 5)
		t.text = t:CreateFontString(nil, "OVERLAY")
		t.text:SetFont(FONT, 12); t.text:SetPoint("CENTER")
		t:SetPoint("TOPLEFT", 10 + (i - 1) * 124, -66)
		t.index = i
		t:SetScript("OnClick", function(self) c.tabIndex = self.index; c.offset = 0; SM:RefreshCompare(true) end)
		c.tabs[i] = t
	end
	c.offset = 0
	c.tabIndex = 1
	c:Hide()
end

local function Values(a, tab, det, seg)
	local src = tab[1](a)
	local out = {}
	if not src then return out end
	local aura = (tab[3] == "aura")
	local now = GetTime()
	local live = seg.live or (seg.isOverall and SM.inCombat)
	for k, v in pairs(src) do
		if type(v) == "table" then
			local val
			if aura then val = v.uptime + ((live and v.applied) and (now - v.applied) or 0)
			elseif det.overheal then val = v.over or 0
			elseif det.absorbOnly then val = v.absorb or 0
			else val = v.total end
			out[k] = { value = val, name = v.name or k, id = v.id, aura = aura }
		else
			out[k] = { value = v, name = k }
		end
	end
	return out
end

function SM:RefreshCompare(force)
	if not c or not c:IsShown() or not c.window then return end
	local w = c.window
	local seg, mode = w:GetView(), w:GetMode()
	local det = mode.detail
	if det.deathLog or #det.tabs == 0 then c.title:SetText(L.compare_title .. " — " .. L.cmp_na); return end
	local src = mode.pseudo and mode.pseudo(seg) or seg.actors
	local A = src[c.A.key]; local B = src[c.B.key]
	if not A or not B then return end
	if c.tabIndex > #det.tabs then c.tabIndex = 1 end
	local tab = det.tabs[c.tabIndex]

	c.title:SetText(L.compare_title .. " — " .. mode.title)
	local ar, ag, ab = SM:ClassColor(A.class)
	local br, bg, bb = SM:ClassColor(B.class)
	c.btnA.text:SetText(A.name); c.btnA.text:SetTextColor(ar, ag, ab)
	c.btnB.text:SetText(B.name); c.btnB.text:SetTextColor(br, bg, bb)
	for i, t in ipairs(c.tabs) do
		local def = det.tabs[i]
		if def and #det.tabs > 1 then
			t.text:SetText(def[2]); t:Show()
			local on = (c.tabIndex == i)
			t:SetBackdropBorderColor(on and 1 or 0.40, on and 0.82 or 0.37, on and 0.2 or 0.32, 1)
			t.text:SetTextColor(on and 1 or 0.7, on and 0.82 or 0.7, on and 0 or 0.7)
		else
			t:Hide()
		end
	end

	local va, vb = Values(A, tab, det, seg), Values(B, tab, det, seg)
	local keys, seen = {}, {}
	for k in pairs(va) do seen[k] = true; keys[#keys + 1] = k end
	for k in pairs(vb) do if not seen[k] then keys[#keys + 1] = k end end
	local list, topv, ta, tb = {}, 0, 0, 0
	for _, k in ipairs(keys) do
		local x, y = va[k], vb[k]
		local xv, yv = x and x.value or 0, y and y.value or 0
		if xv > 0 or yv > 0 then
			list[#list + 1] = { name = (x or y).name, id = (x or y).id, a = xv, b = yv, aura = (x or y).aura, raw = (x or y) }
			topv = max(topv, xv, yv)
			ta = ta + xv; tb = tb + yv
		end
	end
	sort(list, function(p, q) return max(p.a, p.b) > max(q.a, q.b) end)
	table.insert(list, 1, { name = L.cmp_total, a = ta, b = tb, total = true, aura = (tab[3] == "aura") })

	local visible = floor((c:GetHeight() - 96 - 10) / (ROW_H + 1))
	local maxOff = max(0, #list - visible)
	if c.offset > maxOff then c.offset = maxOff end
	local fmt = function(v, e)
		if e.aura and not e.total then return SM.Time(v) end
		if mode.count then return tostring(v) end
		return SM.Num(v)
	end
	for i = 1, visible do
		local r = rows[i] or CreateRow(i)
		local e = list[c.offset + i]
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -(94 + (i - 1) * (ROW_H + 1)))
		if e then
			r:Show()
			if e.total then r.icon:SetTexture(nil) else
				local ic
				if e.id and e.id > 0 and GetSpellInfo then local _, _, t = GetSpellInfo(e.id); ic = t end
				r.icon:SetTexture(ic or "Interface\\Icons\\Ability_Hunter_SniperShot")
			end
			r.name:SetText(e.name)
			r.name:SetTextColor(e.total and 1 or 0.9, e.total and 0.82 or 0.9, e.total and 0 or 0.9)
			r.a:SetStatusBarColor(ar, ag, ab, 0.9); r.b:SetStatusBarColor(br, bg, bb, 0.9)
			local base = e.total and max(e.a, e.b, 1) or max(topv, 1)
			r.a:SetValue(e.a / base); r.b:SetValue(e.b / base)
			r.a.text:SetText(e.a > 0 and fmt(e.a, e) or "—")
			r.b.text:SetText(e.b > 0 and fmt(e.b, e) or "—")
			if e.a > 0 and e.b > 0 then
				local d = (e.a - e.b) / e.b * 100
				r.delta:SetText(format("%+d%%", floor(d + (d >= 0 and 0.5 or -0.5))))
				if d > 0 then r.delta:SetTextColor(0.3, 0.9, 0.3) elseif d < 0 then r.delta:SetTextColor(0.95, 0.35, 0.3) else r.delta:SetTextColor(1, 1, 1) end
			else
				r.delta:SetText("—"); r.delta:SetTextColor(0.6, 0.6, 0.6)
			end
		else
			r:Hide()
		end
	end
	for i = visible + 1, #rows do rows[i]:Hide() end
end

function SM:ShowCompare(window, a, b)
	if not c then CreateWindow() end
	c.window, c.A, c.B = window, a, b
	c.tabIndex = 1
	c.offset = 0
	c:Show()
	self:RefreshCompare(true)
end

function SM:CloseCompare() if c then c:Hide() end end

-- единая точка обновления дополнительных окон
function SM:RefreshExtras()
	if self.RefreshBreakdown then self:RefreshBreakdown() end
	if self.RefreshGraph then self:RefreshGraph() end
	if self.RefreshCompare then self:RefreshCompare() end
end
