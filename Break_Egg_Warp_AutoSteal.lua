-- BREAK MAP | EGG WARP + AUTO CHARACTER STEAL
-- UI style inspired by the Slay panel; uses Break.lua map tags/modules.
-- LocalScript / executor-compatible client script. Game hierarchy may vary by live server.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- ===== Break map settings =====
local EGG_TAG = "BreakableEgg"
local CHARACTER_TAG = "CharacterPickup"
local selectedZone = "Zone13"
local minimumIncome = 0
local eggEnabled = false
local stealEnabled = false
local running = true
local savedBase = nil
local hpMode = "highest" -- highest / lowest
local eggDelay = 1.25
local stealDelay = 1.5
local lastEggTarget, lastEggHP, lastEggTime = nil, nil, 0
local eggCooldown = {}
local EGG_STUCK_TIME, EGG_COOLDOWN_TIME = 5, 5
local busyStealing = false

local EggRewards
local PickaxeToolName = "Pickaxe"
pcall(function() EggRewards = require(ReplicatedStorage.Game.Eggs.EggRewards) end)
pcall(function()
    local data = require(ReplicatedStorage.Game.Combat.PickaxeData)
    PickaxeToolName = data.ToolName or "Pickaxe"
end)

-- ===== Helpers =====
local function getCharacter()
    return player.Character or player.CharacterAdded:Wait()
end
local function getRoot()
    local char = getCharacter()
    return char:FindFirstChild("HumanoidRootPart")
end
local function getPart(obj)
    if not obj then return nil end
    if obj:IsA("BasePart") then return obj end
    if obj:IsA("Model") then
        for _, name in ipairs({"Hitbox", "Main", "Body", "Core", "Egg"}) do
            local p = obj:FindFirstChild(name, true)
            if p and p:IsA("BasePart") then return p end
        end
        return obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
    end
    return nil
end
local function teleportTo(pos)
    local root = getRoot()
    if not root then return false end
    root.CFrame = CFrame.new(pos)
    return true
end
local function readValue(model, names)
    if not model then return nil end
    for _, name in ipairs(names) do
        local v = model:GetAttribute(name)
        if v ~= nil then return v end
    end
    for _, obj in ipairs(model:GetDescendants()) do
        for _, name in ipairs(names) do
            if obj.Name == name and obj:IsA("ValueBase") then return obj.Value end
        end
    end
    return nil
end
local function parseNumber(value)
    if typeof(value) == "number" then return value end
    if typeof(value) ~= "string" then return 0 end
    local s = value:lower():gsub(",", ""):gsub("%s+", "")
    local n = tonumber(s:match("[%d%.]+"))
    if not n then return 0 end
    if s:find("t") then return n * 1e12 end
    if s:find("b") then return n * 1e9 end
    if s:find("m") then return n * 1e6 end
    if s:find("k") then return n * 1e3 end
    return n
end
local function normalizeZone(v)
    return tostring(v):lower():gsub("^zone", "")
end
local function getZoneValue(obj)
    local cur = obj
    while cur and cur ~= workspace do
        local z = cur:GetAttribute("ZoneId") or cur:GetAttribute("Zone") or cur:GetAttribute("ZoneID")
        if z ~= nil then return z end
        cur = cur.Parent
    end
    return nil
end
local function belongsToZone(obj)
    local z = getZoneValue(obj)
    if z ~= nil then return normalizeZone(z) == normalizeZone(selectedZone) end
    local cur = obj and obj.Parent
    while cur and cur ~= workspace do
        if cur.Name == selectedZone or cur.Name == selectedZone:gsub("^Zone", "") then return true end
        cur = cur.Parent
    end
    return false
