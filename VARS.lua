--[[
	nick-h@yandex.ru
	https://github.com/nick-nh/qlua

	VARS - Value Area Reversion Signals (сигналы возврата в зону стоимости).
	https://www.luxalgo.com/library/indicator/value-area-reversion-signals/

	Порт индикатора TradingView "Value Area Reversion Signals" (Pine Script v6)
	в терминал QUIK (QLua).

	Реализован режим "Show previous day signals":
	обнаружение сигналов восстановления по зоне стоимости ПРОШЛОЙ ЗАКРЫТОЙ
	сессии. Сигналы текущей (развивающейся) сессии не считаются.

	Методика:
	  1. Бары группируются в торговые сессии. По умолчанию граница сессии -
	     календарный день 00:00 (настройки ['07.2 Время начала сбора данных'],
	     ['07.3 Время окончания сбора данных'] позволяют сдвинуть границу).
	  2. При переходе к новой сессии по только что закончившейся сессии
	     строится профиль объёма: объём каждого бара равномерно распределяется
	     по диапазону low..high этого бара.
	  3. Из профиля считаются POC и границы зоны стоимости VAL/VAH: от бина POC
	     зона расширяется вверх/вниз, пока не наберёт заданный процент объёма.
	  4. В текущей сессии уровни прошлой сессии используются для поиска сигнала:
	       - закрытие ниже VAL - медвежий пробой (считаем бары, следим за
	         затуханием объёма на движении вниз);
	       - закрытие выше VAH - бычий пробой (симметрично);
	       - закрытие вернулось внутрь зоны - проверяем поглощение и объёмное
	         подтверждение; если с момента пробоя прошло не больше N баров,
	         фиксируем сигнал.
	  5. Сигнал рисуется треугольником на баре: бычий (возврат вверх) под
	     баром, медвежий (возврат вниз) над баром.

	Вывод на график:
	  6. VAL, VAH, POC - уровни ПРОШЛОЙ ЗАКРЫТОЙ сессии.
	  7. Два треугольника - сигналы: вверх под баром (бычий возврат в зону),
	     вниз над баром (медвежий возврат в зону).

	Сигнал (по умолчанию - практичный режим):
	  закрытие вернулось в зону стоимости не позже N баров после пробоя,
	  объём на пробое затухал, и объём бара возврата выше "опорного" объёма.
	  Опорный объём задаётся настройкой ['05.2 Вариант объёма возврата']:
	    0 - не проверять;
	    1 - объём последнего бара пробоя (как в TW);
	    2 - максимум объёма предыдущих N баров (настройка ['05.3 N баров для объёма при 5.2 = 2']).
	  Поглощение (настройка ['06. Требовать поглощение, 1 - Да, 0 - Нет']) по умолчанию ВЫКЛЮЧЕНО: на младших таймфреймах
	  перед возвратом обычно уже есть бычья свеча, и требование поглощения
	  отсекает почти все возвраты. Поставьте ['06. Требовать поглощение, 1 - Да, 0 - Нет'] = 1, чтобы вернуть условие как в TW.

]]

_G.load   = _G.loadfile or _G.load

local message       = _G['message']
local CandleExist   = _G['CandleExist']
local Size          = _G['Size']
local RGB           = _G['RGB']
-- local TYPE_LINE     = _G['TYPE_LINE']
local TYPE_BAR      = _G['TYPE_BAR']
local TYPE_TRIANGLE_UP   = _G['TYPE_TRIANGLE_UP']
local TYPE_TRIANGLE_DOWN = _G['TYPE_TRIANGLE_DOWN']
local SetValue      = _G['SetValue']
local O             = _G['O']
local C             = _G['C']
local H             = _G['H']
local L             = _G['L']
local V             = _G['V']
local T             = _G['T']
local getDataSourceInfo = _G['getDataSourceInfo']
local getParamEx        = _G['getParamEx']

local os_time       = os.time
local math_max      = math.max
local math_min      = math.min
local math_floor    = math.floor
local string_format = string.format

