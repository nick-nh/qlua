--[[
	nick-h@yandex.ru
	https://github.com/nick-nh/qlua

	Day Volume Point of Control - через распределение объёма по телу бара
    Работа индикатора: За прошлый торговый день получаем бары (свечи). Строим диапазон цен, получаем кластеры цены всего диапазона с шагом от числа кластеров в параметрах.
    Для каждого бара равномерно распределяем его объем по всему диапазону бара по кластерам входящим в бар.
    Например min = 100, max = 150, кластеров  = 100. Это значит что шаг кластера цены 50/100 = 0.5.
    На каждый кластер цены относим объема бара. Такой подход, конечно, не заменит расчет по реальному потоку сделок,
    но т.к. терминал Квик не хранит историю тиков, то это достаточно адекватный подход.

    Т.о. рассчитывается профиль объема за день
     - цена максимального объема (Point of Control)
     - Зона стоимости (Value Area) VAL/VAH
     - VWAP

    И вводятся на график для каждого дня

]]

_G.load   = _G.loadfile or _G.load
-- local maLib = load(_G.getWorkingFolder().."\\Luaindicators\\maLib.lua")()

local logFile = nil
-- logFile = io.open(_G.getWorkingFolder().."\\LuaIndicators\\DayPoc.txt", "w")

local message           = _G['message']
local RGB               = _G['RGB']
local Size              = _G['Size']
local CandleExist       = _G['CandleExist']
local getDataSourceInfo = _G['getDataSourceInfo']
local getParamEx        = _G['getParamEx']
-- local SetRangeValue     = _G['SetRangeValue']
-- local TYPE_LINE         = _G['TYPE_LINE']
local TYPE_BAR      = _G['TYPE_BAR']
local O                 = _G['O']
local C                 = _G['C']
local H                 = _G['H']
local L                 = _G['L']
local V                 = _G['V']
local T                 = _G['T']

-- local isDark        = _G.isDarkTheme()
-- local line_color    = RGB(0, 128, 255) --isDark and RGB(240, 240, 240) or RGB(20, 20, 20)
local os_time	    = os.time
local math_floor	= math.floor
local math_max      = math.max
local math_min      = math.min

_G.unpack           = rawget(table, "unpack") or _G.unpack

