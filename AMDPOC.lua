--[[
    AMD POC Trade Setup - порт индикатора TradingView (Pine Script v6) для QUIK/QLua помогает трейдерам находить на графике высоковероятные торговые сетапы.

    Оригинал: https://www.luxalgo.com/library/indicator/amd-poc-trade-setup/
    https://www.youtube.com/watch?v=t4n0SNAaGYQ

    Он работает на основе фреймворка Accumulation, Manipulation, Distribution (AMD) — «Накопление, Манипуляция, Распределение».
    Суть в том, чтобы фильтровать рыночный шум и входить в сделку в момент, когда цена после ложного движения (манипуляции) уверенно пробивает ключевой уровень — Point of Control (POC).

    Индикатор визуально выделяет на графике три последовательные фазы:
    Накопление (Accumulation). Цена консолидируется в узком диапазоне.
    В этот период индикатор строит объёмный профиль именно внутри этого диапазона и находит POC — уровень с самым высоким объёмом торгов.
    Манипуляция (Manipulation). Цена выходит за границы диапазона накопления, «сметая» ликвидность (ликвидные уровни на границах диапазона), после чего разворачивается.
    Это «ловушка», которую устраивают маркет-мейкеры, чтобы собрать стопы розничных трейдеров.
    Распределение (Distribution). Ключевой момент: цена с сильным импульсом пробивает обратно через уровень POC и закрывается выше него для бычьего сетапа или ниже — для медвежьего.
    Именно в этот момент индикатор выдаёт сигнал на вход.

    ------------------------------------------------------------------------------------
    Логика (Accumulation -> Manipulation -> Distribution):
      1) Накопление: размах high/low за последние N баров не превышает заданный %.
         Процент при необходимости нормируется по таймфрейму (как в Pine). Важно: для разных инструментов необходимо выбирать свой диапазон.
      2) По барам накопления строится профиль объёма и определяется POC - цена
         максимального объёма (центр самого объёмного ценового ряда).
      3) Манипуляция: цена выходит за границу накопления (свип ликвидности) не позже
         чем через manLook баров после окончания накопления.
      4) Сигнал: свеча закрывается за POC не меньше чем на [Мин. пробой POC]*ATR, тело
         свечи не меньше [Мин. тело свечи]*ATR, а закрытие - в верхней/нижней части диапазона
         свечи (сила закрытия). Вход = POC, TP = противоположная граница накопления,
         SL = пробитая граница.

    Что и как выводится (ограничения QLua/QUIK - только линии, без фигур и текста):
      - Все уровни рисуются линиями типа "пунктир из отдельных
        штрихов на каждом баре", поэтому соседние сетапы не соединяются между собой, любой уровень когда-нибудь заканчивается (TP/SL - при закрытии сделки), а не идёт до конца графика.
      - Вместо фигуры профиля объёма выводятся POC и, при желании, границы зоны
        стоимости VAH/VAL.
      - Сигналы - треугольники TYPE_TRIANGLE_UP (покупка) и TYPE_TRIANGLE_DOWN
        (продажа) на баре сигнала.
      - Сигнал подтверждается по закрытию бара. Формирующийся бар не рассчитывается, поэтому сигналы и уровни не "мигают".

    Настройки:
      1.  Длина накопления, баров        - окно поиска узкого диапазона (Pine: 40)
      2.  Макс. диапазон накопления, %   - допустимая высота диапазона (Pine: 0.1)
      3.  Нормировать порог по ТФ        - 1 = умножать порог на sqrt(ТФ/эталон)
      4.  Эталонный ТФ, мин              - ТФ, на котором порог применяется напрямую
      5.  Окно манипуляции, баров        - сколько баров ждать свип и пробой POC
      6.  Мин. пробой POC (ATR)          - на сколько ATR закрытие должно уйти за POC
      7.  Мин. тело свечи (ATR)          - минимальное тело пробойной свечи в ATR
      8.  Сила закрытия (0.5-1)          - где закрытие в диапазоне свечи
      Иными словами, «сила закрытия» = насколько близко цена закрытия стоит к «правильному» для сигнала экстремуму. 0.5 пропускает почти всё (закрытие в нужной половине), 1.0 требует закрытия точно на экстремуме.
      9.  Период ATR                     - период ATR (Pine: 14)
      10. Кластеров цен за период        - число ценовых рядов профиля
      11. Выводить зону стоимости. 1 - да, 0 - нет  ать VAH/VAL
      12. Зона стоимости, в %              - доля объёма для зоны стоимости
      13. Выводить уровень манипуляции. 1 - да, 0 - нет            - 1 = рисовать уровень свипа
      14. Ограничить по сессии. 1 - да, 0 - нет           - 1 = искать сетапы только в окне 15..16
      15. Сессия: час начала             - местное время графика, 0..23
      16. Сессия: час окончания          - местное время графика, 0..24 (24 = конец суток)
      17. Сообщения о сигналах           - 1 = выводить сообщений QUIK

]]

