--[[ Sirus Meter — UserModes.lua
	ВАШИ собственные режимы с кодом. Этот файл загружается вместе с аддоном, поэтому режимы
	сохраняются между сессиями.
	Чтобы включить три готовых примера ниже: поменяйте false на true в строке ENABLE_EXAMPLES и сделайте /reload.
	Свои режимы пишите после блока с примерами по тому же шаблону SM:RegisterMode{ ... }.
	Подробности и список полей: CUSTOM_MODES_GUIDE.md. Режимы появятся в меню «Пользовательские».
]]
local ADDON, SM = ...

local ENABLE_EXAMPLES = false

if ENABLE_EXAMPLES then

-- Пример 1. «Урон критами» — сколько урона принесли только критические удары
SM:RegisterMode{
	key = "user:critdmg", title = "Урон критами",
	value = function(seg, a)
		local total = 0
		for _, s in pairs(a.spells) do total = total + (s.critTotal or 0) end
		return total
	end,
	text = function(seg, a, v, pct) return SM.Join(SM.Num(v), nil, pct) end,
	detail = { tabs = { { function(a)
		local t = {}
		for _, s in pairs(a.spells) do
			if (s.critTotal or 0) > 0 then t[s.name] = s.critTotal end
		end
		return t
	end, "Способности" } } },
}

-- Пример 2. «Шанс крита» — доля критических ударов (нужно хотя бы 5 ударов)
SM:RegisterMode{
	key = "user:critrate", title = "Шанс крита",
	value = function(seg, a)
		local hits, crits = 0, 0
		for _, s in pairs(a.spells) do hits = hits + s.hits; crits = crits + s.crits end
		if hits < 5 then return 0 end
		return crits / hits * 100
	end,
	text = function(seg, a, v) return SM.Pct(v) end,
	detail = { tabs = {} },
}

-- Пример 3. «Чистое лечение» — лечение без щитов
SM:RegisterMode{
	key = "user:purehealing", title = "Чистое лечение (без щитов)",
	value = function(seg, a) return a.healing - a.absorbHeal end,
	text = function(seg, a, v, pct) return SM.Join(SM.Num(v), nil, pct) end,
	detail = { tabs = { { function(a) return a.hspells end, "Способности" } } },
}

end
