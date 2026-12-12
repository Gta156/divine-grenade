-- All durations are milliseconds except the explicitly second-based flight integrator.
Config = {
    command = 'divineorb',
    flashCommand = 'gyroflash',
    ace = 'divinegyro.use',
    inventory = { enabled = false, item = 'divine_orb', count = 1 },
    cooldown = 90000,
    commandDelay = 1200,
    equipLimit = 30000,
    assetTimeout = 12000,
    launchLead = 480,
    visibleRange = 1000.0,
    detailRange = 210.0,
    models = {
        orb = 'gyro_orb', pin = 'gyro_pin', gear = 'gyro_gear',
        tier1 = 'gyro_ring_tier1', tier2 = 'gyro_ring_tier2', tier3 = 'gyro_ring_tier3',
        halo = 'gyro_cathedral_halo', core = 'gyro_beam_core', helix = 'gyro_beam_helix',
        dome = 'gyro_shockwave_dome', burnt = 'gyro_rings_burnt'
    },
    throw = {
        dict = 'weapons@projectile@grenade_str', clip = 'throw_m_fb_forward',
        handBone = 57005, pinZ = 0.064, pinPull = 190, pinTravel = 330,
        windup = 960, animLead = 390, flightSpeed = 12.0, upSpeed = 3.68,
        radius = 0.045, launchAhead = 0.48, launchHeight = 0.55,
        gravity = 13.4, restitution = 0.46, friction = 0.67, pitchGain = 0.068,
        minPitch = -24, maxPitch = 32, maxOriginError = 3.5,
        maxLegSeconds = 1.8, stepSeconds = 0.052, minNormalZ = 0.72,
        probeTimeout = 600, bounceRecoil = 0.19, recoilMs = 360
    },
    timings = {
        choirDelay = 125, rise = 1680, bloom = 1510, stagger = 54,
        charge = 4900, haloOpen = 1060, lift = 1050, snap = 145,
        clankLead = 138, silence = 800, flashFrames = 3, beamDrop = 156,
        beamHold = 1180, beamFade = 530, wave = 2490, waveFade = 300,
        wreckDelay = 1020, wreckLife = 11500, wreckFade = 1700,
        poolRefresh = 115, mixRefresh = 65, sparks = 219, shake = 1000
    },
    ring = {
        count = 12, minRadius = 2.0, maxRadius = 12.0, height = 4.57,
        slow = 0.71, fast = 6.9, exponent = 2.4, spinX = 1.0, spinY = 0.76,
        spinZ = 1.17, speedSpread = 0.042, stepAngle = 2.399963,
        cogRatio = 3.8, cogZ = 0.028, bob = 0.048, bobRate = 2.3
    },
    halo = {
        radius = 15.25, clearance = 0.12, spin = 0.115,
        lift = 0.90, bob = 0.085, bobRate = 2.46, pitch = 4.5, roll = 7.0,
        maxHeight = 4.6, tiltRate = 1.9
    },
    beam = { height = 250.0, spin = 5.85, wreckSpin = 0.12 },
    wave = {
        radius = 400.0, curve = 1.48, force = 47.0, lift = 31.0, flip = 6.8,
        edgePower = 0.26, hitGrace = 165, shake = 1.95, shakeRange = 490.0
    },
    audio = {
        near = 9.0, far = 610.0, pitchStart = 0.68, pitchEnd = 2.28,
        scenes = { 'CHARACTER_CHANGE_IN_SKY_SCENE', 'DLC_MPHEIST_TRANSITION_TO_APT_FADE_IN_RADIO_SCENE' },
        flags = { 'DisableBarks', 'FrontendRadioDisabled', 'PoliceScannerDisabled', 'WantedMusicDisabled' }
    },
    effects = {
        dict = 'core', blast = 'exp_grd_grenade', spark = 'ent_sht_electrical_box',
        smoke = 'ent_amb_smoke_general', timecycle = 'NG_filmnoir_BW01',
        impactRange = 230.0, lightRange = 156.0, lightPower = 77.0
    }
}

function GyroClamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

-- A launch is seven scalars, never a client-selected blast position or force.
function GyroTrajectory(plan)
    local c = Config.throw
    local yaw = math.rad(plan.yaw)
    local forward = vector3(-math.sin(yaw), math.cos(yaw), 0.0)
    local origin = vector3(plan.x, plan.y, plan.z)
    local vz = c.upSpeed + plan.pitch * c.pitchGain
    local function arc(p, speed, up, t)
        return p + forward * (speed * t) + vector3(0, 0, up * t - 0.5 * c.gravity * t * t)
    end
    local bounce = arc(origin, c.flightSpeed, vz, plan.first)
    local rebound = (plan.first * c.gravity - vz) * c.restitution
    local function at(leg, t)
        if leg == 1 then return arc(origin, c.flightSpeed, vz, t) end
        return arc(bounce, c.flightSpeed * c.friction, rebound, t)
    end
    return at, rebound, vz
end

function GyroClock(plan)
    local t, r = Config.timings, Config.ring
    local cue = { throw = Config.throw.windup }
    cue.first = cue.throw + math.floor(plan.first * 1000 + 0.5)
    cue.second = cue.first + math.floor(plan.second * 1000 + 0.5)
    cue.rise = cue.second + t.choirDelay
    cue.open = cue.rise + t.rise
    cue.halo = cue.open + t.bloom + (r.count - 1) * t.stagger
    cue.snap = cue.halo + t.charge
    cue.lock = cue.snap + t.snap
    cue.quiet = cue.lock + t.clankLead
    cue.beam = cue.quiet + t.silence
    cue.impact = cue.beam + t.beamDrop
    cue.wreck = cue.impact + t.wreckDelay
    cue.done = cue.wreck + t.wreckLife
    return cue
end

function GyroWaveRadius(ms)
    return Config.wave.radius * (1 - (1 - GyroClamp(ms / Config.timings.wave, 0, 1)) ^ Config.wave.curve)
end