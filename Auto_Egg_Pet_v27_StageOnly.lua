-- AUTO EGG + PET STEAL v27
-- FIX: normal return speed + instant pickup (no wait)

print("[AUTO] === Script v27.1 ===")

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")

local CONFIG_FILE = "AutoEggPet_config.json"
local player = Players.LocalPlayer

local running = true
local currentTween
local selectedZone
local visited = {}
local visitedAt = {}
local VISITED_COOLDOWN = 45
local speed = 180
local minIncome = 0
local petAttempts = {}
local MAX_PET_ATTEMPTS = 3
local EGG_TAG = "BreakableEgg"
local IGNORE_RESERVED = true

-- ★★★ v25: FAST return — no wait, normal speed ★★★
local BASE_WAIT = 0                -- ★ was 0.5 → 0 (no wait)
local RETURN_SPEED_MULT = 1        -- ★ was 2 → 1 (normal speed)

local IDLE_BASE_THRESHOLD = 2
local DROP_SCAN_WINDOW = 60

local enableEggHunt = true
local enablePetSteal = true

local characterReady = false
local needsRespawnReturn = false

local lastHealth = nil
local recentlyHitAt = 0
local recentlyChasedAt = 0
local RECENTLY_HIT_WINDOW = 5
local RECENTLY_CHASED_WINDOW = 1
local DANGER_MAX_WAIT = 15
local DANGER_IGNORE_DURATION = 15
local DANGER_FLEE_STREAK_LIMIT = 3

local dangerIgnoreUntil = 0
local consecutiveFleeCount = 0
local lastFleeResetAt = 0

local pendingDropPet = nil
local currentlyHeldPet = nil
local pendingDropRetries = 0
local MAX_PENDING_DROP_RETRIES = math.huge -- retry forever until recovered
local interruptedPetTarget = nil
local petTargetHighlight = nil
local petTargetBillboard = nil
local lastPetVisualTarget = nil

local autoSlayEnabledByUs = false
local autoSlayButtonCache = nil
local lastSlayClick = 0

local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local EggRewards
pcall(function()
    EggRewards = require(ReplicatedStorage.Game.Eggs.EggRewards)
end)

local saveConfig, logFunc, isInDanger, fleeToBase, setupCharMonitor
local equipSword, setAutoSlay, autoAttack, forceReturnToBase, isHoldingPet, forceTweenTo
local checkPetDrop, checkHeldPetDrop, isPetAttached, isPetConsumed, clearPendingDrop
local getCentralBasePosition

-- ===== Utilities =====
local function getHRP()
    local c = player.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function isCharacterDead()
    local c = player.Character
    if not c then return true end
    local hum = c:FindFirstChildOfClass("Humanoid")
    if not hum then return true end
    return hum.Health <= 0
end

local function getWorld() return workspace:FindFirstChild("GameWorld") end
local function getGrove()
    local w = getWorld()
    return w and w:FindFirstChild("GuardianGrove")
end
local function getEggFolder()
    local g = getGrove()
    return g and g:FindFirstChild("Eggs")
end
local function getPlotsFolder()
    local w = getWorld()
    return w and w:FindFirstChild("Plots")
end
local function getMyPlot()
    local plots = getPlotsFolder()
    if not plots then return nil end
    for _, plot in ipairs(plots:GetChildren()) do
        if plot:GetAttribute("OwnerId") == player.UserId then
            return plot
        end
    end
end
local function getBasePosition()
    local plot = getMyPlot()
    if not plot then return nil end
    local spawn = plot:FindFirstChild("PlotSpawn", true)
    if spawn and spawn:IsA("BasePart") then
        return spawn.Position + Vector3.new(0, 6, 0)
    end
end

-- ═══════════════════════════════════════════
-- getCentralBasePosition — centroid ของ PlotSpawn ทั้งหมด
-- ═══════════════════════════════════════════
getCentralBasePosition = function()
    local plots = getPlotsFolder()
    if not plots then return getBasePosition() end

    local positions = {}
    for _, plot in ipairs(plots:GetChildren()) do
        local spawn = plot:FindFirstChild("PlotSpawn", true)
        if spawn and spawn:IsA("BasePart") then
            table.insert(positions, spawn.Position)
        end
    end

    if #positions == 0 then return getBasePosition() end

    local sum = Vector3.new(0, 0, 0)
    for _, pos in ipairs(positions) do
        sum = sum + pos
    end
    local centroid = sum / #positions

    local bestPos = nil
    local bestDist = math.huge
    for _, pos in ipairs(positions) do
        local d = (pos - centroid).Magnitude
        if d < bestDist then
            bestDist = d
            bestPos = pos
        end
    end

    if bestPos then
        return bestPos + Vector3.new(0, 6, 0)
    end
    return getBasePosition()
end

local function parseNumber(str)
    str = tostring(str or "0"):lower()
    str = str:gsub(",", ""):gsub("%s+", "")
    local n = tonumber(str:match("[%d%.]+")) or 0
    local suffix = str:match("[%a]+") or ""
    local mult = {
        k = 1e3, m = 1e6, b = 1e9, t = 1e12,
        qa = 1e15, q = 1e15, qi = 1e18,
        sx = 1e21, sp = 1e24, oc = 1e27, no = 1e30
    }
    return n * (mult[suffix] or 1)
end

local function fmt(n)
    if not n or n <= 0 then return "0" end
    if n >= 1e30 then return string.format("%.1fNo", n/1e30) end
    if n >= 1e27 then return string.format("%.1fOc", n/1e27) end
    if n >= 1e24 then return string.format("%.1fSp", n/1e24) end
    if n >= 1e21 then return string.format("%.1fSx", n/1e21) end
    if n >= 1e18 then return string.format("%.1fQi", n/1e18) end
    if n >= 1e15 then return string.format("%.1fQa", n/1e15) end
    if n >= 1e12 then return string.format("%.1fT", n/1e12) end
    if n >= 1e9  then return string.format("%.1fB", n/1e9) end
    if n >= 1e6  then return string.format("%.1fM", n/1e6) end
    if n >= 1e3  then return string.format("%.1fK", n/1e3) end
    return string.format("%d", n)
end

local function getPart(obj)
    if not obj then return nil end
    if obj:IsA("BasePart") then return obj end
    if obj:IsA("Model") then
        return obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
    end
end

local function readValue(obj, names)
    for _, name in ipairs(names) do
        local value = obj:GetAttribute(name)
        if value ~= nil then return value end
        local child = obj:FindFirstChild(name, true)
        if child and child:IsA("ValueBase") then return child.Value end
    end
end

local function getZone(obj)
    local names = {"ZoneId", "ZoneID", "Zone"}
    local p = obj
    while p and p ~= workspace do
        for _, name in ipairs(names) do
            local v = p:GetAttribute(name)
            if v ~= nil then return tostring(v) end
        end
        if p.Name:lower():find("zone") then return p.Name end
        p = p.Parent
    end
end

-- ===== STRICT attached detection =====
isPetAttached = function(pet)
    if not pet or not pet.Parent then return false end
    local char = player.Character
    if not char then return false end
    if pet:IsDescendantOf(char) then return true end
    return false
end

isPetConsumed = function(pet)
    if not pet then return false end
    return pet.Parent == nil
end

-- ===== isHoldingPet =====
isHoldingPet = function()
    local char = player.Character
    if not char then return false, nil end
    for _, child in ipairs(char:GetChildren()) do
        if child:IsA("Model") and child ~= char then
            local hasHumanoid = child:FindFirstChildWhichIsA("Humanoid", true) ~= nil
            local petAttr = child:GetAttribute("PetName") or child:GetAttribute("CharacterName")
                or child:GetAttribute("PetId") or child:GetAttribute("Species")
            if hasHumanoid or petAttr then return true, "child:" .. child.Name end
        end
    end
    for _, attr in ipairs({"HoldingPet","CarriedPet","HeldPet","PetHeld","HasPet","CurrentPet","EquippedPet"}) do
        local v = char:GetAttribute(attr)
        if v == true or (type(v) == "string" and v ~= "") or (type(v) == "number" and v > 0) then
            return true, "attr:" .. attr
        end
    end
    return false, nil
end

-- ===== GUI Button Fire =====
local function fireGuiButton(button)
    if not button then return false end
    local fired = false
    local pos = button.AbsolutePosition + (button.AbsoluteSize * 0.5)
    local inset = GuiService:GetGuiInset()
    if type(getconnections) == "function" then
        local sigs = {}
        pcall(function() table.insert(sigs, {sig = button.Activated, needInput = false}) end)
        pcall(function() table.insert(sigs, {sig = button.MouseButton1Click, needInput = false}) end)
        pcall(function() table.insert(sigs, {sig = button.MouseButton1Down, needInput = false}) end)
        pcall(function() table.insert(sigs, {sig = button.MouseButton1Up, needInput = false}) end)
        pcall(function() table.insert(sigs, {sig = button.InputBegan, needInput = true}) end)
        pcall(function() table.insert(sigs, {sig = button.InputEnded, needInput = true}) end)
        local fakeInput = {
            UserInputType = Enum.UserInputType.MouseButton1,
            UserInputState = Enum.UserInputState.Begin,
            Position = Vector3.new(pos.X, pos.Y, 0)
        }
        for _, item in ipairs(sigs) do
            pcall(function()
                for _, conn in ipairs(getconnections(item.sig)) do
                    if conn.Function then
                        if item.needInput then pcall(conn.Function, fakeInput)
                        else pcall(conn.Function) end
                        fired = true
                    end
                end
            end)
        end
        if fired then return true end
    end
    if type(firesignal) == "function" then
        pcall(function() firesignal(button.Activated) end)
        pcall(function() firesignal(button.MouseButton1Click) end)
        pcall(function() firesignal(button.MouseButton1Down) end)
        pcall(function() firesignal(button.MouseButton1Up) end)
        return true
    end
    pcall(function() button.Activated:Fire() end)
    pcall(function() button.MouseButton1Click:Fire() end)
    pcall(function()
        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 0)
        task.wait(0.05)
        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 0)
    end)
    pcall(function()
        VirtualInputManager:SendTouchEvent(0, 0, pos.X - inset.X, pos.Y - inset.Y, true)
        task.wait(0.05)
        VirtualInputManager:SendTouchEvent(0, 0, pos.X - inset.X, pos.Y - inset.Y, false)
    end)
    return true
