--[[
	nick-h@yandex.ru
	https://github.com/nick-nh/qlua

	VWAP - через распределение объёма по телу бара
    Работа индикатора: За указанный период получаем бары (свечи).
    Строим диапазон цен за период, получаем кластеры цены всего диапазона с шагом от числа кластеров в параметрах.
    Для каждого бара равномерно распределяем его объем по всему диапазону бара по кластерам входящим в бар.
    Например min = 100, max = 150, кластеров  = 100. Это значит что шаг кластера цены 50/100 = 0.5.
    На каждый кластер цены относим объема бара. Такой подход, конечно, не заменит расчет по реальному потоку сделок,
    но т.к. терминал Квик не хранит историю тиков, то это достаточно адекватный подход.

    Т.о. рассчитывается VWAP за весь период баров как: VWAP = (Сумма (Цена * Объём)) / (Сумма объёмов)

    Также, если указано в параметрах, то рассчитывается:
     - цена максимального объема (Point of Control)
     - Зона стоимости (Value Area)

    Т.о. это позволяет вывести значимые уровни горизонтального объема за последнее скользящее окно.

    В отличие от простого горизонтального объема, уровни постоянно пересчитываются с каждым новым баром.
]]

_G.load   = _G.loadfile or _G.load
local maLib = load(_G.getWorkingFolder().."\\Luaindicators\\maLib.lua")()

local logFile = nil
-- logFile = io.open(_G.getWorkingFolder().."\\LuaIndicators\\VWAP.txt", "w")

local message       = _G['message']
local RGB           = _G['RGB']
local Size          = _G['Size']
local CandleExist   = _G['CandleExist']
local SetRangeValue = _G['SetRangeValue']
local TYPE_LINE     = _G['TYPE_LINE']
local TYPE_BAR      = _G['TYPE_BAR']
local O             = _G['O']
local C             = _G['C']
local H             = _G['H']
local L             = _G['L']
local V             = _G['V']

-- local isDark        = _G.isDarkTheme()
local line_color    = RGB(0, 128, 255) --isDark and RGB(240, 240, 240) or RGB(20, 20, 20)
local math_floor	= math.floor
local math_max      = math.max
local math_min      = math.min

_G.unpack           = rawget(table, "unpack") or _G.unpack

