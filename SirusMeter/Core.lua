--[[ Sirus Meter — Core.lua
	Модель данных (сегменты / акторы), ростер группы, разбор боевого лога.
	Архитектура — по образцу Details (акторы, сегменты, «эффективное время», атрибуты:
	урон / лечение / ресурсы / разное). Формат событий и флаги — по данным Sirus
	(Blizzard_CombatLog, Recount на Sirus, SIRUS_METER_FACTS.md).
]]
local ADDON, SM = ...
_G.SirusMeter = SM

local L = SM.L
local band, bor = bit.band, bit.bor
local floor, max, min = math.floor, math.max, math.min
local pairs, ipairs, type, tonumber, tostring, select = pairs, ipairs, type, tonumber, tostring, select
local strmatch = string.match
local tinsert, tremove, wipe = table.insert, table.remove, wipe
local GetTime = GetTime
local UnitGUID, UnitName, UnitClass = UnitGUID, UnitName, UnitClass

SM.version = "1.0.0"

-- ---------------------------------------------------------------------
-- Настройки по умолчанию
-- ---------------------------------------------------------------------
SM.defaults = {
	windows = {},            -- заполняется окнами (см. UI.lua)
	barHeight = 20,
	fontSize = 12,
	bgAlpha = 0.80,
	scale = 1.0,
	maxSegments = 10,
	classColors = true,
	showIcons = true,
	mergePets = true,
	showPercent = false,
	showRank = true,
	pinSelf = true,
	locked = false,
	effectiveTime = true,
	hideOutOfCombat = false,
	absorbsAsHealing = true,
	leaveDelay = 2.5,        -- сек. без боя у всей группы -> бой окончен
	reportLines = 5,
	saveHistory = true,
	custom = {},             -- пользовательские режимы
	avoid = {},              -- названия «избегаемых» способностей (режим «Избегаемый урон»)
	outline = true,          -- контурная обводка текста на полосах
	fadeOOC = false,         -- приглушать окно вне боя
	askResetInstance = true, -- спрашивать о сбросе при входе в подземелье
	presets = {},            -- пресеты окон: [название] = { windows = { {mode, view, point, relPoint, x, y, width, height}, ... } }
	autoPreset = {},         -- автоприменение: [party|raid|pvp|arena|world] = название пресета
}

local function CopyDefaults(src, dst)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			CopyDefaults(v, dst[k])
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

function SM:InitDB()
	SirusMeterDB = SirusMeterDB or {}
	CopyDefaults(SM.defaults, SirusMeterDB)
	SM.db = SirusMeterDB
	-- миграция с 0.1.x: одно окно хранилось в db.window / db.mode / db.view
	local db = SM.db
	if not next(db.windows) then
		local w = db.window or {}
		db.windows[1] = {
			mode = db.mode or "damage", view = db.view or "current", shown = db.shown ~= false,
			point = w.point or "RIGHT", relPoint = w.relPoint or "RIGHT",
			x = w.x or -40, y = w.y or -80, width = w.width or 320, height = w.height or 190,
		}
	end
	db.window, db.mode, db.view, db.shown = nil, nil, nil, nil
	-- 0.3.0: новый скруглённый вид (как на макете) — один раз подстраиваем прозрачность и высоту полос
	if (db.skinVer or 0) < 3 then
		db.skinVer = 3
		db.bgAlpha = 0.30
		db.barHeight = 22
	end
end

-- ---------------------------------------------------------------------
-- Флаги боевого лога
-- ---------------------------------------------------------------------
local AFF_MINE     = COMBATLOG_OBJECT_AFFILIATION_MINE     or 0x00000001
local AFF_PARTY    = COMBATLOG_OBJECT_AFFILIATION_PARTY    or 0x00000002
local AFF_RAID     = COMBATLOG_OBJECT_AFFILIATION_RAID     or 0x00000004
local REACT_FRIEND = COMBATLOG_OBJECT_REACTION_FRIENDLY    or 0x00000010
local TYPE_PLAYER  = COMBATLOG_OBJECT_TYPE_PLAYER          or 0x00000400
local TYPE_PET     = COMBATLOG_OBJECT_TYPE_PET             or 0x00001000
local TYPE_GUARD   = COMBATLOG_OBJECT_TYPE_GUARDIAN        or 0x00002000
local AFF_GROUP    = bor(AFF_MINE, AFF_PARTY, AFF_RAID)
local TYPE_PETLIKE = bor(TYPE_PET, TYPE_GUARD)

local GAP = 10               -- пауза (сек.), после которой «активное время» не идёт (TimeMachine Details)
local RECENT_MAX = 14
local RECENT_WINDOW = 15
local FRAG_WINDOW = 8        -- сколько секунд после удара засчитывать убийство

local POWER_KEY = { [0] = "mana", [1] = "rage", [3] = "energy", [6] = "runic" }

-- ---------------------------------------------------------------------
-- Сегменты и акторы
-- ---------------------------------------------------------------------
SM.history = {}
SM.MAX_FIGHTS = 15          -- сколько последних боёв хранится всегда
SM.cleared = false          -- после сброса окна показывают пустые данные, пока не начнётся бой
SM.fightCount = 0
SM.inCombat = false
SM.recent = {}

local function NewActor(key, name, class)
	return {
		key = key, name = name, class = class,
		-- урон
		damage = 0, dmgTaken = 0, friendly = 0, frags = 0, hitsTaken = 0, avoidCount = 0, avoid = {},
		spells = {}, targets = {}, takenSpells = {}, takenFrom = {},
		ffSpells = {}, ffTargets = {}, fragList = {},
		-- лечение
		healing = 0, overheal = 0, healTaken = 0, absorbHeal = 0,
		hspells = {}, htargets = {}, healTakenSpells = {}, healTakenFrom = {},
		-- ресурсы: res[key] сумма, resSpells[key][spell], resFrom[key][source]
		res = { mana = 0, rage = 0, energy = 0, runic = 0 },
		resSpells = { mana = {}, rage = {}, energy = {}, runic = {} }, resIds = {},
		resFrom = { mana = {}, rage = {}, energy = {}, runic = {} },
		-- разное
		interrupts = 0, dispels = 0, deaths = 0, ccBreaks = 0, ress = 0, cooldowns = 0,
		intSpells = {}, dispSpells = {}, ccSpells = {}, ressSpells = {}, cdSpells = {},
		buffs = {}, debuffs = {},
		-- касты и личные ресурсы (0.6.0): casts[способность] = { id, name, n }; resUsed[ресурс] — потрачено; resCap[ресурс] — секунд на максимуме
		casts = {}, resUsed = {}, resCap = {},
		-- время
		active = 0, last = nil, activeH = 0, lastH = nil,
	}