_G.unpack = rawget(table, "unpack") or _G.unpack

local logFile = nil
local function open_log()
	logFile = io.open(_G.getWorkingFolder().."\\LuaIndicators\\VARS.txt", "w")
end

_G.Settings = {
	Name = '*VARS',
	['01. Кластеров цен в профиле']       				= 100,
	['02. Зона стоимости, %']             				= 70,
	['03. Баров на возврат после пробоя'] 				= 10,
	['04. Затухание объёма на пробое, 1 - Да, 0 - Нет'] = 1,
	['05.1 Объём возврата. Варианты:']      			= '0 - нет, 1 - пробой, 2 - N баров',
	['05.2 Вариант объёма возврата']        			= 1,
	['05.3 N баров для объёма при 5.2 = 2']			= 1,
	['06. Требовать поглощение, 1 - Да, 0 - Нет']   	= 0,
	['07.1 Пропускать дни недели']            			= "6;7",
	['07.2 Время начала сбора данных']       			= '00:00',
	['07.3 Время окончания сбора данных']    			= '23:59',
	['08. Сообщение в QUIK при сигнале']  				= 1,
	line = {
		{
			Name  = 'VAL',
			Color = RGB(242, 54, 69),
			Type  = TYPE_BAR,
			Width = 2
		},
		{
			Name  = 'VAH',
			Color = RGB(8, 153, 129),
			Type  = TYPE_BAR,
			Width = 2
		},
		{
			Name  = 'POC',
			Color = RGB(255, 128, 64),
			Type  = TYPE_BAR,
			Width = 2
		},
		{
			Name  = 'PVA Buy',
			Color = RGB(0, 192, 96),
			Type  = TYPE_TRIANGLE_UP,
			Width = 4
		},
		{
			Name  = 'PVA Sell',
			Color = RGB(240, 54, 69),
			Type  = TYPE_TRIANGLE_DOWN,
			Width = 4
		}
	}
}

local PlotLines     = function(index) return index end
local error_log     = {}
local lines         = #_G.Settings.line

local function log_tostring(...)
	local args = table.pack(...)
	if args.n == 1 then
		return tostring(args[1])
	end
	for i = 1, args.n do
		args[i] = tostring(args[i])
	end
	return table.concat(args, " ", 1, args.n)
end

function log(...)
	if logFile == nil then return end
	logFile:write(log_tostring(...) .. "\n")
	logFile:flush()
end

local function fmt(v)
	return string_format('%.6f', v or 0)
end

local function is_date(val)
    local status = pcall(function() return type(val) == "table" and os_time(val); end)
    return status
end

---@param time_str string
local function StrTime(time_str)
    time_str = tostring(time_str)
    local t = {}
    t.hour, t.min = string.match(time_str, '(%d%d)%p(%d%d)')
    return t
end

-- Шаг цены инструмента (нужен, чтобы профиль не строился мельче тика).
local function GetPriceStep()
	if not getDataSourceInfo or not getParamEx then return 0 end
	local ds = getDataSourceInfo()
	if type(ds) ~= 'table' then return 0 end
	local param = getParamEx(ds.class_code, ds.sec_code, 'SEC_PRICE_STEP')
	if type(param) ~= 'table' then return 0 end
	return tonumber(param.param_value) or 0
end