end

-- ===== AutoSlay =====
local function getButtonLabelText(btn)
    local texts = {}
    pcall(function() if btn.Text and btn.Text ~= "" then table.insert(texts, btn.Text) end end)
    pcall(function()
        for _, d in ipairs(btn:GetDescendants()) do
            if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text and d.Text ~= "" then
                table.insert(texts, d.Text)
            end
        end
    end)
    return table.concat(texts, " "):lower()
end

local function findAutoSlayButton()
    local pg = player:FindFirstChild("PlayerGui")
    if not pg then return nil end
    if autoSlayButtonCache and autoSlayButtonCache.Parent then return autoSlayButtonCache end
    local gui = pg:FindFirstChild("AutoSlay")
    if gui then
        local holder = gui:FindFirstChild("Holder")
        local btn = holder and holder:FindFirstChild("Button")
        if btn and btn:IsA("GuiButton") then
            autoSlayButtonCache = btn
            return btn
        end
    end
    local candidates = {}
    local myGui = pg:FindFirstChild("AutoEggPetUI")
    for _, desc in ipairs(pg:GetDescendants()) do
        if desc:IsA("GuiButton") and not (myGui and desc:IsDescendantOf(myGui)) then
            local nameLow = desc.Name:lower()
            local parentName = desc.Parent and desc.Parent.Name:lower() or ""
            local gpName = desc.Parent and desc.Parent.Parent and desc.Parent.Parent.Name:lower() or ""
            local label = getButtonLabelText(desc)
            if nameLow:find("autoslay") or nameLow:find("auto_slay")
                or parentName:find("autoslay") or gpName:find("autoslay")
                or label:find("auto slay") then
                local score = 0
                if desc.Visible then score += 10 end
                if desc.AbsoluteSize.X > 20 then score += 5 end
                if label:find("auto slay") then score += 20 end
                table.insert(candidates, {btn = desc, score = score})
            end
        end
    end
    table.sort(candidates, function(a, b) return a.score > b.score end)
    if candidates[1] then
        autoSlayButtonCache = candidates[1].btn
        return autoSlayButtonCache
    end
    return nil
end

local function getAutoSlaySignature(btn)
    if not btn then return "" end
    local parts = {}
    local function add(v) table.insert(parts, tostring(v)) end
    pcall(function() add(btn.Text) end)
    pcall(function() add(btn.Image) end)
    pcall(function() add(btn.BackgroundColor3) end)
    pcall(function()
        for k, v in pairs(btn:GetAttributes()) do add(k.."="..tostring(v)) end
    end)
    return table.concat(parts, "|")
end

local function isAutoSlayOn(btn)
    if not btn then return false end
    local sig = getAutoSlaySignature(btn)
    local low = sig:lower()
    for _, attr in ipairs({"Enabled","On","Active","IsOn","State","Toggled"}) do
        if btn:GetAttribute(attr) == true then return true end
        if btn.Parent and btn.Parent:GetAttribute(attr) == true then return true end
    end
    if sig:find("104151406410850") then return true end
    if low:find("off") or low:find("ปิด") then return false end
    if low:find("on") or low:find("เปิด") or low:find("active") then return true end
    local okR, r = pcall(function() return btn.BackgroundColor3.R end)
    local okG, g = pcall(function() return btn.BackgroundColor3.G end)
    if okR and okG then
        if g > r + 0.15 and g > 0.4 then return true end
        if r > g + 0.15 and r > 0.4 then return false end
    end
    return autoSlayEnabledByUs
end

setAutoSlay = function(enabled)
    local btn = findAutoSlayButton()
    if not btn then return false, "no_button" end
    local currentOn = isAutoSlayOn(btn)
    if enabled == currentOn then autoSlayEnabledByUs = enabled; return true, "already" end
    if os.clock() - lastSlayClick < 0.4 then return currentOn, "cooldown" end
    lastSlayClick = os.clock()
    local beforeSig = getAutoSlaySignature(btn)
    fireGuiButton(btn)
    task.wait(0.25)
    local afterSig = getAutoSlaySignature(btn)
    autoSlayEnabledByUs = enabled
    if afterSig ~= beforeSig then return true, "toggled" end
    local pos = btn.AbsolutePosition + (btn.AbsoluteSize * 0.5)
    pcall(function()
        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 0)
        task.wait(0.08)
        VirtualInputManager:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 0)
    end)
    task.wait(0.2)
    return enabled, "forced"
end

-- ===== Weapon =====
local function findEggWeapon()
    local containers = {}
    if player.Character then table.insert(containers, player.Character) end
    local bp = player:FindFirstChildOfClass("Backpack")
    if bp then table.insert(containers, bp) end
    for _, container in ipairs(containers) do
        for _, item in ipairs(container:GetChildren()) do
            if item:IsA("Tool") and item:HasTag("EquippedSwordTool") then return item, "tag:EquippedSwordTool" end
        end
    end
    for _, container in ipairs(containers) do
        for _, item in ipairs(container:GetChildren()) do
            if item:IsA("Tool") and item:HasTag("BatTool") then return item, "tag:BatTool" end
        end
    end
    local weaponKeywords = {"scythe", "anchor", "sword", "katana", "reaper", "blade", "dagger", "spear"}
    for _, container in ipairs(containers) do
        for _, item in ipairs(container:GetChildren()) do
            if item:IsA("Tool") then
                local lname = item.Name:lower()
                for _, kw in ipairs(weaponKeywords) do
                    if lname:find(kw) then return item, "name:" .. kw end
                end
            end
        end
    end
    return nil, "no_weapon"
end

local function clickHotbarSlot(tool)
    if not tool then return false end
    local pg = player:FindFirstChild("PlayerGui")
    if not pg then return false end
    local toolNameLow = tool.Name:lower()
    local myGui = pg:FindFirstChild("AutoEggPetUI")
    for _, desc in ipairs(pg:GetDescendants()) do
        if desc:IsA("GuiButton") and not (myGui and desc:IsDescendantOf(myGui)) then
            local txt = getButtonLabelText(desc)
            local nameLow = desc.Name:lower()
            if txt:find(toolNameLow, 1, true) or nameLow:find(toolNameLow, 1, true) then
                fireGuiButton(desc)
                task.wait(0.15)
                if tool.Parent == player.Character then return true end
            end
        end
    end
    return false
end

equipSword = function()
    local char = player.Character
    if not char then return false, "no_char" end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return false, "no_hum" end
    if hum.Health <= 0 then return false, "dead" end
    local tool, source = findEggWeapon()
    if not tool then return false, "no_egg_weapon" end
    if tool.Parent == char then return true, "already:" .. source end
    pcall(function() hum:EquipTool(tool) end)
    task.wait(0.15)
    if tool.Parent == char then return true, "equip_tool:" .. source end
    if clickHotbarSlot(tool) then return true, "hotbar:" .. source end
    pcall(function() tool.Parent = char end)
    task.wait(0.1)
    if tool.Parent == char then return true, "direct:" .. source end
    return false, "failed:" .. source
end

local lastAttackAt = 0
autoAttack = function(force)
    local now = os.clock()
    if not force and (now - lastAttackAt) < 0.25 then return end
    lastAttackAt = now
    local char = player.Character
    if not char then return end
    local tool = char:FindFirstChildOfClass("Tool")
    if not tool then equipSword(); return end
    if not (tool:HasTag("EquippedSwordTool") or tool:HasTag("BatTool")) then
        equipSword(); return
    end
    pcall(function() tool:Activate() end)
    if type(getconnections) == "function" then
        pcall(function()
            for _, conn in ipairs(getconnections(tool.Activated)) do
                if conn.Function then pcall(conn.Function) end
            end
        end)
    elseif type(firesignal) == "function" then
        pcall(function() firesignal(tool.Activated) end)
    end
end

-- ===== Danger =====
isInDanger = function()
    if dangerIgnoreUntil > 0 and os.clock() < dangerIgnoreUntil then
        return false, "ignored"
    end
    local now = os.clock()
    if isCharacterDead() then return true, "dead" end
    if now - recentlyHitAt < RECENTLY_HIT_WINDOW then return true, "hit" end
    if now - recentlyChasedAt < RECENTLY_CHASED_WINDOW then return true, "chased" end
    local char = player.Character
    if char and char:FindFirstChild("ChaseFlash") then
        recentlyChasedAt = now
        return true, "chased_live"
    end
    return false, nil