end

local function NewSegment(name, isOverall)
	return {
		name = name, isOverall = isOverall,
		actors = {}, deaths = {}, targetDmg = {}, spellTaken = {},
		series = { dmg = {}, heal = {}, taken = {} },   -- посекундные ряды для графиков
		events = {}, evCount = {},                       -- хронология (смерти, КД, воскрешения ...)
		start = GetTime(), duration = 0, live = false,
	}
end

-- посекундный ряд: seg.series[kind][key][секунда] = сумма; ключ "*" — вся группа
local function Series(seg, kind, key, amount, now)
	local ser = seg.series
	if not ser then return end
	local sec = floor(now - seg.start) + 1
	if sec < 1 then sec = 1 end
	local t = ser[kind]
	local arr = t[key]
	if not arr then arr = {}; t[key] = arr end
	arr[sec] = (arr[sec] or 0) + amount
	local all = t["*"]
	if not all then all = {}; t["*"] = all end
	all[sec] = (all[sec] or 0) + amount
end

local EVENT_CAP = 150
local function AddEvent(seg, ty, key, name, class, text)
	if not seg.events then return end
	local c = seg.evCount[ty] or 0
	if c >= EVENT_CAP then return end
	seg.evCount[ty] = c + 1
	seg.events[#seg.events + 1] = { t = GetTime() - seg.start, ty = ty, key = key, name = name, class = class, text = text }
end

-- история боёв (последние MAX_FIGHTS, вместе с текущим)
function SM:TrimHistory()
	local limit = self.MAX_FIGHTS - (self.current and 1 or 0)
	while #self.history > limit do tremove(self.history) end
end

-- Сброс очищает только «Общие данные» и вид текущего боя; история боёв остаётся.
function SM:ResetAll()
	self.overall = NewSegment(L.seg_overall, true)
	wipe(self.recent)
	if self.inCombat then
		self.current = NewSegment("", false)
		self.current.live = true
		self.current.number = self.fightCount
		self:SeedAuras()
	else
		if self.current then tinsert(self.history, 1, self.current) end
		self.current = nil
		self.cleared = true
	end
	self:TrimHistory()
	if self.ValidateViews then self:ValidateViews() end
	if self.RefreshAll then self:RefreshAll(true) end
end

function SM:SegDuration(seg)
	if not seg then return 0 end
	local d = seg.duration
	if seg.live then
		d = GetTime() - seg.start
	elseif seg.isOverall and self.inCombat and self.current then
		d = d + (GetTime() - self.current.start)
	end
	return d
end

function SM:ActorTime(seg, a, kind)
	local segTime = self:SegDuration(seg)
	if not self.db.effectiveTime then return max(segTime, 1) end
	local t, last
	if kind == "h" then t, last = a.activeH, a.lastH else t, last = a.active, a.last end
	if seg.live or (seg.isOverall and self.inCombat) then
		if last then
			local dt = GetTime() - last
			if dt <= GAP then t = t + dt end
		end
	end
	if t < 1 then t = min(max(segTime, 1), 3) end
	return t
end

function SM:SegmentName(seg)
	if seg == self.overall then return L.seg_overall end
	local n
	if seg == self.current then n = (seg.name ~= "" and seg.name) or L.seg_current
	else n = seg.name ~= "" and seg.name or L.seg_none end
	if seg.boss and not seg.live then n = n .. (seg.killed and L.seg_killed or L.seg_wipe) end
	return n
end

-- ---------------------------------------------------------------------
-- Ростер группы
-- ---------------------------------------------------------------------
local roster = {}
local rosterByName = {}
local petOwner = {}
SM.roster, SM.petOwner = roster, petOwner
local playerGUID

local function GroupCounts()
	local raid, party = 0, 0
	if GetNumRaidMembers then
		raid = GetNumRaidMembers() or 0
		party = GetNumPartyMembers and (GetNumPartyMembers() or 0) or 0
	end
	return raid, party
end

local function AddUnit(unit)
	local guid = UnitGUID(unit)
	if not guid then return end
	local name = UnitName(unit)
	local _, class = UnitClass(unit)
	roster[guid] = { name = name, class = class, unit = unit }
	if name then rosterByName[name] = guid end
	local pu = (unit == "player") and "pet" or (unit .. "pet")
	local pg = UnitGUID(pu)
	if pg then petOwner[pg] = guid end
end

function SM:UpdateRoster()
	playerGUID = UnitGUID("player") or playerGUID
	wipe(roster); wipe(rosterByName)
	AddUnit("player")
	local raid, party = GroupCounts()
	if raid > 0 then
		for i = 1, raid do AddUnit("raid" .. i) end
	else
		for i = 1, party do AddUnit("party" .. i) end
	end
end

local function ClassFromGUID(guid)
	if GetPlayerInfoByGUID then
		local ok, _, eng = pcall(GetPlayerInfoByGUID, guid)
		if ok then return eng end
	end
end

-- Определяет, чей это урон / лечение. Возвращает key, name, class, petName
local function Resolve(guid, name, flags)
	if not guid or not name then return end
	local r = roster[guid]
	if r then return guid, r.name, r.class end

	flags = flags or 0
	local ownerGuid = petOwner[guid]
	if not ownerGuid and band(flags, TYPE_PETLIKE) ~= 0 then
		if band(flags, AFF_MINE) ~= 0 then
			ownerGuid = playerGUID
		elseif band(flags, bor(AFF_PARTY, AFF_RAID)) ~= 0 then
			-- Sirus кладёт владельца в имя питомца: "Имя <Владелец>"
			local _, ownerName = strmatch(name, "^(.-) <(.+)>$")
			if ownerName then ownerGuid = rosterByName[ownerName] end
		end
		if ownerGuid then petOwner[guid] = ownerGuid end
	end
	if ownerGuid and roster[ownerGuid] then
		local o = roster[ownerGuid]
		local petName = strmatch(name, "^(.-) <.+>$") or name
		if SM.db.mergePets then return ownerGuid, o.name, o.class, petName end
		return guid, petName .. " <" .. o.name .. ">", "PET", nil
	end

	if band(flags, AFF_GROUP) ~= 0 and band(flags, TYPE_PLAYER) ~= 0 then
		local class = ClassFromGUID(guid)
		roster[guid] = { name = name, class = class }
		rosterByName[name] = guid
		return guid, name, class
	end
end
SM.Resolve = Resolve

-- ---------------------------------------------------------------------
-- Запись данных
-- ---------------------------------------------------------------------
local function GetActor(seg, key, name, class)
	local a = seg.actors[key]
	if not a then
		a = NewActor(key, name, class)
		seg.actors[key] = a
	elseif class and not a.class then
		a.class = class
	end
	return a
end

local function Bump(tbl, key, amount)
	tbl[key] = (tbl[key] or 0) + amount
end

local function SpellRow(tbl, key, id, name, school)
	local s = tbl[key]
	if not s then
		s = { id = id, name = name, school = school, total = 0, hits = 0, crits = 0,
			critTotal = 0, ticks = 0, tickTotal = 0, min = nil, max = 0, over = 0 }
		tbl[key] = s
	end
	return s
end

-- Применяет fn(seg) к сегментам, в которые идёт запись (текущий и общий)
local function Each(self, fn, ...)
	local c, o = self.current, self.overall
	if c then fn(c, 1, ...) end
	if o then fn(o, 2, ...) end
end

local function TouchDamage(a, now)
	if a.last and (now - a.last) <= GAP then a.active = a.active + (now - a.last) end
	a.last = now
end

function SM:AddDamage(key, name, class, petName, dstName, spellId, spellName, school, amount, critical, periodic, enemy)
	local now = GetTime()
	local skey = petName and (petName .. ": " .. spellName) or spellName
	if spellId == 0 and not petName and not enemy and key == playerGUID then
		if not self.lastAuto or now - self.lastAuto > 0.4 then
			self.lastAuto = now
			self:AddCast(key, name, class, nil, 0, spellName, now, 0, 4, dstName)
		end
	end
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		if enemy then a.enemy = true end
		a.damage = a.damage + amount
		TouchDamage(a, now)
		local s = SpellRow(a.spells, skey, spellId, skey, school)
		if petName then s.pet = petName end
		s.total = s.total + amount
		if periodic then
			s.ticks = s.ticks + 1; s.tickTotal = s.tickTotal + amount
		else
			s.hits = s.hits + 1
			if critical then s.crits = s.crits + 1; s.critTotal = s.critTotal + amount end
		end
		if not s.min or amount < s.min then s.min = amount end
		if amount > s.max then s.max = amount end
		Bump(a.targets, dstName, amount)
		if i == 1 and not enemy then
			Bump(seg.targetDmg, dstName, amount)
			Series(seg, "dmg", key, amount, now)
		end
	end)
	self.lastActivity = now
	self.dirty = true