_G.Settings= {
    Name = "*DayPOC",
	['1. Кластеров цен в профиле']          = 100,
	['2. Зона стоимости, %']                = 70,
	['3. Пропускать дни недели']            = "6;7",
	['4.1 Время начала сбора данных']       = '00:00',
	['4.2 Время окончания сбора данных']    = '23:59',
	['5. Рассчитывать дней']                = 3,
	['6. Выводить VWAP. 0 - нет, 1 - да']   = 0,
    line = {
        {Name = 'POC', Color = RGB(255, 128, 64), Type = TYPE_BAR, Width = 2},
        {Name = 'VAH', Color = RGB(8, 153, 129), Type = TYPE_BAR, Width = 2},
        {Name = 'VAL', Color = RGB(242, 54, 69), Type = TYPE_BAR, Width = 2},
        {Name = 'WVAP', Color = RGB(0, 128, 255), Type = TYPE_BAR, Width = 2},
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

local df = {}
df['C'] = function(i) return C(i) end
df['H'] = function(i) return H(i) end
df['L'] = function(i) return L(i) end
df['O'] = function(i) return O(i) end
df['V'] = function(i) return V(i) end
df['M'] = function(i) return (H(i) + L(i))/2 end
df['T'] = function(i) return (H(i) + L(i) + O(i))/3 end
df['W'] = function(i) return (H(i) + L(i) + O(i) + C(i))/4 end

local function GeDsInfo()
	local ds_info = getDataSourceInfo()
	if type(ds_info) ~= 'table' then return end
    local interval  = ds_info and ds_info.interval or 1
    if interval == -1 then interval = 1440 end
    if interval == -2 then interval = 10080 end
    if interval == -3 then interval = 23200 end
    return {
        price_step  = tonumber(getParamEx(ds_info.class_code, ds_info.sec_code,"SEC_PRICE_STEP").param_value) or 0,
        interval    = interval,
        ds_int      = interval*60
    }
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

    log(' == prof_vol', 'vwap', profile.vwap, 'poc_vol', profile.poc_vol, 'poc', profile.poc, profile.poc_vol, 'va_percent', va_percent, 'lo_i', lo_i, 'vah', profile.val,  bins[lo_i], 'hi_i', hi_i, 'val', profile.vah, bins[hi_i])

    return profile
end

local function get_day(index)
    local time = T(index)
    if not is_date(time) then return end
    return time.day, (time.wday == 1 and 7 or (time.wday - 1))
end

local function F_PROFILE(settings)

    settings            = (settings or {})
    local max_clasters  = settings.clasters or 100
    local va_percent    = settings.va_percent or 70
    local start_index   = settings.start_index or 0
    local ds_info       = settings.ds_info or GeDsInfo() or {}
    local price_step    = ds_info.price_step or 0
    local wday_filter   = settings.wday_filter or ''
    local start_filter  = settings.start_filter or '00:00'
    local end_filter    = settings.end_filter or '23:59'

    if price_step == 0 then return false, 'Не получен шаг цены инструмента' end

	local bars          = {high = {}, low = {}, vol = {}}

    local begin_index, last_day, last_wday
    local start_time, end_time = 0, 0

    local prof_vol      = {}
    local nbars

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
    local function add_data(index)
        local u_time = get_time(index)
        if not u_time then return end
        if time_filter(u_time) then return end
        nbars               = nbars + 1
        bars.high[nbars]    = df['H'](index)
        bars.low[nbars]     = df['L'](index)
        bars.vol[nbars]     = df['V'](index)
        -- log(' -- add data', index, os.date('%d.%m.%Y %H:%M:%S', os_time(_G.T(index))), 'size', #bars.high, 'nbars', nbars, 'H', bars.high[nbars], 'L', bars.low[nbars], 'V', bars.vol[nbars])
    end
    local function reset_profile(val)
        prof_vol.vwap       = val
        prof_vol.val        = val
        prof_vol.vah        = val
        prof_vol.poc        = val
        prof_vol.poc_vol    = val
        prof_vol.low        = val
        prof_vol.high       = val
        prof_vol.bin        = val
        prof_vol.nbin       = val
        prof_vol.volume     = val
    end

    return function(index)

        local status, res = pcall(function()

            if not nbars or index == begin_index then
                begin_index         = index
                last_day,last_wday  = get_day(start_index)
                bars                = {high = {}, low = {}, vol = {}}
                nbars               = 0
                reset_profile(nil)
                if index >= start_index then
                    add_data(index)
                end
            end

            if index == start_index then
                start_time    = get_time(index, StrTime(start_filter))
                end_time      = get_time(index, StrTime(end_filter))
            end

            if not CandleExist(index) then
                return prof_vol
            end

            local day, wday = get_day(index)
            if (wday_filter:find(tostring(wday))) then return end
            --Накапливаем данные в том же дне
            if last_day == day and wday == last_wday then
                add_data(index)
                return
            end

            --Расчет нового дня
            -- log('--------------------------------------------------------------------------------')
            -- log('new day calc', index, os.date('%d.%m.%Y %H:%M:%S', os_time(_G.T(index))), 'wday', wday, 'period', nbars, 'bars.vol[1]', bars.vol[1])
            -- log('--------------------------------------------------------------------------------')

            if not bars.high[1] then return prof_vol end

            BuildProfile(bars, nbars, max_clasters, price_step, va_percent, prof_vol)

            bars        = {high = {}, low = {}, vol = {}}
            last_day 	= day
            last_wday 	= wday
            nbars       = 0
            start_time  = get_time(index, StrTime(start_filter))
            end_time    = get_time(index, StrTime(end_filter))
            -- log('new start_time', os.date('%d.%m.%Y %H:%M:%S',start_time), 'end_time', os.date('%d.%m.%Y %H:%M:%S',end_time))
            add_data(index)
        end)
        if not status then
            if not error_log[tostring(res)] then
                error_log[tostring(res)] = true
                log(tostring(res))
                message(tostring(res))
            end
            return nil
        end
        return prof_vol

	end, prof_vol

end


local function Algo(settings)

    settings            = settings or {}
    local set           = {}
	set.clasters        = settings['1. Кластеров цен в профиле'] or 100
    set.va_percent      = settings['2. Зона стоимости, %'] or 70
    set.wday_filter     = settings['3. Пропускать дни недели'] or ''
    local calc_days     = settings['5. Рассчитывать дней'] or 5
    set.start_filter    = settings['4.1 Время начала сбора данных'] or '00:00'
	set.end_filter      = settings['4.2 Время окончания сбора данных'] or '23:59'
	local show_vwap     = (settings['6. Выводить VWAP. 0 - нет, 1 - да'] or 0) == 1

    error_log = {}

    local fCalc, data
    local begin_index
    local start_index   = 0
    local cur_day_index = 0

    local ds_int = 60
    local function find_start(utime, shift)
        utime = utime - 24*60*60*(shift or 0)
        local bs
        function bs(bi, ei)
            local i2 = math.ceil((ei-bi)/2) + bi
            while not is_date(T(i2)) and i2 < ei do
                i2 = i2+1
            end
            local dtb = T(bi)
            local dt2 = T(i2)
            if not is_date(dt2) or not is_date(dtb) then return end
            if utime <= os.time(dtb) then
                return bi, dtb
            end
            local t = os.time(dt2)
            if t == utime then
                return i2, dt2
            end
            if t < utime and t + ds_int > utime then
                return i2, dt2
            end
            if ei - bi == 1 then
                return i2, dt2
            end
            if t > utime then return bs(bi, i2) end
            if t < utime then return bs(i2, ei) end
            return i2, dt2
        end
        return bs(1, Size())
    end
    local function get_start_day(index)
        local cur_time  = T(index)
        while not cur_time do
            cur_time  = T(index)
        end
        cur_time.hour   = 0
        cur_time.min    = 0
        cur_time.sec    = 0
        return os_time(cur_time)
    end

    local poc, vah, val, vwap

    return function (index)

        if begin_index == nil or index == begin_index then

            log('--------------------------------------------------------------------------------')
            log('--------------------------------------------------------------------------------')
            log('--------------------------------------------------------------------------------')
            log('--------------------------------------------------------------------------------')

            set.ds_info         = GeDsInfo()
            ds_int              = (set.ds_info or {}).ds_int or 60

            local get_days      = 0
            start_index         = Size()
            local utime         = get_start_day(start_index)
            cur_day_index       = find_start(utime)
            utime               = utime - 24*60*60
            local cache         = {}
            local it            = 0
            while get_days < calc_days and start_index > 1 do
                it = it + 1
                if it > calc_days*2 then
                    start_index = Size()
                    break
                end
                start_index   = find_start(utime, 0)
                local _, wday = get_day(start_index)
                if (set.wday_filter:find(tostring(wday))) or cache[start_index] then
                    utime    = utime - 24*60*60
                else
                    get_days = get_days + 1
                    utime    = utime - 24*60*60
                    cache[start_index] = true
                end
            end
            set.start_index     = start_index
            begin_index         = index
            fCalc, data         = F_PROFILE(set)
            if not fCalc then
                if not error_log[tostring(data)] then
                    error_log[tostring(data)] = true
                    log(tostring(data))
                    message(tostring(data))
                end
                return
            end
            fCalc(index)
            return
        end

        --Индексы баров текущего дня пропускаем, они не влияют на расчет прошлого дня, он уже прошел.
        -- Поэтому повторные вызовы на текущем незакрытом баре просто игнорируются.
        if index > cur_day_index then return poc, vah, val, vwap end
        if index < start_index then return end

        if fCalc then
            fCalc(index)
            if not data then return end
            poc = data.poc
            vah   = data.vah
            val   = data.val
            if show_vwap then
                vwap    = data.vwap
            end
        end

        return poc, vah, val, vwap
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