--[[
AirPods volume / balance guard

When a device whose name contains DEVICE_NAME becomes the default output (connect or config reload):
  * volume is capped to TARGET_VOLUME (only at connect, so later manual changes stick)
  * balance is centered, and drift is corrected for GUARD_DURATION seconds (at most MAX_CORRECTIONS
    times); after that window, manual balance changes are left alone
    Drift correction (and its MAX_CORRECTIONS budget) only starts once initial enforcement finishes.
Waking / unlocking with the same device still connected changes nothing. The wake hook only catches
a device change that happened during sleep without a default-output event.

Logs go to the Hammerspoon Console and to the macOS unified log (the journalctl equivalent).
The unified log includes device names and is readable by admin users and sysdiagnose bundles.
Use the full path /usr/bin/log: in zsh, plain "log" is a shell builtin.
  Follow live:     /usr/bin/log stream --style compact --predicate 'process == "logger" AND eventMessage CONTAINS "[airpods]"'
  Last hour:       /usr/bin/log show --last 1h --style compact --predicate 'process == "logger" AND eventMessage CONTAINS "[airpods]"'
  Balance only:    add  AND eventMessage CONTAINS[c] "balance"  to the predicate
  GUI:             Console.app -> search "[airpods]" (press Start streaming for live entries)
  Shell alias:     alias airpodslog='/usr/bin/log stream --style compact --predicate "process == \"logger\" AND eventMessage CONTAINS \"[airpods]\""'
--]]

local TARGET_VOLUME   = 20        -- your desired target volume
local MAX_ATTEMPTS    = 10        -- number of enforcement passes before giving up
local RETRY_DELAY     = 0.2       -- first retry delay in seconds, doubles on each attempt
local MAX_RETRY_DELAY = 1.5       -- cap for the retry delay (10 attempts ~= 10 s total)
local DEVICE_NAME     = ("airpods"):lower() -- matches by "contains", case insensitive

local TARGET_BALANCE    = 0.5     -- 0.0 = left, 0.5 = center, 1.0 = right
local BALANCE_TOLERANCE = 0.01    -- balance is a float, compare with a tolerance

local STABLE_PASSES   = 2           -- consecutive good passes required before declaring success
local SETTLE_CHECKS   = { 1, 3, 8 } -- seconds after success to re-check balance (macOS may restore a stored value)
local WATCH_DEBOUNCE  = 0.3         -- seconds to wait for device events to settle before re-centering
local GUARD_DURATION  = 30          -- seconds after connect during which balance drift is corrected
local MAX_CORRECTIONS = 5           -- drift corrections per connection; stops a fight with macOS from looping

---------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------

-- Session state
local lastDeviceUID   = nil
local pendingLogTasks = {}        -- keep logger tasks referenced until they finish

-- Per-connection state: one table per target-device connection, nil when no target is connected.
-- Fields: uid, balanceSeen, balanceUnsupported, alertShown, corrections, guarded, enforcing,
--         watchedDevice, retryTimer, debounceTimer, guardTimer
local conn = nil

---------------------------------------------------------------------------
-- logging / error handling
---------------------------------------------------------------------------
local function log(msg)
    local line = "[airpods] " .. msg
    print(line)
    local task
    task = hs.task.new("/usr/bin/logger", function() pendingLogTasks[task] = nil end, { "-t", "airpods", line })
    if task then
        pendingLogTasks[task] = true
        if not task:start() then pendingLogTasks[task] = nil end
    end
end