end

function SM:AddFriendly(key, name, class, petName, dstName, spellName, school, amount)
	local skey = petName and (petName .. ": " .. spellName) or spellName
	Each(self, function(seg)
		local a = GetActor(seg, key, name, class)
		a.friendly = a.friendly + amount
		local s = SpellRow(a.ffSpells, skey, nil, skey, school)
		s.total = s.total + amount; s.hits = s.hits + 1
		Bump(a.ffTargets, dstName, amount)
	end)
	self.dirty = true
end

function SM:AddHeal(key, name, class, petName, dstName, spellId, spellName, school, effective, overheal, critical, periodic, enemy, absorb)
	local now = GetTime()
	local skey = petName and (petName .. ": " .. spellName) or spellName
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		if enemy then a.enemy = true end
		a.healing = a.healing + effective
		a.overheal = a.overheal + overheal
		if absorb then a.absorbHeal = a.absorbHeal + effective end
		if effective > 0 then
			if a.lastH and (now - a.lastH) <= GAP then a.activeH = a.activeH + (now - a.lastH) end
			a.lastH = now
		end
		local s = SpellRow(a.hspells, skey, spellId, skey, school)
		if petName then s.pet = petName end
		s.total = s.total + effective
		s.over = s.over + overheal
		if absorb then s.absorb = (s.absorb or 0) + effective end
		if periodic then
			s.ticks = s.ticks + 1; s.tickTotal = s.tickTotal + effective
		else
			s.hits = s.hits + 1
			if critical then s.crits = s.crits + 1; s.critTotal = s.critTotal + effective end
		end
		if not s.min or effective < s.min then s.min = effective end
		if effective > s.max then s.max = effective end
		if effective > 0 then Bump(a.htargets, dstName, effective) end
		if i == 1 and not enemy and effective > 0 then Series(seg, "heal", key, effective, now) end
	end)
	self.lastActivity = now
	self.dirty = true
end

function SM:AddHealTaken(key, name, class, srcName, spellName, school, effective)
	Each(self, function(seg)
		local a = GetActor(seg, key, name, class)
		a.healTaken = a.healTaken + effective
		Bump(a.healTakenFrom, srcName, effective)
		local s = SpellRow(a.healTakenSpells, spellName, nil, spellName, school)
		s.total = s.total + effective; s.hits = s.hits + 1
	end)
	self.dirty = true
end

function SM:AddTaken(key, name, class, srcName, spellName, school, amount, spellId)
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		a.dmgTaken = a.dmgTaken + amount
		a.hitsTaken = (a.hitsTaken or 0) + 1
		if i == 1 then Series(seg, "taken", key, amount, GetTime()) end
		Bump(a.takenFrom, srcName, amount)
		local s = SpellRow(a.takenSpells, spellName, spellId, spellName, school)
		s.total = s.total + amount
		s.hits = s.hits + 1
		if amount > s.max then s.max = amount end
		-- «Урон, полученный от заклинаний»: общий по группе
		local sp = seg.spellTaken[spellName]
		if not sp then
			sp = { key = spellName, name = spellName, spellId = spellId, school = school, total = 0,
				victims = {}, sources = {} }
			seg.spellTaken[spellName] = sp
		end
		sp.total = sp.total + amount
		Bump(sp.victims, name, amount)
		Bump(sp.sources, srcName, amount)
	end)
	self.lastActivity = GetTime()
	self.dirty = true
end

function SM:AddResource(key, name, class, rkey, srcName, spellName, amount, spellId)
	Each(self, function(seg)
		local a = GetActor(seg, key, name, class)
		a.resIds = a.resIds or {}
		if spellId then a.resIds[spellName] = spellId end
		a.res[rkey] = a.res[rkey] + amount
		Bump(a.resSpells[rkey], spellName, amount)
		Bump(a.resFrom[rkey], srcName or "?", amount)
	end)
	self.dirty = true
end

-- счётчики разного: interrupts / dispels / ccBreaks / ress / cooldowns
local EVENT_TYPE = { interrupts = "int", dispels = "dispel", ccBreaks = "cc", ress = "ress", cooldowns = "cd" }

function SM:AddUtility(field, tblName, key, name, class, extraName, extraId)
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		a[field] = a[field] + 1
		if i == 1 then AddEvent(seg, EVENT_TYPE[field], key, name, class, extraName) end
		local s = SpellRow(a[tblName], extraName, extraId, extraName, nil)
		s.total = s.total + 1
		s.hits = s.hits + 1
	end)
	self.dirty = true