-- Профиль объёма по барам сессии.
-- Объём каждого бара равномерно распределяется по диапазону low..high бара.
-- Возвращает таблицу с VAL/VAH/POC либо nil, если профиль построить нельзя.
local function BuildProfile(bars, nbars, rows, price_step, va_percent, profile)

    if not nbars or nbars < 2 then return end
    profile = profile or {}

    local max = math_max(unpack(bars.high))
    local min = math_min(unpack(bars.low))
    local delta = max - min
    if delta == 0 or delta < price_step then return end

    local clasters = rows
    if price_step > 0 then
        clasters = math_min(math.floor(delta/price_step), rows)
    end
    if clasters == 0 then return end

    local bin   = delta / clasters
    local bins  = {}
    for i = 1, clasters do bins[i] = 0 end

    for i = 1, nbars do
        local first = math_floor((bars.low[i] - min) / bin) + 1
        local last  = math_floor((bars.high[i]- min) / bin) + 1
        if first < 1 then first = 1 end
        if first > clasters then first = clasters end
        if last < 1 then last = 1 end
        if last > clasters then last = clasters end
        if last >= first then
            local per = bars.vol[i] / (last - first + 1)
            for k = first, last do bins[k] = bins[k] + per end
        end
    end

    local max_vol, poc, sum = -1, 1, 0
    local num_prof = 0
    local vwap     = 0
    for i = 1, clasters do
        local v = bins[i]
        sum     = sum + v
        vwap    = vwap + (min + i*bin)*v
        if v ~= 0 then num_prof = num_prof + 1 end
        if v > max_vol then
            max_vol = v
            poc = i
        end
    end
    if max_vol <= 0 or sum <= 0 then return nil end

    -- Зона стоимости: от бина POC наружу, на каждом шаге берём более объёмную
    -- сторону (при равенстве - нижнюю), пока не набрали va_percent объёма.
    local target = sum * va_percent / 100
    local acc    = max_vol
    local lo_i, hi_i = poc - 1, poc + 1
    while acc < target do
        local can_lo = lo_i >= 1
        local can_hi = hi_i <= clasters
		if not can_lo and not can_hi then
            break
        end
        local vol_lo = can_lo and bins[lo_i] or 0
        local vol_hi = can_hi and bins[hi_i] or 0
        if can_lo and (not can_hi or vol_lo >= vol_hi) then
            acc  = acc + vol_lo
            lo_i = lo_i - 1
        elseif can_hi then
            acc  = acc + vol_hi
            hi_i = hi_i + 1
        end
    end

    profile.vwap       = sum == 0 and 0 or vwap/sum
    profile.avg_vol    = num_prof == 0 and 0 or sum/num_prof
    profile.val        = min + (lo_i - 1) * bin
    profile.vah        = min + hi_i * bin
    profile.poc        = min + (poc - 0.5) * bin
    profile.poc_vol    = max_vol
    profile.low        = min
    profile.high       = max
    profile.bin        = bin
    profile.nbin       = clasters
    profile.volume     = sum

    -- log(' == prof_vol', 'vwap', profile.vwap, 'poc_vol', profile.poc_vol, 'poc', profile.poc, profile.poc_vol, 'va_percent', va_percent, 'lo_i', lo_i, 'vah', profile.val,  bins[lo_i], 'hi_i', hi_i, 'val', profile.vah, bins[hi_i])

    return profile
end