-- wrap callbacks so errors reach the unified log too, not only the Console
local function safe(label, fn)
    return function(...)
        local ok, err = xpcall(fn, debug.traceback, ...)
        if not ok then log("Error in " .. label .. ": " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local function isTarget(name)
    return name ~= nil and string.find(string.lower(name), DEVICE_NAME, 1, true) ~= nil
end

local function isCentered(b)
    return math.abs(b - TARGET_BALANCE) <= BALANCE_TOLERANCE
end

local function roundInt(x)
    return math.floor(x + 0.5)
end

local function stopTimer(t)
    if t then t:stop() end
end

local function retryDelay(attempt)
    return math.min(RETRY_DELAY * 2 ^ (attempt - 1), MAX_RETRY_DELAY)
end

-- settle checks only run inside the guard window, so the window must outlast them
do
    local enforcementTime = 0
    for i = 1, MAX_ATTEMPTS - 1 do enforcementTime = enforcementTime + retryDelay(i) end
    local needed = enforcementTime + SETTLE_CHECKS[#SETTLE_CHECKS]
    assert(GUARD_DURATION >= needed, string.format(
        "GUARD_DURATION (%s s) must be at least %.1f s (enforcement + last settle check)", GUARD_DURATION, needed))
end

-- single pending retry / settle timer per connection, so chains never overlap
local function schedule(c, delay, label, fn)
    stopTimer(c.retryTimer)
    c.retryTimer = hs.timer.doAfter(delay, safe(label, function()
        c.retryTimer = nil -- this timer has fired; clear the handle before scheduling the next one
        fn()
    end))
end

-- returns the default output device and its name when it is a target device, otherwise nil
local function currentTargetDevice()
    local device = hs.audiodevice.defaultOutputDevice()
    if not device then
        log("Warning: defaultOutputDevice returned nil")
        return nil
    end
    local name = device:name()
    if not name then
        log("Warning: device name is nil")
        return nil
    end
    if not isTarget(name) then
        log("Device is not a target device: " .. name)
        return nil
    end
    return device, name
end

---------------------------------------------------------------------------
-- balance / volume
---------------------------------------------------------------------------

-- Initial enforcement. Returns "ok", "pending" or "unsupported".
-- A nil reading means "not ready yet" until the final attempt; only a device that never
-- reported a number during this connection's enforcement window is treated as unsupported.
local function checkBalance(c, device, name, isFinal)
    if c.balanceUnsupported then return "unsupported" end
    local b = device:balance()
    if b == nil then
        if c.balanceSeen or not isFinal then return "pending" end
        c.balanceUnsupported = true
        log("Balance never reported by " .. name .. ", treating as unsupported for this connection")
        return "unsupported"
    end
    c.balanceSeen = true
    if isCentered(b) then return "ok" end
    log(string.format("Balance off-center (%.3f), setting to %.2f", b, TARGET_BALANCE))
    device:setBalance(TARGET_BALANCE)
    return "pending" -- an immediate read-back is unreliable, verify on the next pass
end

-- Drift correction inside the guard window, capped at MAX_CORRECTIONS per connection.
-- Returns true when a correction was made.
local endGuard -- forward declaration
local function recenterBalance(c, device, reason)
    if c.balanceUnsupported or not c.guarded then return false end
    local b = device:balance()
    if b == nil or isCentered(b) then return false end
    if c.corrections >= MAX_CORRECTIONS then
        log(string.format("%s: balance still drifting (%.3f) after %d corrections, giving up for this connection",
            reason, b, MAX_CORRECTIONS))
        endGuard(c)
        return false
    end
    c.corrections = c.corrections + 1
    log(string.format("%s: balance drifted to %.3f, re-centering (%d/%d)", reason, b, c.corrections, MAX_CORRECTIONS))
    device:setBalance(TARGET_BALANCE)
    return true
end

-- returns the device volume after enforcement, or nil when the device does not respond
local function setDeviceVolume(device, target)
    local current = device:volume()
    if current == nil then
        return nil -- device not responding (disconnecting or not ready yet)
    end
    if current > target + 0.5 then
        device:setVolume(target)
    end
    return device:volume()
end

---------------------------------------------------------------------------
-- guard window: per-device watcher keeps balance centered for GUARD_DURATION
---------------------------------------------------------------------------

-- CoreAudio four-character property codes:
--   vmvc = virtual main volume, vmbc = virtual main balance, volm = per-channel volume scalar
local WATCHED_EVENTS = { vmvc = true, vmbc = true, volm = true }

endGuard = function(c)
    stopTimer(c.guardTimer)
    stopTimer(c.debounceTimer)
    c.guardTimer, c.debounceTimer = nil, nil
    if c.watchedDevice then
        local device = c.watchedDevice
        pcall(function()
            device:watcherStop()
            device:watcherCallback(nil)
        end)
        c.watchedDevice = nil
    end
    c.guarded = false
end

local function startGuard(c, device)
    device:watcherCallback(safe("device watcher", function(_, event, scope)
        if not WATCHED_EVENTS[event] or scope == "inpt" then return end
        stopTimer(c.debounceTimer)
        c.debounceTimer = hs.timer.doAfter(WATCH_DEBOUNCE, safe("watcher debounce", function()
            c.debounceTimer = nil
            -- events caused by initial enforcement are ignored; it verifies its own changes
            if c.guarded and not c.enforcing and c.watchedDevice then recenterBalance(c, c.watchedDevice, "Watcher") end
        end))
    end))
    device:watcherStart()
    c.watchedDevice = device
    c.guarded = true
    c.guardTimer = hs.timer.doAfter(GUARD_DURATION, safe("guard timer", function()
        c.guardTimer = nil
        log("Guard window of " .. GUARD_DURATION .. " s ended, balance no longer enforced")
        endGuard(c)
    end))
end

---------------------------------------------------------------------------
-- enforcement
---------------------------------------------------------------------------

-- quiet balance-only checks after success; volume is left alone so manual changes stick
local function settleCheck(c, index)
    if not c.guarded then return end -- guard window over, leave balance alone
    local device = currentTargetDevice()
    if not device or device:uid() ~= c.uid then return end

    if not c.balanceUnsupported then
        local corrected = recenterBalance(c, device, "Settle check " .. index)
        if not c.guarded then return end -- correction cap reached, guard ended
        if not corrected then log("Settle check " .. index .. ": balance ok") end
    end

    if index < #SETTLE_CHECKS then
        schedule(c, SETTLE_CHECKS[index + 1] - SETTLE_CHECKS[index], "settle check",
            function() settleCheck(c, index + 1) end)
    end
end

local function startSettleChecks(c)
    schedule(c, SETTLE_CHECKS[1], "settle check", function() settleCheck(c, 1) end)
end

-- both end paths of enforce: hand over to drift correction (watcher + settle checks)
local function finishEnforcement(c)
    c.enforcing = false
    startSettleChecks(c)
end

local function enforce(c, attempt, stable)
    local isFinal = attempt >= MAX_ATTEMPTS

    -- A nil device, name or uid can be a brief bad read during the Bluetooth handshake.
    -- Count it as a failed pass and retry, so enforcement always ends through finishEnforcement
    -- (otherwise c.enforcing stays set and the watcher ignores drift for the whole window).
    -- If the device really went away, its device-change event ends this connection and its timers.
    local function badRead(reason)
        log("Attempt " .. attempt .. ": " .. reason)
        if isFinal then
            log("Final attempt done, device never read back cleanly")
            finishEnforcement(c)
        else
            schedule(c, retryDelay(attempt), "enforce", function() enforce(c, attempt + 1, 0) end)
        end
    end

    local device, name = currentTargetDevice()
    if not device then return badRead("no readable target device as default output") end

    local uid = device:uid()
    if uid == nil then return badRead("device uid is nil") end
    if uid ~= c.uid then
        -- a different target device is now default; its device-change event starts a new connection
        log("Default device changed during enforcement, stopping")
        c.enforcing = false
        return
    end

    -- center balance first so the master volume is applied evenly
    local balanceState = checkBalance(c, device, name, isFinal)
    local volume = setDeviceVolume(device, TARGET_VOLUME)
    local volumeOk = volume ~= nil and volume <= TARGET_VOLUME + 0.5
    local balanceOk = balanceState ~= "pending"
    local shownVolume = volume and roundInt(volume) or "n/a"

    if volumeOk and balanceOk then stable = stable + 1 else stable = 0 end

    log(string.format("Attempt %d: volume %s, balance %s, stable %d/%d",
        attempt, tostring(shownVolume), balanceState, stable, STABLE_PASSES))

    if stable >= STABLE_PASSES or (isFinal and volumeOk and balanceOk) then
        -- a volume of exactly target + 0.5 passes but would display rounded up
        local lockedVolume = math.min(roundInt(volume), TARGET_VOLUME)
        log("Success: volume locked at " .. lockedVolume .. ", balance " .. balanceState .. " after " .. attempt .. " attempt(s)")
        if not c.alertShown then
            c.alertShown = true
            hs.alert.show(name .. " connected, volume set to " .. lockedVolume
                .. (balanceState == "unsupported" and ", balance not adjustable" or ""))
        end
        finishEnforcement(c)
        return
    end

    if isFinal then
        log("Final attempt done, volume " .. tostring(shownVolume) .. ", balance " .. balanceState)
        if not c.alertShown then
            c.alertShown = true
            hs.alert.show(name .. " connected, volume targeting to " .. TARGET_VOLUME .. " did not succeed. Current volume "
                .. tostring(shownVolume) .. (balanceOk and "" or ", balance could not be centered"))
        end
        -- keep checking balance for the rest of the guard window
        finishEnforcement(c)
        return
    end

    -- next attempt re-checks the default device and stops if it is no longer the same target
    schedule(c, retryDelay(attempt), "enforce", function() enforce(c, attempt + 1, stable) end)
end

---------------------------------------------------------------------------
-- connection lifecycle / device change detection
---------------------------------------------------------------------------
local function endConnection()
    if not conn then return end
    stopTimer(conn.retryTimer)
    conn.retryTimer = nil
    endGuard(conn)
    conn = nil
end

local function startConnection(device, uid)
    conn = {
        uid                = uid,
        balanceSeen        = false,
        balanceUnsupported = false,
        alertShown         = false,
        corrections        = 0,
        guarded            = false,
        enforcing          = true,
    }
    startGuard(conn, device)
    enforce(conn, 1, 0)
end

local function audioDeviceChanged(event)
    local device = hs.audiodevice.defaultOutputDevice()
    local uid = device and device:uid() or nil
    local name = device and device:name() or "nil"

    if uid == lastDeviceUID then
        if event ~= "dOut" then
            return -- same device still default (incl. wake/unlock): leave volume and balance alone
        end
        -- same device re-announced as default, e.g. a quick Bluetooth drop and reconnect
        log("Default output re-announced: " .. name)
    end

    lastDeviceUID = uid
    log("Device changed: " .. name .. (event and (" (" .. event .. ")") or ""))
    endConnection()

    if device and uid and isTarget(name) then
        startConnection(device, uid)
    end
end

hs.audiodevice.watcher.setCallback(safe("audio device watcher", audioDeviceChanged))
hs.audiodevice.watcher.start()

-- Global only to keep the watcher from being garbage collected. hs.reload() starts a fresh
-- Lua state, which drops the previous watcher, so there is nothing to stop here.
AirpodsGuard = {
    caffeinate = hs.caffeinate.watcher.new(safe("caffeinate watcher", function(e)
        if e == hs.caffeinate.watcher.systemDidWake or e == hs.caffeinate.watcher.screensDidUnlock then
            audioDeviceChanged("wake")
        end
    end)),
}
AirpodsGuard.caffeinate:start()

-- handle the case where the target device is already connected at startup / config reload
audioDeviceChanged()
