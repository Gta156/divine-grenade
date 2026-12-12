local C, T, R, H, W, E = Config, Config.timings, Config.ring, Config.halo, Config.wave, Config.effects
local F = C.throw
local pi, sin, cos, abs, tau = math.pi, math.sin, math.cos, math.abs, math.pi * 2.0
local up = vector3(0, 0, 1)
local east, north = vector3(1, 0, 0), vector3(0, 1, 0)
local current
local flashEnabled = GetResourceKvpInt('divinegyro_no_flash') ~= 1
local hashes = {}
for key, name in pairs(C.models) do hashes[key] = GetHashKey(name) end

local function elapsed(s)
    return ((GetGameTimer() - s.start + 0x80000000) & 0xffffffff) - 0x80000000
end

local function fraction(ms, duration)
    return GyroClamp(ms / duration, 0, 1)
end

local function ease(f)
    return f * f * (3 - 2 * f)
end

local function notice(text)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandThefeedPostTicker(false, false)
end

RegisterNetEvent('divinegyro:notice', function(text)
    if source == 65535 then notice(text) end
end)

RegisterCommand(C.flashCommand, function()
    flashEnabled = not flashEnabled
    SetResourceKvpInt('divinegyro_no_flash', flashEnabled and 0 or 1)
    notice(flashEnabled and 'Gyroscope impact flash enabled.' or 'Gyroscope impact flash disabled.')
end, false)

local function loadAssets(s)
    local begin = elapsed(s)
    s.requested = true
    for key, hash in pairs(hashes) do
        if not IsModelInCdimage(hash) or not IsModelValid(hash) then
            error('Unregistered drawable: ' .. C.models[key] .. '. Check stream and divine_gyro.ytyp.')
        end
        RequestModel(hash)
    end
    RequestAnimDict(F.dict)
    RequestNamedPtfxAsset(E.dict)
    while current == s do
        local ready = HasAnimDictLoaded(F.dict) and HasNamedPtfxAssetLoaded(E.dict)
        for _, hash in pairs(hashes) do
            if not HasModelLoaded(hash) then ready = false end
        end
        if ready then return true end
        if elapsed(s) - begin > C.assetTimeout then error('Gyroscope streaming timed out') end
        Wait(0)
    end
    return false
end

local function object(s, key, model, p)
    local entity = s.props[key]
    if entity and DoesEntityExist(entity) then return entity end
    entity = CreateObjectNoOffset(hashes[model], p.x, p.y, p.z, false, false, false)
    if entity == 0 then error('Could not create ' .. C.models[model]) end
    s.props[key] = entity
    SetEntityAsMissionEntity(entity, true, false)
    -- The two contact times come from world probes, not independent client physics.
    SetEntityCollision(entity, false, false)
    FreezeEntityPosition(entity, true)
    SetEntityLodDist(entity, math.floor(C.visibleRange + W.radius))
    return entity
end

local function drop(s, key)
    local e = s.props[key]
    if e and DoesEntityExist(e) then DeleteEntity(e) end
    s.props[key] = nil
end

local function axes(x, y, z)
    local cx, sx, cy, sy, cz, sz = cos(x), sin(x), cos(y), sin(y), cos(z), sin(z)
    return vector3(cz * cy, sz * cy, -sy),
        vector3(cz * sy * sx - sz * cx, sz * sy * sx + cz * cx, cy * sx),
        vector3(cz * sy * cx + sz * sx, sz * sy * cx - cz * sx, cy * cx)
end

-- GTA takes forward, right, up, translation. Preserve the scale every frame.
local function matrix(e, p, right, forward, normal, scale, zScale)
    local h = zScale or scale
    SetEntityMatrix(e, forward.x * scale, forward.y * scale, forward.z * scale,
        right.x * scale, right.y * scale, right.z * scale,
        normal.x * h, normal.y * h, normal.z * h, p.x, p.y, p.z)
end

local function pose(e, p, angle, scale, zScale)
    local a, b = cos(angle), sin(angle)
    matrix(e, p, vector3(a, b, 0), vector3(-b, a, 0), up, scale or 1.0, zScale)
end

local function light(p, radius, power)
    DrawLightWithRange(p.x, p.y, p.z, 255, 209, 125, radius + 0.0, power + 0.0)
end

local function particle(name, p, scale)
    UseParticleFxAsset(E.dict)
    StartParticleFxNonLoopedAtCoord(name, p.x, p.y, p.z, 0.0, 0.0, 0.0, scale, false, false, false)
end