end

-- Касты: счётчик по способности + лог с временем, длительностью и видом для полосы ротации.
-- Источники: боевой лог (CAST_START/CAST_SUCCESS) и события клиента UNIT_SPELLCAST_* для самого игрока;
-- дубли сливаются, поэтому достаточно любого из источников.
-- Виды (log.k): 0 мгновенная, 1 с временем каста, 2 канальная, 3 сорванная, 4 автоатака
local CAST_LOG_CAP = 1500

local function MergeCast(log, spellName, t, d, ck, id, tgt, sure)
	for i = log.n, max(1, log.n - 6), -1 do
		if log.nm[i] == spellName then
			local T, D = log.t[i], log.d[i]
			if tgt and math.abs(t - T) < 1.0 then
				if not log.tg then log.tg = {} end
				if not log.ts then log.ts = {} end
				-- цель из боевого лога точная и заменяет предположение по событиям клиента
				if sure then log.tg[i] = tgt; log.ts[i] = true
				elseif not log.tg[i] then log.tg[i] = tgt end
			end
			if id and id > 0 and (log.id[i] or 0) == 0 then log.id[i] = id end
			if math.abs(t - T) < 0.35 then
				-- тот же каст (то же начало)
				if d > D then log.d[i] = d end
				if ck == 1 or ck == 2 then log.k[i] = ck end
				return true
			elseif d == 0 and ck == 0 and D > 0 and math.abs(t - (T + D)) < 0.5 then
				return true            -- метка завершения уже записанного каста
			elseif d > 0 and ck == 1 and D == 0 and math.abs(t + d - T) < 0.5 then
				log.t[i], log.d[i], log.k[i] = t, d, ck   -- мгновенная запись была концом этого каста
				return true
			end
		end
	end
	return false
end

function SM:AddCast(key, name, class, petName, spellId, spellName, when, dur, ck, tgt, sure)
	if tgt == "" or tgt == "nil" or tgt == "?" then tgt = nil end
	-- в боевом логе у «благотворных» способностей без цели (самобаффы) цели нет: это сам персонаж
	if not tgt and sure and key == playerGUID and IsHelpfulSpell and IsHelpfulSpell(spellName) then tgt = name end
	local skey = petName and (petName .. ": " .. spellName) or spellName
	local now = when or GetTime()
	dur, ck = dur or 0, ck or 0
	local cur = self.current
	if cur then
		local all = cur.castLog
		local log = all and all[key]
		if log and log.nm and MergeCast(log, skey, now - cur.start, dur, ck, spellId, tgt, sure) then return end
	end
	local counted = (ck ~= 3 and ck ~= 4)
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		if counted then
			a.casts = a.casts or {}
			local c = a.casts[skey]
			if not c then c = { id = spellId, name = skey, n = 0, pet = petName }; a.casts[skey] = c end
			c.n = c.n + 1
		end
		if i == 1 then
			local all = seg.castLog
			if not all then all = {}; seg.castLog = all end
			local log = all[key]
			if not log then log = { t = {}, id = {}, d = {}, k = {}, nm = {}, n = 0 }; all[key] = log end
			if not log.nm then log.d, log.k, log.nm = {}, {}, {} end   -- запись старого формата
			if log.n < CAST_LOG_CAP then
				log.n = log.n + 1
				log.t[log.n] = max(now - seg.start, 0)
				log.id[log.n] = spellId or 0
				log.d[log.n] = dur
				log.k[log.n] = ck
				log.nm[log.n] = skey
				if tgt then
					if not log.tg then log.tg = {} end
					log.tg[log.n] = tgt
					if sure then
						if not log.ts then log.ts = {} end
						log.ts[log.n] = true
					end
				end
			end
		end
	end)
	self.dirty = true
end

-- точная длительность канала/каста по окончании (события клиента)
function SM:SetCastDuration(key, spellName, t0, dur)
	local cur = self.current
	local log = cur and cur.castLog and cur.castLog[key]
	if not log or not log.nm then return end
	local t = t0 - cur.start
	for i = log.n, max(1, log.n - 6), -1 do
		if log.nm[i] == spellName and math.abs(log.t[i] - t) < 0.6 then log.d[i] = dur; return end
	end
end

-- Касты самого игрока по событиям клиента
local function SpellIdByName(name)
	if not GetSpellLink then return 0 end
	local ok, link = pcall(GetSpellLink, name)
	local id = ok and link and tonumber(link:match("spell:(%d+)"))
	return id or 0
end

