local C = Config
local reservations, active, seen, cooldown, throttle, readyAt = {}, {}, {}, {}, {}, {}
local serial = 0

local function message(src, text)
    TriggerClientEvent('divinegyro:notice', src, text)
end

local function identity(src)
    return GetPlayerIdentifierByType(src, 'license') or GetPlayerIdentifier(src, 0) or ('session-' .. src)
end

local function eligible(src, now)
    if not IsPlayerAceAllowed(src, C.ace) then return false, 'Permission denied: ' .. C.ace end
    local left = (cooldown[identity(src)] or 0) - now
    if left > 0 then return false, ('The orb is cooling down: %ds.'):format(math.ceil(left / 1000)) end
    local ped = GetPlayerPed(src)
    if ped == 0 or GetEntityHealth(ped) <= 0 or GetVehiclePedIsIn(ped, false) ~= 0 then
        return false, 'Equip the orb on foot.'
    end
    if active[GetPlayerRoutingBucket(src)] then return false, 'A gyroscope is already active here.' end
    return true
end

local function consume(src)
    if not C.inventory.enabled then return true end
    if GetResourceState('ox_inventory') ~= 'started' then return false end
    local ok, removed = pcall(function()
        return exports.ox_inventory:RemoveItem(src, C.inventory.item, C.inventory.count)
    end)
    return ok and removed == true
end

local function arm(src)
    src = tonumber(src)
    if not src or src < 1 or not GetPlayerName(src) then return false end
    local now = GetGameTimer()
    if (throttle[src] or 0) > now then return false end
    throttle[src] = now + C.commandDelay
    local ok, reason = eligible(src, now)
    if not ok then message(src, reason) return false end
    if reservations[src] then message(src, 'The orb is already equipped.') return false end
    serial = serial + 1
    local id = ('%d:%d:%d'):format(now, src, serial)
    reservations[src] = { id = id, bucket = GetPlayerRoutingBucket(src), expires = now + C.equipLimit }
    TriggerClientEvent('divinegyro:equip', src, id)
    return true
end

RegisterCommand(C.command, function(src) arm(src) end, false)
exports('EquipOrb', arm)

local function checkedPlan(src, raw)
    if type(raw) ~= 'table' then return end
    local c, p = C.throw, {}
    for _, field in ipairs({ 'x', 'y', 'z', 'yaw', 'pitch', 'first', 'second' }) do
        local v = raw[field]
        if type(v) ~= 'number' or v ~= v or math.abs(v) > 20000 then return end
        p[field] = v + 0.0
    end
    if p.pitch < c.minPitch or p.pitch > c.maxPitch or math.abs(p.yaw) > 360 then return end
    if p.first <= 0 or p.second <= 0 or p.first > c.maxLegSeconds or p.second > c.maxLegSeconds then return end
    local pos = GetEntityCoords(GetPlayerPed(src))
    if #(vector3(p.x, p.y, p.z) - pos) > c.maxOriginError then return end
    local at, rebound, vz = GyroTrajectory(p)
    if p.first * c.gravity <= vz or p.second * c.gravity <= rebound then return end
    local a, b = at(1, p.first), at(2, p.second)
    if math.abs(pos.z - a.z) > 5.0 or math.abs(a.z - b.z) > 3.0 or #(pos - b) > 37.0 then return end
    return p
end

local function sync(src, now)
    local event = active[GetPlayerRoutingBucket(src)]
    if event and not event.start then event = nil end
    local id = event and event.id or nil
    if seen[src] == id then return end
    if seen[src] then TriggerClientEvent('divinegyro:stop', src, seen[src]) end
    seen[src] = id
    if not event then return end
    local delay = GyroClamp(GetPlayerPing(src), 0, 900) // 2
    TriggerClientEvent('divinegyro:play', src, id, event.owner, event.plan, now - event.start + delay)
end

RegisterNetEvent('divinegyro:cancel', function(id)
    local src = source
    if reservations[src] and reservations[src].id == id then reservations[src] = nil end
end)

RegisterNetEvent('divinegyro:launch', function(id, raw)
    local src, now = source, GetGameTimer()
    local pending = reservations[src]
    if not pending or pending.id ~= id then return end
    reservations[src] = nil
    local bucket = pending.bucket
    local function reject(text)
        TriggerClientEvent('divinegyro:stop', src, id)
        message(src, text)
    end
    if now >= pending.expires or GetPlayerRoutingBucket(src) ~= bucket then
        return reject('Throw expired. Equip the orb again.')
    end
    local ok, reason = eligible(src, now)
    if not ok then return reject(reason) end
    local plan = checkedPlan(src, raw)
    if not plan then return reject('Invalid path. Stand still on an open street.') end

    -- Lock this instance before calling an optional inventory export that can yield.
    local event = { id = id, owner = src, plan = plan }
    active[bucket] = event
    local key = identity(src)
    if not consume(src) then
        active[bucket] = nil
        return reject('The required inventory item is unavailable.')
    end
    now = GetGameTimer()
    cooldown[key] = now + C.cooldown
    event.start = now + C.launchLead
    event.finish = event.start + GyroClock(plan).done
    for _, player in ipairs(GetPlayers()) do sync(tonumber(player), now) end
end)

RegisterNetEvent('divinegyro:ready', function()
    local src, now = source, GetGameTimer()
    if (readyAt[src] or 0) > now then return end
    readyAt[src], seen[src] = now + 3000, nil
    sync(src, now)
end)

AddEventHandler('playerDropped', function()
    local src = source
    reservations[src], throttle[src], readyAt[src], seen[src] = nil, nil, nil, nil
end)

CreateThread(function()
    while true do
        local now = GetGameTimer()
        for key, expiry in pairs(cooldown) do if expiry <= now then cooldown[key] = nil end end
        for src, pending in pairs(reservations) do
            if now >= pending.expires or GetPlayerRoutingBucket(src) ~= pending.bucket then
                reservations[src] = nil
                TriggerClientEvent('divinegyro:stop', src, pending.id)
            end
        end
        for bucket, event in pairs(active) do
            if event.finish and now >= event.finish then active[bucket] = nil end
        end
        if next(active) or next(seen) then
            for _, player in ipairs(GetPlayers()) do sync(tonumber(player), now) end
        end
        Wait(350)
    end
end)