--[[ Sirus Meter — Modes.lua
	Режимы отображения (атрибуты и податрибуты Details, адаптированные под Sirus):
	Урон / Исцеление / Ресурсы / Разное. Названия — по локализации Details.
]]
local ADDON, SM = ...
local L = SM.L
local floor, max = math.floor, math.max
local format = string.format
local sort = table.sort

-- ---------------------------------------------------------------------
-- Форматирование чисел: 1234 -> 1,23K ; десятичная запятая как на скриншоте
-- ---------------------------------------------------------------------
local function Comma(s)
	if SM.isRU then s = s:gsub("%.", ",") end
	return s
end

function SM.Num(n)
	n = n or 0
	if n >= 1000000 then return Comma(format("%.2fM", n / 1000000))
	elseif n >= 10000 then return Comma(format("%.1fK", n / 1000))
	elseif n >= 1000 then return Comma(format("%.2fK", n / 1000))
	end
	return format("%d", floor(n + 0.5))
end

function SM.Rate(n)
	n = n or 0
	if n >= 1000 then return SM.Num(n) end
	return Comma(format("%.1f", n))
end

function SM.Pct(p)
	return Comma(format("%d%%", floor(p + 0.5)))
end

function SM.Time(sec)
	sec = max(sec or 0, 0)
	return format("%d:%02d", floor(sec / 60), floor(sec % 60))
end

local function Join(main, sub, pct)
	if SM.db.showPercent and pct then
		local p = SM.Pct(pct)
		sub = sub and (sub .. ", " .. p) or p
	end
	if sub then return main .. " (" .. sub .. ")" end
	return main
end

local function Dur(seg) return max(SM:SegDuration(seg), 1) end
SM.Join, SM.Dur = Join, Dur

-- сумма аптайма всех аур актора с учётом ещё открытых
local function AuraSum(seg, tbl)
	local now = GetTime()
	local total = 0
	local live = seg.live or (seg.isOverall and SM.inCombat)
	for _, b in pairs(tbl) do
		total = total + b.uptime
		if live and b.applied then total = total + (now - b.applied) end
	end
	return total
end
SM.AuraSum = AuraSum