end
local function getIncome(model)
    local direct = readValue(model, {
        "CashPerSecond", "IncomePerSecond", "MoneyPerSecond",
        "PlacedCashPerSecond", "CashPerSec", "Income",
    })
    if direct ~= nil then return parseNumber(direct), "Attribute" end
    if EggRewards and type(EggRewards.PlacedCashPerSecond) == "function" then
        local name = readValue(model, {"CharacterName", "CharacterId", "Name"}) or model.Name
        local size = tonumber(readValue(model, {"SizeMult", "SizeMultiplier", "Scale"})) or 1
        local mutation = readValue(model, {"Mutation", "MutationName"}) or "None"
        local weight = tonumber(readValue(model, {"WeightKg", "Weight", "EggWeight"})) or 0
        local variant = readValue(model, {"Variant", "VariantName"}) or "Normal"
        local legacy = readValue(model, {"Legacy", "IsLegacy"}) == true
        local ok, result = pcall(function()
            return EggRewards.PlacedCashPerSecond(tostring(name), size, mutation, weight, variant, legacy)
        end)
        if ok and typeof(result) == "number" then return result, "EggRewards" end
    end
    local part = getPart(model)
    if part then
        local v = part:GetAttribute("CashPerSecond") or part:GetAttribute("IncomePerSecond")
        if v ~= nil then return parseNumber(v), "Part" end
    end
    return 0, "unknown"
end
local function isAvailable(model)
    local reserved = model:GetAttribute("ReservedUserId")
    return reserved == nil or reserved == 0 or reserved == "" or tonumber(reserved) == player.UserId
end
local function isInsidePlots(obj)
    local plots = workspace:FindFirstChild("Plots")
    return plots ~= nil and obj:IsDescendantOf(plots)
end
local function findBestCharacter()
    local best, bestIncome, bestSource = nil, -1, ""
    for _, model in ipairs(CollectionService:GetTagged(CHARACTER_TAG)) do
        if model and model.Parent and not isInsidePlots(model) and isAvailable(model) then
            -- If the pickup exposes a zone, keep it within the selected zone.
            -- Some Break pickups have no zone metadata, so those remain eligible.
            local zone = getZoneValue(model)
            if zone == nil or belongsToZone(model) then
                local income, source = getIncome(model)
                if income >= minimumIncome and income > bestIncome then
                    best, bestIncome, bestSource = model, income, source
                end
            end
        end
    end
    return best, bestIncome, bestSource
end
local function equipPickaxe()
    local char = getCharacter()
    local hum = char:FindFirstChildOfClass("Humanoid")
    local backpack = player:FindFirstChildOfClass("Backpack")
    if not hum or not backpack then return false end
    local equipped = char:FindFirstChild(PickaxeToolName)
    if equipped and equipped:IsA("Tool") then return true end
    local tool = backpack:FindFirstChild(PickaxeToolName)
    if not tool then
        for _, item in ipairs(backpack:GetChildren()) do
            if item:IsA("Tool") and item.Name:lower():find("pickaxe") then tool = item break end
        end
    end
    if not tool or not tool:IsA("Tool") then return false end
    hum:EquipTool(tool)
    task.wait(0.2)
    return char:FindFirstChild(tool.Name) ~= nil
end
local function getEggHP(egg, part)
    local hp = readValue(egg, {"HP", "Hp", "Health", "CurrentHP", "CurrentHp", "CurrentHealth", "HitPoints", "HitPoint"})
    if hp == nil and part then hp = readValue(part, {"HP", "Hp", "Health", "CurrentHP", "CurrentHp", "CurrentHealth", "HitPoints"}) end
    if hp ~= nil then return parseNumber(hp) end
    local hum = egg:FindFirstChildWhichIsA("Humanoid", true)
    if hum then return hum.Health end
    return parseNumber(readValue(egg, {"MaxHP", "MaxHealth"}))
end
local function validEgg(egg)
    if not egg or not egg.Parent then return false end
    if egg:GetAttribute("Broken") or egg:GetAttribute("Hatching") or egg:GetAttribute("Despawning") then return false end
    local hum = egg:FindFirstChildWhichIsA("Humanoid", true)
    return not hum or hum.Health > 0
end
local function onEggCooldown(egg)
    local t = eggCooldown[egg]
    if not t then return false end
    if os.clock() >= t then eggCooldown[egg] = nil return false end
    return true