local math_abs   = math.abs
local math_floor = math.floor
local math_max   = math.max
local math_min   = math.min
local math_sqrt  = math.sqrt
local sformat    = string.format

local message       = _G['message']
local RGB           = _G['RGB']
local O             = _G['O']
local H             = _G['H']
local L             = _G['L']
local C             = _G['C']
local V             = _G['V']
local T             = _G['T']
local Size          = _G['Size']
local SetValue      = _G['SetValue']
local getParamEx    = _G['getParamEx']
local SetRangeValue = _G['SetRangeValue']

local getDataSourceInfo = _G['getDataSourceInfo']

-- В QUIK до 10.3 константа TYPE_BAR отсутствовала (вместо неё TYPET_BAR),
-- поэтому выбираем первую доступную. TYPET_BAR рисует "пунктир" из штрихов.
-- local TYPE_LINE = _G['TYPE_LINE'] or 0
local TYPE_BAR      = _G['TYPE_BAR']
local TYPE_UP   = _G['TYPE_TRIANGLE_UP'] or TYPE_BAR
local TYPE_DN   = _G['TYPE_TRIANGLE_DOWN'] or TYPE_BAR

local function rgb(r, g, b)
    if RGB then return RGB(r, g, b) end
    return 0
end

-- Номера линий в Settings.line (нумерация SetValue/SetRangeValue - с 1).
local LINE_COUNT = 10
local L_POC     = 1
local L_ACC_H   = 2
local L_ACC_L   = 3
local L_TP      = 4
local L_SL      = 5
local L_SWEEP   = 6
local L_VAH     = 7
local L_VAL     = 8
local L_BUY     = 9
local L_SELL    = 10

_G.Settings = {
    Name = '*AMD POC',
    ['01. Длина накопления, баров']                          = 40,
    ['02. Макс. диапазон накопления, в %']                   = 0.1,
    ['03. Нормировать порог по ТФ. 1 - да, 0 - нет']         = 1,
    ['04. Эталонный ТФ, мин']                                = 1,
    ['05. Окно манипуляции, баров']                          = 20,
    ['06. Мин. пробой POC (в ATR)']                          = 0.15,
    ['07. Мин. тело свечи (в ATR)']                          = 0.2,
    ['08. Сила закрытия. Позиция close в диапазоне свечи.']  = '0.65 = в крайних 35%, 0.5 = середина, 1.0 = на экстремуме (low для sell / high для buy),',
    ['08.1 Сила закрытия (0.5-1)']                           = 0.65,
    ['09. Период ATR']                                       = 14,
    ['10. Кластеров цен за период']                          = 24,
    ['11. Выводить зону стоимости. 1 - да, 0 - нет']         = 0,
    ['12. Зона стоимости, в %']                              = 70,
    ['13. Выводить уровень манипуляции. 1 - да, 0 - нет']    = 1,
    ['14. Ограничить по сессии. 1 - да, 0 - нет']            = 0,
    ['15. Сессия: час начала']                               = 10,
    ['16. Сессия: час окончания (24 = конец суток)']         = 24,
    ['17. Сообщения о сигналах. 1 - да, 0 - нет']            = 1,
    line = {
        { Name = 'POC / вход',        Color = rgb(255, 193, 7),  Type = TYPE_BAR, Width = 2 },
        { Name = 'Накопление High',   Color = rgb(160, 160, 160), Type = TYPE_BAR, Width = 1 },
        { Name = 'Накопление Low',    Color = rgb(160, 160, 160), Type = TYPE_BAR, Width = 1 },
        { Name = 'TP',                Color = rgb(8, 153, 129),  Type = TYPE_BAR, Width = 2 },
        { Name = 'SL',                Color = rgb(242, 54, 69),  Type = TYPE_BAR, Width = 2 },
        { Name = 'Свип (экстремум)',  Color = rgb(255, 128, 64), Type = TYPE_BAR, Width = 1 },
        { Name = 'VAH',               Color = rgb(91, 156, 246), Type = TYPE_BAR, Width = 1 },
        { Name = 'VAL',               Color = rgb(91, 156, 246), Type = TYPE_BAR, Width = 1 },
        { Name = 'Сигнал Buy',        Color = rgb(0, 206, 0),    Type = TYPE_UP,  Width = 4 },
        { Name = 'Сигнал Sell',       Color = rgb(221, 44, 44),  Type = TYPE_DN,  Width = 4 },
    }
}

