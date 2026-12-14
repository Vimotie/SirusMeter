--[[ Sirus Meter — Options.lua
	Окно настроек (открывается шестерёнкой в заголовке). Всё спрятано за кнопкой, как на макете.
]]
local ADDON, SM = ...
local L = SM.L
local FONT = STANDARD_TEXT_FONT

local OPT_W = 360   -- ширина окна настроек

-- «скрывать вне боя»: общий обработчик для окна аддона и панели «Интерфейс → Модификации»
function SM:ApplyHideOOC()
	local on = self.db.hideOutOfCombat and true or false
	local c1, c2 = _G["SirusMeterCheck_hideOutOfCombat"], _G["SirusMeterBlizHide"]
	if c1 then c1:SetChecked(on) end
	if c2 then c2:SetChecked(on) end
	if on then
		if not self.inCombat then self:HideWindow() end
	else
		self:ShowWindow()
	end
end
local opt
local controls = {}

local function AddSlider(y, key, label, lo, hi, step, fmt)
	local name = "SirusMeterSlider_" .. key
	local s = CreateFrame("Slider", name, opt, "OptionsSliderTemplate")
	s:SetPoint("TOPLEFT", opt, "TOPLEFT", 18, y)
	s:SetWidth(OPT_W - 44)
	s:SetMinMaxValues(lo, hi)
	s:SetValueStep(step)
	_G[name .. "Low"]:SetText(tostring(lo))
	_G[name .. "High"]:SetText(tostring(hi))
	local txt = _G[name .. "Text"]
	s.label, s.fmt = label, fmt
	s:SetScript("OnValueChanged", function(self, v)
		if self.syncing then return end
		v = floor and floor(v / step + 0.5) * step or v
		SM.db[key] = v
		txt:SetText(label .. ": " .. string.format(fmt or "%d", v))
		SM:ApplyLayout()
	end)
	s.key = key
	controls[#controls + 1] = s
	return s
end

-- чекбокс; длинные подписи переносятся на вторую строку; возвращает занятую высоту
local function AddCheck(y, key, label, after)
	local name = "SirusMeterCheck_" .. key
	local c = CreateFrame("CheckButton", name, opt, "InterfaceOptionsCheckButtonTemplate")
	c:SetPoint("TOPLEFT", opt, "TOPLEFT", 14, y)
	local txt = _G[name .. "Text"]
	txt:SetWidth(OPT_W - 70)
	txt:SetJustifyH("LEFT")
	txt:SetText(label)
	c:SetScript("OnClick", function(self)
		SM.db[key] = self:GetChecked() and true or false
		if after then after() end
		SM:ApplyLayout()
	end)
	c.key = key
	controls[#controls + 1] = c
	local h = txt:GetStringHeight() or 14
	return (h > 17) and 38 or 24
end

local function Build()
	opt = CreateFrame("Frame", "SirusMeterOptions", UIParent)
	opt:SetSize(OPT_W, 684)
	opt:SetPoint("CENTER")
	opt:SetFrameStrata("FULLSCREEN_DIALOG")
	opt:SetMovable(true); opt:SetClampedToScreen(true)
	opt:EnableMouse(true)
	opt:RegisterForDrag("LeftButton")
	opt:SetScript("OnDragStart", opt.StartMoving)
	opt:SetScript("OnDragStop", opt.StopMovingOrSizing)
	SM.Skin(opt, 0.04, 0.04, 0.05, 0.96, nil, 8)
	tinsert(UISpecialFrames, "SirusMeterOptions")

	local title = SM.MakeHeader(opt, function() opt:Hide() end)
	title:SetText(L.opt_title)

	local y = -56
	AddSlider(y, "barHeight", L.opt_barheight, 12, 34, 1);          y = y - 38
	AddSlider(y, "fontSize", L.opt_font, 8, 18, 1);                 y = y - 38
	AddSlider(y, "bgAlpha", L.opt_bgalpha, 0, 1, 0.05, "%.2f");     y = y - 38
	AddSlider(y, "scale", L.opt_scale, 0.6, 1.6, 0.05, "%.2f");     y = y - 38
	AddSlider(y, "maxSegments", L.opt_segments, 1, 25, 1);          y = y - 40
	y = y - AddCheck(y, "classColors", L.opt_classcol)
	y = y - AddCheck(y, "showIcons", L.opt_icons)
	y = y - AddCheck(y, "outline", L.opt_outline)
	y = y - AddCheck(y, "showRank", L.opt_rank)
	y = y - AddCheck(y, "showPercent", L.opt_percent)
	y = y - AddCheck(y, "pinSelf", L.opt_pinself)
	y = y - AddCheck(y, "mergePets", L.opt_pets)
	y = y - AddCheck(y, "effectiveTime", L.opt_effective)
	y = y - AddCheck(y, "absorbsAsHealing", L.opt_absorbs)
	y = y - AddCheck(y, "saveHistory", L.opt_savehist)
	y = y - AddCheck(y, "hideOutOfCombat", L.opt_hideooc, function() SM:ApplyHideOOC() end)
	y = y - AddCheck(y, "fadeOOC", L.opt_fade)
	y = y - AddCheck(y, "askResetInstance", L.opt_askreset)
	y = y - AddCheck(y, "locked", L.opt_lock)
	y = y - 10
	local b1 = CreateFrame("Button", nil, opt, "UIPanelButtonTemplate")
	b1:SetSize(150, 22); b1:SetPoint("TOPLEFT", 18, y)
	b1:SetText(L.opt_resetpos)
	b1:SetScript("OnClick", function() SM:ResetPosition() end)
	local b2 = CreateFrame("Button", nil, opt, "UIPanelButtonTemplate")
	b2:SetSize(150, 22); b2:SetPoint("LEFT", b1, "RIGHT", 8, 0)
	b2:SetText(L.btn_reset)
	b2:SetScript("OnClick", function() StaticPopup_Show("SIRUSMETER_RESET") end)
	opt:SetHeight(-y + 22 + 18)
	opt:Hide()
end

local function Sync()
	for _, c in ipairs(controls) do
		if c.SetChecked then
			c:SetChecked(SM.db[c.key])
		else
			c.syncing = true
			c:SetValue(SM.db[c.key])
			c.syncing = false
			local v = SM.db[c.key]
			_G["SirusMeterSlider_" .. c.key .. "Text"]:SetText(c.label .. ": " .. string.format(c.fmt or "%d", v))
		end
	end
end

function SM:ToggleOptions()
	if not opt then Build() end
	if opt:IsShown() then opt:Hide() else Sync(); opt:Show() end
end

-- ---------------------------------------------------------------------
-- Панель в стандартном окне «Интерфейс → Модификации»: «скрывать вне боя»
-- (из окна самого аддона до него не добраться, когда окна скрыты)
-- ---------------------------------------------------------------------
local panel = CreateFrame("Frame", "SirusMeterBlizPanel", UIParent)
panel.name = "Sirus Meter"

local pt = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
pt:SetPoint("TOPLEFT", 16, -16)
pt:SetText("Sirus Meter")

local chk = CreateFrame("CheckButton", "SirusMeterBlizHide", panel, "InterfaceOptionsCheckButtonTemplate")
chk:SetPoint("TOPLEFT", pt, "BOTTOMLEFT", -2, -14)
_G["SirusMeterBlizHideText"]:SetText(L.opt_hideooc)
chk:SetScript("OnClick", function(self)
	SM.db.hideOutOfCombat = self:GetChecked() and true or false
	SM:ApplyHideOOC()
end)

local note = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
note:SetPoint("TOPLEFT", chk, "BOTTOMLEFT", 4, -6)
note:SetWidth(420)
note:SetJustifyH("LEFT")
note:SetText(L.blz_note)

local bShow = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
bShow:SetSize(180, 22)
bShow:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -16)
bShow:SetText(L.blz_show)
bShow:SetScript("OnClick", function() SM:ShowWindow() end)

local bOpen = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
bOpen:SetSize(180, 22)
bOpen:SetPoint("LEFT", bShow, "RIGHT", 8, 0)
bOpen:SetText(L.blz_open)
bOpen:SetScript("OnClick", function() SM:ToggleOptions() end)

panel:SetScript("OnShow", function() chk:SetChecked(SM.db and SM.db.hideOutOfCombat and true or false) end)
panel.refresh = function() chk:SetChecked(SM.db and SM.db.hideOutOfCombat and true or false) end
if InterfaceOptions_AddCategory then InterfaceOptions_AddCategory(panel) end