end
local function findBestEgg()
    if lastEggTarget and validEgg(lastEggTarget) and not onEggCooldown(lastEggTarget) then
        local part = getPart(lastEggTarget)
        if part then
            local hp = getEggHP(lastEggTarget, part)
            if lastEggHP and lastEggHP > 0 and os.clock() - lastEggTime > EGG_STUCK_TIME and hp >= lastEggHP then
                eggCooldown[lastEggTarget] = os.clock() + EGG_COOLDOWN_TIME
                lastEggTarget, lastEggHP = nil, nil
            elseif hp > 0 then
                return lastEggTarget, part, hp
            end
        else
            lastEggTarget, lastEggHP = nil, nil
        end
    end
    local root = getRoot()
    local pos = root and root.Position or Vector3.zero
    local candidates, anyPositive = {}, false
    for _, egg in ipairs(CollectionService:GetTagged(EGG_TAG)) do
        if validEgg(egg) and not onEggCooldown(egg) and belongsToZone(egg) then
            local part = getPart(egg)
            if part then
                local hp = getEggHP(egg, part)
                if hp > 0 then anyPositive = true end
                table.insert(candidates, {egg=egg, part=part, hp=hp, dist=(part.Position-pos).Magnitude})
            end
        end
    end
    local best
    for _, c in ipairs(candidates) do
        if not (anyPositive and c.hp <= 0) then
            if not best or (hpMode == "highest" and c.hp > best.hp)
                or (hpMode == "lowest" and c.hp < best.hp)
                or (c.hp == best.hp and c.dist < best.dist) then best = c end
        end
    end
    return best and best.egg, best and best.part, best and best.hp or -1
end
local function findPickupPrompt(model)
    local prompt = model:FindFirstChild("PickupPrompt", true) or model:FindFirstChild("StealPrompt", true)
    if prompt and prompt:IsA("ProximityPrompt") then return prompt end
    for _, obj in ipairs(model:GetDescendants()) do
        if obj:IsA("ProximityPrompt") then return obj end
    end
    return nil
end

-- ===== Slay-style compact UI =====
local old = playerGui:FindFirstChild("BreakAutoUI")
if old then old:Destroy() end
local gui = Instance.new("ScreenGui")
gui.Name = "BreakAutoUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999999
gui.Parent = playerGui
local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(270, 365)
main.Position = UDim2.new(0.5, -135, 0.35, 0)
main.BackgroundColor3 = Color3.fromRGB(25, 27, 35)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui
Instance.new("UICorner", main).CornerRadius = UDim.new(0, 11)
local outline = Instance.new("UIStroke", main)
outline.Color = Color3.fromRGB(75, 115, 205)
outline.Thickness = 1.4
local function makeLabel(txt, y, h)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -20, 0, h or 25)
    l.Position = UDim2.fromOffset(10, y)
    l.BackgroundTransparency = 1
    l.Text = txt
    l.TextColor3 = Color3.fromRGB(240, 243, 250)
    l.TextSize = 12
    l.Font = Enum.Font.GothamBold
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.Parent = main
    return l
end
local title = makeLabel("BREAK  |  EGG + CHARACTER", 8, 28)
local function makeButton(txt, y, h)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -20, 0, h or 34)
    b.Position = UDim2.fromOffset(10, y)
    b.BackgroundColor3 = Color3.fromRGB(57, 91, 155)
    b.Text = txt
    b.TextColor3 = Color3.new(1, 1, 1)
    b.TextSize = 12
    b.Font = Enum.Font.GothamBold
    b.AutoButtonColor = true
    b.Parent = main
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
    return b
