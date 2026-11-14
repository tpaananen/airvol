local TARGET_VOLUME = 20        -- your desired target volume
local MAX_ATTEMPTS  = 10        -- number of times to retry to set the volume if the device reports other than desired volume
local RETRY_DELAY   = 0.2       -- retry delay in seconds
local DEVICE_NAME   = "airpods" -- matches by "contains" case insensitive

local TARGET_BALANCE    = 0.5    -- 0.0 = left, 0.5 = center, 1.0 = right
local BALANCE_TOLERANCE = 0.01  -- balance is a float, compare with a tolerance

local lastDeviceName = ""

-- returns true when the balance is centered, or when the device has no balance control
local function setDeviceBalance(device)
    local b = device:balance()
    if b == nil then return true end -- unsupported (common for Bluetooth), nothing to fix
    if math.abs(b - TARGET_BALANCE) > BALANCE_TOLERANCE then
        device:setBalance(TARGET_BALANCE)
        b = device:balance()
    end
    return b == nil or math.abs(b - TARGET_BALANCE) <= BALANCE_TOLERANCE
end

-- round the volume read from device, device returns volume as floating point number which may have typical "rounding issues"
local function round(num, numDecimalPlaces)
    local mult = 10 ^ (numDecimalPlaces or 0)
    return math.floor(num * mult + 0.5) / mult
end

local function setDeviceVolume(device, target)
    local current = device:volume()
    if current == nil then
        return nil -- device not responding (disconnecting or not ready yet)
    end

    local actual = round(current, 0)
    if actual <= target then
        device:setVolume(actual)
    else
        device:setVolume(target)
    end

    local after = device:volume()
    return after and round(after, 0) or nil
end

local function enforceVolume(attemptsLeft)
    local device = hs.audiodevice.defaultOutputDevice()
    if not device then
        print("Warning: defaultOutputDevice returned nil")
        return
    end

    local name = device:name()
    if not name then
        print("Warning: device name is nil")
        return
    end

    if not string.find(string.lower(name), DEVICE_NAME) then
        print("Device is not a target device: " .. name)
        return
    end

    local attempt = MAX_ATTEMPTS + 1 - attemptsLeft
    -- center balance first so the master volume is applied evenly
    local balanceOk = setDeviceBalance(device)
    local volume = setDeviceVolume(device, TARGET_VOLUME)

    if volume == nil then
        print("Attempt " .. attempt .. ": device did not report a volume")
        if attemptsLeft > 1 then
            -- next attempt re-checks the default device and stops if it is no longer a target
            hs.timer.doAfter(RETRY_DELAY, function() enforceVolume(attemptsLeft - 1) end)
        else
            print("Final attempt done, device never reported a volume")
        end
        return
    end

    if volume <= TARGET_VOLUME and balanceOk then
        print("Success: volume locked at " .. volume .. ", balance centered after " .. attempt .. " attempt(s)")
        hs.alert.show(name .. " connected, volume set to " .. volume)
        return
    end

    print("Attempt " .. attempt .. ": tried " .. TARGET_VOLUME .. ", actual " .. volume .. ", balance ok: " .. tostring(balanceOk))

    if attemptsLeft > 1 then
        hs.timer.doAfter(RETRY_DELAY, function() enforceVolume(attemptsLeft - 1) end)
    else
        print("Final attempt done, volume is " .. volume .. ", balance ok: " .. tostring(balanceOk))
        hs.alert.show(name .. " connected, volume targetting to " .. TARGET_VOLUME .. " did not succeed. Current volume " .. volume
            .. (balanceOk and "" or ", balance could not be centered"))
    end
end

function audioDeviceChanged()
    local current = hs.audiodevice.defaultOutputDevice()
    local name = current and current:name() or "nil"

    if name ~= lastDeviceName then
        lastDeviceName = name or ""
        print("Device changed: " .. tostring(name))
        if name and string.find(string.lower(name), DEVICE_NAME) then
            enforceVolume(MAX_ATTEMPTS)
        end
    end
end

hs.audiodevice.watcher.setCallback(audioDeviceChanged)
hs.audiodevice.watcher:start()