function SM:UnitCastEvent(event, unit, spellName, a4, a5)
	if unit ~= "player" or not playerGUID or not spellName then return end
	local sid = tonumber(a5)
	if not sid or sid <= 0 then sid = SpellIdByName(spellName) end
	local now = GetTime()
	local class = select(2, UnitClass("player"))
	local pname = UnitName("player")
	local pc = self.pcast
	local function log(t0, dur, ck, id, tgt)
		tgt = tgt or UnitName("target")
		if IsHelpfulSpell and IsHelpfulSpell(spellName) and (not tgt or UnitCanAttack("player", "target")) then tgt = pname end
		if not self.inCombat then
			local pcs = self.preCasts
			if not pcs then pcs = {}; self.preCasts = pcs end
			pcs[#pcs + 1] = { t0, playerGUID, pname, class, nil, id or sid or 0, spellName, dur, ck, tgt }
			if #pcs > 40 then table.remove(pcs, 1) end
			return
		end
		self:AddCast(playerGUID, pname, class, nil, id or sid or 0, spellName, t0, dur, ck, tgt)
	end
	if event == "UNIT_SPELLCAST_START" then
		local _, _, _, _, st, en
		if UnitCastingInfo then _, _, _, _, st, en = UnitCastingInfo("player") end
		self.pcast = { name = spellName, t0 = (st and st / 1000) or now, kind = 1, dur = (st and en) and (en - st) / 1000 or 0, tgt = UnitName("target") }
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		local _, _, _, _, st, en
		if UnitChannelInfo then _, _, _, _, st, en = UnitChannelInfo("player") end
		local t0 = (st and st / 1000) or now
		local dur = (st and en) and (en - st) / 1000 or 0
		self.pcast = { name = spellName, t0 = t0, kind = 2, dur = dur }
		log(t0, dur, 2)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if pc and pc.kind == 1 and pc.name == spellName then
			log(pc.t0, max(now - pc.t0, 0), 1, nil, pc.tgt)
			self.pcast = nil
		elseif not (pc and pc.kind == 2 and pc.name == spellName) then
			log(now, 0, 0)
		end
	elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		if pc and pc.kind == 2 and pc.name == spellName then
			if self.inCombat then self:SetCastDuration(playerGUID, spellName, pc.t0, max(now - pc.t0, 0)) end
			self.pcast = nil
		end
	elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" then
		if pc and pc.kind == 1 and pc.name == spellName then
			if now - pc.t0 > 0.25 then log(pc.t0, now - pc.t0, 3, nil, pc.tgt) end
			self.pcast = nil
		end
	end
end

local AVOID_TYPES = { DODGE = true, PARRY = true, BLOCK = true, MISS = true, DEFLECT = true }

function SM:AddMiss(key, name, class, petName, spellId, spellName, mtype)
	local skey = petName and (petName .. ": " .. spellName) or spellName
	Each(self, function(seg)
		local a = GetActor(seg, key, name, class)
		local s = SpellRow(a.spells, skey, spellId, skey, nil)
		s.miss = s.miss or {}
		s.miss[mtype] = (s.miss[mtype] or 0) + 1
	end)
end

function SM:AddAvoid(key, name, class, mtype)
	Each(self, function(seg)
		local a = GetActor(seg, key, name, class)
		a.avoid = a.avoid or {}
		a.avoid[mtype] = (a.avoid[mtype] or 0) + 1
		if AVOID_TYPES[mtype] then a.avoidCount = (a.avoidCount or 0) + 1 end
	end)
	self.dirty = true
end

function SM:AddFrag(key, name, class, victimName)
	Each(self, function(seg, i)
		local a = GetActor(seg, key, name, class)
		a.frags = a.frags + 1
		if i == 1 then AddEvent(seg, "frag", key, name, class, victimName) end
		Bump(a.fragList, victimName, 1)
	end)
	self.dirty = true
end

-- ---------------------------------------------------------------------
-- Аптайм баффов / дебаффов
-- ---------------------------------------------------------------------
local function BuffOn(seg, guid, name, class, spellId, spellName, now, counted)
	local a = GetActor(seg, guid, name, class)
	local b = a.buffs[spellName]
	if not b then b = { id = spellId, name = spellName, uptime = 0, count = 0 }; a.buffs[spellName] = b end
	if not b.applied then b.applied = now end
	if counted then b.count = b.count + 1 end
end

local function BuffOff(seg, guid, spellName, now)
	local a = seg.actors[guid]
	local b = a and a.buffs[spellName]
	if b and b.applied then
		b.uptime = b.uptime + (now - b.applied)
		b.applied = nil
	end
end

local function DebuffOn(seg, key, name, class, spellId, spellName, dstGUID, now)
	local a = GetActor(seg, key, name, class)
	local d = a.debuffs[spellName]
	if not d then d = { id = spellId, name = spellName, uptime = 0, count = 0, n = 0, targets = {} }; a.debuffs[spellName] = d end
	if not d.targets[dstGUID] then
		d.targets[dstGUID] = true
		d.n = d.n + 1
		if d.n == 1 then d.applied = now; d.count = d.count + 1 end
	end
end

local function DebuffOff(d, dstGUID, now)
	if d.targets[dstGUID] then
		d.targets[dstGUID] = nil
		d.n = d.n - 1
		if d.n <= 0 then
			d.n = 0
			if d.applied then d.uptime = d.uptime + (now - d.applied); d.applied = nil end
		end
	end
end

function SM:ClearTargetDebuffs(dstGUID)
	local now = GetTime()
	Each(self, function(seg)
		for _, a in pairs(seg.actors) do
			for _, d in pairs(a.debuffs) do
				if d.targets[dstGUID] then DebuffOff(d, dstGUID, now) end
			end
		end
	end)
end

-- закрыть все открытые ауры на момент t (конец боя)
local function CloseAuras(seg, t)
	for _, a in pairs(seg.actors) do
		for _, b in pairs(a.buffs) do
			if b.applied then b.uptime = b.uptime + max(t - b.applied, 0); b.applied = nil end
		end
		for _, d in pairs(a.debuffs) do
			if d.applied then d.uptime = d.uptime + max(t - d.applied, 0); d.applied = nil end
			wipe(d.targets); d.n = 0
		end
	end
end

-- в начале боя подхватываем уже висящие баффы группы
function SM:SeedAuras()
	local now = GetTime()
	for guid, r in pairs(roster) do
		local unit = r.unit
		if unit and UnitBuff then
			for i = 1, 40 do
				local name, _, _, _, _, _, _, _, _, _, spellId = UnitBuff(unit, i)
				if not name then break end
				Each(self, function(seg) BuffOn(seg, guid, r.name, r.class, spellId, name, now, false) end)
			end
		end
	end
end

-- ---------------------------------------------------------------------
-- Лог смертей
-- ---------------------------------------------------------------------
local function PushRecent(guid, now, kind, text, amount, srcName)
	local r = SM.recent[guid]
	if not r then r = { i = 0, n = 0 }; SM.recent[guid] = r end
	r.i = (r.i % RECENT_MAX) + 1
	if r.n < RECENT_MAX then r.n = r.n + 1 end
	local e = r[r.i]
	if not e then e = {}; r[r.i] = e end
	e.t, e.kind, e.text, e.amount, e.src = now, kind, text, amount, srcName
	local u = roster[guid] and roster[guid].unit
	if u then
		local hm = UnitHealthMax(u)
		e.hp = (hm and hm > 0) and floor(UnitHealth(u) / hm * 100 + 0.5) or nil
	else
		e.hp = nil
	end
end

function SM:RegisterDeath(guid, name, class)
	local now = GetTime()
	local log, killer, killSpell = {}, nil, nil
	local r = self.recent[guid]
	if r then
		for j = 1, r.n do
			local idx = ((r.i - r.n + j - 1) % RECENT_MAX) + 1
			local e = r[idx]
			if e and (now - e.t) <= RECENT_WINDOW then
				log[#log + 1] = { dt = e.t - now, kind = e.kind, text = e.text, amount = e.amount, src = e.src, hp = e.hp }
				if e.kind == "dmg" then killer, killSpell = e.src, e.text end
			end
		end
		r.i = 0; r.n = 0
	end
	local cstart = self.current and self.current.start or now
	Each(self, function(seg, i)
		local a = GetActor(seg, guid, name, class)
		a.deaths = a.deaths + 1
		if i == 1 then AddEvent(seg, "death", guid, name, class, killer and (killer .. (killSpell and (": " .. killSpell) or "")) or nil) end
		seg.deaths[#seg.deaths + 1] = {
			guid = guid, name = name, class = class,
			time = now - cstart, killer = killer, spell = killSpell, log = log,
		}
	end)
	self.dirty = true
end

-- ---------------------------------------------------------------------
-- Начало / конец боя
-- ---------------------------------------------------------------------
local lastHit = {}           -- hostile guid -> { key, name, class, t }

function SM:StartCombat()
	if self.inCombat then return end
	self.inCombat = true
	self.idleTime = 0
	self.lastPower = nil
	local prev = self.current
	if prev then tinsert(self.history, 1, prev) end
	self.fightCount = self.fightCount + 1
	self.cleared = false
	local seg = NewSegment("", false)
	seg.live = true
	seg.number = self.fightCount
	self.current = seg
	self:TrimHistory()
	self.lastActivity = GetTime()
	if self.preCasts then
		local t0 = GetTime()
		for _, e in ipairs(self.preCasts) do
			if t0 - e[1] <= 2.5 then self:AddCast(e[2], e[3], e[4], e[5], e[6], e[7], e[1], e[8], e[9], e[10], e[11]) end
		end
		self.preCasts = nil
	end
	wipe(lastHit)
	for _, a in pairs(self.overall.actors) do a.last = nil; a.lastH = nil end
	self:SeedAuras()
	self.dirty = true
	if self.OnCombatStateChanged then self:OnCombatStateChanged() end
end

local function TopTarget(seg)
	local best, bestV
	for n, v in pairs(seg.targetDmg) do
		if not bestV or v > bestV then best, bestV = n, v end
	end
	return best
end

function SM:EndCombat()
	if not self.inCombat then return end
	self.inCombat = false
	local seg = self.current
	seg.live = false
	local now = GetTime()
	local stop = min(self.lastActivity or now, now)
	seg.stop = stop
	seg.duration = max(stop - seg.start, 0)
	CloseAuras(seg, now)
	CloseAuras(self.overall, now)
	wipe(lastHit)

	local hasData = false
	for _, a in pairs(seg.actors) do
		if a.damage > 0 or a.healing > 0 or a.dmgTaken > 0 then hasData = true; break end
	end
	if not hasData or seg.duration < 1 then
		self.fightCount = self.fightCount - 1
		self.current = tremove(self.history, 1)
	else
		local top = TopTarget(seg)
		seg.name = seg.boss or top or ""
		self.overall.duration = self.overall.duration + seg.duration
		self:TrimHistory()
	end
	self.dirty = true
	if self.ValidateViews then self:ValidateViews() end
	if self.OnCombatStateChanged then self:OnCombatStateChanged() end
end

local function AnyoneInCombat()
	if UnitAffectingCombat("player") then return true end
	for _, r in pairs(roster) do
		if r.unit and UnitAffectingCombat(r.unit) then return true end
	end
	return false
end

local function DetectBoss(self)
	local seg = self.current
	if not seg or seg.boss then return end
	for i = 1, 4 do
		local u = "boss" .. i
		if UnitExists(u) then seg.boss = UnitName(u); return end
	end
	for _, u in ipairs({ "target", "focus", "targettarget" }) do
		if UnitExists(u) and UnitCanAttack and UnitCanAttack("player", u) and UnitLevel(u) == -1 and not UnitIsDead(u) then
			seg.boss = UnitName(u); return
		end
	end
end

-- личный расход ресурса и время на максимуме (только для себя: чужие ресурсы клиент не отдаёт)
local function SampleResources(self, dt)
	if not playerGUID or not UnitPowerType then return end
	local ptype = UnitPowerType("player")
	local rkey = POWER_KEY[ptype]
	if not rkey then self.lastPower = nil; return end
	local cur, mx = UnitPower("player"), UnitPowerMax("player")
	if type(cur) ~= "number" then return end
	local spent = 0
	if self.lastPower and self.lastPowerType == ptype and cur < self.lastPower then spent = self.lastPower - cur end
	self.lastPower, self.lastPowerType = cur, ptype
	local capped = (rkey ~= "mana") and type(mx) == "number" and mx > 0 and cur >= mx
	if spent <= 0 and not capped then return end
	local class = select(2, UnitClass("player"))
	Each(self, function(seg)
		local a = GetActor(seg, playerGUID, UnitName("player"), class)
		a.resUsed = a.resUsed or {}; a.resCap = a.resCap or {}
		if spent > 0 then a.resUsed[rkey] = (a.resUsed[rkey] or 0) + spent end
		if capped then a.resCap[rkey] = (a.resCap[rkey] or 0) + dt end
	end)
end

function SM:CombatTick(elapsed)
	if not self.inCombat then return end
	self.resTimer = (self.resTimer or 0) + elapsed
	if self.resTimer >= 0.2 then
		local dt = self.resTimer
		self.resTimer = 0
		SampleResources(self, dt)
	end
	self.bossTimer = (self.bossTimer or 0) + elapsed
	if self.bossTimer >= 1 then self.bossTimer = 0; DetectBoss(self) end
	if AnyoneInCombat() then
		self.idleTime = 0
	else
		self.idleTime = (self.idleTime or 0) + elapsed
		if self.idleTime >= self.db.leaveDelay then self:EndCombat() end
	end
end

-- ---------------------------------------------------------------------
-- Разбор COMBAT_LOG_EVENT_UNFILTERED
-- ---------------------------------------------------------------------
local EV = {
	SWING_DAMAGE = 1,
	RANGE_DAMAGE = 2, SPELL_DAMAGE = 2, SPELL_PERIODIC_DAMAGE = 2, DAMAGE_SHIELD = 2, SPELL_BUILDING_DAMAGE = 2,
	ENVIRONMENTAL_DAMAGE = 3,
	SPELL_HEAL = 4, SPELL_PERIODIC_HEAL = 4, SPELL_BUILDING_HEAL = 4,
	SPELL_INTERRUPT = 5,
	SPELL_DISPEL = 6, SPELL_STOLEN = 6,
	UNIT_DIED = 7,
	SPELL_SUMMON = 8,
	SPELL_ENERGIZE = 9, SPELL_PERIODIC_ENERGIZE = 9,
	SPELL_AURA_APPLIED = 10, SPELL_AURA_REFRESH = 10,
	SPELL_AURA_REMOVED = 11,
	SPELL_AURA_APPLIED_DOSE = 12, SPELL_AURA_REMOVED_DOSE = 12,
	SPELL_AURA_BROKEN = 13, SPELL_AURA_BROKEN_SPELL = 13,
	SPELL_CAST_START = 18,
	SPELL_RESURRECT = 14,
	SPELL_CAST_SUCCESS = 15,
	SWING_MISSED = 16,
	SPELL_MISSED = 17, RANGE_MISSED = 17, SPELL_PERIODIC_MISSED = 17, DAMAGE_SHIELD_MISSED = 17,
}

SM.debugging = false
SM.debugMax = 400

local function DebugCapture(timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, ...)
	local db = SM.db
	db.debugLog = db.debugLog or {}
	local n = #db.debugLog
	if n >= SM.debugMax then return end
	local parts = { event, tostring(srcGUID), tostring(srcName), tostring(srcFlags),
		tostring(dstGUID), tostring(dstName), tostring(dstFlags) }
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	db.debugLog[n + 1] = table.concat(parts, " | ")
end

local function EnemyKey(name)
	local base = strmatch(name, "^(.-) <.+>$") or name
	return "E:" .. base, base
end

local function HandleDamage(self, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags,
		spellId, spellName, school, amount, critical, periodic, isEnv)
	if not amount or amount <= 0 then return end
	srcFlags = srcFlags or 0
	dstFlags = dstFlags or 0
	local dstFriendly = band(dstFlags, REACT_FRIEND) ~= 0
	local srcFriendly = band(srcFlags, REACT_FRIEND) ~= 0

	local key, name, class, petName
	if not isEnv then key, name, class, petName = Resolve(srcGUID, srcName, srcFlags) end
	local victim = roster[dstGUID]

	if not self.inCombat then
		if isEnv then return end
		if not ((key and not dstFriendly) or (victim and not srcFriendly)) then return end
		self:StartCombat()
	end

	if key then
		if not dstFriendly then
			self:AddDamage(key, name, class, petName, dstName or "?", spellId, spellName, school, amount, critical, periodic)
			if dstGUID then
				local lh = lastHit[dstGUID]
				if not lh then lh = {}; lastHit[dstGUID] = lh end
				lh.key, lh.name, lh.class, lh.pet, lh.t = key, name, class, petName, GetTime()
			end
		elseif dstGUID ~= srcGUID and (victim or petOwner[dstGUID]) then
			self:AddFriendly(key, name, class, petName, dstName or "?", spellName, school, amount)
		end
	end

	if victim and not srcFriendly then
		self:AddTaken(dstGUID, victim.name, victim.class, srcName or L.env, spellName, school, amount, spellId)
		PushRecent(dstGUID, GetTime(), "dmg", spellName, amount, srcName or L.env)
		if not isEnv and srcName then
			local ekey, ebase = EnemyKey(srcName)
			self:AddDamage(ekey, ebase, "ENEMY", nil, victim.name, spellId, spellName, school, amount, critical, periodic, true)
		end
	end
end

SM.shields = {}

local function ShieldEvent(self, event, srcGUID, srcName, srcFlags, dstGUID, dstName, spellId, spellName, school, amount)
	-- amount — остаток щита (Sirus). Поглощено = прошлый остаток - новый.
	local sh = self.shields[dstGUID]
	if not sh then sh = {}; self.shields[dstGUID] = sh end
	local k = spellId .. ":" .. (srcGUID or "?")
	local prev = sh[k]
	local absorbed
	if prev and amount < prev then absorbed = prev - amount end
	if event == "SPELL_AURA_REMOVED" then sh[k] = nil else sh[k] = amount end
	if absorbed and absorbed > 0 and self.inCombat and self.db.absorbsAsHealing then
		local key, name, class, petName = Resolve(srcGUID, srcName, srcFlags)
		if key then
			self:AddHeal(key, name, class, petName, dstName or "?", spellId, spellName, school, absorbed, 0, false, false, false, true)
		end
	end
end

function SM.OnCLEU(timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12)
	if SM.debugging then
		DebugCapture(timestamp, event, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12)
	end
	local kind = EV[event]
	if not kind then return end
	local self = SM

	if kind == 1 then
		HandleDamage(self, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags, 0, L.melee, 1, a1, a7, false, false)

	elseif kind == 2 then
		HandleDamage(self, srcGUID, srcName, srcFlags, dstGUID, dstName, dstFlags,
			a1, a2, a3, a4, a10, (event == "SPELL_PERIODIC_DAMAGE"), false)

	elseif kind == 3 then
		HandleDamage(self, nil, nil, 0, dstGUID, dstName, dstFlags, 0, tostring(a1 or L.env), a4, a2, false, false, true)

	elseif kind == 4 then
		-- SPELL_HEAL: spellId, spellName, school, amount, overhealing, absorbed, critical
		local amount, overheal, absorbed, critical = a4, a5, a6, a7
		if not amount or not self.inCombat then return end
		if absorbed == 1 and not critical then critical = true end
		overheal = overheal or 0
		local effective = amount - overheal
		if effective < 0 then effective = 0 end
		local periodic = (event == "SPELL_PERIODIC_HEAL")
		if band(dstFlags or 0, REACT_FRIEND) ~= 0 then
			local key, name, class, petName = Resolve(srcGUID, srcName, srcFlags)
			if key then
				self:AddHeal(key, name, class, petName, dstName or "?", a1, a2, a3, effective, overheal, critical, periodic)
			end
			local victim = roster[dstGUID]
			if victim and effective > 0 then
				self:AddHealTaken(dstGUID, victim.name, victim.class, srcName or "?", a2, a3, effective)
				PushRecent(dstGUID, GetTime(), "heal", a2, effective, srcName)
			end
		elseif band(srcFlags or 0, REACT_FRIEND) == 0 and srcName then
			local ekey, ebase = EnemyKey(srcName)
			self:AddHeal(ekey, ebase, "ENEMY", nil, dstName or "?", a1, a2, a3, effective, overheal, critical, periodic, true)
		end

	elseif kind == 5 then
		if not self.inCombat then return end
		local key, name, class = Resolve(srcGUID, srcName, srcFlags)
		if key then self:AddUtility("interrupts", "intSpells", key, name, class, a5 or "?", a4) end

	elseif kind == 6 then
		if not self.inCombat then return end
		local key, name, class = Resolve(srcGUID, srcName, srcFlags)
		if key then self:AddUtility("dispels", "dispSpells", key, name, class, a5 or "?", a4) end

	elseif kind == 7 then
		-- UNIT_DIED
		if not self.inCombat then return end
		local r = roster[dstGUID]
		if r and band(dstFlags or 0, TYPE_PLAYER) ~= 0 then
			if r.unit and UnitIsFeignDeath and UnitIsFeignDeath(r.unit) then return end
			self:RegisterDeath(dstGUID, r.name, r.class)
		elseif dstGUID and band(dstFlags or 0, REACT_FRIEND) == 0 then
			local lh = lastHit[dstGUID]
			if lh and lh.key and (GetTime() - lh.t) <= FRAG_WINDOW then
				self:AddFrag(lh.key, lh.name, lh.class, dstName or "?")
			end
			lastHit[dstGUID] = nil
			self:ClearTargetDebuffs(dstGUID)
			local cs = self.current
			if cs and cs.boss and dstName == cs.boss then cs.killed = true end
		end

	elseif kind == 8 then
		if dstGUID then
			local owner = roster[srcGUID] and srcGUID or petOwner[srcGUID]
			if owner then petOwner[dstGUID] = owner end
		end

	elseif kind == 9 then
		-- SPELL_ENERGIZE: spellId, spellName, school, amount, powerType
		if not self.inCombat then return end
		local rkey = POWER_KEY[a5]
		local victim = roster[dstGUID]
		if rkey and victim and a4 and a4 > 0 then
			self:AddResource(dstGUID, victim.name, victim.class, rkey, srcName, a2, a4, a1)
		end

	elseif kind == 10 or kind == 11 or kind == 12 then
		-- ауры: spellId, spellName, school, auraType, amount
		local spellId = a1
		if not spellId then return end
		if SM.ABSORB[spellId] and type(a5) == "number" then
			ShieldEvent(self, event, srcGUID, srcName, srcFlags, dstGUID, dstName, spellId, a2, a3, a5)
		end
		if kind == 12 or not self.inCombat then return end
		local now = GetTime()
		local victim = roster[dstGUID]
		if a4 == "BUFF" then
			if victim then
				if kind == 10 then
					local counted = (event == "SPELL_AURA_APPLIED")
					Each(self, function(seg) BuffOn(seg, dstGUID, victim.name, victim.class, spellId, a2, now, counted) end)
				else
					Each(self, function(seg) BuffOff(seg, dstGUID, a2, now) end)
				end
			end
		elseif a4 == "DEBUFF" and dstGUID and band(dstFlags or 0, REACT_FRIEND) == 0 then
			local key, name, class = Resolve(srcGUID, srcName, srcFlags)
			if key then
				if kind == 10 then
					Each(self, function(seg) DebuffOn(seg, key, name, class, spellId, a2, dstGUID, now) end)
				else
					Each(self, function(seg)
						local a = seg.actors[key]
						local d = a and a.debuffs[a2]
						if d then DebuffOff(d, dstGUID, now) end
					end)
				end
			end
		end

	elseif kind == 13 then
		if not self.inCombat then return end
		local key, name, class = Resolve(srcGUID, srcName, srcFlags)
		if key then self:AddUtility("ccBreaks", "ccSpells", key, name, class, a2 or "?", a1) end

	elseif kind == 14 then
		if not self.inCombat then return end
		local key, name, class = Resolve(srcGUID, srcName, srcFlags)
		if key then self:AddUtility("ress", "ressSpells", key, name, class, a2 or "?", a1) end

	elseif kind == 15 then
		if not a2 then return end
		local key, name, class, petName = Resolve(srcGUID, srcName, srcFlags)
		if not key then return end
		local now = GetTime()
		local starts = self.castStarts
		local t0, dur, ck = now, 0, 0
		local sk = srcGUID .. ":" .. a2
		if starts and starts[sk] and now - starts[sk] < 15 then
			t0 = starts[sk]; dur = now - t0; ck = 1
		end
		if starts then starts[sk] = nil end
		if not self.inCombat then
			-- открывающий каст приходит раньше первого урона: запоминаем и добавим в бой при его старте
			local pc = self.preCasts
			if not pc then pc = {}; self.preCasts = pc end
			pc[#pc + 1] = { t0, key, name, class, petName, a1 or 0, a2, dur, ck, dstName, true }
			if #pc > 40 then table.remove(pc, 1) end
			return
		end
		self:AddCast(key, name, class, petName, a1 or 0, a2, t0, dur, ck, dstName, true)
		if SM.COOLDOWN_NAMES[a2] then self:AddUtility("cooldowns", "cdSpells", key, name, class, a2, a1) end

	elseif kind == 18 then
		-- SPELL_CAST_START: запоминаем начало каста с временем, чтобы получить его длительность
		if not a2 then return end
		if not Resolve(srcGUID, srcName, srcFlags) then return end
		local st = self.castStarts
		if not st then st = {}; self.castStarts = st end
		st[srcGUID .. ":" .. a2] = GetTime()

	elseif kind == 16 or kind == 17 then
		-- промахи: SWING_MISSED(missType) / SPELL_MISSED(spellId, spellName, school, missType)
		if not self.inCombat then return end
		local mtype, spellId, spellName
		if kind == 16 then mtype, spellId, spellName = a1, 0, L.melee else mtype, spellId, spellName = a4, a1, a2 end
		if not mtype or not spellName then return end
		local key, name, class, petName = Resolve(srcGUID, srcName, srcFlags)
		if key and band(dstFlags or 0, REACT_FRIEND) == 0 then
			self:AddMiss(key, name, class, petName, spellId, spellName, mtype)
		end
		local victim = roster[dstGUID]
		if victim and band(srcFlags or 0, REACT_FRIEND) == 0 then
			self:AddAvoid(dstGUID, victim.name, victim.class, mtype)
		end
	end
end

-- ---------------------------------------------------------------------
-- Сохранение истории между сессиями
-- ---------------------------------------------------------------------
local function Sanitize(seg)
	for _, a in pairs(seg.actors) do
		a.last, a.lastH = nil, nil
		for _, b in pairs(a.buffs) do b.applied = nil end
		for _, d in pairs(a.debuffs) do d.applied = nil; d.targets = {}; d.n = 0 end
	end
	seg.live = false
end

function SM:SaveData()
	if self.inCombat and self.current then
		self.current.duration = max((self.lastActivity or GetTime()) - self.current.start, 0)
	end
	self.db.data = { overall = self.overall, current = self.current, history = self.history, fightCount = self.fightCount }
end

function SM:LoadData()
	local d = self.db.data
	if not (type(d) == "table" and type(d.overall) == "table") then return 0 end
	self.overall = d.overall
	self.overall.isOverall = true
	Sanitize(self.overall)
	self.current = d.current
	if self.current then self.current.isOverall = false; Sanitize(self.current) end
	self.history = d.history or {}
	for _, h in ipairs(self.history) do Sanitize(h) end
	self.fightCount = d.fightCount or #self.history
	self.cleared = (self.current == nil)
	self:TrimHistory()
	self.db.data = nil
	return #self.history + (self.current and 1 or 0)
end

-- ---------------------------------------------------------------------
function SM:PlayerGUID() return playerGUID end

function SM:ClassColor(class)
	if class == "PET" then return 0.55, 0.45, 0.30 end
	if class == "ENEMY" then return 0.75, 0.25, 0.25 end
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then return c.r, c.g, c.b end
	return 0.6, 0.6, 0.6
end