end
local eggButton = makeButton("วาปหาไข่: ปิด", 43)
local stealButton = makeButton("ขโมยตัวละคร: ปิด", 82)
local baseButton = makeButton("บันทึกตำแหน่งฐาน", 121)
local hpButton = makeButton("โหมดไข่: HP มากสุดก่อน", 160)
local zoneLabel = makeLabel("ด่านที่เลือก", 202, 18)
local zoneBox = Instance.new("TextBox")
zoneBox.Size = UDim2.new(1, -20, 0, 31)
zoneBox.Position = UDim2.fromOffset(10, 222)
zoneBox.BackgroundColor3 = Color3.fromRGB(43, 47, 60)
zoneBox.TextColor3 = Color3.new(1, 1, 1)
zoneBox.PlaceholderText = "เช่น Zone13"
zoneBox.Text = selectedZone
zoneBox.TextSize = 12
zoneBox.Font = Enum.Font.Gotham
zoneBox.ClearTextOnFocus = false
zoneBox.Parent = main
Instance.new("UICorner", zoneBox).CornerRadius = UDim.new(0, 7)
local incomeLabel = makeLabel("รายได้ขั้นต่ำ / วินาที (เช่น 250b)", 259, 18)
local incomeBox = Instance.new("TextBox")
incomeBox.Size = UDim2.new(1, -20, 0, 31)
incomeBox.Position = UDim2.fromOffset(10, 279)
incomeBox.BackgroundColor3 = Color3.fromRGB(43, 47, 60)
incomeBox.TextColor3 = Color3.new(1, 1, 1)
incomeBox.Text = "0"
incomeBox.TextSize = 12
incomeBox.Font = Enum.Font.Gotham
incomeBox.ClearTextOnFocus = false
incomeBox.Parent = main
Instance.new("UICorner", incomeBox).CornerRadius = UDim.new(0, 7)
local status = makeLabel("สถานะ: พร้อมใช้งาน", 316, 38)
status.TextWrapped = true
status.TextColor3 = Color3.fromRGB(180, 205, 235)
local close = Instance.new("TextButton")
close.Size = UDim2.fromOffset(25, 25)
close.Position = UDim2.new(1, -32, 0, 8)
close.BackgroundColor3 = Color3.fromRGB(170, 65, 70)
close.Text = "×"
close.TextColor3 = Color3.new(1,1,1)
close.TextSize = 18
close.Font = Enum.Font.GothamBold
close.Parent = main
Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)
local minimize = Instance.new("TextButton")
minimize.Size = UDim2.fromOffset(25, 25)
minimize.Position = UDim2.new(1, -62, 0, 8)
minimize.BackgroundColor3 = Color3.fromRGB(65, 75, 100)
minimize.Text = "−"
minimize.TextColor3 = Color3.new(1,1,1)
minimize.TextSize = 18
minimize.Font = Enum.Font.GothamBold
minimize.Parent = main
Instance.new("UICorner", minimize).CornerRadius = UDim.new(0, 6)
local minimized = false
minimize.Activated:Connect(function()
    minimized = not minimized
    for _, child in ipairs(main:GetChildren()) do
        if child ~= title and child ~= close and child ~= minimize and child:IsA("GuiObject") then child.Visible = not minimized end
    end
    main.Size = minimized and UDim2.fromOffset(270, 42) or UDim2.fromOffset(270, 365)
    minimize.Text = minimized and "+" or "−"
end)

-- Drag by title; supports mouse and touch.
local dragging, dragStart, startPos = false, nil, nil
title.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging, dragStart, startPos = true, input.Position, main.Position
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local d = input.Position - dragStart
        main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset+d.X, startPos.Y.Scale, startPos.Y.Offset+d.Y)
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
end)
local function setToggle(btn, name, value)
    btn.Text = name .. (value and ": เปิด" or ": ปิด")
    btn.BackgroundColor3 = value and Color3.fromRGB(40, 145, 85) or Color3.fromRGB(57, 91, 155)
