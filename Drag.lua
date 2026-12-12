
-- AUTO RANKED JOIN + AUTO START + AUTO PERFECT GEAR
-- No VirtualInputManager / no synthetic mouse movement.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer

local autoJoin, autoStart, autoGear = false, false, false
local loaded = false
local room, roomRequest, roomStateModule, judge
local roomState
local lastJoinAt, lastStartAt = 0, 0
local lastGearKey
local startSentForAttempt

-- UI
local old = player:WaitForChild("PlayerGui"):FindFirstChild("AutoRankedPerfectGear")
if old then old:Destroy() end

local gui = Instance.new("ScreenGui")
gui.Name = "AutoRankedPerfectGear"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999999
gui.Parent = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(270, 214)
frame.Position = UDim2.new(0.5, -135, 0.3, 0)
frame.BackgroundColor3 = Color3.fromRGB(25, 27, 35)
frame.BorderSizePixel = 0
frame.Active = true
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 34)
title.BackgroundTransparency = 1
title.Text = "RANKED RACE + PERFECT GEAR"
title.TextColor3 = Color3.new(1, 1, 1)
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.Parent = frame

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -16, 0, 34)
status.Position = UDim2.fromOffset(8, 174)
status.BackgroundTransparency = 1
status.Text = "กำลังโหลดโมดูล..."
status.TextColor3 = Color3.fromRGB(230, 230, 230)
status.Font = Enum.Font.Gotham
status.TextSize = 10
status.TextWrapped = true
status.Parent = frame

local function setStatus(value)
    status.Text = tostring(value)
end

local function addToggle(label, y, getter, setter)
    local button = Instance.new("TextButton")
    button.Size = UDim2.new(1, -20, 0, 38)
    button.Position = UDim2.fromOffset(10, y)
    button.BackgroundColor3 = Color3.fromRGB(145, 55, 55)
    button.Text = label .. " : OFF"
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Font = Enum.Font.GothamBold
    button.TextSize = 13
    button.AutoButtonColor = true
    button.ZIndex = 5
    button.Parent = frame
    Instance.new("UICorner", button).CornerRadius = UDim.new(0, 8)

    button.Activated:Connect(function()
        local value = not getter()
        setter(value)
        button.Text = label .. (value and " : ON" or " : OFF")
        button.BackgroundColor3 = value and Color3.fromRGB(35, 145, 85) or Color3.fromRGB(145, 55, 55)
        if label == "AUTO JOIN (RANKED)" and value then
            lastJoinAt = 0
        end
        setStatus(label .. (value and " เปิดแล้ว" or " ปิดแล้ว"))
    end)
end

addToggle("AUTO JOIN (RANKED)", 39, function() return autoJoin end, function(v) autoJoin = v end)
addToggle("AUTO START", 82, function() return autoStart end, function(v) autoStart = v end)
addToggle("AUTO PERFECT GEAR", 125, function() return autoGear end, function(v) autoGear = v end)

-- Drag panel (touch + mouse)
local dragging, dragInput, dragStart, startPos = false, nil, nil, nil

title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true
        dragStart = input.Position
        startPos = frame.Position
        dragInput = input
    end
end)

title.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement then
        dragInput = input
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and dragInput and input == dragInput then
        local delta = input.Position - dragStart
        frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = false
    end
end)

local function getUpvalue(fn, index)
    if type(fn) ~= "function" or not debug or type(debug.getupvalue) ~= "function" then
        return nil
    end
    local ok, a, b = pcall(debug.getupvalue, fn, index)
    if not ok then return nil end
    if b ~= nil then return b end
    return a
end

-- Load actual game modules.
task.spawn(function()
    local ok, err = pcall(function()
        local ps = player:WaitForChild("PlayerScripts", 20)
        assert(ps, "ไม่พบ PlayerScripts")
        local client = ps:WaitForChild("Client", 20)
        assert(client, "ไม่พบ Client")
        local drag = client:WaitForChild("Drag", 20)
        assert(drag, "ไม่พบโฟลเดอร์ Drag")

        room = require(drag:WaitForChild("DragRoom", 20))
        roomRequest = require(drag:WaitForChild("DragRoomRequest", 20))
        roomStateModule = require(drag:WaitForChild("DragRoomState", 20))
        judge = require(drag:WaitForChild("DragRaceHudJudge", 20))

        assert(type(room.open) == "function", "ไม่พบ DragRoom.open")
        assert(type(room.busy) == "function", "ไม่พบ DragRoom.busy")
        assert(type(roomRequest.sendStart) == "function", "ไม่พบ DragRoomRequest.sendStart")
        assert(type(roomStateModule.startVerdict) == "function", "ไม่พบ DragRoomState.startVerdict")
        assert(type(judge.press) == "function", "ไม่พบ DragRaceHudJudge.press")

        roomState = getUpvalue(room.busy, 1)
        assert(type(roomState) == "table", "อ่านสถานะห้องแข่งขันไม่ได้")
        loaded = true
        setStatus("โหลดสำเร็จ - พร้อมใช้งาน")
    end)
    if not ok then
        setStatus("โหลดไม่สำเร็จ: " .. tostring(err))
    end
end)