end

setupCharMonitor = function()
    local char = player.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    local myLastHealth = hum.Health
    lastHealth = myLastHealth
    hum.HealthChanged:Connect(function(newHP)
        if not hum.Parent then return end
        if player.Character ~= char then return end
        if myLastHealth and newHP < myLastHealth - 0.1 then
            recentlyHitAt = os.clock()
            print(string.format("[BOSS] hit: %.0f -> %.0f", myLastHealth, newHP))
        end
        myLastHealth = newHP
        lastHealth = newHP

        -- Boss knockback may detach the pet a moment after the damage event.
        if currentlyHeldPet then
            task.spawn(function()
                for _ = 1, 8 do
                    task.wait(0.12)
                    if not currentlyHeldPet then break end
                    if checkHeldPetDrop() then
                        print("[BOSS] ★ damage caused pet drop → queued for pickup")
                        break
                    end
                end
            end)
        end
    end)
    task.spawn(function()
        while char.Parent do
            task.wait(0.3)
            if char:FindFirstChild("ChaseFlash") then recentlyChasedAt = os.clock() end
        end
    end)
end

local function stopTween()
    if currentTween then
        pcall(function() currentTween:Cancel() end)
        currentTween = nil
    end
end

-- ===== Drop Detection =====
checkPetDrop = function(pet)
    if pet and pet.Parent then
        if pendingDropPet ~= pet then
            pendingDropRetries = 0
        end
        pendingDropPet = pet
        visited[pet] = nil
        visitedAt[pet] = nil
        petAttempts[pet] = nil
        print("[PET] ★ DROP registered: " .. pet.Name)
        return true
    end
    return false
end

clearPendingDrop = function(reason)
    if pendingDropPet then
        print("[PET] ★ clear pending drop: " .. (pendingDropPet.Name or "nil") .. " (" .. tostring(reason) .. ")")
        if pendingDropPet.Parent then
            visited[pendingDropPet] = nil
            visitedAt[pendingDropPet] = nil
            petAttempts[pendingDropPet] = nil
        end
        pendingDropPet = nil
        pendingDropRetries = 0
    end
end

checkHeldPetDrop = function()
    if not currentlyHeldPet then return false end
    if not currentlyHeldPet.Parent then
        print("[PET] held pet consumed → clear")
        currentlyHeldPet = nil
        return false
    end
    if isPetAttached(currentlyHeldPet) then
        return false
    end
    print("[PET] ★★★ HELD PET DETACHED: " .. currentlyHeldPet.Name)
    local dropped = currentlyHeldPet
    currentlyHeldPet = nil
    return checkPetDrop(dropped)
end

-- ★★★ v25: forceReturnToBase — normal speed (RETURN_SPEED_MULT=1) ★★★
forceReturnToBase = function()
    local basePos = getCentralBasePosition()
    local hrp = getHRP()
    if not basePos or not hrp then return false end
    if isCharacterDead() then return false end
    local distance = (hrp.Position - basePos).Magnitude
    if distance < IDLE_BASE_THRESHOLD then return true end
    stopTween()
    local duration = math.max(distance / math.max(speed * RETURN_SPEED_MULT, 1), 0.1)
    local tween = TweenService:Create(
        hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear),
        {CFrame = CFrame.new(basePos)}
    )
    currentTween = tween
    tween:Play()
    local finished = false
    local conn
    conn = tween.Completed:Connect(function()
        finished = true
        if conn then conn:Disconnect() end
    end)
    local startAt = os.clock()
    while running and not finished do
        if isCharacterDead() then stopTween(); break end
        if checkHeldPetDrop() then
            print("[FLEE] ★ held pet dropped → abort")
            stopTween()
            return false
        end
        if (os.clock() - startAt) > (duration + 3) then stopTween(); break end
        task.wait(0.05)
    end
    if conn then conn:Disconnect() end
    if currentTween == tween then currentTween = nil end
    return finished
end

forceTweenTo = function(position, watchDrop)
    local hrp = getHRP()
    if not hrp or not running then return false end
    if isCharacterDead() then return false end
    stopTween()
    local distance = (hrp.Position - position).Magnitude
    if distance < 2 then return true end
    local duration = math.max(distance / math.max(speed * RETURN_SPEED_MULT, 1), 0.1)
    local tween = TweenService:Create(
        hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear),
        {CFrame = CFrame.new(position)}
    )
    currentTween = tween
    tween:Play()
    local finished = false
    local conn
    conn = tween.Completed:Connect(function()
        finished = true
        if conn then conn:Disconnect() end
    end)
    local startAt = os.clock()
    while running and not finished do
        if isCharacterDead() then stopTween(); break end
        if watchDrop and checkHeldPetDrop() then
            print("[TWEEN] ★ held pet dropped → abort")
            stopTween()
            return false
        end
        if (os.clock() - startAt) > (duration + 3) then stopTween(); break end
        task.wait(0.05)
    end
    if conn then conn:Disconnect() end
    if currentTween == tween then currentTween = nil end
    return finished
end

fleeToBase = function()
    stopTween()
    local basePos = getBasePosition()
    local hrp = getHRP()
    if not basePos or not hrp then return end
    if isCharacterDead() then return end
    local distance = (hrp.Position - basePos).Magnitude
    if distance < 3 then return end
    local duration = math.max(distance / math.max(speed * 2, 1), 0.1)
    local tween = TweenService:Create(
        hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear),
        {CFrame = CFrame.new(basePos)}
    )
    currentTween = tween
    tween:Play()
    local finished = false
    local conn
    conn = tween.Completed:Connect(function()
        finished = true
        if conn then conn:Disconnect() end
    end)
    local startAt = os.clock()
    while running and not finished do
        if isCharacterDead() then stopTween(); break end
        if checkHeldPetDrop() then
            print("[FLEE] ★ held pet dropped mid-flee → abort!")
            stopTween()
            break
        end
        if (os.clock() - startAt) > (duration + 3) then stopTween(); break end
        task.wait(0.05)
    end
    if conn then conn:Disconnect() end
    if currentTween == tween then currentTween = nil end
end

-- ===== Egg helpers =====
local function getEggs()
    local result = {}
    local folder = getEggFolder()
    if folder then
        for _, egg in ipairs(folder:GetChildren()) do
            if getPart(egg) then table.insert(result, egg) end
        end
    else
        for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
            if getPart(egg) then table.insert(result, egg) end
        end
    end
    return result
end

local function getEggHP(egg)
    local hp = readValue(egg, {"HP","Hp","Health","CurrentHP","CurrentHealth"})
    if hp == nil then
        local h = egg:FindFirstChildWhichIsA("Humanoid", true)
        if h then hp = h.Health end
    end
    return tonumber(hp)
end

local function isEggAlive(egg)
    if not egg or not egg.Parent then return false end
    local state = tostring(egg:GetAttribute("State") or ""):lower()
    if state == "broken" or state == "hatched" or state == "destroyed"
        or state == "hatching" or state == "despawning" then return false end
    local hp = getEggHP(egg)
    if hp ~= nil and hp <= 0 then return false end
    return true
end

local function getEligibleEgg()
    local hrp = getHRP()
    local myPos = hrp and hrp.Position or nil
    local bestEgg, bestDist = nil, math.huge
    local nearestFallback, fallbackDist = nil, math.huge
    for _, egg in ipairs(getEggs()) do
        if egg.Parent and getZone(egg) == tostring(selectedZone) and isEggAlive(egg) then
            local part = getPart(egg)
            if part then
                local dist = myPos and (part.Position - myPos).Magnitude or 0
                if visited[egg] then
                    if dist < fallbackDist then fallbackDist = dist; nearestFallback = egg end
                else
                    if dist < bestDist then bestDist = dist; bestEgg = egg end
                end
            end
        end
    end
    if not bestEgg and nearestFallback then return nearestFallback end
    return bestEgg
end

-- ===== Pet income =====
local function getPetIncome(pet)
    local direct = readValue(pet, {"CashPerSecond","IncomePerSecond","MoneyPerSecond","PlacedCashPerSecond","CashPerSec","Income","PetIncome"})
    if direct ~= nil then
        local n = tonumber(direct) or parseNumber(direct)
        if n and n > 0 then return n end
    end
    if EggRewards then
        local name = readValue(pet, {"CharacterName","CharacterId","Species","PetName"})
        if not name then
            local pn = pet.Name
            if pn and pn ~= "" and not pn:match("^Model$") and not pn:match("^Character$") then name = pn end
        end
        local size = readValue(pet, {"SizeMult","SizeMultiplier","Scale"}) or 1
        local mutation = readValue(pet, {"Mutation","MutationName"}) or "None"
        local weight = readValue(pet, {"WeightKg","Weight","EggWeight"}) or 1
        local variant = readValue(pet, {"Variant","VariantName"}) or "Normal"
        local legacy = readValue(pet, {"Legacy","IsLegacy"}) or false
        if name then
            local ok, result = pcall(function()
                return EggRewards.PlacedCashPerSecond(tostring(name), tonumber(size) or 1, tostring(mutation), tonumber(weight) or 1, tostring(variant), legacy == true)
            end)
            if ok and tonumber(result) and tonumber(result) > 0 then return tonumber(result) end
        end
    end
    local part = getPart(pet)
    if part then
        local value = readValue(part, {"CashPerSecond","IncomePerSecond","Income"})
        return tonumber(value) or 0
    end
    return 0