local function gameQuiet(s, enabled)
    if enabled and not s.scenes then
        s.scenes = {}
        for _, name in ipairs(C.audio.scenes) do
            if not IsAudioSceneActive(name) and StartAudioScene(name) then s.scenes[#s.scenes + 1] = name end
        end
        for _, flag in ipairs(C.audio.flags) do SetAudioFlag(flag, true) end
    elseif not enabled and s.scenes then
        for _, name in ipairs(s.scenes) do StopAudioScene(name) end
        for _, flag in ipairs(C.audio.flags) do SetAudioFlag(flag, false) end
        s.scenes = nil
    end
    if enabled then
        -- Pause-menu mix, limited to this frame. Voice and other resources own separate buses.
        Citizen.InvokeNative(0x12561FCBB62D5B9C, 3)
    end
end

local function clearFlash(s)
    if s.grade and GetTimecycleModifierIndex() == s.grade then ClearTimecycleModifier() end
    s.grade = nil
end

local function controls(s, age, distance)
    local q = s.cue
    local quiet = age >= q.quiet and age < q.beam
    gameQuiet(s, quiet and distance < C.audio.far)
    if quiet and not s.flashed and flashEnabled and distance <= E.impactRange then
        s.flashed, s.frames = true, T.flashFrames
        SendNUIMessage({ type = 'impact', id = s.id, frames = T.flashFrames })
        if GetTimecycleModifierIndex() == -1 then
            SetTimecycleModifier(E.timecycle)
            s.grade = GetTimecycleModifierIndex()
            SetTimecycleModifierStrength(1.0)
        end
    end
    if s.frames and s.frames > 0 and quiet then
        s.frames = s.frames - 1
    elseif s.grade then
        clearFlash(s)
    end
    if not s.mixAt or age >= s.mixAt then
        s.mixAt = age + T.mixRefresh
        SendNUIMessage({ type = 'distance', id = s.id, distance = distance })
    end
end

local function owns(v)
    return DoesEntityExist(v) and (not NetworkGetEntityIsNetworked(v) or NetworkHasControlOfEntity(v))
end

local function restoreCars(s)
    for v, car in pairs(s.floating) do
        if owns(v) and GetEntityModel(v) == car.model then
            SetEntityRotation(v, car.rot.x, car.rot.y, car.rot.z, 2, true)
            SetEntityVelocity(v, car.velocity.x, car.velocity.y, car.velocity.z)
        end
    end
    s.floating = {}
end

local function releaseTags(s)
    for v in pairs(s.pushed) do
        if owns(v) and NetworkGetEntityIsNetworked(v) then
            local state = Entity(v).state
            if state.divineGyroWave == s.id then state:set('divineGyroWave', nil, true) end
        end
    end
    s.pushed = {}
end

local function cleanup(s)
    if s.closed then return end
    s.closed = true
    if current == s then current = nil end
    if s.equip then TriggerServerEvent('divinegyro:cancel', s.id) end
    gameQuiet(s, false)
    clearFlash(s)
    if s.shaking then StopGameplayCamShaking(true) end
    if s.audio then SendNUIMessage({ type = 'stop', id = s.id }) end
    if s.animated and IsEntityPlayingAnim(PlayerPedId(), F.dict, F.clip, 3) then
        StopAnimTask(PlayerPedId(), F.dict, F.clip, 2.0)
    end
    for _, handle in ipairs(s.smoke) do
        if DoesParticleFxLoopedExist(handle) then
            StopParticleFxLooped(handle, false)
            RemoveParticleFx(handle, false)
        end
    end
    restoreCars(s)
    releaseTags(s)
    for key in pairs(s.props) do drop(s, key) end
    if s.requested then
        for _, hash in pairs(hashes) do SetModelAsNoLongerNeeded(hash) end
        RemoveAnimDict(F.dict)
        RemoveNamedPtfxAsset(E.dict)
    end
end

local function run(s, callback)
    if current then cleanup(current) end
    s.props, s.smoke, s.floating, s.pushed = {}, {}, {}, {}
    current = s
    CreateThread(function()
        if current ~= s then return end
        local ok, reason = xpcall(function() callback(s) end, debug.traceback)
        if not ok then
            print('[divine_gyro_grenade] ' .. tostring(reason))
            notice('Gyroscope unavailable. Check the F8 console and streamed models.')
        end
        if current == s then cleanup(s) end
    end)
end

-- Sweep the underside of the ball over a short parabolic polyline. Queue probes
-- in small batches and consume them in order, even if the GPU finishes out of order.
local function contact(s, path, leg, ped)
    local a, begin = 0.008, elapsed(s)
    while current == s and a < F.maxLegSeconds do
        local probes = {}
        for _ = 1, 6 do
            if a >= F.maxLegSeconds then break end
            local b = math.min(a + F.stepSeconds, F.maxLegSeconds)
            local p = path(leg, a) - up * F.radius
            local q = path(leg, b) - up * F.radius
            local handle = StartShapeTestLosProbe(p.x, p.y, p.z, q.x, q.y, q.z, 17, ped, 7)
            probes[#probes + 1] = { handle = handle, a = a, b = b, p = p, q = q }
            a = b
        end
        local found, bad = nil, false
        for _, probe in ipairs(probes) do
            local status, hit, pt, normal
            repeat
                status, hit, pt, normal = GetShapeTestResult(probe.handle)
                if status == 1 then Wait(0) end
                if elapsed(s) - begin > F.probeTimeout or current ~= s then return end
            until status ~= 1
            if status == 0 then bad = true end
            if not found and (hit == 1 or hit == true) then
                if normal.z < F.minNormalZ or probe.q.z >= probe.p.z then bad = true end
                local f = #(pt - probe.p) / #(probe.q - probe.p)
                found = probe.a + (probe.b - probe.a) * GyroClamp(f, 0, 1)
            end
        end
        if bad then return end
        if found then return found end
    end
end

local function makePlan(s, ped)
    local aim = GetGameplayCamRot(2)
    local yaw = math.rad(aim.z)
    local pos = GetEntityCoords(ped) + vector3(-sin(yaw), cos(yaw), 0) * F.launchAhead + up * F.launchHeight
    local p = { x = pos.x, y = pos.y, z = pos.z, yaw = aim.z,
        pitch = GyroClamp(aim.x, F.minPitch, F.maxPitch), first = 0.0, second = 0.0 }
    p.first = contact(s, GyroTrajectory(p), 1, ped)
    if not p.first then return end
    p.second = contact(s, GyroTrajectory(p), 2, ped)
    if p.second then return p end
end

local function hand(s, ped, ms, fallback)
    local p = fallback
    if ped and DoesEntityExist(ped) then p = GetPedBoneCoords(ped, F.handBone, 0.083, 0.025, -0.018) end
    if fallback then p = p + (fallback - p) * ease(fraction(ms - F.windup + 97, 97)) end
    local a = math.rad(s.plan and s.plan.yaw or GetEntityHeading(ped))
    pose(object(s, 'orb', 'orb', p), p, a)
    local pull = fraction(ms - F.pinPull, F.pinTravel)
    if pull >= 1 then drop(s, 'pin') return end
    local pin = p + up * (F.pinZ + 0.132 * pull) - vector3(cos(a), sin(a), 0) * (0.23 * pull * pull)
    pose(object(s, 'pin', 'pin', pin), pin, a + 4.0 * pull, 1 - fraction(pull - 0.74, 0.26) * 0.98)
end

local function holdInputs()
    DisablePlayerFiring(PlayerId(), true)
    DisableControlAction(0, 24, true)
    DisableControlAction(0, 25, true)
    DisableControlAction(0, 140, true)
end

local function equip(s)
    if not loadAssets(s) then return end
    local ped = PlayerPedId()
    while current == s and elapsed(s) < C.equipLimit do
        if PlayerPedId() ~= ped or IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then return end
        holdInputs()
        hand(s, ped, 0)
        if not s.pending then
            BeginTextCommandDisplayHelp('STRING')
            AddTextComponentSubstringPlayerName('~INPUT_ATTACK~ Throw the orb    ~INPUT_FRONTEND_CANCEL~ Cancel')
            EndTextCommandDisplayHelp(0, false, false, -1)
            if IsControlJustPressed(0, 202) then return end
            if IsDisabledControlJustPressed(0, 24) then
                s.pending = true
                CreateThread(function()
                    local ok, plan = pcall(makePlan, s, ped)
                    if current ~= s then return end
                    if ok and plan then
                        TriggerServerEvent('divinegyro:launch', s.id, plan)
                    else
                        if not ok then print('[divine_gyro_grenade] ' .. tostring(plan)) end
                        s.pending = false
                        notice('No clear two-bounce path. Aim at an open street.')
                    end
                end)
            end
        end
        Wait(0)
    end
end

local function airborne(s, age)
    local q = s.cue
    if age < q.throw then
        local id = GetPlayerFromServerId(s.owner)
        local ped = id ~= -1 and GetPlayerPed(id) or nil
        if id == PlayerId() then holdInputs() end
        if id == PlayerId() and not s.animated and age >= q.throw - F.animLead then
            s.animated = true
            TaskPlayAnim(ped, F.dict, F.clip, 6.0, -6.0, F.animLead + 640, 48, 0.0, false, false, false)
        end
        hand(s, ped, age, s.at(1, 0))
        return
    end
    drop(s, 'pin')
    local p
    if age < q.first then
        p = s.at(1, (age - q.throw) * .001)
    elseif age < q.second then
        p = s.at(2, (age - q.first) * .001)
    else
        local hop = fraction(age - q.second, F.recoilMs)
        local h = ease(fraction(age - q.rise, T.rise))
        local z = F.radius + 4 * hop * (1 - hop) * F.bounceRecoil + (R.height - F.radius) * h
        p = s.base + up * z
        light(p, 3.0 + h * 11, 0.9 + 3.2 * h)
    end
    local e = object(s, 'orb', 'orb', p)
    local right, forward, normal = axes(age * .014, age * .005, age * .007)
    matrix(e, p, right, forward, normal, 1.0)
end

local function ringPhase(s, age, distance)
    local q = s.cue
    local time = math.min(age, q.snap)
    local sec = (time - q.open) * 0.001
    local charge = fraction(time - q.halo, T.charge)
    -- Integrate angular speed analytically so phase does not depend on frame rate.
    local turn = R.slow * sec + (R.fast - R.slow) * T.charge * 0.001 * charge ^ (R.exponent + 1) / (R.exponent + 1)
    local moving = 1 - ease(fraction(age - q.snap, T.snap))
    local center = s.focus + up * (R.bob * sin(R.bobRate * sec) * moving)
    pose(object(s, 'orb', 'orb', center), center, turn)
    for i = 1, R.count do
        local f = fraction(time - q.open - (i - 1) * T.stagger, T.bloom)
        if f > 0 then
            local sign = i % 2 == 0 and 1 or -1
            local start = R.stepAngle * i
            local angle = sign * turn * (1 + R.speedSpread * (i - 1))
            local x = ((start + angle * R.spinX + pi) % tau - pi) * moving
            local y = ((start * 0.57 - angle * R.spinY + pi) % tau - pi) * moving
            local z = start + angle * R.spinZ
            local right, forward, normal = axes(x, y, z)
            local radius = R.minRadius + (R.maxRadius - R.minRadius) * (i - 1) / (R.count - 1)
            local scale = math.max(.002, radius * (1 - (1 - f) ^ 3))
            local tier = 'tier' .. math.min(3, 1 + (i - 1) * 3 // R.count)
            local ring = object(s, 'ring' .. i, tier, center)
            matrix(ring, center, right, forward, normal, scale)
            for side = -1, 1, 2 do
                local key = 'gear' .. i .. ':' .. side
                if distance < C.detailRange then
                    local a = side * angle * R.cogRatio
                    local p = center + (right + normal * R.cogZ) * (side * scale)
                    local gx = right * cos(a) + forward * sin(a)
                    local gy = forward * cos(a) - right * sin(a)
                    matrix(object(s, key, 'gear', p), p, gx, gy, normal, scale)
                elseif s.props[key] then drop(s, key) end
            end
        end
    end
    light(center, R.maxRadius * 2.6, 4.6 + 9 * charge)
    if age >= q.halo then
        local reveal = ease(fraction(age - q.halo, T.haloOpen))
        local p = s.base + up * H.clearance
        local a = -(time - q.halo) * .001 * H.spin - (1 - reveal) * pi
        pose(object(s, 'halo', 'halo', p), p, a, math.max(.002, reveal * H.radius / 15.25), 1.0)
        light(p + up, 2 * H.radius, 6.4 * reveal)
    end
end

local function endRings(s)
    drop(s, 'orb')
    drop(s, 'halo')
    drop(s, 'pin')
    for i = 1, R.count do
        drop(s, 'ring' .. i)
        drop(s, 'gear' .. i .. ':1')
        drop(s, 'gear' .. i .. ':-1')
    end
end

local function launchCar(s, v, delta, d)
    if s.pushed[v] or not owns(v) or IsEntityPositionFrozen(v) then return end
    s.pushed[v] = true
    -- A short-lived entity tag prevents a second impulse on ownership migration.
    if NetworkGetEntityIsNetworked(v) then
        local state = Entity(v).state
        if state.divineGyroWave == s.id then return end
        state:set('divineGyroWave', s.id, true)
    end
    local norm = math.sqrt(delta.x * delta.x + delta.y * delta.y)
    local dir = norm < .01 and east or vector3(delta.x / norm, delta.y / norm, 0)
    local strength = W.edgePower + (1 - W.edgePower) * (1 - d / W.radius) ^ 1.3
    local kick = (dir * W.force + up * W.lift) * strength
    ApplyForceToEntity(v, 1, kick.x, kick.y, kick.z, 0.38, -0.24, 0.61, 0, false, true, true, false, true)
    local spin = W.flip * strength
    Citizen.InvokeNative(0x8339643499D1222E, v, dir.y * spin, -dir.x * spin, spin * .28)
end

local function vehicles(s, age)
    local q, ms = s.cue, age - s.cue.impact
    if ms > T.wave + W.hitGrace then
        if next(s.pushed) then releaseTags(s) end
        if next(s.floating) then restoreCars(s) end
        return
    end
    local duringLift = age >= q.halo and ms < 0
    if not duringLift and ms < 0 then return end
    local radius = duringLift and H.radius * ease(fraction(age - q.halo, T.haloOpen)) or GyroWaveRadius(ms)
    if ms >= 0 and not s.freed then
        s.freed, s.floating, s.scanAt = true, {}, age
    end
    if not s.scanAt or age >= s.scanAt then
        s.scanAt = age + T.poolRefresh
        for _, v in ipairs(GetGamePool('CVehicle')) do
            if owns(v) and not IsEntityPositionFrozen(v) then
                local p = GetEntityCoords(v)
                local delta = p - s.base
                if duringLift then
                    if not s.floating[v] and abs(delta.z) <= H.maxHeight and
                       delta.x * delta.x + delta.y * delta.y <= radius * radius then
                        local model = GetEntityModel(v)
                        local bounds = GetModelDimensions(model)
                        local ground, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 2.0, false)
                        local floor = ground and z - bounds.z or p.z
                        s.floating[v] = { pos = p, floor = floor, model = model, since = age,
                            rot = GetEntityRotation(v, 2), velocity = GetEntityVelocity(v), seed = p.x * .6 + p.y }
                    end
                elseif #delta <= radius then
                    launchCar(s, v, delta, #delta)
                end
            end
        end
    end
    -- Frame-local kinematic lift: never persist a no-gravity/frozen flag on a network car.
    for v, car in pairs(s.floating) do
        if not owns(v) or GetEntityModel(v) ~= car.model then
            s.floating[v] = nil
        else
            local ramp = ease(fraction(age - car.since, T.lift))
            local t = age * .001
            local z = car.floor + H.lift + H.bob * sin(t * H.bobRate + car.seed)
            local a = t * H.tiltRate + car.seed
            SetEntityVelocity(v, 0.0, 0.0, 0.0)
            SetEntityCoordsNoOffset(v, car.pos.x, car.pos.y, car.pos.z + (z - car.pos.z) * ramp, true, true, false)
            SetEntityRotation(v, car.rot.x + H.pitch * sin(a) * ramp,
                car.rot.y + H.roll * cos(a * .7) * ramp, car.rot.z, 2, true)
        end
    end
end

local function strike(s, age, distance)
    local ms = age - s.cue.impact
    if ms < T.beamHold + T.beamFade then
        local height = C.beam.height * math.max(.001, fraction(age - s.cue.beam, T.beamDrop) ^ 2)
        local center = s.base + up * (C.beam.height - height * .5)
        local width = math.max(.001, 1 - ease(fraction(ms - T.beamHold, T.beamFade)))
        pose(object(s, 'core', 'core', center), center, 0.0, width, height / 250.0)
        pose(object(s, 'helix', 'helix', center), center, ms * .001 * C.beam.spin, width, height / 250.0)
        local intensity = flashEnabled and E.lightPower or E.lightPower * .12
        light(s.focus, E.lightRange, intensity * width * (.26 + .74 * math.exp(-abs(ms) / 260)))
    else
        drop(s, 'core')
        drop(s, 'helix')
    end
    if ms < 0 then return end
    if not s.impacted then
        s.impacted = true
        endRings(s)
        if ms < 440 then
            particle(E.blast, s.base + up * .52, 6.3)
            for i = 1, 12 do
                local a = tau * i / 12
                particle(E.spark, s.base + vector3(cos(a) * 6, sin(a) * 6, .8), 3.5)
            end
            if distance < W.shakeRange and not IsGameplayCamShaking() then
                ShakeGameplayCam('LARGE_EXPLOSION_SHAKE', W.shake * (1 - distance / W.shakeRange))
                s.shaking = true
            end
        end
    end
    if s.shaking and ms >= T.shake then
        StopGameplayCamShaking(false)
        s.shaking = false
    end
    if ms < T.wave + T.waveFade then
        local e = object(s, 'dome', 'dome', s.base)
        local radius = math.max(.01, GyroWaveRadius(ms))
        matrix(e, s.base, east, north, up, radius)
        SetEntityAlpha(e, math.floor(255 * (1 - fraction(ms - T.wave, T.waveFade))), false)
    else drop(s, 'dome') end
end

local function aftermath(s, age)
    local ms = age - s.cue.wreck
    local fade = math.min(fraction(ms, 470), fraction(s.cue.done - age, T.wreckFade))
    local e = object(s, 'burnt', 'burnt', s.focus)
    local a = ms * .001 * C.beam.wreckSpin
    pose(e, s.focus, a)
    SetEntityAlpha(e, math.floor(255 * fade), false)
    if not s.smokeStarted then
        s.smokeStarted = true
        for i = 1, 4 do
            local phase = i * pi * .5 + .68
            UseParticleFxAsset(E.dict)
            local fx = StartParticleFxLoopedOnEntity(E.smoke, e, 6.45 * cos(phase), 6.45 * sin(phase),
                .15, 0.0, 0.0, 0.0, 1.48, false, false, false)
            if fx and fx ~= 0 then
                s.smoke[#s.smoke + 1] = fx
                SetParticleFxLoopedColour(fx, .16, .13, .1, false)
            end
        end
    end
    for _, fx in ipairs(s.smoke) do SetParticleFxLoopedAlpha(fx, fade * .84) end
    if not s.sparkAt or age >= s.sparkAt then
        s.sparkAt = age + T.sparks
        local phase = a + math.floor(ms / T.sparks) * R.stepAngle
        local p = s.focus + vector3(cos(phase) * 6.55, sin(phase) * 6.55, sin(phase) * 1.58)
        particle(E.spark, p, 1.7 * fade)
    end
    light(s.focus, 14.0, fade * 1.15)
end

local function play(s)
    local q = s.cue
    s.at = GyroTrajectory(s.plan)
    s.base = s.at(2, s.plan.second) - up * F.radius
    s.focus = s.base + up * R.height
    while current == s and elapsed(s) < q.done and #(GetGameplayCamCoord() - s.base) > C.visibleRange do
        Wait(250)
    end
    if current ~= s or elapsed(s) >= q.done or not loadAssets(s) then return end
    s.audio = true
    SendNUIMessage({ type = 'begin', id = s.id, age = elapsed(s), cue = q,
        distance = #(GetGameplayCamCoord() - s.base), near = C.audio.near, far = C.audio.far,
        pitchStart = C.audio.pitchStart, pitchEnd = C.audio.pitchEnd })
    while current == s do
        local age = elapsed(s)
        if age >= q.done then break end
        if age < 0 then
            -- Keep the hand props visible during the network launch lead.
            airborne(s, age)
        else
            local distance = #(GetGameplayCamCoord() - s.base)
            controls(s, age, distance)
            if age < q.open then airborne(s, age)
            elseif age < q.impact then ringPhase(s, age, distance) end
            if age >= q.halo then vehicles(s, age) end
            if age >= q.beam then strike(s, age, distance) end
            if age >= q.wreck then aftermath(s, age) end
        end
        Wait(0)
    end
end

RegisterNetEvent('divinegyro:equip', function(id)
    if source ~= 65535 then return end
    if current then TriggerServerEvent('divinegyro:cancel', id) return end
    run({ id = id, start = GetGameTimer(), equip = true }, equip)
end)

RegisterNetEvent('divinegyro:play', function(id, owner, plan, age)
    if source ~= 65535 or (current and not current.equip and current.id == id) then return end
    run({ id = id, start = GetGameTimer() - math.floor(age), owner = owner, plan = plan, cue = GyroClock(plan) }, play)
end)

RegisterNetEvent('divinegyro:stop', function(id)
    if source == 65535 and current and current.id == id then cleanup(current) end
end)

AddEventHandler('onClientResourceStop', function(name)
    if name == GetCurrentResourceName() and current then cleanup(current) end
end)

CreateThread(function()
    while not NetworkIsSessionStarted() do Wait(250) end
    TriggerServerEvent('divinegyro:ready')
end)