-- Ranked start/ready: use the game's own request function.
local function runAutoStart()
    if not roomState then return end

    local attempt = roomState.attempt
    local vm = roomState.vm

    if roomState.mode ~= "live" or not attempt or not vm then
        startSentForAttempt = nil
        return
    end

    if attempt ~= startSentForAttempt and not vm.held and not vm.meReady then
        startSentForAttempt = nil
    end

    if os.clock() - lastStartAt < 0.35 then return end
    if vm.saving or vm.held then return end

    local isGuest = vm.role == "guest"

    if isGuest then
        if vm.meReady then return end

        if not attempt.confirmed then
            attempt.readyWant = true
            vm.meReady = true

            local ok, sent = pcall(roomRequest.sendStart, attempt, vm, true)

            if ok and sent then
                lastStartAt = os.clock()
                startSentForAttempt = attempt
                setStatus("ส่งคำสั่ง READY แล้ว")
            else
                vm.meReady = false
                attempt.readyWant = false
                setStatus("ส่ง READY ไม่สำเร็จ")
            end
        else
            local ok, sent = pcall(roomRequest.sendStart, attempt, vm, true)

            if ok and sent then
                lastStartAt = os.clock()
                startSentForAttempt = attempt
                setStatus("ส่งคำสั่งเริ่ม/READY แล้ว")
            end
        end
    else
        if vm.rival and not vm.rivalReady then
            vm.armed = true
            return
        end

        if vm.rivalReady and (startSentForAttempt ~= attempt or not vm.held) then
            local ok, sent = pcall(roomRequest.sendStart, attempt, vm, false)

            if ok and sent then
                lastStartAt = os.clock()
                startSentForAttempt = attempt
                setStatus("ส่งคำสั่ง START RACE แล้ว")
            else
                setStatus("ส่ง START ไม่สำเร็จ")
            end
        end
    end
end

-- Perfect gear: read live state each frame.
local function runAutoGear()
    local state = getUpvalue(judge.press, 2)
    local getCount = getUpvalue(judge.press, 4)
    local rules = getUpvalue(judge.press, 5)
    local getNow = getUpvalue(judge.press, 6)
    local getPenalties = getUpvalue(judge.press, 7)

    if type(state) ~= "table" or type(state.cur) ~= "table" or state.phase ~= "run" then
        lastGearKey = nil
        return
    end

    if type(getCount) ~= "function" or type(rules) ~= "table" or type(getNow) ~= "function" or type(getPenalties) ~= "function" then
        return
    end

    if type(rules.targetTime) ~= "function" or type(rules.SHIFTS) ~= "number" then
        return
    end

    local current = state.cur
    local count = getCount(current)
    local nextGear = count + 1

    if nextGear > rules.SHIFTS then return end

    local key = tostring(current.round) .. ":" .. tostring(nextGear)
    if lastGearKey == key then return end

    local penalty = getPenalties(current)
    local target = rules.targetTime(nextGear, penalty)
    local elapsed = getNow() - current.goAt
    local remaining = target - elapsed
    local perfectWindow = 0.1 * (tonumber(state.slow) or 1)

    if remaining <= 0.008 and remaining >= -perfectWindow then
        lastGearKey = key

        local fakeInput = {
            UserInputType = Enum.UserInputType.MouseButton1,
            KeyCode = Enum.KeyCode.Unknown
        }

        local ok = pcall(judge.press, fakeInput)

        if ok then
            setStatus("ส่งเกียร์ " .. nextGear .. " (Perfect window)")
        else
            lastGearKey = nil
        end
    end
end

-- Main loop
RunService.Heartbeat:Connect(function()
    if not loaded or not gui.Parent then return end

    if autoJoin and os.clock() - lastJoinAt >= 2 then
        local busy

        pcall(function()
            busy = room.busy()
        end)

        if busy == nil then
            lastJoinAt = os.clock()

            local ok, err = pcall(room.open)

            if ok then
                setStatus("กำลังค้นหาคู่ Ranked ด้วยรถที่เลือกไว้")
            else
                setStatus("AUTO JOIN ERROR: " .. tostring(err))
            end
        end
    end

    if autoStart then
        local ok, err = pcall(runAutoStart)
        if not ok then
            setStatus("AUTO START ERROR: " .. tostring(err))
        end
    end

    if autoGear then
        local ok, err = pcall(runAutoGear)

        if not ok then
            setStatus("AUTO GEAR ERROR: " .. tostring(err))
            lastGearKey = nil
        end
    end
end)