_G.Settings= {
    Name = "*dVWAP",
    ['1. Период VWAP']                  = 60,
	['2. Кластеров цен за период']         = 100,
	['3. Сглаживать VWAP']              = 0,
	['4. Период EMA VWAP']              = 28,
	['5. Рассчитывать бар']             = 1000,
	['6. Пересчитывать текущий бар']    = 0,
	['7. Выводить профиль объема']      = 1,
	['8. Зона стоимости, %']            = 70,
	['9. Выводить профиль на истории']  = 0,
    -- data_type   = 'Close',
    line = {
        {Name = '*VWAP', Color = line_color, Type  = TYPE_LINE, Width = 2},
        {Name = 'POC', Color = _G.RGB(255, 128, 64), Type = TYPE_BAR, Width = 2},
        {Name = 'VAH', Color = RGB(8, 153, 129), Type = TYPE_BAR, Width = 2},
        {Name = 'VAL', Color = RGB(242, 54, 69), Type = TYPE_BAR, Width = 2},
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
	if logFile==nil then return end
    logFile:write(log_tostring(...).."\n");
    logFile:flush();
end

local df = {}
df['C'] = function(i) return C(i) end
df['H'] = function(i) return H(i) end
df['L'] = function(i) return L(i) end
df['O'] = function(i) return O(i) end
df['V'] = function(i) return V(i) end
df['M'] = function(i) return (H(i) + L(i))/2 end
df['T'] = function(i) return (H(i) + L(i) + O(i))/3 end
df['W'] = function(i) return (H(i) + L(i) + O(i) + C(i))/4 end

local function get_data_processor(settings)
	local data = {high = {}, low = {}, vol = {}}
	local last_cal_bar
	return function(index)
		if not data.high[1] then
			local i     = math_max(index-settings.period, 0)
			local j     = settings.period
			while not data.high[1] and i < index do
                data.high[j]    = df['H'](i)
                data.low[j]     = df['L'](i)
                data.vol[j]     = df['V'](i)
                if data.high[j] then
					j = j - 1
				end
				i = i + 1
			end
            return data
		end
		if last_cal_bar and last_cal_bar ~= index and data.high[1] then
			for kk = last_cal_bar + 1, index do
				table.remove(data.high, 1)
				table.remove(data.low, 1)
				table.remove(data.vol, 1)
                data.high[settings.period]  = df['H'](kk)
                data.low[settings.period]   = df['L'](kk)
                data.vol[settings.period]   = df['V'](kk)
			end
		end
		if last_cal_bar and last_cal_bar == index and data.high[1] then
            data.high[settings.period]  = df['H'](last_cal_bar)
            data.low[settings.period]   = df['L'](last_cal_bar)
            data.vol[settings.period]   = df['V'](last_cal_bar)
        end
		last_cal_bar = index
		return data
	end, data
end

-- Профиль объёма по барам сессии.
-- Объём каждого бара равномерно распределяется по диапазону low..high бара.
-- Возвращает таблицу с VAL/VAH/POC либо nil, если профиль построить нельзя.
local function BuildProfile(params)

    if not params.nbars or params.nbars < 2 then return end
    params.profile = params.profile or {}

    local max = math_max(unpack(params.bars.high))
    local min = math_min(unpack(params.bars.low))
    local delta = max - min
    if delta == 0 or delta < params.price_step then return end

    local clasters = params.rows
    if params.price_step > 0 then
        clasters = math_min(math.floor(delta/params.price_step), params.rows)
    end
    if clasters == 0 then return end

    local bin   = delta / clasters
    local bins  = {}
    for i = 1, clasters do bins[i] = 0 end

    local vwap     = 0
    local sum      = 0
    for i = 1, params.nbars do
        local first = math_floor((params.bars.low[i] - min) / bin) + 1
        local last  = math_floor((params.bars.high[i]- min) / bin) + 1
        if first < 1 then first = 1 end
        if first > clasters then first = clasters end
        if last < 1 then last = 1 end
        if last > clasters then last = clasters end
        if last >= first then
            local per = params.bars.vol[i] / (last - first + 1)
            for k = first, last do
                bins[k] = bins[k] + per
                vwap    = vwap + (min + k*bin)*per
                sum     = sum + per
            end
        end
    end

    if params.build_profile then
        local max_vol, poc = -1, 1
        local num_vbins = 0
        for i = 1, clasters do
            local v = bins[i]
            if v ~= 0 then num_vbins = num_vbins + 1 end
            if v > max_vol then
                max_vol = v
                poc = i
            end
        end
        if max_vol <= 0 or sum <= 0 then return nil end

        -- Зона стоимости: от бина POC наружу, на каждом шаге берём более объёмную
        -- сторону (при равенстве - нижнюю), пока не набрали va_percent объёма.
        local target = sum * params.va_percent / 100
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

        params.profile.val        = min + (lo_i - 1) * bin
        params.profile.val_vol    = bins[lo_i]
        params.profile.vah        = min + hi_i * bin
        params.profile.vah_vol    = bins[hi_i]
        params.profile.poc        = min + (poc - 0.5) * bin
        params.profile.poc_vol    = max_vol
        params.profile.avg_vol    = num_vbins == 0 and 0 or sum/num_vbins
    end
    params.profile.vwap       = sum == 0 and 0 or vwap/sum
    params.profile.low        = min
    params.profile.high       = max
    params.profile.bin        = bin
    params.profile.nbin       = clasters
    params.profile.volume     = sum

    log(' == prof_vol', 'vwap', params.profile.vwap, 'poc_vol', params.profile.poc_vol, 'poc', params.profile.poc, params.profile.poc_vol, 'va_percent', params.va_percent, 'vah', params.profile.val, 'val', params.profile.vah)

    return params.profile
end

local function F_VWAP(settings)

    settings            = (settings or {})
    local period        = settings.period or 100
    local max_clasters  = settings.clasters or 100
    local calc_bars     = settings.calc_bars or 1000
    local calc_last     = settings.calc_last
    local vol_profile   = settings.vol_profile
    local va_percent    = settings.va_percent or 70
    local save_bars     = (settings.save_bars or period)

    calc_bars           = math_max(calc_bars, period)

    local calc_buffer

    local fDATA, data

    local begin_index, start_index

    local vwap          = {}
    local prof_vol      = {}
    local price_step    = 0

    return function(index)

        if index <= period then return vwap, prof_vol end

        if (not data and index > period) or index == begin_index then
            local ds_info   = _G.getDataSourceInfo()
            price_step      = tonumber(_G.getParamEx(ds_info.class_code, ds_info.sec_code,"SEC_PRICE_STEP").param_value) or 0
            begin_index     = index
            start_index     = math_max(Size()-calc_bars+1, index)
            calc_buffer     = {}
            fDATA, data     = get_data_processor({period = period})
            vwap[index]     = nil
        end

        -- Расчет производит только по закрытому бару.
        -- Если указано пересчитывать текущий бар, то и для текущего незакрытого.
        local c_index = (index == Size() and not calc_last) and index-1 or index
        -- log(index, os.date('%d.%m.%Y %H:%M:%S', os_time(_G.T(index))), 'c_index', c_index, 'last_cal_bar', last_cal_bar, 'calc_buffer', calc_buffer[c_index], 'H', bars.high[period], 'L', bars.low[period], 'V', bars.vol[period])

        vwap[index]      = vwap[index] or vwap[index-1]
        prof_vol[index]  = prof_vol[index] or prof_vol[index-1]

        if index < start_index or (not calc_last and calc_buffer[c_index]) then --
			return vwap, prof_vol
		end

        if not CandleExist(index) then
			return vwap, prof_vol
		end

        fDATA(c_index)

        calc_buffer[c_index]  	= true

        if not data.high[1] then return vwap, prof_vol end

        prof_vol[index]  = BuildProfile({bars = data, nbars = period, rows = max_clasters, price_step = price_step, va_percent = va_percent, build_profile = vol_profile}) or {}
        vwap[index]      = prof_vol[index].vwap
        -- log('new data', c_index, 'H', data.high[period], 'L', data.low[period], 'V', data.vol[period], 'vwap', vwap[index])

        vwap[index-save_bars]       = nil
        prof_vol[index-save_bars]   = nil
        calc_buffer[c_index-1]      = nil

		return vwap, prof_vol

	end, vwap, prof_vol

end


local function Algo(settings)

    settings        = settings or {}
    local vwap_set      = {}
    vwap_set.period     = settings['1. Период VWAP'] or 60
	vwap_set.clasters   = settings['2. Кластеров цен за период'] or 100
	vwap_set.calc_bars  = settings['5. Рассчитывать бар'] or 1000
	vwap_set.calc_last  = (settings['6. Пересчитывать текущий бар'] or 0) == 1

	local vol_profile    = (settings['7. Выводить профиль объема'] or 1) == 1
	local hist_profile   = (settings['9. Выводить профиль на истории'] or 0) == 1
    vwap_set.vol_profile = vol_profile
    vwap_set.va_percent  = settings['8. Зона стоимости, %'] or 70

    local ema_vwap      = (settings['3. Сглаживать VWAP'] or 0) == 1
	local ema_period    = settings['4. Период EMA VWAP'] or 28

    local set_bars      = math_min(vwap_set.period, 50)

    error_log = {}

    local fVWAP, vwap, profile
    local fEMA, ema
    local begin_index

    local out, poc, vah, val

    return function (index)

        local status, res = pcall(function()

            if not maLib then return end

            if begin_index == nil or index == begin_index then
                out, poc, vah, val = nil, nil, nil, nil
                begin_index = index
                fVWAP, vwap, profile = F_VWAP(vwap_set)
                if not fVWAP and not error_log[tostring(vwap)] then
                    error_log[tostring(vwap)] = true
                    log(tostring(vwap))
                    message(tostring(vwap))
                end
                fVWAP(index)
                if ema_vwap then
                    fEMA, ema = maLib.new({method = 'EMA', period = ema_period, data_type = 'Any'}, vwap)
                    if not fEMA and not error_log[tostring(ema)] then
                        error_log[tostring(ema)] = true
                        log(tostring(ema))
                        message(tostring(ema))
                    end
                    fEMA(index)
                end
                return
            end

            if fVWAP then
                if not hist_profile then
                    SetRangeValue(2, index-set_bars-1, index, nil)
                    SetRangeValue(3, index-set_bars-1, index, nil)
                    SetRangeValue(4, index-set_bars-1, index, nil)
                end
                fVWAP(index)
                out = vwap[index]
                if vol_profile and profile[index] and (hist_profile or index == Size()) then
                    poc   = profile[index].poc
                    vah   = profile[index].vah
                    val   = profile[index].val
                    if not hist_profile then
                        SetRangeValue(2, index-set_bars, index, poc)
                        SetRangeValue(3, index-set_bars, index, vah)
                        SetRangeValue(4, index-set_bars, index, val)
                    end
                end
            end
            if fEMA and vwap[index] then
                fEMA(index)
                out = ema[index]
            end

        end)
        if not status then
            if not error_log[tostring(res)] then
                error_log[tostring(res)] = true
                log(tostring(res))
                message(tostring(res))
            end
            return nil
        end
        return out, poc, vah, val
    end
end

-- Вызывается при добавлении индикатора на график
function _G.Init()
    PlotLines = Algo(_G.Settings)
    return lines
end

-- Вызывается при изменении настроек индикатора
-- Поэтому проводим новую инициализацию, с новыми настройками.
function _G.OnChangeSettings()
    _G.Init()
end

-- Вызывается при получении данных по свечке
-- Также вызывается при добавлении индикатора на график для всех свечей от 1-ого до последнего N,
-- при этом проход от 1 до N происходит два раза (особенность терминала Квик). Т.о. необходимо очищать буферы, любой кеш при повторном проходе от 1 индекса, чтобы прошлый расчет не повлиял на новый.
function _G.OnCalculate(index)
    return PlotLines(index)
end