end

local function isAvailable(pet)
    if IGNORE_RESERVED then return true end
    local reserved = pet:GetAttribute("ReservedUserId")
    return reserved == nil or reserved == 0 or reserved == "" or reserved == player.UserId
end

-- ===== Stage-only pet scanner (exclude every Plot/base) =====
local function isPetInSelectedZone(pet)
    if not pet or not pet.Parent or not selectedZone then
        return false
    end

    -- Pets must exist inside GuardianGrove, never inside player/other plots.
    local grove = getGrove()
    if not grove or not pet:IsDescendantOf(grove) then
        return false
    end

    local plots = getPlotsFolder()
    if plots and pet:IsDescendantOf(plots) then
        return false
    end

    -- A pet is eligible only when its own hierarchy identifies the selected stage.
    if getZone(pet) ~= tostring(selectedZone) then
        return false
    end

    return true
end

local function findAllPets()
    local pets = {}
    local seen = {}
    local grove = getGrove()

    if not grove or not selectedZone then
        return pets
    end

    local function add(pet)
        if not pet or seen[pet] or not pet:IsA("Model") then
            return
        end
        if not isPetInSelectedZone(pet) or not getPart(pet) then
            return
        end

        -- Ignore eggs and non-pet NPCs; keep known pickup tags or pet identity data.
        if pet.Name:match("^Egg%d+$") then
            return
        end
        local tagged = CollectionService:HasTag(pet, "CharacterPickup")
            or CollectionService:HasTag(pet, "StealablePet")
            or CollectionService:HasTag(pet, "PickupPet")
            or CollectionService:HasTag(pet, "Pet")
        local petIdentity = readValue(pet, {
            "PetId", "PetName", "CharacterName", "CharacterId", "Species"
        }) ~= nil
        local pickupPrompt = pet:FindFirstChild("PickupPrompt", true) ~= nil
            or pet:FindFirstChildWhichIsA("ProximityPrompt", true) ~= nil
            or pet:FindFirstChildWhichIsA("ClickDetector", true) ~= nil

        if not (tagged or petIdentity or pickupPrompt) then
            return
        end

        seen[pet] = true
        table.insert(pets, pet)
    end

    -- Scan only the selected zone's descendants. Never scan Workspace or Plots globally.
    for _, obj in ipairs(grove:GetDescendants()) do
        if obj:IsA("Model") then
            add(obj)
        end
    end

    -- Tags may be placed on a model outside the direct scan path; still require
    -- that the model belongs to GuardianGrove and the selected zone.
    for _, tag in ipairs({"CharacterPickup", "StealablePet", "PickupPet", "Pet"}) do
        for _, pet in ipairs(CollectionService:GetTagged(tag)) do
            add(pet)
        end
    end

    return pets
end

local function getEligiblePet()
    local bestPet
    local bestIncome = -1
    local now = os.clock()

    for _, pet in ipairs(findAllPets()) do
        local vt = visitedAt[pet]
        if pet.Parent
            and isPetInSelectedZone(pet)
            and not (vt and (now - vt) < VISITED_COOLDOWN)
            and isAvailable(pet) then

            local income = getPetIncome(pet)
            if income >= minIncome and income > bestIncome then
                bestIncome = income
                bestPet = pet
            end
        end
    end

    return bestPet, bestIncome
end

-- แสดงเป้าหมายขโมยให้เห็นชัด และอัปเดตเป้าหมายปัจจุบัน
local function updatePetTargetVisual()
    local target = nil
    if enablePetSteal then
        if pendingDropPet and pendingDropPet.Parent then
            target = pendingDropPet
        else
            target = getEligiblePet()
        end
    end
    if target == lastPetVisualTarget and target and target.Parent then return end
    lastPetVisualTarget = target
    if petTargetHighlight then pcall(function() petTargetHighlight:Destroy() end) end
    if petTargetBillboard then pcall(function() petTargetBillboard:Destroy() end) end
    petTargetHighlight, petTargetBillboard = nil, nil
    if not target or not target.Parent then return end

    local h = Instance.new("Highlight")
    h.Name = "AutoPetStealTargetHighlight"
    h.Adornee = target
    h.FillColor = Color3.fromRGB(255, 190, 40)
    h.OutlineColor = Color3.fromRGB(255, 70, 70)
    h.FillTransparency = 0.45
    h.OutlineTransparency = 0
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = target
    petTargetHighlight = h

    local part = getPart(target)
    if part then
        local bb = Instance.new("BillboardGui")
        bb.Name = "AutoPetStealTargetLabel"
        bb.Adornee = part
        bb.Size = UDim2.fromOffset(190, 42)
        bb.StudsOffset = Vector3.new(0, 3.5, 0)
        bb.AlwaysOnTop = true
        bb.Parent = player:WaitForChild("PlayerGui")
        local label = Instance.new("TextLabel")
        label.Size = UDim2.fromScale(1, 1)
        label.BackgroundColor3 = Color3.fromRGB(25, 20, 10)
        label.BackgroundTransparency = 0.15
        label.TextColor3 = Color3.fromRGB(255, 225, 100)
        label.TextStrokeTransparency = 0
        label.Font = Enum.Font.GothamBold
        label.TextScaled = true
        label.Text = "★ ขโมย: " .. target.Name
        label.Parent = bb
        Instance.new("UICorner", label).CornerRadius = UDim.new(0, 7)
        petTargetBillboard = bb
    end
end

-- ===== Tween =====
local function tweenTo(position, context)
    local hrp = getHRP()
    if not hrp or not running then return false end
    if isInDanger() then return false end
    if isCharacterDead() then return false end
    if context == "egg" and not enableEggHunt then return false end
    if context == "pet" and not enablePetSteal then return false end

    stopTween()
    local distance = (hrp.Position - position).Magnitude
    local duration = math.max(distance / math.max(speed, 1), 0.1)
    local tween = TweenService:Create(
        hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear),
        {CFrame = CFrame.new(position)}
    )
    currentTween = tween
    tween:Play()
    local finished = false
    local conn
    conn = tween.Completed:Connect(function()
        finished = true
        if conn then conn:Disconnect() end
    end)
    local startAt = os.clock()
    while running and not finished do
        -- ขโมยสัตว์มีลำดับสูงกว่าไข่: ยกเลิก Tween ไปไข่ทันทีเมื่อพบเป้าหมาย
        if context == "egg" and enablePetSteal then
            local urgentPet = (pendingDropPet and pendingDropPet.Parent) and pendingDropPet or nil
            if not urgentPet then urgentPet = getEligiblePet() end
            if urgentPet and urgentPet.Parent then
                interruptedPetTarget = urgentPet
                stopTween()
                print("[PRIORITY] พบสัตว์ " .. urgentPet.Name .. " → ยกเลิกขุดไข่และไปขโมยทันที")
                return false
            end
        end
        if isInDanger() then stopTween(); return false end
        if isCharacterDead() then stopTween(); return false end
        if context == "egg" and not enableEggHunt then stopTween(); return false end
        if context == "pet" and not enablePetSteal then stopTween(); return false end
        if context == "egg" and checkHeldPetDrop() then
            print("[TWEEN] ★ held pet dropped → abort (egg)")
            stopTween()
            return false
        end
        if (os.clock() - startAt) > (duration + 3) then stopTween(); return false end
        task.wait(0.05)
    end
    if conn then conn:Disconnect() end
    if currentTween == tween then currentTween = nil end
    return running and finished
end