end
eggButton.Activated:Connect(function()
    eggEnabled = not eggEnabled
    setToggle(eggButton, "วาปหาไข่", eggEnabled)
end)
stealButton.Activated:Connect(function()
    stealEnabled = not stealEnabled
    setToggle(stealButton, "ขโมยตัวละคร", stealEnabled)
end)
baseButton.Activated:Connect(function()
    local root = getRoot()
    if root then savedBase = root.CFrame; status.Text = "บันทึกตำแหน่งฐานแล้ว" else status.Text = "ไม่พบตัวละครผู้เล่น" end
end)
hpButton.Activated:Connect(function()
    hpMode = hpMode == "highest" and "lowest" or "highest"
    hpButton.Text = hpMode == "highest" and "โหมดไข่: HP มากสุดก่อน" or "โหมดไข่: HP น้อยสุดก่อน"
    lastEggTarget, lastEggHP = nil, nil
end)
zoneBox.FocusLost:Connect(function()
    local z = zoneBox.Text:gsub("%s+", "")
    if z ~= "" then selectedZone = z; lastEggTarget, lastEggHP = nil, nil; status.Text = "เลือกด่าน " .. z end
end)
incomeBox.FocusLost:Connect(function()
    minimumIncome = parseNumber(incomeBox.Text)
    status.Text = "ตั้งรายได้ขั้นต่ำ " .. tostring(minimumIncome) .. "/วินาที"
end)
close.Activated:Connect(function()
    running, eggEnabled, stealEnabled = false, false, false
    gui:Destroy()
end)

-- ===== Egg warp loop =====
task.spawn(function()
    while running and gui.Parent do
        if eggEnabled then
            local egg, part, hp = findBestEgg()
            if egg and part then
                if equipPickaxe() then
                    if egg ~= lastEggTarget then lastEggTarget, lastEggHP, lastEggTime = egg, hp, os.clock()
                    else lastEggHP = hp end
                    teleportTo(part.Position + Vector3.new(0, part.Size.Y/2 + 6, 0))
                    status.Text = string.format("ไข่ %s | HP %.0f | %s", hpMode == "highest" and "↑" or "↓", hp, selectedZone)
                else
                    status.Text = "ไม่พบ Pickaxe ใน Backpack"
                end
            else
                lastEggTarget, lastEggHP = nil, nil
                status.Text = "ไม่พบไข่ใน " .. selectedZone
            end
            task.wait(eggDelay)
        else
            lastEggTarget, lastEggHP = nil, nil
            task.wait(0.25)
        end
    end
end)

-- ===== Character steal loop =====
task.spawn(function()
    while running and gui.Parent do
        if stealEnabled and not busyStealing then
            local model, income, source = findBestCharacter()
            if model then
                local part = getPart(model)
                local prompt = findPickupPrompt(model)
                if part and prompt and prompt.Enabled then
                    busyStealing = true
                    teleportTo(part.Position + Vector3.new(0, 3, 0))
                    status.Text = string.format("พบ %s | %.2f/s", model.Name, income)
                    task.wait(0.35)
                    if model.Parent and prompt.Parent and prompt.Enabled then
                        local ok = pcall(function()
                            prompt:InputHoldBegin()
                            task.wait(math.max(prompt.HoldDuration, 0.2))
                            prompt:InputHoldEnd()
                        end)
                        if ok then
                            task.wait(0.35)
                            if savedBase then
                                teleportTo(savedBase.Position)
                                status.Text = "เก็บแล้ว: " .. model.Name .. " | กลับฐาน"
                            else
                                status.Text = "เก็บแล้ว แต่ยังไม่ได้บันทึกฐาน"
                            end
                        else
                            status.Text = "กดเก็บไม่สำเร็จ: " .. model.Name
                        end
                    else
                        status.Text = "จุดเก็บไม่พร้อมใช้งาน"
                    end
                    busyStealing = false
                elseif not part then
                    status.Text = "ตัวละครเป้าหมายไม่มี BasePart"
                else
                    status.Text = "ไม่พบ ProximityPrompt ของตัวละคร"
                end
            else
                status.Text = "ไม่พบตัวที่รายได้ถึง " .. tostring(minimumIncome) .. "/s"
            end
            task.wait(stealDelay)
        else
            task.wait(0.25)
        end
    end
end)

print("[BREAK] Egg Warp + Auto Steal UI loaded")