-- ---------------------------------------------------------------------
-- Тултипы
-- ---------------------------------------------------------------------
local function TopRows(tbl, aura, seg)
	local rows, total = {}, 0
	local now = GetTime()
	local live = seg and (seg.live or (seg.isOverall and SM.inCombat))
	for k, v in pairs(tbl) do
		local val
		if type(v) == "table" then
			if aura then
				val = v.uptime + ((live and v.applied) and (now - v.applied) or 0)
			else
				val = v.total
			end
		else
			val = v
		end
		if val > 0 then
			rows[#rows + 1] = { name = type(v) == "table" and (v.name or k) or k, value = val }
			total = total + val
		end
	end
	sort(rows, function(a, b) return a.value > b.value end)
	return rows, total
end

local function AddTop(tip, header, tbl, limit, aura, seg, count, perTime)
	local rows, total = TopRows(tbl, aura, seg)
	if #rows == 0 then return end
	tip:AddLine(" ")
	tip:AddLine(header, 1, 0.82, 0)
	local dur = aura and Dur(seg)
	for i = 1, math.min(#rows, limit or 6) do
		local r = rows[i]
		local right
		if aura then right = SM.Time(r.value) .. " (" .. SM.Pct(r.value / dur * 100) .. ")"
		elseif count then right = tostring(r.value)
		elseif perTime and perTime > 0 then
			-- как в режиме «урон способностями»: сумма (в секунду, процент)
			right = SM.Num(r.value) .. " (" .. SM.Rate(r.value / perTime) .. ", " .. SM.Pct(total > 0 and r.value / total * 100 or 0) .. ")"
		else right = SM.Num(r.value) .. " (" .. SM.Pct(total > 0 and r.value / total * 100 or 0) .. ")" end
		tip:AddDoubleLine(r.name, right, 1, 1, 1, 1, 1, 1)
	end
end

local function DefaultTip(tip, seg, a, mode)
	local det = mode.detail
	if not det or not det.tabs then return end
	for i, t in ipairs(det.tabs) do
		if i > 2 then break end
		local tbl = t[1](a)
		local per
		if i == 1 and not mode.count and t[3] ~= "aura" then
			if tbl == a.spells then per = SM:ActorTime(seg, a, "d")
			elseif tbl == a.hspells then per = SM:ActorTime(seg, a, "h")
			elseif tbl == a.takenSpells then per = SM:SegDuration(seg) end
		end
		AddTop(tip, t[2], tbl, i == 1 and 6 or 4, t[3] == "aura", seg, mode.count, per)
	end
end

local function TipDeaths(tip, seg, a)
	local shown = 0
	for _, d in ipairs(seg.deaths) do
		if d.guid == a.key then
			tip:AddDoubleLine(L.death_at:format(SM.Time(d.time)),
				d.killer and L.killed_by:format(d.killer) or "", 1, 1, 1, 0.8, 0.8, 0.8)
			shown = shown + 1
			if shown >= 5 then break end
		end
	end
end

local function TipBySpell(tip, seg, a)
	AddTop(tip, L.tab_victims, a.victims, 6)
	AddTop(tip, L.tab_sources, a.sources, 4)
end

-- ---------------------------------------------------------------------
-- Вкладки окна разбора: { функция-таблица, подпись, тип }
-- тип: nil = обычные способности/цели, "aura" = аптайм
-- ---------------------------------------------------------------------
local function T(f, label, kind) return { f, label, kind } end

local DMG_TABS     = { T(function(a) return a.spells end, L.tab_spells), T(function(a) return a.targets end, L.tab_targets) }
local TAKEN_TABS   = { T(function(a) return a.takenSpells end, L.tab_spells), T(function(a) return a.takenFrom end, L.tab_sources) }
local FF_TABS      = { T(function(a) return a.ffSpells end, L.tab_spells), T(function(a) return a.ffTargets end, L.tab_targets) }
local FRAG_TABS    = { T(function(a) return a.fragList end, L.tab_targets) }
local HEAL_TABS    = { T(function(a) return a.hspells end, L.tab_spells), T(function(a) return a.htargets end, L.tab_targets) }
local HTAKEN_TABS  = { T(function(a) return a.healTakenSpells end, L.tab_spells), T(function(a) return a.healTakenFrom end, L.tab_sources) }
local BYSPELL_TABS = { T(function(a) return a.victims end, L.tab_victims), T(function(a) return a.sources end, L.tab_sources) }

local function ResTabs(rkey)
	return { T(function(a) return a.resSpells[rkey] end, L.tab_spells), T(function(a) return a.resFrom[rkey] end, L.tab_sources) }
end

local function Mode(def) return def end

-- названия типов промахов
local MISS_L = {
	DODGE = L.miss_dodge, PARRY = L.miss_parry, BLOCK = L.miss_block, MISS = L.miss_miss, RESIST = L.miss_resist,
	ABSORB = L.miss_absorb, IMMUNE = L.miss_immune, REFLECT = L.miss_reflect, DEFLECT = L.miss_deflect, EVADE = L.miss_evade,
}
function SM.MissName(t) return MISS_L[t] or t end
local function AvoidNamed(a)
	local out = {}
	for k, v in pairs(a.avoid or {}) do out[SM.MissName(k)] = v end
	return out
end
local function AvoidFiltered(a)
	local out, set = {}, SM.db.avoid
	for k, v in pairs(a.takenSpells) do if set[k] then out[k] = v end end
	return out
end


-- ---------------------------------------------------------------------
-- «Мои скиллы»: псевдо-акторы = способности самого игрока (с питомцами, если они объединены)
-- Одна строка = одна способность; сумма строк = урон игрока.
-- ---------------------------------------------------------------------
local function MySpellRows(seg)
	local rows = {}
	local guid = SM:PlayerGUID()
	local a = guid and seg and seg.actors and seg.actors[guid]
	if not a then return rows end
	for k, s in pairs(a.spells) do
		if s.total and s.total > 0 then
			rows[k] = { key = k, name = s.name or k, spellId = s.id, s = s, owner = a, barClass = a.class, total = s.total }
		end
	end
	return rows
end

local function MySpellDPS(seg, row)
	if not row.owner or not row.total then return 0 end
	return row.total / SM:ActorTime(seg, row.owner, "d")
end

local function TipMySpell(tip, seg, row)
	local s = row.s
	if not s then return end
	tip:AddDoubleLine(L.tip_total, SM.Num(s.total), 1, 0.82, 0, 1, 1, 1)
	tip:AddDoubleLine(L.tip_dps, SM.Rate(MySpellDPS(seg, row)), 1, 0.82, 0, 1, 1, 1)
	local direct = s.total - (s.tickTotal or 0)
	if (s.hits or 0) > 0 then
		local crit = SM.Pct((s.crits or 0) / s.hits * 100)
		tip:AddDoubleLine(L.tip_hits:format(s.hits, crit), "", 1, 1, 1)
		tip:AddDoubleLine(L.tip_avg, SM.Num(direct / s.hits), 0.8, 0.8, 0.8, 1, 1, 1)
		if (s.max or 0) > 0 then tip:AddDoubleLine(L.tip_max, SM.Num(s.max), 0.8, 0.8, 0.8, 1, 1, 1) end
	end
	if (s.ticks or 0) > 0 then
		tip:AddDoubleLine(L.tip_ticks:format(s.ticks, SM.Num((s.tickTotal or 0) / s.ticks)), "", 1, 1, 1)
	end
end

-- ---------------------------------------------------------------------
-- Определения режимов
-- value(seg, a) -> число для сортировки
-- text(seg, a, v, pct) -> правая надпись
-- ---------------------------------------------------------------------
local modes = {
	-- ======== УРОН ========
	Mode{ key = "damage", cat = "damage", title = L.damage_done,
		value = function(seg, a) return a.damage end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / SM:ActorTime(seg, a, "d")), pct) end,
		detail = { tabs = DMG_TABS } },
	Mode{ key = "dps", cat = "damage", title = L.dps,
		value = function(seg, a) return a.damage / SM:ActorTime(seg, a, "d") end,
		text = function(seg, a, v, pct) return Join(SM.Rate(v), nil, pct) end,
		detail = { tabs = DMG_TABS } },
	Mode{ key = "myspells", cat = "damage", title = L.my_spells_dmg, pseudo = MySpellRows, noBreakdown = true,
		value = function(seg, a) return a.total end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(MySpellDPS(seg, a)), pct) end,
		tip = TipMySpell, detail = { tabs = {} } },
	Mode{ key = "myspellsdps", cat = "damage", title = L.my_spells_dps, pseudo = MySpellRows, noBreakdown = true,
		value = function(seg, a) return MySpellDPS(seg, a) end,
		text = function(seg, a, v, pct) return Join(SM.Rate(v), nil, pct) end,
		tip = TipMySpell, detail = { tabs = {} } },
	Mode{ key = "taken", cat = "damage", title = L.damage_taken,
		value = function(seg, a) return a.dmgTaken end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = TAKEN_TABS } },
	Mode{ key = "friendly", cat = "damage", title = L.friendly,
		value = function(seg, a) return a.friendly end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), nil, pct) end,
		detail = { tabs = FF_TABS } },
	Mode{ key = "frags", cat = "damage", title = L.frags, count = true,
		value = function(seg, a) return a.frags end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = FRAG_TABS } },
	Mode{ key = "enemies", cat = "damage", title = L.enemies, enemy = true,
		value = function(seg, a) return a.damage end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = DMG_TABS } },
	Mode{ key = "byspell", cat = "damage", title = L.by_spell, pseudo = function(seg) return seg.spellTaken end,
		value = function(seg, a) return a.total end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		tip = TipBySpell, detail = { tabs = BYSPELL_TABS } },

	Mode{ key = "avoidance", cat = "damage", title = L.avoidance, count = true,
		value = function(seg, a) return a.avoidCount or 0 end,
		text = function(seg, a, v, pct)
			local all = v + (a.hitsTaken or 0)
			return Join(tostring(v), all > 0 and SM.Pct(v / all * 100) or nil, pct)
		end,
		detail = { tabs = { T(AvoidNamed, L.tab_types) } } },
	Mode{ key = "avoidable", cat = "damage", title = L.avoidable,
		value = function(seg, a)
			local t = 0
			for k, v in pairs(a.takenSpells) do if SM.db.avoid[k] then t = t + v.total end end
			return t
		end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = { T(AvoidFiltered, L.tab_spells) } } },

	-- ======== ИСЦЕЛЕНИЕ ========
	Mode{ key = "healing", cat = "heal", title = L.healing,
		value = function(seg, a) return a.healing end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / SM:ActorTime(seg, a, "h")), pct) end,
		detail = { tabs = HEAL_TABS } },
	Mode{ key = "hps", cat = "heal", title = L.hps,
		value = function(seg, a) return a.healing / SM:ActorTime(seg, a, "h") end,
		text = function(seg, a, v, pct) return Join(SM.Rate(v), nil, pct) end,
		detail = { tabs = HEAL_TABS } },
	Mode{ key = "overheal", cat = "heal", title = L.overheal,
		value = function(seg, a) return a.overheal end,
		text = function(seg, a, v, pct)
			local all = a.healing + a.overheal
			return Join(SM.Num(v), all > 0 and SM.Pct(v / all * 100) or nil, pct)
		end,
		detail = { tabs = HEAL_TABS, overheal = true } },
	Mode{ key = "absorbs", cat = "heal", title = L.absorbs,
		value = function(seg, a) return a.absorbHeal end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = HEAL_TABS, absorbOnly = true } },
	Mode{ key = "healtaken", cat = "heal", title = L.heal_taken,
		value = function(seg, a) return a.healTaken end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = HTAKEN_TABS } },
	Mode{ key = "enemyheal", cat = "heal", title = L.enemy_heal, enemy = true,
		value = function(seg, a) return a.healing end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), nil, pct) end,
		detail = { tabs = HEAL_TABS } },

	-- ======== РЕСУРСЫ ========
	Mode{ key = "mana", cat = "energy", title = L.res_mana,
		value = function(seg, a) return a.res.mana end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = ResTabs("mana") } },
	Mode{ key = "rage", cat = "energy", title = L.res_rage,
		value = function(seg, a) return a.res.rage end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = ResTabs("rage") } },
	Mode{ key = "energy", cat = "energy", title = L.res_energy,
		value = function(seg, a) return a.res.energy end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = ResTabs("energy") } },
	Mode{ key = "runic", cat = "energy", title = L.res_runic,
		value = function(seg, a) return a.res.runic end,
		text = function(seg, a, v, pct) return Join(SM.Num(v), SM.Rate(v / Dur(seg)), pct) end,
		detail = { tabs = ResTabs("runic") } },

	-- ======== РАЗНОЕ ========
	Mode{ key = "ccbreak", cat = "misc", title = L.cc_break, count = true,
		value = function(seg, a) return a.ccBreaks end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = { T(function(a) return a.ccSpells end, L.tab_spells) } } },
	Mode{ key = "ress", cat = "misc", title = L.ress, count = true,
		value = function(seg, a) return a.ress end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = { T(function(a) return a.ressSpells end, L.tab_spells) } } },
	Mode{ key = "interrupts", cat = "misc", title = L.interrupts, count = true,
		value = function(seg, a) return a.interrupts end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = { T(function(a) return a.intSpells end, L.tab_spells) } } },
	Mode{ key = "dispels", cat = "misc", title = L.dispels, count = true,
		value = function(seg, a) return a.dispels end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = { T(function(a) return a.dispSpells end, L.tab_spells) } } },
	Mode{ key = "deaths", cat = "misc", title = L.deaths, count = true,
		value = function(seg, a) return a.deaths end,
		text = function(seg, a, v, pct) return tostring(v) end,
		tip = TipDeaths, detail = { tabs = {}, deathLog = true } },
	Mode{ key = "cooldowns", cat = "misc", title = L.cooldowns, count = true,
		value = function(seg, a) return a.cooldowns end,
		text = function(seg, a, v, pct) return Join(tostring(v), nil, pct) end,
		detail = { tabs = { T(function(a) return a.cdSpells end, L.tab_spells) } } },
	Mode{ key = "buffs", cat = "misc", title = L.buff_uptime, aura = true,
		value = function(seg, a) return AuraSum(seg, a.buffs) end,
		text = function(seg, a, v, pct) return SM.Time(v) end,
		detail = { tabs = { T(function(a) return a.buffs end, L.tab_aurauptime, "aura") } } },
	Mode{ key = "debuffs", cat = "misc", title = L.debuff_uptime, aura = true,
		value = function(seg, a) return AuraSum(seg, a.debuffs) end,
		text = function(seg, a, v, pct) return SM.Time(v) end,
		detail = { tabs = { T(function(a) return a.debuffs end, L.tab_aurauptime, "aura") } } },
}