-- ═══════════════════════════════════════════
-- ★★★ v25: INSTANT PICKUP — minimal waits ★★★
-- ═══════════════════════════════════════════
local function tryPickupFast(pet)
    if not running or not pet or not pet.Parent then return false, "no_pet" end
    if not characterReady then return false, "not_ready" end
    if not enablePetSteal then return false, "toggle_off" end
    if isInDanger() then return false, "danger" end

    local targetPos = nil
    local prompt = pet:FindFirstChildWhichIsA("ProximityPrompt", true)
    local promptPart = nil
    if prompt then
        local pp = prompt.Parent
        if pp and pp:IsA("Attachment") then pp = pp.Parent end
        if pp and pp:IsA("BasePart") then
            promptPart = pp
            targetPos = pp.Position
        end
    end
    if not targetPos then
        local part = getPart(pet)
        if not part then return false, "no_pet" end
        targetPos = part.Position
    end

    if not tweenTo(targetPos + Vector3.new(0, 2, 0), "pet") then
        if not enablePetSteal then return false, "toggle_off" end
        return false, (isInDanger() and "danger" or "tween_failed")
    end

    if not running then return false, "no_pet" end
    if isPetAttached(pet) or isPetConsumed(pet) then return true, "success_already" end

    -- Distance check → re-tween if needed
    local hrp = getHRP()
    if prompt and promptPart and hrp then
        local d = (hrp.Position - promptPart.Position).Magnitude
        local maxDist = prompt.MaxActivationDistance
        if d > maxDist - 1 then
            if not tweenTo(promptPart.Position + Vector3.new(0, 1, 0), "pet") then
                return false, (isInDanger() and "danger" or "tween_failed")
            end
        end
    end

    if isPetAttached(pet) or isPetConsumed(pet) then return true, "success_already" end
    if not enablePetSteal then return false, "toggle_off" end
    if isInDanger() then return false, "danger" end

    -- ★★★ v25: Method 1 — ProximityPrompt (FAST: 0.15s check) ★★★
    if prompt and prompt.Enabled then
        pcall(function()
            prompt:InputHoldBegin()
            task.wait(math.max(prompt.HoldDuration or 0, 0.05))
            prompt:InputHoldEnd()
        end)
        task.wait(0.15)  -- ★ was 1.5s → 0.15s
        if isPetAttached(pet) then return true, "success_prompt" end
        if isPetConsumed(pet) then return true, "success_prompt_consumed" end
    end

    if not enablePetSteal then return false, "toggle_off" end
    if isInDanger() then return false, "danger" end

    -- ★★★ v25: Method 2 — ClickDetector (FAST: 0.1s check) ★★★
    local cd = pet:FindFirstChildWhichIsA("ClickDetector", true)
    if cd then
        pcall(function()
            if type(fireclickdetector) == "function" then
                fireclickdetector(cd)
            elseif type(firesignal) == "function" then
                firesignal(cd.MouseClick)
            end
        end)
        task.wait(0.1)  -- ★ was 1.5s → 0.1s
        if isPetAttached(pet) then return true, "success_click" end
        if isPetConsumed(pet) then return true, "success_click_consumed" end
    end

    if isInDanger() then return false, "danger" end

    -- ★★★ v25: Method 3 — Touch (FAST: 0.1s check) ★★★
    if hrp then
        local p = getPart(pet)
        if p then
            if type(firetouchinterest) == "function" then
                pcall(function()
                    firetouchinterest(hrp, p, 0)
                    task.wait(0.03)
                    firetouchinterest(hrp, p, 1)
                end)
                task.wait(0.1)
                if isPetAttached(pet) then return true, "success_touch" end
                if isPetConsumed(pet) then return true, "success_touch_consumed" end
            end
            pcall(function() hrp.CFrame = p.CFrame end)
            task.wait(0.1)
            if isPetAttached(pet) then return true, "success_tp" end
            if isPetConsumed(pet) then return true, "success_tp_consumed" end
        end
    end

    return false, "failed_all_methods"
end

-- ═══════════════════════════════════════════
-- ★★★ v25: returnToBaseAndWait — NORMAL SPEED + NO WAIT ★★★
-- ═══════════════════════════════════════════
local function returnToBaseAndWait(watchPet)
    local basePos = getCentralBasePosition()
    local hrp = getHRP()
    if basePos and hrp then
        local distance = (hrp.Position - basePos).Magnitude
        if distance >= IDLE_BASE_THRESHOLD then
            stopTween()
            -- ★ v25: speed * 1 (normal) — same as user setting
            local duration = math.max(distance / math.max(speed * RETURN_SPEED_MULT, 1), 0.1)
            print(string.format("[RETURN] central (dist=%.0f dur=%.1fs @ speed %d)", distance, duration, speed))
            local tween = TweenService:Create(
                hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear),
                {CFrame = CFrame.new(basePos)}
            )
            currentTween = tween
            tween:Play()
            local finished = false
            local conn
            conn = tween.Completed:Connect(function()
                finished = true
                if conn then conn:Disconnect() end
            end)
            local startAt = os.clock()
            while running and not finished do
                if isCharacterDead() then stopTween(); break end
                if watchPet and watchPet.Parent and not isPetAttached(watchPet) then
                    print("[RETURN] ★ pet detached → abort")
                    checkPetDrop(watchPet)
                    if currentlyHeldPet == watchPet then currentlyHeldPet = nil end
                    stopTween()
                    return
                end
                if (os.clock() - startAt) > (duration + 3) then stopTween(); break end
                task.wait(0.05)
            end
            if conn then conn:Disconnect() end
            if currentTween == tween then currentTween = nil end
        end
    end

    -- ★★★ v25: BASE_WAIT = 0 → loop doesn't run → no wait ★★★
    if BASE_WAIT > 0 and running and not isCharacterDead() then
        local endAt = os.clock() + BASE_WAIT
        while running and os.clock() < endAt do
            if watchPet and watchPet.Parent and not isPetAttached(watchPet) then
                print("[BASE WAIT] ★ pet detached → abort")
                checkPetDrop(watchPet)
                if currentlyHeldPet == watchPet then currentlyHeldPet = nil end
                return
            end
            if isInDanger() then fleeToBase(); return end
            if pendingDropPet and pendingDropPet.Parent then return end
            task.wait(0.05)
        end
    end
end

-- ═══════════════════════════════════════════
-- pickupOnePet — v25: fast return, no wait
-- ═══════════════════════════════════════════
local function pickupOnePet(pet, income, isPendingDrop)
    if not running or not pet or not pet.Parent then return false end
    if not characterReady then return false end
    if not enablePetSteal then return false end

    if not isPendingDrop then
        petAttempts[pet] = (petAttempts[pet] or 0) + 1
        if petAttempts[pet] > MAX_PET_ATTEMPTS then
            print("[PET] skip: " .. pet.Name .. " (max attempts)")
            visitedAt[pet] = os.clock()
            petAttempts[pet] = nil
            if isHoldingPet() then returnToBaseAndWait() end
            return false
        end
    end

    print(string.format("[PET] ★ target: %s | income=%s%s",
        pet.Name, fmt(income), isPendingDrop and " [PENDING DROP]" or ""))
    local success, reason = tryPickupFast(pet)

    if success then
        petAttempts[pet] = nil
        visitedAt[pet] = os.clock()
        print("[PET] ★ picked: " .. pet.Name .. " (" .. reason .. ") — RETURNING IMMEDIATELY")

        if isPetAttached(pet) then
            print("[PET] ★ attached → track currentlyHeldPet")
            currentlyHeldPet = pet
            returnToBaseAndWait(pet)
            if pet.Parent and not isPetAttached(pet) then
                print("[PET] ★ DROPPED during base return!")
                if currentlyHeldPet == pet then currentlyHeldPet = nil end
                return false
            end
            if currentlyHeldPet == pet then
                currentlyHeldPet = nil
                print("[PET] ★ safely at central plot")
            end
            return true
        elseif isPetConsumed(pet) then
            print("[PET] ★ consumed (stored server-side)")
            returnToBaseAndWait(nil)
            return true
        else
            print("[PET] ! weird state: not attached, not consumed")
            return false
        end
    elseif reason == "danger" then
        if not isPendingDrop then
            petAttempts[pet] = math.max(0, (petAttempts[pet] or 1) - 1)
        end
        fleeToBase()
        return false
    elseif reason == "toggle_off" then
        if not isPendingDrop then
            petAttempts[pet] = math.max(0, (petAttempts[pet] or 1) - 1)
        end
        if isHoldingPet() then
            local basePos = getCentralBasePosition()
            if basePos then tweenTo(basePos) end
        end
        return false
    elseif reason == "not_ready" then
        if not isPendingDrop then
            petAttempts[pet] = math.max(0, (petAttempts[pet] or 1) - 1)
        end
        return false
    else
        print("[PET] ★ pickup failed (" .. tostring(reason) .. ") — retry")
        task.wait(0.2)  -- ★ was 0.3 → 0.2
        return false
    end
end

local function huntEgg(egg)
    if not egg or not egg.Parent then return end
    local part = getPart(egg)
    if not part then return end
    if not enableEggHunt then return end

    if not tweenTo(part.Position + Vector3.new(0, 4, 0), "egg") then
        if interruptedPetTarget and interruptedPetTarget.Parent and enablePetSteal then
            local urgent = interruptedPetTarget
            interruptedPetTarget = nil
            pickupOnePet(urgent, getPetIncome(urgent), false)
            return
        end
        if isInDanger() then fleeToBase() end
        return
    end

    while running and egg.Parent and isEggAlive(egg) do
        if not enableEggHunt then return end
        if isInDanger() then fleeToBase(); return end
        if enablePetSteal then
            if pendingDropPet and pendingDropPet.Parent then return end
            local pet = getEligiblePet()
            if pet then return end
        end
        autoAttack()
        task.wait(0.3)
    end
    if not isEggAlive(egg) then
        visited[egg] = true
        print("[EGG] BROKEN: " .. egg.Name)
    end
end

