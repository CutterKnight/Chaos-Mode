--!strict
-- GTA VI Chaos Mode for Vodka / VISE.
-- Press E to enable or disable automatic random events.

local Helpers = require("vise_helpers")

local INTERVAL_SECONDS = 10.0
local CASH_PATHSET = 0x96F2DE61
local enabled = false
local until_next = INTERVAL_SECONDS
local timed_kind: string? = nil
local timed_name = ""
local timed_remaining = 0.0
local timed_total = 0.0
local timed_ped: string? = nil
local rng_state = 0x71A6B35D
local vehicle_task: any = nil
local effects_triggered = 0

local function log(message: string)
    vise.log("chaos_mode_gta6: " .. message)
end

local function notice(message: string)
    if type(vise.gameui) == "table" and vise.gameui.available() then
        local id, why = vise.gameui.notice("tip", "GTA VI CHAOS", message, nil, 5)
        if type(id) ~= "number" then
            log("notice failed: " .. tostring(why))
        end
    else
        log(message)
    end
end

local function random_index(count: number): number
    local ok, timer = pcall(vise.native.call, "MISC::GET_GAME_TIMER", "->i32")
    if ok and type(timer) == "number" then
        rng_state = bit32.bxor(rng_state, math.floor(timer))
    end
    rng_state = bit32.bxor(rng_state, bit32.lshift(rng_state, 13))
    rng_state = bit32.bxor(rng_state, bit32.rshift(rng_state, 17))
    rng_state = bit32.bxor(rng_state, bit32.lshift(rng_state, 5))
    if rng_state == 0 then
        rng_state = 0x17D34A91
    end
    return (rng_state % count) + 1
end

local function player_ped(): string?
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function player_vehicle(ped: string): string?
    local ok, vehicle = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if ok and vise.native.handle_valid(vehicle) then
        return vehicle
    end
    return nil
end

local function give_cash(amount: number): boolean
    if vise.native.resolve("VISE::_ADD_CASH") == nil then
        return false
    end
    local ok, balance = pcall(vise.native.call, "VISE::_ADD_CASH", "u32,i64->i64", CASH_PATHSET, amount)
    return ok and type(balance) == "number" and balance >= 0
end

local function add_cash(amount: number)
    if give_cash(amount) then
        notice(string.format("+$%d cash", amount))
    else
        notice("Cash reward unavailable on this build")
    end
end

local function add_bank_credit(amount: number)
    local ok, credited = Helpers.credit_bank_account(amount)
    if ok and credited > 0 then
        notice(string.format("Bank account +$%d", credited))
    elseif ok then
        notice("Bank account is full; reward did not fit")
    else
        notice("Bank reward unavailable")
    end
end

local function heal_fraction(fraction: number): string
    local ped = player_ped()
    if ped == nil then
        return "Player ped unavailable"
    end
    local ok_max, max_health = pcall(vise.native.call, "ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", ped)
    local ok_health, health = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEALTH", "h->i32", ped)
    if not ok_max or not ok_health or type(max_health) ~= "number" or type(health) ~= "number" then
        return "Health reward unavailable"
    end
    local target = math.min(max_health, health + math.max(1, math.floor(max_health * fraction)))
    if Helpers.set_entity_health(ped, target, false, false) then
        return string.format("Health restored by %d%%", math.floor(fraction * 100))
    end
    return "Health reward failed"
end

local function armour_effect(value: number): string
    local ped = player_ped()
    if ped ~= nil and Helpers.set_ped_armour_all_zones(ped, value) then
        return string.format("Armour boosted: %d per zone", value)
    end
    return "Armour reward failed"
end

local function vehicle_repair(): string
    local ped = player_ped()
    local vehicle = if ped ~= nil then player_vehicle(ped) else nil
    if vehicle ~= nil and pcall(vise.native.call, "VEHICLE::SET_VEHICLE_FIXED", "h->", vehicle) then
        return "Your vehicle was repaired"
    end
    if give_cash(100) then
        return "No vehicle nearby: consolation prize +$100"
    end
    return "Vehicle repair unavailable"
end