-- Вычислитель. Работает потоково: получает бары по одному в порядке индексов.
-- Возвращает пять значений под пять линий Settings.line:
--   val, vah, poc      - уровни прошлой закрытой сессии (nil, если её ещё нет);
--   up_signal          - цена для треугольника вверх (бычий сигнал) или nil;
--   down_signal        - цена для треугольника вниз (медвежий сигнал) или nil.
local function CalcProcessor(settings)

	local rows        	= settings.rows
	local va_percent  	= settings.va_percent
	local max_bars    	= settings.max_bars
	local notify      	= settings.notify
	local need_slow   	= settings.need_slow ~= 0     -- требовать затухание объёма
	local need_engulf 	= settings.need_engulf ~= 0   -- требовать поглощение (Pine)
	local vol_base    	= settings.vol_base           -- 0 нет, 1 бар пробоя, 2 N баров
	local vol_n       	= settings.vol_n              -- сколько баров смотреть для режима 2
    local wday_filter   = settings.wday_filter or ''
    local start_filter  = settings.start_filter or '00:00'
    local end_filter    = settings.end_filter or '23:59'

	local price_step  = 0

	local begin_index, last_day, last_wday
    local start_time, end_time = 0, 0

	local bars        = {high = {}, low = {}, vol = {}}
	local nbars       = 0
	local profile     = {}     -- уровни прошлой сессии
	local has_prev    = false
	local vol_hist    = {}      -- объёмы баров подряд (для опорного объёма по N барам)

	-- состояние поиска сигнала по уровням прошлой сессии
	local bear_active, bear_bars, bear_slow, bear_last = false, 0, false, nil
	local bull_active, bull_bars, bull_slow, bull_last = false, 0, false, nil
	local lv_val, lv_vah, lv_poc

	local last_open, last_close, last_index = nil, nil, nil

	local function reset_all()
		bars, nbars = {high = {}, low = {}, vol = {}}, 0
		bear_active, bear_bars, bear_slow, bear_last = false, 0, false, nil
		bull_active, bull_bars, bull_slow, bull_last = false, 0, false, nil
		last_open, last_close, last_index = nil, nil, nil
		vol_hist = {}
	end

	local function get_day(index)
	    local time = T(index)
	    if not is_date(time) then return end
	    return time.day, (time.wday == 1 and 7 or (time.wday - 1))
	end
	local function get_time(index, set_time)
        local t = T(index)
        if not is_date(t) then return end
        if set_time then
            t.hour  = set_time.hour or t.hour
            t.min   = set_time.min or t.min
        end
        return os_time(t)
    end
    local function time_filter(utime)
        if start_time ~= 0 and utime < start_time then return true end
        if end_time ~= 0 and utime > end_time then return true end
    end
    local function add_data(index, h, l, v)
        local u_time = get_time(index)
        if not u_time then return end
        if time_filter(u_time) then return end
		nbars = nbars + 1
        bars.high[nbars]    = h
        bars.low[nbars]     = l
        bars.vol[nbars]     = v
        log(' -- add data', index, os.date('%d.%m.%Y %H:%M:%S', os_time(T(index))), 'size', #bars.high, 'nbars', nbars, 'H', bars.high[nbars], 'L', bars.low[nbars], 'V', bars.vol[nbars])
    end
	return function(index)

		if not last_day or index == begin_index then
            begin_index   = index
			start_time    = get_time(index, StrTime(start_filter))
			end_time      = get_time(index, StrTime(end_filter))
			price_step 	  = GetPriceStep()
			last_index	  = index
            last_day, last_wday = get_day(index)
			profile, has_prev 	= {}, false
			reset_all()
			return
		end

        -- Расчет производит только по закрытому бару.
        -- Поэтому повторные вызовы на текущем незакрытом баре просто игнорируются.
		local size = Size()
		local c_index = index == size and index-1 or index
		if c_index == last_index then return lv_val, lv_vah, lv_poc end

		local tt 	= get_time(c_index)
		local c 	= C(c_index)
		if not CandleExist(c_index) or not tt or not c then return lv_val, lv_vah, lv_poc end

        local day, wday = get_day(c_index)
        if (wday_filter:find(tostring(wday))) then return lv_val, lv_vah, lv_poc end

		local o = O(c_index) or c
		local h = H(c_index) or c
		local l = L(c_index) or c
		local v = V(c_index) or 0


        --Расчет нового дня
		if last_day ~= day or wday ~= last_wday then
			profile     = BuildProfile(bars, nbars, rows, price_step, va_percent)
			has_prev = (profile ~= nil) and profile.val and profile.vah
			if has_prev then
				lv_val, lv_vah, lv_poc = profile.val, profile.vah, profile.poc
			end
            start_time  = get_time(c_index, StrTime(start_filter))
            end_time    = get_time(c_index, StrTime(end_filter))
            log('new day start_time', os.date('%d.%m.%Y %H:%M:%S',start_time), 'end_time', os.date('%d.%m.%Y %H:%M:%S',end_time), 'has_prev', has_prev, 'val', profile.val, 'vah', profile.vah)
			reset_all()
		end

		add_data(c_index, h, l, v)

		local up_vol   = (c >= o) and v or 0
		local down_vol = (c < o) and v or 0

		local engulf_bull = (last_open ~= nil and last_close ~= nil)
			and c > o and last_close < last_open
			and o <= last_close and c >= last_open
		local engulf_bear = (last_open ~= nil and last_close ~= nil)
			and c < o and last_close > last_open
			and o >= last_close and c <= last_open

		local up_signal, down_signal = nil, nil

		if has_prev and profile then
			local val, vah = profile.val, profile.vah
			if c < val then
				-- пробой вниз, ниже VAL прошлой сессии
				bull_active, bull_bars, bull_slow, bull_last = false, 0, false, nil
				if not bear_active then
					bear_bars, bear_slow, bear_last = 1, false, nil
				else
					bear_bars = bear_bars + 1
				end
				bear_active = true
				if down_vol > 0 then
					if bear_last ~= nil and down_vol < bear_last then bear_slow = true end
					bear_last = down_vol
				end
			elseif c > vah then
				-- пробой вверх, выше VAH прошлой сессии
				bear_active, bear_bars, bear_slow, bear_last = false, 0, false, nil
				if not bull_active then
					bull_bars, bull_slow, bull_last = 1, false, nil
				else
					bull_bars = bull_bars + 1
				end
				bull_active = true
				if up_vol > 0 then
					if bull_last ~= nil and up_vol < bull_last then bull_slow = true end
					bull_last = up_vol
				end
			else
				-- закрытие вернулось в зону стоимости - проверяем восстановление
				-- опорный объём, с которым сравниваем объём бара возврата
				local ref_bull, ref_bear = 0, 0
				if vol_base == 1 then
					ref_bull = bear_last or 0
					ref_bear = bull_last or 0
				elseif vol_base == 2 then
					local from = #vol_hist - vol_n + 1
					if from < 1 then from = 1 end
					local ref = 0
					for k = from, #vol_hist do
						if vol_hist[k] > ref then ref = vol_hist[k] end
					end
					ref_bull, ref_bear = ref, ref
				end

				local vol_bull = up_vol > down_vol and up_vol > ref_bull
				local vol_bear = down_vol > up_vol and down_vol > ref_bear
				local bull_ok = (engulf_bull or not need_engulf) and bear_active
					and bear_bars <= max_bars and ((not need_slow) or bear_slow) and vol_bull
				local bear_ok = (engulf_bear or not need_engulf) and bull_active
					and bull_bars <= max_bars and ((not need_slow) or bull_slow) and vol_bear
				if bull_ok then up_signal = c end
				if bear_ok then down_signal = c end
				if logFile then
					-- диагностика: чем закончился кандидат на возврат
					-- cand <бар> <up|dn> <поглощение> <баров после пробоя>
					--      <затухание объёма> <объём возврата> <сигнал> <опорный объём>
					if bear_active then
						log('cand', c_index, 'up', engulf_bull and 1 or 0, bear_bars,
							bear_slow and 1 or 0, vol_bull and 1 or 0, bull_ok and 1 or 0,
							ref_bull)
					end
					if bull_active then
						log('cand', c_index, 'dn', engulf_bear and 1 or 0, bull_bars,
							bull_slow and 1 or 0, vol_bear and 1 or 0, bear_ok and 1 or 0,
							ref_bear)
					end
				end
				bear_active, bear_bars, bear_slow, bear_last = false, 0, false, nil
				bull_active, bull_bars, bull_slow, bull_last = false, 0, false, nil
			end
		end

		last_open, last_close, last_index = o, c, c_index
        last_day, last_wday	= day, wday

		-- объём бара для опорного объёма по последним N барам (режим ['05.2 Вариант объёма возврата'] = 2)
		vol_hist[#vol_hist + 1] = v
		local nvol = #vol_hist
		if nvol > 200 then
			local keep = 100
			for k = 1, keep do vol_hist[k] = vol_hist[nvol - keep + k] end
			for k = keep + 1, nvol do vol_hist[k] = nil end
		end

		if up_signal ~= nil then
			log('sig', c_index, 1, fmt(up_signal))
			SetValue(c_index, 4, c)
		elseif down_signal ~= nil then
			log('sig', c_index, 2, fmt(down_signal))
			SetValue(c_index, 5, c)
		end

		if notify > 0 and index >= size-1 and (up_signal ~= nil or down_signal ~= nil) then
			local dir = up_signal ~= nil and 'рост (возврат вверх)' or 'падение (возврат вниз)'
			if message then
				message('VARS: сигнал PVA по прошлой сессии, бар ' .. os.date('%Y-%m-%d %H:%M', os.time(T(index))).. ', направление: ' .. dir .. ', цена ' .. fmt(up_signal or down_signal))
			end
		end

		return lv_val, lv_vah, lv_poc, up_signal, down_signal
	end
end

local function Algo(settings)

	settings = settings or {}

	local set = {}
	set.rows        	= tonumber(settings['01. Кластеров цен в профиле']) or 60
	set.va_percent  	= tonumber(settings['02. Зона стоимости, %']) or 70
	set.max_bars    	= tonumber(settings['03. Баров на возврат после пробоя']) or 10
	set.need_slow   	= tonumber(settings['04. Затухание объёма на пробое, 1 - Да, 0 - Нет']) or 1
	set.vol_base    	= tonumber(settings['05.2 Вариант объёма возврата']) or 1
	set.vol_n       	= tonumber(settings['05.3 N баров для объёма при 5.2 = 2']) or 6
	set.need_engulf 	= tonumber(settings['06. Требовать поглощение, 1 - Да, 0 - Нет']) or 0
    set.wday_filter 	= settings['07.1 Пропускать дни недели'] or ''
    set.start_filter	= settings['07.2 Время начала сбора данных'] or '00:00'
	set.end_filter  	= settings['07.3 Время окончания сбора данных'] or '23:59'
	set.notify      	= tonumber(settings['08. Сообщение в QUIK при сигнале']) or 1

	if set.rows < 2 then set.rows = 2 end
	if set.rows > 1000 then set.rows = 1000 end
	if set.va_percent < 10 then set.va_percent = 10 end
	if set.va_percent > 99 then set.va_percent = 99 end
	if set.max_bars < 1 then set.max_bars = 1 end
	if set.need_slow ~= 0 then set.need_slow = 1 end
	if set.need_engulf ~= 0 then set.need_engulf = 1 end
	if set.vol_base ~= 0 and set.vol_base ~= 2 then set.vol_base = 1 end
	if set.vol_n < 1 then set.vol_n = 1 end
	if set.vol_n > 100 then set.vol_n = 100 end

	error_log = {}

	local fCalc, begin_index

	return function(index)

		if fCalc == nil or index == begin_index then
			begin_index = index
			local ok, f = pcall(CalcProcessor, set)
			if not ok or type(f) ~= 'function' then
				local msg = 'VARS: ' .. tostring(f)
				if not error_log[msg] then
					error_log[msg] = true
					log(msg)
					if message then message(msg) end
				end
				fCalc = nil
				return nil, nil, nil, nil, nil
			end
			fCalc = f
		end

		local ok, lv, hv, pv, up, dn = pcall(fCalc, index)
		if not ok then
			local msg = 'VARS: ' .. tostring(lv)
			if not error_log[msg] then
				error_log[msg] = true
				log(msg)
				if message then message(msg) end
			end
			return nil, nil, nil, nil, nil
		end

		return lv, hv, pv, up, dn
	end
end

-- Вызывается при добавлении индикатора на график
function _G.Init()
	-- open_log()
	PlotLines = Algo(_G.Settings)
	return lines
end

-- Вызывается при изменении настроек индикатора
function _G.OnChangeSettings()
	_G.Init()
end

-- Вызывается при получении данных по свечке
-- Также вызывается при добавлении индикатора на график для всех свечей от 1-ого до последнего N,
-- при этом проход от 1 до N происходит два раза (особенность терминала Квик). Т.о. необходимо очищать буферы, любой кеш при повторном проходе от 1 индекса, чтобы прошлый расчет не повлиял на новый.
function _G.OnCalculate(index)
	return PlotLines(index)
end