-- ===== mainLoop =====
local function mainLoop()
    local lastSave = os.clock()
    local lastSlayCheck = 0
    local lastSwordCheck = 0
    local lastAttack = 0
    local lastDropCheck = 0

    while running do
        local ok, err = pcall(function()
            pcall(updatePetTargetVisual)
            if os.clock() - lastSave > 10 then
                if saveConfig then pcall(saveConfig) end
                lastSave = os.clock()
            end

            if not enableEggHunt and not enablePetSteal then
                if characterReady and not isCharacterDead() then
                    local holding = isHoldingPet()
                    local basePos = getCentralBasePosition()
                    local hrp = getHRP()
                    if basePos and hrp and (hrp.Position - basePos).Magnitude > IDLE_BASE_THRESHOLD then
                        if holding then forceReturnToBase() end
                    end
                end
                task.wait(0.3); return
            end

            if not selectedZone then task.wait(0.5); return end

            if needsRespawnReturn then
                if characterReady and not isCharacterDead() then
                    local holding = isHoldingPet()
                    if holding then
                        if forceReturnToBase() then needsRespawnReturn = false end
                    else
                        needsRespawnReturn = false
                    end
                end
                task.wait(0.1); return
            end

            if not characterReady or isCharacterDead() then
                task.wait(0.3); return
            end

            if currentlyHeldPet then
                if checkHeldPetDrop() then
                    print("[MAIN] ★★★ held pet dropped")
                end
            end

            if os.clock() - lastDropCheck > 0.5 then
                lastDropCheck = os.clock()
                for pet, t in pairs(visitedAt) do
                    if pet and pet.Parent and (os.clock() - t) < DROP_SCAN_WINDOW then
                        if not isPetAttached(pet) then
                            if pendingDropPet ~= pet then
                                checkPetDrop(pet)
                                if currentlyHeldPet == pet then currentlyHeldPet = nil end
                            end
                            break
                        end
                    end
                end
            end

            if enableEggHunt then
                if os.clock() - lastSwordCheck > 2 then
                    equipSword()
                    lastSwordCheck = os.clock()
                end
                if os.clock() - lastSlayCheck > 3 then
                    local okSlay = setAutoSlay(true)
                    if not okSlay then autoAttack() end
                    lastSlayCheck = os.clock()
                end
                if os.clock() - lastAttack > 0.25 then
                    autoAttack()
                    lastAttack = os.clock()
                end
            end

            -- PRIORITY 0b: pending drop
            if enablePetSteal and pendingDropPet and pendingDropPet.Parent then
                -- Do not give up after a fixed number of attempts. Keep the same pet
                -- as the highest-priority target until it is recovered or consumed.
                pendingDropRetries = pendingDropRetries + 1
                print(string.format("[PET] ★ FORCE pickup drop #%d: %s",
                    pendingDropRetries, pendingDropPet.Name))

                local prevIgnore = dangerIgnoreUntil
                -- Ignore boss danger while actively recovering the dropped pet.
                dangerIgnoreUntil = math.huge

                local targetPet = pendingDropPet
                local part = getPart(targetPet)
                if part then
                    local targetPos = part.Position + Vector3.new(0, 2, 0)
                    local prompt = targetPet:FindFirstChildWhichIsA("ProximityPrompt", true)
                    if prompt then
                        local pp = prompt.Parent
                        if pp and pp:IsA("Attachment") then pp = pp.Parent end
                        if pp and pp:IsA("BasePart") then targetPos = pp.Position + Vector3.new(0, 2, 0) end
                    end
                    local hrp = getHRP()
                    if hrp and (hrp.Position - targetPos).Magnitude > 2 then
                        forceTweenTo(targetPos, false)
                    end
                end

                -- Re-check that this is still the queued target before pickup.
                if pendingDropPet == targetPet and targetPet.Parent then
                    local income = getPetIncome(targetPet)
                    local success = pickupOnePet(targetPet, income, true)
                    if success or not targetPet.Parent then
                        print("[PET] ★ drop pickup done")
                        if pendingDropPet == targetPet then
                            pendingDropPet = nil
                            pendingDropRetries = 0
                        end
                        dangerIgnoreUntil = prevIgnore
                    else
                        print("[PET] ★ drop pickup failed — will keep retrying this pet")
                        -- Keep danger ignored between retries so boss hits cannot
                        -- divert the recovery loop. Death/respawn is still handled.
                    end
                else
                    dangerIgnoreUntil = prevIgnore
                end
                return
            end

            -- Danger flee
            if isInDanger() then
                local now = os.clock()
                if now - lastFleeResetAt > 10 then
                    consecutiveFleeCount = 0
                    lastFleeResetAt = now
                end
                consecutiveFleeCount = consecutiveFleeCount + 1
                fleeToBase()

                if currentlyHeldPet and not isPetAttached(currentlyHeldPet) then
                    print("[DANGER] ★ held pet detached → skip wait")
                    checkHeldPetDrop()
                    return
                end
                if pendingDropPet and pendingDropPet.Parent then
                    print("[DANGER] ★ drop detected after flee → skip wait")
                    return
                end

                local startAt = now
                local stillDanger = true
                while running and (os.clock() - startAt) < DANGER_MAX_WAIT do
                    if not isInDanger() then stillDanger = false; break end
                    if not characterReady then break end
                    if not enableEggHunt and not enablePetSteal then break end
                    if currentlyHeldPet and not isPetAttached(currentlyHeldPet) then
                        checkHeldPetDrop()
                        stillDanger = false
                        break
                    end
                    if pendingDropPet and pendingDropPet.Parent then
                        stillDanger = false
                        break
                    end
                    for pet, t in pairs(visitedAt) do
                        if pet and pet.Parent and (os.clock() - t) < DROP_SCAN_WINDOW then
                            if not isPetAttached(pet) then
                                if not pendingDropPet then checkPetDrop(pet) end
                                break
                            end
                        end
                    end
                    task.wait(0.2)
                end

                if stillDanger and consecutiveFleeCount >= DANGER_FLEE_STREAK_LIMIT then
                    print(string.format("[DANGER] %d+ flees → ignore %ds",
                        consecutiveFleeCount, DANGER_IGNORE_DURATION))
                    dangerIgnoreUntil = os.clock() + DANGER_IGNORE_DURATION
                    consecutiveFleeCount = 0
                end
                return
            end

            consecutiveFleeCount = 0

            if enablePetSteal then
                local pet, income = getEligiblePet()
                if pet then pickupOnePet(pet, income, false); return end
            end

            if enableEggHunt then
                local egg = getEligibleEgg()
                if egg then huntEgg(egg); return end
            end

            task.wait(0.5)
        end)
        if not ok then
            warn("[AUTO] " .. tostring(err))
            task.wait(1)
        end
    end
end

-- ===== Character Added =====
player.CharacterAdded:Connect(function(char)
    print("[CHAR] respawn - full reset")
    characterReady = false
    stopTween()
    lastHealth = nil
    recentlyHitAt = 0
    recentlyChasedAt = 0
    dangerIgnoreUntil = 0
    consecutiveFleeCount = 0
    autoSlayEnabledByUs = false
    autoSlayButtonCache = nil
    visited = {}
    visitedAt = {}
    petAttempts = {}
    pendingDropPet = nil
    pendingDropRetries = 0
    currentlyHeldPet = nil
    interruptedPetTarget = nil
    lastPetVisualTarget = nil
    if petTargetHighlight then pcall(function() petTargetHighlight:Destroy() end) end
    if petTargetBillboard then pcall(function() petTargetBillboard:Destroy() end) end
    petTargetHighlight, petTargetBillboard = nil, nil

    local hrp = char:WaitForChild("HumanoidRootPart", 15)
    if not hrp then return end
    task.wait(0.5)
    characterReady = true
    setupCharMonitor()

    task.spawn(function()
        task.wait(0.5)
        if enableEggHunt then
            equipSword()
            setAutoSlay(true)
        end
    end)

    if running and (enableEggHunt or enablePetSteal) then
        task.wait(0.5)
        if isHoldingPet() then needsRespawnReturn = true end
    end
end)

if player.Character then
    local hrp = player.Character:FindFirstChild("HumanoidRootPart")
    if hrp then
        characterReady = true
        setupCharMonitor()
    end
end

-- ===== Diagnose =====
local function diagnose()
    print("========== DIAGNOSE v27.1 ==========")
    print("eggHunt:", enableEggHunt, "petSteal:", enablePetSteal)
    print("speed:", speed, "RETURN_SPEED_MULT:", RETURN_SPEED_MULT, "BASE_WAIT:", BASE_WAIT)
    print("selectedZone:", selectedZone)
    print("characterReady:", characterReady, "isDead:", isCharacterDead())
    print("isInDanger:", isInDanger())
    print("pendingDropPet:", pendingDropPet and pendingDropPet.Name or "nil")
    print("pendingDropRetries:", pendingDropRetries, "/", MAX_PENDING_DROP_RETRIES)
    print("currentlyHeldPet:", currentlyHeldPet and currentlyHeldPet.Name or "nil")
    local myBase = getBasePosition()
    local centralBase = getCentralBasePosition()
    print("my base:", myBase and string.format("(%.0f, %.0f, %.0f)", myBase.X, myBase.Y, myBase.Z) or "nil")
    print("central base:", centralBase and string.format("(%.0f, %.0f, %.0f)", centralBase.X, centralBase.Y, centralBase.Z) or "nil")
    print("==================================")
end