SM.modes = modes
SM.modeByKey = {}
SM.categories = {
	{ key = "damage", title = L.cat_damage },
	{ key = "heal", title = L.cat_heal },
	{ key = "energy", title = L.cat_energy },
	{ key = "misc", title = L.cat_misc },
	{ key = "custom", title = L.cat_custom },
}
for i, m in ipairs(modes) do
	SM.modeByKey[m.key] = m
	m.index = i
	m.tip = m.tip or DefaultTip
end
SM.DefaultTip = DefaultTip

-- ---------------------------------------------------------------------
-- Список строк: отсортированные акторы / псевдо-акторы
-- ---------------------------------------------------------------------
local listCache = {}
local entryPool = {}

function SM:BuildList(seg, mode)
	local n = 0
	local total, top = 0, 0
	if seg then
		local src = mode.pseudo and mode.pseudo(seg) or seg.actors
		for _, a in pairs(src) do
			local ok = true
			if not mode.pseudo then
				if mode.enemy then ok = a.enemy else ok = not a.enemy end
			end
			if ok then
				local v = mode.value(seg, a)
				if v and v > 0 then
					n = n + 1
					local e = entryPool[n]
					if not e then e = {}; entryPool[n] = e end
					e.actor, e.value = a, v
					listCache[n] = e
					total = total + v
					if v > top then top = v end
				end
			end
		end
	end
	for i = n + 1, #listCache do listCache[i] = nil end
	sort(listCache, function(x, y)
		if x.value ~= y.value then return x.value > y.value end
		return (x.actor.name or "") < (y.actor.name or "")
	end)
	return listCache, total, top
end