local function vehicle_speed(speed: number): string
    local ped = player_ped()
    local vehicle = if ped ~= nil then player_vehicle(ped) else nil
    if vehicle ~= nil and pcall(vise.native.call,
        "VEHICLE::SET_VEHICLE_FORWARD_SPEED", "h,f32,b->", vehicle, speed, false) then
        return string.format("Turbo burst: target speed %.0f", speed)
    end
    return "No vehicle nearby for the turbo effect"
end

local function spawn_vehicle(): string
    if vehicle_task ~= nil then
        return "A bonus vehicle is already being delivered"
    end
    local ped = player_ped()
    if ped == nil then
        return "Player ped unavailable"
    end
    local ok, x, y, z = pcall(vise.native.call,
        "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", ped, 0.0, 8.0, 0.5)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return "Could not find a vehicle spawn point"
    end
    local ok_h, heading = pcall(vise.native.call, "ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    local hdg = if ok_h and type(heading) == "number" then heading else 0.0
    vehicle_task = Helpers.spawn_vehicle_tracked("banshee", x, y, z, hdg, 10.0)
    return if vehicle_task ~= nil then "Banshee delivery started" else "Vehicle spawn failed"
end

local function set_slow_motion(scale: number, duration: number): number?
    if Helpers.set_time_scale(scale) then
        timed_kind = "slow_motion"
        timed_remaining = duration
        timed_total = duration
        return duration
    end
    return nil
end

local function set_weather(weather: string, duration: number): number?
    if Helpers.set_weather(weather, 2.0) then
        timed_kind = "weather"
        timed_remaining = duration
        timed_total = duration
        return duration
    end
    return nil
end

local function set_low_gravity(duration: number): number?
    local ped = player_ped()
    if ped ~= nil and pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", ped, false) then
        timed_kind = "low_gravity"
        timed_ped = ped
        timed_remaining = duration
        timed_total = duration
        return duration
    end
    return nil
end

local function launch_player(speed: number): string
    local ped = player_ped()
    if ped == nil then
        return "Player ped unavailable"
    end
    local ok = pcall(vise.native.call, "ENTITY::SET_ENTITY_VELOCITY", "h,v3->", ped, 0.0, 0.0, speed)
    return if ok then string.format("Sky launch: upward force %.0f", speed) else "Launch effect unavailable"
end

local function explosion_ahead(distance: number, scale: number): string
    local ped = player_ped()
    if ped == nil then
        return "Player ped unavailable"
    end
    local ok, x, y, z = pcall(vise.native.call,
        "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", ped, 0.0, distance, 0.0)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return "Could not place the blast"
    end
    local exploded = pcall(vise.native.call, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->",
        x, y, z, 0, scale, true, false, 0.35)
    return if exploded then string.format("Blast ahead: %.1f power", scale) else "Explosion unavailable"
end

local function set_wanted(level: number): string
    local ped = player_ped()
    if ped ~= nil and Helpers.set_wanted_level(ped, level) then
        return string.format("Wanted level set to %d", level)
    end
    return "Wanted-level effect unavailable"
end

local function shift_clock(hours: number): string
    local ok, current_hour, minute = Helpers.get_clock()
    if ok and Helpers.set_clock((current_hour + hours) % 24, minute, 0, false) then
        return string.format("Game clock advanced %d hours", hours)
    end
    return "Clock effect unavailable"
end

local function clear_wanted(): string
    local ped = player_ped()
    if ped ~= nil and Helpers.clear_wanted_level(ped) then
        return "Police lost your trail"
    end
    return "Wanted-level reset unavailable"
end

type Effect = { name: string, run: () -> number?, cleanup: string? }
local EFFECTS: { Effect } = {}

local function add_effect(name: string, run: () -> number?, cleanup: string?)
    table.insert(EFFECTS, { name = name, run = run, cleanup = cleanup })
end

local function build_effects()
    local cash_amounts = { 25, 50, 75, 100, 150, 200, 250, 350, 500, 1000 }
    for _, raw_amount in ipairs(cash_amounts) do
        local amount = raw_amount
        add_effect(string.format("Cash drop: $%d", amount), function()
            add_cash(amount)
            return nil
        end, nil)
    end

    local bank_amounts = { 25, 50, 75, 100, 150, 200, 250, 350, 500, 1000 }
    for _, raw_amount in ipairs(bank_amounts) do
        local amount = raw_amount
        add_effect(string.format("Bank credit: $%d", amount), function()
            add_bank_credit(amount)
            return nil
        end, nil)
    end

    local heal_values = { 0.25, 0.40, 0.55, 0.70, 0.85, 1.0 }
    for _, raw_fraction in ipairs(heal_values) do
        local fraction = raw_fraction
        add_effect(string.format("Health boost: %d%%", math.floor(fraction * 100)), function()
            notice(heal_fraction(fraction))
            return nil
        end, nil)
    end

    for value = 5, 40, 5 do
        local armour = value
        add_effect(string.format("Armour boost: %d", armour), function()
            notice(armour_effect(armour))
            return nil
        end, nil)
    end

    local speeds = { 25, 30, 35, 40, 45, 50, 55, 60 }
    for _, raw_speed in ipairs(speeds) do
        local speed = raw_speed
        add_effect(string.format("Turbo burst: %.0f", speed), function()
            notice(vehicle_speed(speed))
            return nil
        end, nil)
    end

    for i = 1, 8 do
        local scale = 0.20 + i * 0.08
        local duration = 6 + i * 2
        add_effect(string.format("Slow motion %.2fx (%ds)", scale, duration), function()
            return set_slow_motion(scale, duration)
        end, "slow_motion")
    end

    local weather_names = { "RAIN", "THUNDER", "FOG", "SUN", "WIND" }
    for _, weather_name in ipairs(weather_names) do
        local weather = weather_name
        for _, duration in ipairs({ 12, 20 }) do
            local seconds = duration
            add_effect(string.format("Weather: %s (%ds)", weather, seconds), function()
                return set_weather(weather, seconds)
            end, "weather")
        end
    end

    for duration = 6, 24, 2 do
        local seconds = duration
        add_effect(string.format("Low gravity (%ds)", seconds), function()
            return set_low_gravity(seconds)
        end, "low_gravity")
    end

    local launch_speeds = { 8, 10, 12, 14, 16, 18, 20, 22 }
    for _, raw_speed in ipairs(launch_speeds) do
        local speed = raw_speed
        add_effect(string.format("Sky launch: %.0f", speed), function()
            notice(launch_player(speed))
            return nil
        end, nil)
    end

    local distances = { 14, 18, 22, 26, 30 }
    local blast_scales = { 0.35, 0.65 }
    for _, raw_distance in ipairs(distances) do
        local distance = raw_distance
        for _, raw_scale in ipairs(blast_scales) do
            local scale = raw_scale
            add_effect(string.format("Blast ahead: %dm / %.2f", distance, scale), function()
                notice(explosion_ahead(distance, scale))
                return nil
            end, nil)
        end
    end

    for level = 1, 6 do
        local wanted = level
        add_effect(string.format("Wanted level: %d star(s)", wanted), function()
            notice(set_wanted(wanted))
            return nil
        end, nil)
    end

    for hours = 1, 8 do
        local shift = hours
        add_effect(string.format("Clock shift: +%d hour(s)", shift), function()
            notice(shift_clock(shift))
            return nil
        end, nil)
    end

    -- 100 additional event variants across ten effect families.
    for _, raw_amount in ipairs({ 1250, 1500, 2000, 2500, 3000, 4000, 5000, 6500, 8000, 10000 }) do
        local amount = raw_amount
        add_effect(string.format("Cash bonus: $%d", amount), function()
            add_cash(amount)
            return nil
        end, nil)
    end

    for _, raw_amount in ipairs({ 1250, 1500, 2000, 2500, 3000, 4000, 5000, 6500, 8000, 10000 }) do
        local amount = raw_amount
        add_effect(string.format("Bank bonus: $%d", amount), function()
            add_bank_credit(amount)
            return nil
        end, nil)
    end

    for _, raw_fraction in ipairs({ 0.10, 0.20, 0.30, 0.45, 0.50, 0.60, 0.65, 0.75, 0.90, 0.95 }) do
        local fraction = raw_fraction
        add_effect(string.format("Health boost: %d%%", math.floor(fraction * 100)), function()
            notice(heal_fraction(fraction))
            return nil
        end, nil)
    end

    for armour = 45, 90, 5 do
        local value = armour
        add_effect(string.format("Armour boost: %d", value), function()
            notice(armour_effect(value))
            return nil
        end, nil)
    end

    for speed = 65, 110, 5 do
        local value = speed
        add_effect(string.format("Turbo burst: %.0f", value), function()
            notice(vehicle_speed(value))
            return nil
        end, nil)
    end

    for i = 1, 10 do
        local scale = i / 10
        local duration = 5 + i
        add_effect(string.format("Slow motion %.2fx (%ds)", scale, duration), function()
            return set_slow_motion(scale, duration)
        end, "slow_motion")
    end

    for _, weather_name in ipairs(weather_names) do
        local weather = weather_name
        for _, duration in ipairs({ 8, 16 }) do
            local seconds = duration
            add_effect(string.format("Weather: %s (%ds)", weather, seconds), function()
                return set_weather(weather, seconds)
            end, "weather")
        end
    end

    for duration = 5, 23, 2 do
        local seconds = duration
        add_effect(string.format("Low gravity (%ds)", seconds), function()
            return set_low_gravity(seconds)
        end, "low_gravity")
    end

    for speed = 24, 42, 2 do
        local value = speed
        add_effect(string.format("Sky launch: %.0f", value), function()
            notice(launch_player(value))
            return nil
        end, nil)
    end

    for _, raw_distance in ipairs(distances) do
        local distance = raw_distance
        for _, raw_scale in ipairs({ 0.20, 0.80 }) do
            local scale = raw_scale
            add_effect(string.format("Blast ahead: %dm / %.2f", distance, scale), function()
                notice(explosion_ahead(distance, scale))
                return nil
            end, nil)
        end
    end


    add_effect("Clear wanted level", function()
        notice(clear_wanted())
        return nil
    end, nil)
    add_effect("Repair current vehicle", function()
        notice(vehicle_repair())
        return nil
    end, nil)
    add_effect("Spawn a Banshee nearby", function()
        notice(spawn_vehicle())
        return nil
    end, nil)
end

local function restore_timed_effect(reason: string)
    if timed_kind == "slow_motion" then
        Helpers.set_time_scale(1.0)
    elseif timed_kind == "weather" then
        Helpers.set_weather(nil)
    elseif timed_kind == "low_gravity" then
        local ped = if timed_ped ~= nil and vise.native.handle_valid(timed_ped) then timed_ped else player_ped()
        if ped ~= nil then
            pcall(vise.native.call, "ENTITY::SET_ENTITY_HAS_GRAVITY", "h,b->", ped, true)
        end
    end
    if timed_kind ~= nil then
        log("ended " .. timed_kind .. " (" .. reason .. ")")
    end
    timed_kind = nil
    timed_name = ""
    timed_remaining = 0.0
    timed_total = 0.0
    timed_ped = nil
end

local function trigger_random_effect()
    if not vise.native.available() then
        notice("Game natives are unavailable")
        return
    end
    if timed_kind ~= nil then
        restore_timed_effect("replaced by a new effect")
    end
    if #EFFECTS == 0 then
        notice("No chaos effects are loaded")
        return
    end

    local effect = EFFECTS[random_index(#EFFECTS)]
    effects_triggered += 1
    local ok, duration = pcall(effect.run)
    if not ok then
        log("effect failed: " .. effect.name .. " / " .. tostring(duration))
        notice("Effect failed: " .. effect.name)
    elseif type(duration) == "number" and duration > 0.0 then
        timed_kind = effect.cleanup
        timed_name = effect.name
        timed_remaining = duration
        timed_total = duration
        notice(effect.name .. " started")
        log("started timed effect " .. effect.name)
    else
        log("effect #" .. tostring(effects_triggered) .. ": " .. effect.name)
    end
end

local function toggle_enabled()
    enabled = not enabled
    if not enabled then
        restore_timed_effect("chaos disabled")
        notice("Chaos mode disabled")
    else
        until_next = INTERVAL_SECONDS
        notice("Chaos mode enabled; first effect in 10 seconds")
    end
    log("enabled=" .. tostring(enabled))
end

build_effects()
log(string.format("loaded;press E to enable/disable; interval=10s", #EFFECTS))
notice(string.format("Chaos mode ready: Press E to turn it on.", #EFFECTS))

vise.on_tick(function(dt: number)
    local step = if dt > 0.0 then dt else 0.0
    if vise.input.just_pressed("E") then
        toggle_enabled()
    end

    if timed_kind ~= nil then
        timed_remaining -= step
        if timed_remaining <= 0.0 then
            restore_timed_effect("timer ended")
            notice("Timed chaos effect ended")
        end
    end

    if enabled then
        until_next -= step
        if until_next <= 0.0 then
            trigger_random_effect()
            until_next = INTERVAL_SECONDS
        end
    end

    if vehicle_task ~= nil then
        local status, vehicle = vehicle_task:poll(dt)
        if status == "ready" and vehicle ~= nil then
            vehicle_task = nil
            notice("Banshee delivered nearby!")
        elseif status == "failed" or status == "timeout" or status == "released" then
            vehicle_task = nil
            notice("Banshee delivery failed")
        end
    end
end)

vise.ui.on_hud(function()
    local viewport_w, _viewport_h = vise.ui.viewport_size()

    local top_w, top_h = 430, 48
    local top_x, top_y = math.max(12, (viewport_w - top_w) * 0.5), 24
    vise.ui.draw_rect(top_x, top_y, top_w, top_h, 0.035, 0.045, 0.075, 0.88, 8.0)
    vise.ui.draw_rect(top_x, top_y, top_w, 3, 0.12, 0.78, 0.95, 0.96, 2.0)

    if enabled then
        local seconds = math.max(0, math.ceil(until_next))
        vise.ui.draw_text(top_x + 14, top_y + 7,
            string.format("GTA VI CHAOS  |  NEXT EFFECT IN %02d | Dev:CutterKnight", seconds), 0.80, 0.94, 1.0, 1.0)
        local bar_x, bar_y = top_x + 14, top_y + 29
        local bar_w, bar_h = top_w - 28, 8
        local ratio = math.max(0.0, math.min(1.0, until_next / INTERVAL_SECONDS))
        vise.ui.draw_rect(bar_x, bar_y, bar_w, bar_h, 0.12, 0.16, 0.22, 0.96, 4.0)
        if ratio > 0.0 then
            vise.ui.draw_rect(bar_x, bar_y, bar_w * ratio, bar_h, 0.10, 0.78, 0.98, 1.0, 4.0)
        end
    else
        vise.ui.draw_text(top_x + 14, top_y + 7,
            "GTA VI CHAOS  |  OFF  |  PRESS E TO START | Dev : CutterKnight", 0.70, 0.76, 0.84, 1.0)
        vise.ui.draw_rect(top_x + 14, top_y + 29, top_w - 28, 8, 0.12, 0.16, 0.22, 0.96, 4.0)
    end

    if timed_kind ~= nil and timed_remaining > 0.0 then
        local card_w, card_h = 256, 82
        local card_x, card_y = math.max(12, viewport_w - card_w - 24), 190
        local ratio = math.max(0.0, math.min(1.0, timed_remaining / math.max(0.01, timed_total)))
        vise.ui.draw_rect(card_x, card_y, card_w, card_h, 0.035, 0.045, 0.075, 0.90, 8.0)
        vise.ui.draw_rect(card_x, card_y, 4, card_h, 0.98, 0.55, 0.18, 0.96, 2.0)
        vise.ui.draw_text(card_x + 14, card_y + 10, "ACTIVE CHAOS EFFECT", 1.0, 0.72, 0.35, 1.0)
        vise.ui.draw_text(card_x + 14, card_y + 32, timed_name, 0.92, 0.96, 1.0, 1.0)
        vise.ui.draw_text(card_x + 14, card_y + 53,
            string.format("ENDS IN %02d SEC", math.max(0, math.ceil(timed_remaining))), 0.76, 0.82, 0.90, 1.0)
        local effect_bar_x, effect_bar_y = card_x + 14, card_y + 72
        local effect_bar_w = card_w - 28
        vise.ui.draw_rect(effect_bar_x, effect_bar_y, effect_bar_w, 5, 0.12, 0.16, 0.22, 0.96, 2.0)
        if ratio > 0.0 then
            vise.ui.draw_rect(effect_bar_x, effect_bar_y, effect_bar_w * ratio, 5, 1.0, 0.48, 0.14, 1.0, 2.0)
        end
    end
end)

vise.on_unload(function(reason: string)
    if reason ~= "shutdown" then
        restore_timed_effect("script unloaded")
        if vehicle_task ~= nil then
            vehicle_task:release()
            vehicle_task = nil
        end
    end
end)