-- ===== UI =====
local uiOK = pcall(function()
    local playerGui = player:WaitForChild("PlayerGui")
    local old = playerGui:FindFirstChild("AutoEggPetUI")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "AutoEggPetUI"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 999999
    gui.Parent = playerGui

    local main = Instance.new("Frame")
    main.Size = UDim2.fromOffset(280, 490)
    main.Position = UDim2.new(0.5, -140, 0.2, 0)
    main.BackgroundColor3 = Color3.fromRGB(25, 27, 35)
    main.BorderSizePixel = 0
    main.Active = true
    main.Parent = gui
    Instance.new("UICorner", main).CornerRadius = UDim.new(0, 10)
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(70, 75, 95)
    stroke.Parent = main

    local uiScale = Instance.new("UIScale")
    uiScale.Parent = main
    local cam = workspace.CurrentCamera
    if cam then
        local vp = cam.ViewportSize
        uiScale.Scale = math.clamp(math.min(vp.X / 400, vp.Y / 800), 0.65, 1)
    end

    _G.__AutoEggUI = { gui = gui, main = main, diagnose = diagnose, equipSword = equipSword, setAutoSlay = setAutoSlay, autoAttack = autoAttack, isPetAttached = isPetAttached, clearPendingDrop = clearPendingDrop, getCentralBasePosition = getCentralBasePosition }

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -40, 0, 35)
    title.Position = UDim2.fromOffset(10, 0)
    title.BackgroundTransparency = 1
    title.Text = "AUTO EGG + PET v27.1"
    title.TextColor3 = Color3.new(1, 1, 1)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 14
    title.Parent = main

    local close = Instance.new("TextButton")
    close.Size = UDim2.fromOffset(28, 28)
    close.Position = UDim2.new(1, -32, 0, 4)
    close.Text = "X"
    close.TextColor3 = Color3.new(1, 1, 1)
    close.BackgroundColor3 = Color3.fromRGB(170, 55, 55)
    close.Font = Enum.Font.GothamBold
    close.TextSize = 13
    close.Parent = main
    Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)

    local function makeLabel(text, y)
        local l = Instance.new("TextLabel")
        l.Size = UDim2.new(1, -20, 0, 20)
        l.Position = UDim2.fromOffset(10, y)
        l.BackgroundTransparency = 1
        l.Text = text
        l.TextColor3 = Color3.fromRGB(210, 215, 230)
        l.Font = Enum.Font.Gotham
        l.TextSize = 12
        l.TextXAlignment = Enum.TextXAlignment.Left
        l.Parent = main
        return l
    end

    local function makeBox(placeholder, y, value)
        local box = Instance.new("TextBox")
        box.Size = UDim2.new(1, -20, 0, 30)
        box.Position = UDim2.fromOffset(10, y)
        box.BackgroundColor3 = Color3.fromRGB(40, 43, 55)
        box.TextColor3 = Color3.new(1, 1, 1)
        box.PlaceholderColor3 = Color3.fromRGB(150, 155, 170)
        box.PlaceholderText = placeholder
        box.Text = value or ""
        box.Font = Enum.Font.Gotham
        box.TextSize = 13
        box.ClearTextOnFocus = false
        box.Parent = main
        Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)
        return box
    end

    makeLabel("เลือกด่าน", 38)
    local zoneButton = Instance.new("TextButton")
    zoneButton.Size = UDim2.new(1, -20, 0, 30)
    zoneButton.Position = UDim2.fromOffset(10, 60)
    zoneButton.BackgroundColor3 = Color3.fromRGB(40, 43, 55)
    zoneButton.TextColor3 = Color3.new(1, 1, 1)
    zoneButton.Font = Enum.Font.Gotham
    zoneButton.TextSize = 12
    zoneButton.Text = "เลือกด่าน v"
    zoneButton.Parent = main
    Instance.new("UICorner", zoneButton).CornerRadius = UDim.new(0, 6)

    local zoneList = Instance.new("ScrollingFrame")
    zoneList.Size = UDim2.new(1, -20, 0, 110)
    zoneList.Position = UDim2.fromOffset(10, 93)
    zoneList.BackgroundColor3 = Color3.fromRGB(35, 38, 50)
    zoneList.BorderSizePixel = 0
    zoneList.ScrollBarThickness = 4
    zoneList.Visible = false
    zoneList.ZIndex = 5
    zoneList.Parent = main
    Instance.new("UICorner", zoneList).CornerRadius = UDim.new(0, 6)
    local zoneLayout = Instance.new("UIListLayout")
    zoneLayout.Padding = UDim.new(0, 2)
    zoneLayout.Parent = zoneList

    local speedBox, incomeBox

    local function refreshZones()
        for _, c in ipairs(zoneList:GetChildren()) do
            if c:IsA("TextButton") then c:Destroy() end
        end
        local zones = {}
        for _, egg in ipairs(getEggs()) do
            local z = getZone(egg)
            if z then zones[z] = true end
        end
        local names = {}
        for name in pairs(zones) do table.insert(names, name) end
        table.sort(names)
        for _, name in ipairs(names) do
            local b = Instance.new("TextButton")
            b.Size = UDim2.new(1, -5, 0, 25)
            b.BackgroundColor3 = Color3.fromRGB(55, 60, 75)
            b.TextColor3 = Color3.new(1, 1, 1)
            b.Text = name
            b.Font = Enum.Font.Gotham
            b.TextSize = 12
            b.ZIndex = 6
            b.Parent = zoneList
            b.Activated:Connect(function()
                selectedZone = name
                zoneButton.Text = name .. " v"
                zoneList.Visible = false
                if saveConfig then saveConfig() end
            end)
        end
        zoneList.CanvasSize = UDim2.fromOffset(0, #names * 27)
    end

    zoneButton.Activated:Connect(function()
        refreshZones()
        zoneList.Visible = not zoneList.Visible
    end)

    makeLabel("ความเร็ว Tween (Studs/sec)", 130)
    speedBox = makeBox("180", 152, "180")

    makeLabel("รายได้สัตว์ขั้นต่ำ / วินาที (0 = ทุกตัว)", 188)
    incomeBox = makeBox("0 = ขโมยทุกตัว", 210, "0")

    local eggToggle = Instance.new("TextButton")
    eggToggle.Size = UDim2.new(1, -20, 0, 34)
    eggToggle.Position = UDim2.fromOffset(10, 244)
    eggToggle.BackgroundColor3 = enableEggHunt and Color3.fromRGB(40, 130, 70) or Color3.fromRGB(100, 40, 40)
    eggToggle.TextColor3 = Color3.new(1, 1, 1)
    eggToggle.Font = Enum.Font.GothamBold
    eggToggle.TextSize = 13
    eggToggle.Text = enableEggHunt and "ON: Tween ไข่+ดาบ+Slay" or "OFF: Tween ไข่+ดาบ+Slay"
    eggToggle.Parent = main
    Instance.new("UICorner", eggToggle).CornerRadius = UDim.new(0, 6)

    local petToggle = Instance.new("TextButton")
    petToggle.Size = UDim2.new(1, -20, 0, 34)
    petToggle.Position = UDim2.fromOffset(10, 282)
    petToggle.BackgroundColor3 = enablePetSteal and Color3.fromRGB(40, 130, 70) or Color3.fromRGB(100, 40, 40)
    petToggle.TextColor3 = Color3.new(1, 1, 1)
    petToggle.Font = Enum.Font.GothamBold
    petToggle.TextSize = 13
    petToggle.Text = enablePetSteal and "ON: Tween ขโมยสัตว์" or "OFF: Tween ขโมยสัตว์"
    petToggle.Parent = main
    Instance.new("UICorner", petToggle).CornerRadius = UDim.new(0, 6)

    eggToggle.Activated:Connect(function()
        enableEggHunt = not enableEggHunt
        if enableEggHunt then
            eggToggle.Text = "ON: Tween ไข่+ดาบ+Slay"
            eggToggle.BackgroundColor3 = Color3.fromRGB(40, 130, 70)
            autoSlayEnabledByUs = false
            equipSword()
            setAutoSlay(true)
            if logFunc then logFunc("[EGG] ON") end
        else
            eggToggle.Text = "OFF: Tween ไข่+ดาบ+Slay"
            eggToggle.BackgroundColor3 = Color3.fromRGB(100, 40, 40)
            setAutoSlay(false)
            stopTween()
            if logFunc then logFunc("[EGG] OFF") end
            if not enablePetSteal and isHoldingPet() then
                task.spawn(function()
                    task.wait(0.15)
                    if characterReady and not isCharacterDead() then forceReturnToBase() end
                end)
            end
        end
        if saveConfig then saveConfig() end
    end)

    petToggle.Activated:Connect(function()
        enablePetSteal = not enablePetSteal
        if enablePetSteal then
            petToggle.Text = "ON: Tween ขโมยสัตว์"
            petToggle.BackgroundColor3 = Color3.fromRGB(40, 130, 70)
            if logFunc then logFunc("[PET] ON") end
        else
            petToggle.Text = "OFF: Tween ขโมยสัตว์"
            petToggle.BackgroundColor3 = Color3.fromRGB(100, 40, 40)
            stopTween()
            if logFunc then logFunc("[PET] OFF") end
            if not enableEggHunt and isHoldingPet() then
                task.spawn(function()
                    task.wait(0.15)
                    if characterReady and not isCharacterDead() then forceReturnToBase() end
                end)
            end
        end
        if saveConfig then saveConfig() end
    end)

    local status = Instance.new("TextLabel")
    status.Size = UDim2.new(1, -20, 0, 20)
    status.Position = UDim2.fromOffset(10, 322)
    status.BackgroundTransparency = 1
    status.Text = "สถานะ: รอเลือกด่าน"
    status.TextColor3 = Color3.fromRGB(255, 210, 100)
    status.Font = Enum.Font.Gotham
    status.TextSize = 12
    status.Parent = main

    local petInfo = Instance.new("TextLabel")
    petInfo.Size = UDim2.new(1, -20, 0, 18)
    petInfo.Position = UDim2.fromOffset(10, 342)
    petInfo.BackgroundTransparency = 1
    petInfo.Text = "Pets: ?"
    petInfo.TextColor3 = Color3.fromRGB(150, 200, 255)
    petInfo.Font = Enum.Font.Code
    petInfo.TextSize = 11
    petInfo.TextXAlignment = Enum.TextXAlignment.Left
    petInfo.Parent = main

    local diagBtn = Instance.new("TextButton")
    diagBtn.Size = UDim2.new(0.48, -5, 0, 28)
    diagBtn.Position = UDim2.fromOffset(10, 368)
    diagBtn.BackgroundColor3 = Color3.fromRGB(60, 100, 180)
    diagBtn.Text = "DIAGNOSE"
    diagBtn.TextColor3 = Color3.new(1, 1, 1)
    diagBtn.Font = Enum.Font.GothamBold
    diagBtn.TextSize = 12
    diagBtn.Parent = main
    Instance.new("UICorner", diagBtn).CornerRadius = UDim.new(0, 6)

    local resetBtn = Instance.new("TextButton")
    resetBtn.Size = UDim2.new(0.48, -5, 0, 28)
    resetBtn.Position = UDim2.new(0.52, 0, 0, 368)
    resetBtn.BackgroundColor3 = Color3.fromRGB(100, 60, 130)
    resetBtn.Text = "Reset Cfg"
    resetBtn.TextColor3 = Color3.new(1, 1, 1)
    resetBtn.Font = Enum.Font.Gotham
    resetBtn.TextSize = 11
    resetBtn.Parent = main
    Instance.new("UICorner", resetBtn).CornerRadius = UDim.new(0, 6)

    local logLabel = Instance.new("TextLabel")
    logLabel.Size = UDim2.new(1, -20, 0, 80)
    logLabel.Position = UDim2.fromOffset(10, 402)
    logLabel.BackgroundTransparency = 1
    logLabel.Text = ""
    logLabel.TextColor3 = Color3.fromRGB(150, 200, 150)
    logLabel.Font = Enum.Font.Code
    logLabel.TextSize = 10
    logLabel.TextXAlignment = Enum.TextXAlignment.Left
    logLabel.TextYAlignment = Enum.TextYAlignment.Top
    logLabel.TextWrapped = true
    logLabel.Parent = main

    logFunc = function(msg)
        logLabel.Text = msg .. "\n" .. logLabel.Text
        local lines = {}
        for line in logLabel.Text:gmatch("[^\n]+") do
            table.insert(lines, line)
            if #lines >= 7 then break end
        end
        logLabel.Text = table.concat(lines, "\n")
    end

    local function hasFileAPI()
        return type(writefile) == "function"
            and type(readfile) == "function"
            and type(isfile) == "function"
    end

    saveConfig = function()
        if not hasFileAPI() then return end
        local data = {
            selectedZone = selectedZone,
            speed = speed,
            speedText = speedBox and speedBox.Text or "180",
            minIncome = minIncome,
            incomeText = incomeBox and incomeBox.Text or "0",
            enableEggHunt = enableEggHunt,
            enablePetSteal = enablePetSteal,
            uiX = main.Position.X.Offset,
            uiY = main.Position.Y.Offset,
            version = 27.1,
        }
        local ok, encoded = pcall(function() return HttpService:JSONEncode(data) end)
        if ok and encoded then
            pcall(function() writefile(CONFIG_FILE, encoded) end)
        end
    end

    local function loadConfig()
        if not hasFileAPI() then return nil end
        local okE, exists = pcall(isfile, CONFIG_FILE)
        if not okE or not exists then return nil end
        local ok, content = pcall(readfile, CONFIG_FILE)
        if not ok or not content or content == "" then return nil end
        local ok2, data = pcall(function() return HttpService:JSONDecode(content) end)
        if ok2 and type(data) == "table" then return data end
        return nil
    end

    local function applyConfig(cfg)
        if type(cfg) ~= "table" then return end
        if type(cfg.selectedZone) == "string" then
            selectedZone = cfg.selectedZone
            zoneButton.Text = cfg.selectedZone .. " v"
        end
        speed = (type(cfg.speed) == "number" and cfg.speed > 0) and cfg.speed or 180
        minIncome = (type(cfg.minIncome) == "number" and cfg.minIncome >= 0) and cfg.minIncome or 0
        if type(cfg.speedText) == "string" then speedBox.Text = cfg.speedText end
        if type(cfg.incomeText) == "string" then incomeBox.Text = cfg.incomeText end
        if type(cfg.enableEggHunt) == "boolean" then
            enableEggHunt = cfg.enableEggHunt
            eggToggle.Text = enableEggHunt and "ON: Tween ไข่+ดาบ+Slay" or "OFF: Tween ไข่+ดาบ+Slay"
            eggToggle.BackgroundColor3 = enableEggHunt and Color3.fromRGB(40, 130, 70) or Color3.fromRGB(100, 40, 40)
        end
        if type(cfg.enablePetSteal) == "boolean" then
            enablePetSteal = cfg.enablePetSteal
            petToggle.Text = enablePetSteal and "ON: Tween ขโมยสัตว์" or "OFF: Tween ขโมยสัตว์"
            petToggle.BackgroundColor3 = enablePetSteal and Color3.fromRGB(40, 130, 70) or Color3.fromRGB(100, 40, 40)
        end
        local x = (type(cfg.uiX) == "number") and cfg.uiX or -140
        local y = (type(cfg.uiY) == "number") and cfg.uiY or 0
        if x < -1800 or x > 1800 then x = -140 end
        if y < -1500 or y > 1500 then y = 0 end
        main.Position = UDim2.new(0.5, x, 0.2, y)
    end

    close.Activated:Connect(function()
        running = false
        stopTween()
        if saveConfig then saveConfig() end
        gui:Destroy()
    end)

    speedBox.FocusLost:Connect(function()
        speed = tonumber(speedBox.Text) or 180
        if speed <= 0 then speed = 180 end
        if saveConfig then saveConfig() end
    end)
    incomeBox.FocusLost:Connect(function()
        minIncome = parseNumber(incomeBox.Text)
        if saveConfig then saveConfig() end
    end)

    diagBtn.Activated:Connect(function()
        logFunc("[DIAG] กำลังวินิจฉัย...")
        local ok, err = pcall(diagnose)
        if not ok then logFunc("[DIAG] ERROR: " .. tostring(err))
        else logFunc("[DIAG] เสร็จ - ดู Console") end
    end)
    resetBtn.Activated:Connect(function()
        if type(delfile) == "function" then pcall(delfile, CONFIG_FILE) end
        logFunc("[RESET] Config cleared")
    end)

    local dragging = false
    local dragStart
    local startPos
    title.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = main.Position
        end
    end)
    title.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            if dragging then dragging = false; if saveConfig then saveConfig() end end
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            main.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y
            )
        end
    end)

    refreshZones()
    local rawCfg = loadConfig()
    if rawCfg then
        applyConfig(rawCfg)
        logFunc("[LOAD] โหลดค่าที่บันทึกไว้")
    end

    task.spawn(function()
        print("[AUTO] ===== INIT v27.1 =====")
        if not player.Character then
            pcall(function() player.CharacterAdded:Wait() end)
        end
        local hrp = player.Character and player.Character:WaitForChild("HumanoidRootPart", 30)
        if hrp then characterReady = true end
        local world = workspace:WaitForChild("GameWorld", 60)
        if world then
            local grove = world:WaitForChild("GuardianGrove", 20)
            if grove then pcall(function() grove:WaitForChild("Eggs", 20) end) end
            pcall(function() world:WaitForChild("Plots", 20) end)
        end
        task.wait(3)

        if selectedZone then
            local zones = {}
            for _, egg in ipairs(getEggs()) do
                local z = getZone(egg)
                if z then zones[z] = true end
            end
            if not zones[selectedZone] then
                local first
                for z in pairs(zones) do
                    if not first or z < first then first = z end
                end
                if first then
                    selectedZone = first
                    zoneButton.Text = first .. " v"
                end
            end
        end

        task.spawn(mainLoop)
        print("[AUTO] ===== INIT DONE =====")
    end)

    task.spawn(function()
        while gui.Parent do
            task.wait(1)
            local ok, count = pcall(function() return #findAllPets() end)
            local danger, why = isInDanger()
            local holding = isHoldingPet()
            if ok then
                local s = "Pets: " .. tostring(count) .. " | min=" .. fmt(minIncome)
                if holding then s = s .. " | HOLDING" end
                if currentlyHeldPet then s = s .. " | TRACKED" end
                if pendingDropPet and pendingDropPet.Parent then
                    s = s .. " | DROP(" .. pendingDropRetries .. "/" .. MAX_PENDING_DROP_RETRIES .. ")"
                end
                if danger then s = s .. " | DANGER:" .. tostring(why) end
                petInfo.Text = s
            end
            if not selectedZone then
                status.Text = "สถานะ: รอเลือกด่าน"
            elseif not enableEggHunt and not enablePetSteal then
                if holding then
                    status.Text = "สถานะ: ปิดหมด → กลับฐาน"
                else
                    status.Text = "สถานะ: ปิดหมด (idle)"
                end
            elseif not characterReady or isCharacterDead() then
                status.Text = "สถานะ: รอเกิดใหม่"
            elseif pendingDropPet and pendingDropPet.Parent then
                status.Text = "สถานะ: ★ DROP " .. pendingDropRetries .. "/" .. MAX_PENDING_DROP_RETRIES
            elseif isInDanger() then
                status.Text = "สถานะ: หนีบอส (" .. tostring(why) .. ")"
            elseif holding then
                status.Text = "สถานะ: ทำงาน (holding)"
            else
                status.Text = "สถานะ: ทำงาน"
            end
        end
    end)

    print("[AUTO] UI created successfully")
end)

if not uiOK then warn("[AUTO] UI creation FAILED") end
print("[AUTO] === Ready v27.1 ===")