local logFile = nil
-- logFile = io.open(_G.getWorkingFolder().."\\LuaIndicators\\AMD_POC.log", "w")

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

local PlotLines     = function(index) return index end
local error_log     = {}
local lines         = #_G.Settings.line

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

local function report(err)
    local key = tostring(err)
    if error_log[key] then return end
    error_log[key] = true
    log(key)
    if message then message('AMD POC: ' .. key) end
end

local function to_num(v, def)
    v = tonumber(v)
    if v == nil then return def end
    return v
end

local function to_int(v, def, minv, maxv)
    v = math_floor(to_num(v, def) + 0.5)
    if v < minv then v = minv end
    if v > maxv then v = maxv end
    return v
end

local function Algo(settings)

    settings = settings or {}

    local acc_len         = to_int(settings['01. Длина накопления, баров'], 40, 3, 5000)
    local acc_width       = to_num(settings['02. Макс. диапазон накопления, в %'], 0.5)
    local norm_width      = to_num(settings['03. Нормировать порог по ТФ. 1 - да, 0 - нет'], 1) == 1
    local ref_tf          = to_num(settings['04. Эталонный ТФ, мин'], 1)
    local man_look        = to_int(settings['05. Окно манипуляции, баров'], 20, 1, 5000)
    local min_break_atr   = math_max(0, to_num(settings['06. Мин. пробой POC (в ATR)'], 0.15))
    local min_body_atr    = math_max(0, to_num(settings['07. Мин. тело свечи (в ATR)'], 0.2))
    local break_strength  = to_num(settings['08.1 Сила закрытия (0.5-1)'], 0.65)
    local atr_period      = to_int(settings['09. Период ATR'], 14, 1, 1000)
    local prof_rows       = to_int(settings['10. Кластеров цен за период'], 24, 2, 500)
    local show_va         = to_num(settings['11. Выводить зону стоимости. 1 - да, 0 - нет'], 0) == 1
    local va_percent      = to_num(settings['12. Зона стоимости, в %'], 70)
    local show_sweep      = to_num(settings['13. Выводить уровень манипуляции. 1 - да, 0 - нет'], 1) == 1
    local use_session     = to_num(settings['14. Ограничить по сессии. 1 - да, 0 - нет'], 0) == 1
    local sess_from       = to_int(settings['15. Сессия: час начала'], 10, 0, 23)
    local sess_to         = to_int(settings['16. Сессия: час окончания (24 = конец суток)'], 24, 0, 24)
    local sig_offset      = 1
    local use_message     = to_num(settings['17. Сообщения о сигналах. 1 - да, 0 - нет'], 1) == 1

    if acc_width <= 0 then acc_width = 0.1 end
    if ref_tf <= 0 then ref_tf = 1 end
    if break_strength < 0.5 then break_strength = 0.5 end
    if break_strength > 1 then break_strength = 1 end
    if va_percent < 1 then va_percent = 1 end
    if va_percent > 100 then va_percent = 100 end

    -- Порог диапазона с поправкой на таймфрейм: Pine берёт sqrt(TF / referenceTF).
    local ds_info       = settings.ds_info or GeDsInfo() or {}
    local price_step    = ds_info.price_step or 0
    local chart_sec     = ds_info.ds_int or 60

    local eff_width = acc_width
    if norm_width then
        eff_width = acc_width * math_sqrt(chart_sec / (ref_tf * 60))
    end

    local st

    local function reset_state()
        st = {
            size  = 0,
            bar   = 0,
            cur   = {},
            -- накопление
            acc_high  = nil,
            acc_low   = nil,
            acc_start = nil,
            acc_end   = nil,
            -- манипуляция
            manip_high  = false,
            manip_low   = false,
            manip_ext   = nil,
            manip_start = nil,
            -- профиль
            poc           = nil,
            vah           = nil,
            val           = nil,
            profile_ready = false,
            -- сделка
            trade = { active = false, bull = false, entry = nil, sl = nil, tp = nil },
            -- ATR
            atr    = nil,
            tr_sum = 0,
            tr_n   = 0,
        }
    end

    reset_state()

    -- Очистка всех линий на всём графике: нужна при повторном проходе QUIK
    -- (индикатор пересчитывается дважды) и при смене настроек.
    local function clear_all(size)
        for n = 1, LINE_COUNT do
            SetRangeValue(n, 1, size, nil)
        end
    end

    -- Уровень на одном баре. Значение запоминаем в st.cur: OnCalculate вернёт его
    -- же, чтобы значение не зависело от порядка SetValue/возврата.
    local function bar_put(i, line, v)
        st.cur[line] = v
        if v ~= nil then
            SetValue(i, line, v)
        end
    end

    -- Горизонтальный уровень на отрезке [a..b] (ретроспективно, через SetRangeValue).
    local function range_put(line, a, b, v)
        if v == nil or a == nil or b == nil then return end
        if a < 1 then a = 1 end
        if b < a then return end
        SetRangeValue(line, a, b, v)
    end

    local function in_session(i)
        if not use_session then return true end
        if not T then return true end
        local t = T(i)
        if type(t) ~= 'table' then return true end
        local hour = tonumber(t.hour)
        if hour == nil then return true end
        local minute = tonumber(t.min) or 0
        local h = hour + minute / 60
        if sess_from == sess_to then
            return true
        elseif sess_from < sess_to then
            return h >= sess_from and h < sess_to
        else
            return h >= sess_from or h < sess_to
        end
    end

    local function update_atr(i, h, l)
        local tr
        if i > 1 then
            local pc = C(i - 1)
            if pc then
                tr = math_max(h - l, math_abs(h - pc), math_abs(l - pc))
            else
                tr = h - l
            end
        else
            tr = h - l
        end

        local n = atr_period
        if i <= n then
            st.tr_sum = st.tr_sum + tr
            st.tr_n = st.tr_n + 1
            if st.tr_n >= n then
                st.atr = st.tr_sum / n
            else
                st.atr = nil
            end
        else
            st.atr = ((st.atr or tr) * (n - 1) + tr) / n
        end
        return st.atr
    end

    -- Профиль объёма по барам накопления: объём бара раскладывается по ценовым
    -- рядам пропорционально перекрытию [low..high] бара с рядом (как в Pine).
    local function build_profile()
        local hi, lo = st.acc_high, st.acc_low
        st.poc, st.vah, st.val = nil, nil, nil
        st.profile_ready = false
        if not hi or not lo or not st.acc_start or not st.acc_end then return end

        local delta = hi - lo
        if delta == 0 or delta < price_step then
            -- Вырожденный диапазон (цена стоит на месте).
            st.poc = hi
            st.vah, st.val = hi, lo
            st.profile_ready = true
            return
        end
        local rows = math_min(math.floor(delta/price_step), prof_rows)
        local step = delta / rows
        local bins = {}
        for r = 1, rows do bins[r] = 0 end

        local total = 0
        for b = st.acc_start, st.acc_end do
            local bh, bl = H(b), L(b)
            local bv = tonumber(V(b)) or 0
            if bh and bl and bv > 0 then
                local br = bh - bl
                if br <= 0 then
                    local r = math_floor((bl - lo) / step) + 1
                    if r < 1 then r = 1 elseif r > rows then r = rows end
                    bins[r] = bins[r] + bv
                else
                    for r = 1, rows do
                        local rl = lo + step * (r - 1)
                        local ov = math_min(rl + step, bh) - math_max(rl, bl)
                        if ov > 0 then
                            bins[r] = bins[r] + bv * ov / br
                        end
                    end
                end
                total = total + bv
            end
        end

        local poc_row, poc_vol = 1, bins[1]
        for r = 2, rows do
            if bins[r] > poc_vol then
                poc_row, poc_vol = r, bins[r]
            end
        end

        st.profile_ready = true

        if total <= 0 then
            st.poc = (hi + lo) / 2
            st.vah, st.val = hi, lo
            return
        end

        st.poc = lo + step * (poc_row - 0.5)

        -- Зона стоимости: от ряда POC наружу, на каждом шаге берём более объёмную
        -- сторону (при равенстве - нижнюю), пока не набрали va_percent объёма.
        local target = total * va_percent / 100
        local acc = poc_vol
        local lo_i, hi_i = poc_row - 1, poc_row + 1
        while acc < target do
            local can_lo = lo_i >= 1
            local can_hi = hi_i <= prof_rows
            if not can_lo and not can_hi then
                break
            end
            local v_lo = can_lo and bins[lo_i] or 0
            local v_hi = can_hi and bins[hi_i] or 0
            if can_lo and (not can_hi or v_lo >= v_hi) then
                acc = acc + v_lo
                lo_i = lo_i - 1
            elseif can_hi then
                acc = acc + v_hi
                hi_i = hi_i + 1
            end
        end

        st.val = lo + step * (lo_i - 1)
        st.vah = lo + step * hi_i
    end

    local function notify(i, size, kind, entry, tp, sl)
        if not use_message then return end
        -- Сообщение только по последнему закрытому бару, чтобы не спамить
        -- при загрузке истории.
        if i ~= size - 1 then return end
        if not message then return end
        message(sformat('AMD POC: %s сетап. Вход %s, TP %s, SL %s',
            kind, tostring(entry), tostring(tp), tostring(sl)))
    end

    local function process_bar(i, size)
        local cur = st.cur
        for n = 1, LINE_COUNT do cur[n] = nil end

        local h, l, c, o = H(i), L(i), C(i), O(i)
        if not h or not l or not c or not o then return end

        local atr = update_atr(i, h, l)
        local sess_ok = in_session(i)

        -- 1) Открытая сделка: продлеваем уровни на текущий бар, затем проверяем
        --    касание TP/SL. На баре выхода уровни ещё рисуются (как в Pine).
        local tr = st.trade
        if tr.active then
            bar_put(i, L_POC, tr.entry)
            bar_put(i, L_TP, tr.tp)
            bar_put(i, L_SL, tr.sl)

            if tr.bull then
                if l <= tr.sl or h >= tr.tp then tr.active = false end
            else
                if h >= tr.sl or l <= tr.tp then tr.active = false end
            end
        end

        -- 2) Поиск накопления: узкий диапазон за acc_len баров.
        local from = i - acc_len + 1
        if from < 1 then from = 1 end
        local hh, ll
        for j = from, i do
            local jh, jl = H(j), L(j)
            if jh and (hh == nil or jh > hh) then hh = jh end
            if jl and (ll == nil or jl < ll) then ll = jl end
        end

        local is_acc = false
        if hh and ll and ll ~= 0 then
            is_acc = ((hh - ll) / ll * 100) <= eff_width and sess_ok
        end

        if is_acc and not st.trade.active then
            local start = i - acc_len + 1
            if start < 1 then start = 1 end
            st.acc_high = hh
            st.acc_low = ll
            st.acc_start = start
            st.acc_end = i
            st.manip_high, st.manip_low = false, false
            st.manip_ext, st.manip_start = nil, nil
            st.poc, st.vah, st.val = nil, nil, nil
            st.profile_ready = false
        end

        -- 3) Манипуляция (свип границы) и пробой POC.
        if (not is_acc) and st.acc_high and st.acc_low
            and i <= st.acc_end + man_look and sess_ok then

            local starts_bear = (not st.manip_high) and (not st.manip_low) and h > st.acc_high
            local starts_bull = (not st.manip_high) and (not st.manip_low) and l < st.acc_low

            if starts_bear then
                st.manip_high = true
                st.manip_ext = h
                st.manip_start = i
            elseif starts_bull then
                st.manip_low = true
                st.manip_ext = l
                st.manip_start = i
            end

            -- Профиль строится один раз - на баре начала манипуляции.
            if (starts_bear or starts_bull) and not st.profile_ready then
                build_profile()

                range_put(L_ACC_H, st.acc_start, st.acc_end, st.acc_high)
                range_put(L_ACC_L, st.acc_start, st.acc_end, st.acc_low)

                if st.poc then
                    range_put(L_POC, st.acc_start, i, st.poc)
                    bar_put(i, L_POC, st.poc)
                end
                if show_va and st.vah then
                    range_put(L_VAH, st.acc_start, i, st.vah)
                    range_put(L_VAL, st.acc_start, i, st.val)
                    bar_put(i, L_VAH, st.vah)
                    bar_put(i, L_VAL, st.val)
                end
            end

            -- Экстремум манипуляции ведём до момента пробоя.
            if st.manip_high then st.manip_ext = math_max(st.manip_ext, h) end
            if st.manip_low then st.manip_ext = math_min(st.manip_ext, l) end

            if show_sweep and st.manip_ext then
                bar_put(i, L_SWEEP, st.manip_ext)
            end

            local body = math_abs(c - o)
            local rng = h - l
            local bear_close = (rng > 0) and ((h - c) / rng) or 0
            local bull_close = (rng > 0) and ((c - l) / rng) or 0

            local bear_break = st.manip_high and st.profile_ready and st.poc ~= nil and atr ~= nil
                and c < st.poc - atr * min_break_atr
                and c < o
                and body >= atr * min_body_atr
                and bear_close >= break_strength
                and c > st.acc_low

            local bull_break = st.manip_low and st.profile_ready and st.poc ~= nil and atr ~= nil
                and c > st.poc + atr * min_break_atr
                and c > o
                and body >= atr * min_body_atr
                and bull_close >= break_strength
                and c < st.acc_high

            -- Медвежий сетап: свип максимума и закрытие ниже POC.
            if bear_break and not st.trade.active then
                local entry, sl, tp = st.poc, st.acc_high, st.acc_low
                local acc_start = st.acc_start

                if show_sweep and st.manip_ext and st.manip_start then
                    range_put(L_SWEEP, st.manip_start, i, st.manip_ext)
                end
                range_put(L_POC, acc_start, i, entry)

                st.trade = { active = true, bull = false, entry = entry, sl = sl, tp = tp }

                bar_put(i, L_POC, entry)
                bar_put(i, L_TP, tp)
                bar_put(i, L_SL, sl)
                bar_put(i, L_SELL, c + sig_offset * price_step)

                notify(i, size, 'медвежий', entry, tp, sl)

                st.acc_high, st.acc_low = nil, nil
                st.acc_start, st.acc_end = nil, nil
                st.profile_ready = false
                st.manip_high = false
                st.poc = nil
            end

            -- Бычий сетап: свип минимума и закрытие выше POC.
            if bull_break and not st.trade.active then
                local entry, sl, tp = st.poc, st.acc_low, st.acc_high
                local acc_start = st.acc_start

                if show_sweep and st.manip_ext and st.manip_start then
                    range_put(L_SWEEP, st.manip_start, i, st.manip_ext)
                end
                range_put(L_POC, acc_start, i, entry)

                st.trade = { active = true, bull = true, entry = entry, sl = sl, tp = tp }

                bar_put(i, L_POC, entry)
                bar_put(i, L_TP, tp)
                bar_put(i, L_SL, sl)
                bar_put(i, L_BUY, c - sig_offset * price_step)

                notify(i, size, 'бычий', entry, tp, sl)

                st.acc_high, st.acc_low = nil, nil
                st.acc_start, st.acc_end = nil, nil
                st.profile_ready = false
                st.manip_low = false
                st.poc = nil
            end
        end
    end

    local function calc(index)
        local size = Size()
        if not size or size < 1 then return nil end

        -- Новый проход (QUIK считает историю дважды), откат истории или смена
        -- источника данных - начинаем заново.
        if index == 1 or index < st.bar or size < st.size then
            reset_state()
            clear_all(size)
        end
        st.size = size

        -- Всегда считаем только закрытые бары: последний бар источника - формирующийся.
        local k = index
        if index >= size then k = size - 1 end
        if k < 1 then return nil end

        if k > st.bar then
            for b = st.bar + 1, k do
                process_bar(b, size)
                st.bar = b
            end
        end

        if k == index then
            return st.cur
        end
        return nil
    end

    return calc
end

-- Вызывается при добавлении индикатора на график.
function _G.Init()
    PlotLines = Algo(_G.Settings)
    return lines
end

-- Вызывается при изменении настроек индикатора.
function _G.OnChangeSettings()
    _G.Init()
end

-- Вызывается при пересчёте: QUIK проходит историю от 1 до N дважды, затем
-- вызывает функцию на каждом тике последнего бара.
function _G.OnCalculate(index)
    if not PlotLines then return nil end

    local ok, res = pcall(PlotLines, index)
    if not ok then
        report(res)
        return nil
    end
    if res then
        return res[1], res[2], res[3], res[4], res[5],
               res[6], res[7], res[8], res[9], res[10]
    end
    return nil
end
