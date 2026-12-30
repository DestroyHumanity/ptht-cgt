-- PTHT CREATIVE GROWTOPIA (Lua API edition, editable UI)
-- Run in Developer Menu > Executor, close the developer menu, edit settings, press START.
-- Settings edited in the window last until the script stops. Use "Print settings"
-- to copy them into the block below.

local cfg = {
    SeedID = 16879, BackgroundID = 3734,
    StartCount = 0, TotalPTHT = 3000,
    PlantY = 0, PointX = 0, PointY = 0,          -- 0 = take from current position
    DelayPlant = 100, DelayHarvest = 250, DelayLongPath = 150,
    DelayUWS = 10500, DelayTake = 1000, DelayEntering = 8000,
    MaxEmpty = 50,                               -- planting is done at this many empty spots
    GrowSeconds = 0,                             -- wait without UWS, 0 = item growtime
    UseUWS = true, TakeUWS = false, UseVending = false, VendingX = 0, VendingY = 0,
    UseMRAY = true, MirrorPlant = false,
    AutoRespawn = true, AutoGhost = true, ConsumeLucky = false, Radio = false,
    AutoBuyCheats = true, AutoRemote = true, Lonely = false,
    TilePrediction = true, GhostFly = true,
    StartPhase = 1,                              -- 1 = harvest first, 2 = plant first
    Webhook = false, WebhookUrl = "",
    WebhookTitle = "Gapyz Sanctuary PTHT LOG",
    WebhookImage = "https://cdn.discordapp.com/attachments/1506922962001985538/1587717128205770812/33e93c26-5b87-4527-8ae1-3d7d53964e45.png?ex=6b35f44d&is=6b34a2cd&hm=a675d29fa1444bb75b6d6ab4680b714e9a4e02583d41bb56bfe1efc66d0c0c1b",                           -- Discord attachment link
    WebhookFooter = "Gapyz Sanctuary",
}

local defaults = {}
for k, v in pairs(cfg) do defaults[k] = v end

local MAGPLANT, UWS_ID, PLANT_VALUE, FIST = 5638, 12600, 5640, 18

local running, gen = false, 0
local phase, done, planted = "harvest", 0, false
local mags, magIndex, needRemote, takeRemote, gotRemote = {}, 1, true, false, false
local emptyHits, rebuy, waitRemoteDialog, waitBuffDialog = 0, false, false, false
local buffs = { known = false, ghost = false, lucky = false, cheat = false }
local worldName, nick, lastBuffCheck, startedAt, cycleStart = nil, "?", 0, 0, 0
local page = 1
local cycleGems, cycles, cycleTotal = 0, 0, 0
local kicked = false

---------------------------------------------------------------- helpers
-- Emoji Discord custom. Jika emojinya bergerak (GIF), ganti "<:" menjadi "<a:".
local emoji = {
    verif     = "<a:verif:1583078926794891334>",
    online    = "<a:online:1583075947504992306>",
    account   = "<:npc:1585136919354937525>",
    world     = "<a:world:1583077275052810330>",
    magplant  = "<:magplant:1569531547210481714>",
    count     = "<:ptht:1583070295659380767>",
    consume   = "<:consume:1583079268764876810>",
    songpyeon = "<:songpyeon:1583079324800786543>",
    clover    = "<:clover:1583079474227056791>",
    gems      = "<:gems:1584955605104197703>",
    uws       = "<:uws:1583079420594360340>",
    time      = "<a:stopwatch:1550146574716510218>",
}

local function say(text) LogToConsole("`9[PTHT]`` " .. tostring(text)) end

local function status(text)
    UI.Set("status", { text = text })
end

local function progress()
    local total = math.max(1, cfg.TotalPTHT)
    UI.Set("bar", { value = math.min(1, done / total), text = done .. " / " .. cfg.TotalPTHT })
end

local testRequested, testWebhook = false, nil

local function alive(g) return running and g == gen end

local function wait(ms, g)
    while ms > 0 and alive(g) do
        local step = math.min(ms, 100)
        Sleep(step)
        ms = ms - step
        if testRequested then testWebhook() end
    end
    return alive(g)
end

local function world()
    local ok, w = pcall(GetWorld)
    if ok and w and w.name ~= "" then return w end
end

local function tile(x, y)
    local ok, t = pcall(GetTile, x, y)
    if ok then return t end
end

local function me()
    local ok, p = pcall(GetLocal)
    if ok and p and p.netid ~= -1 then return p end
end

local function myTile()
    local p = me()
    if p then return math.floor(p.pos.x / 32), math.floor(p.pos.y / 32) end
end

local function count(id)
    local ok, list = pcall(GetInventory)
    if ok then
        for _, item in ipairs(list) do
            if item.id == id then return item.amount end
        end
    end
    return 0
end

local function send(text) SendPacket(2, text) end
local function respawn() send("action|respawn\n") end

local function raw(packet)
    local ok, err = pcall(SendPacketRaw, false, packet)
    if not ok then say("`4Packet error: " .. tostring(err)) end
end

local function useAt(x, y, value, state)
    raw({ type = 3, value = value, state = state, px = x, py = y, x = x * 32, y = y * 32 })
end

---------------------------------------------------------------- movement
local function jump(x, y)
    SetLocalPos(x * 32, y * 32)
    raw({ type = 0, x = x * 32, y = y * 32, px = x, py = y })
    useAt(x, y, 0, 1)
end

local function teleport(tx, ty, g)
    local x, y = myTile()
    if not x then return end
    local steps = 0
    while math.abs(tx - x) + math.abs(ty - y) > 10 and steps < 500 and alive(g) do
        local dx, dy = tx - x, ty - y
        if math.abs(dx) >= math.abs(dy) then
            x = x + math.max(-2, math.min(2, dx))
        else
            y = y + math.max(-2, math.min(2, dy))
        end
        jump(x, y)
        wait(cfg.DelayLongPath, g)
        local cx, cy = myTile()
        if not cx then return end
        x, y, steps = cx, cy, steps + 1
    end
    if alive(g) then jump(tx, ty) end
end

---------------------------------------------------------------- webhook
local function json(s)
    return (tostring(s):gsub('[%c\\"]', function(c)
        return string.format("\\u%04x", string.byte(c))
    end))
end

-- fields: list of { name, value }
local function webhook(fields, footerText, test)
    if cfg.WebhookUrl == "" or not (cfg.Webhook or test) then return end
    local list = {}
    for _, f in ipairs(fields) do
        list[#list + 1] = string.format('{"name":"%s","value":"%s","inline":false}',
            json(f[1]), json(f[2]))
    end
    local footer = cfg.WebhookFooter
    if footerText then
        footer = footer == "" and footerText or footer .. " | " .. footerText
    end
    local image = ""
    if cfg.WebhookImage ~= "" then
        image = string.format(',"image":{"url":"%s"}', json(cfg.WebhookImage))
    end
    local body = string.format(
        '{"embeds":[{"title":"%s","color":12583104,"fields":[%s],"footer":{"text":"%s"}%s}]}',
        json(emoji.verif .. " " .. cfg.WebhookTitle), table.concat(list, ","), json(footer), image)
    local ok, r = pcall(MakeRequest, cfg.WebhookUrl, "POST",
        { ["Content-Type"] = "application/json" }, body, 5000)
    if not ok then say("`4Webhook: " .. tostring(r))
    elseif r.error then say("`4Webhook failed, HTTP " .. r.status .. " " .. tostring(r.errorMessage or ""))
    else return true end
    return false
end

local function notify(message)
    webhook({ { emoji.online .. " Status", message } })
end

---------------------------------------------------------------- scanning
local function scanMagplants()
    local w = world()
    mags, magIndex = {}, 1
    if not w then return end
    for y = 0, w.height - 1 do
        for x = 0, w.width - 1 do
            local t = tile(x, y)
            if t and t.fg == MAGPLANT and t.bg == cfg.BackgroundID then
                mags[#mags + 1] = { x = x, y = y }
            end
        end
    end
    say("Magplants found: " .. #mags)
end

-- Columns of farm spots. Rows are every second tile from PlantY upward.
local function farmColumns()
    local w = world()
    local columns = {}
    if not w then return columns end
    local far = cfg.UseMRAY and 10 or 1
    local first, last, step = 0, w.width - 1, far
    if cfg.MirrorPlant then first, last, step = w.width - far, 0, -far end
    local bottom = math.min(cfg.PlantY, w.height - 2)
    for x = first, last, step do
        local column = {}
        for y = bottom % 2, bottom, 2 do
            local spot, below = tile(x, y), tile(x, y + 1)
            if spot and below and below.fg ~= 0 and (spot.fg == 0 or spot.fg == cfg.SeedID) then
                column[#column + 1] = { x = x, y = y }
            end
        end
        if #column > 0 then columns[#columns + 1] = column end
    end
    return columns
end

local function countSpots(columns, fg)
    local n = 0
    for _, column in ipairs(columns) do
        for _, s in ipairs(column) do
            local t = tile(s.x, s.y)
            if t and t.fg == fg then n = n + 1 end
        end
    end
    return n
end

---------------------------------------------------------------- remote, buffs
local function nextMag()
    magIndex = magIndex < #mags and magIndex + 1 or 1
    needRemote, takeRemote, gotRemote, emptyHits = true, false, false, 0
end

local function getRemote(g)
    local m = mags[magIndex]
    if not m then
        say("`4No magplant. Check Background ID, then press Scan.")
        running = false
        return
    end
    status(string.format("Taking remote %d/%d at %d,%d", magIndex, #mags, m.x, m.y))
    teleport(m.x, m.y, g)
    if not wait(300, g) then return end
    takeRemote, gotRemote, waitRemoteDialog = false, false, true
    useAt(m.x, m.y, 32)
    wait(800, g)
    waitRemoteDialog = false
    if takeRemote and alive(g) then
        send("action|dialog_return\ndialog_name|magplant_edit\nx|" .. m.x ..
            "|\ny|" .. m.y .. "|\nbuttonClicked|getRemote")
        wait(1200, g)
    end
    if gotRemote then
        needRemote = false
        if cfg.AutoRespawn and cfg.PointX > 0 then teleport(cfg.PointX, cfg.PointY, g) end
    else
        wait(1000, g)
    end
end

local function buyCheats()
    send("action|dialog_return\ndialog_name|buycheat\ndialog_name|cheats\nbuttonClicked|1\n")
end

local function applyCheats()
    send("action|dialog_return\ndialog_name|cheats\ncheck_gems|1\ncheck_autoremote|" ..
        (cfg.AutoRemote and 1 or 0) .. "\ncheck_lonely|" .. (cfg.Lonely and 1 or 0) .. "\n")
end

local function checkBuffs(g)
    local p = me()
    if not p then return end
    lastBuffCheck, buffs.known, waitBuffDialog = os.time(), false, true
    send("action|wrench\n|netid|" .. p.netid)
    wait(700, g)
    waitBuffDialog = false
    if not buffs.known or not alive(g) then return end
    if cfg.AutoBuyCheats and not buffs.cheat then rebuy = true end
    if cfg.AutoGhost and not buffs.ghost then
        send("action|input\n|text|/ghost")
        wait(500, g)
    end
    if cfg.ConsumeLucky and not buffs.lucky then
        local x, y = myTile()
        for _, id in ipairs({ 528, 1056 }) do
            if x and count(id) > 0 then
                useAt(x, y, id)
                wait(500, g)
            end
        end
    end
end

---------------------------------------------------------------- UWS
local function takeUWS(g)
    if cfg.UseVending then
        local x, y = cfg.VendingX, cfg.VendingY
        teleport(x, y, g)
        useAt(x, y, 32)
        wait(300, g)
        send("action|dialog_return\ndialog_name|vend_edit\nx|" .. x .. "|\ny|" .. y ..
            "|\nbuttonClicked|pullstock\n\n")
        wait(500, g)
        send("action|dialog_return\ndialog_name|vend_buyconfirm|\nx|" .. x .. "|\ny|" .. y ..
            "|\nbuyamount|250|\n")
        wait(cfg.DelayTake, g)
    else
        for _, o in ipairs(Client.GetObjects()) do
            if o.id == UWS_ID then
                respawn()
                wait(cfg.DelayEntering, g)
                if buffs.ghost then send("action|input\n|text|/ghost") end
                EditToggle("Ghost Fly", false)
                teleport(math.floor(o.pos.x / 32), math.floor(o.pos.y / 32), g)
                wait(cfg.DelayTake, g)
                EditToggle("Ghost Fly", cfg.GhostFly)
                if buffs.ghost then send("action|input\n|text|/ghost") end
                break
            end
        end
    end
    needRemote = true
end

---------------------------------------------------------------- farming
local function farmPass(columns, planting, g)
    for i, column in ipairs(columns) do
        local down = planting and i % 2 == 0
        for j = 1, #column do
            local s = column[down and j or #column - j + 1]
            if not alive(g) or needRemote or rebuy or not world() then return end
            local want = planting and 0 or cfg.SeedID
            local t = tile(s.x, s.y)
            if t and t.fg == want then
                status(string.format("%s X:%d Y:%d", planting and "Planting" or "Harvesting", s.x, s.y))
                teleport(s.x, s.y, g)
                if not wait(planting and cfg.DelayPlant or cfg.DelayHarvest, g) then return end
                t = tile(s.x, s.y)
                if t and t.fg == want then
                    raw({ state = 32, x = s.x * 32, y = s.y * 32 })
                    Sleep(10)
                    useAt(s.x, s.y, planting and PLANT_VALUE or FIST, 32)
                    Sleep(20)
                end
            end
            if emptyHits >= 200 then
                say("Magplant " .. magIndex .. " is empty, switching.")
                nextMag()
                return
            end
        end
    end
end

local stall = 0

local function duration(seconds)
    local h, m = seconds // 3600, seconds % 3600 // 60
    local text = string.format("%d minute %d second", m, seconds % 60)
    if h > 0 then text = h .. " hour " .. text end
    return text
end

local function comma(n)
    local text = string.format("%d", math.abs(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (n < 0 and "-" or "") .. text:gsub("^,", "")
end

local function sendLog(gems, profit, average, uptime, test)
    return webhook({
        { emoji.online .. " Account", emoji.account .. " " .. nick },
        { emoji.world .. " World", worldName or "-" },
        { emoji.magplant .. " Magplant", magIndex .. " / " .. #mags },
        { emoji.count .. " PTHT Count", done .. " / " .. cfg.TotalPTHT },
        { emoji.consume .. " Consumables", count(1056) .. " " .. emoji.songpyeon .. " " ..
            count(528) .. " " .. emoji.clover },
        { emoji.gems .. " Total Gems (Profit Gems/PTHT)",
            comma(gems) .. " (" .. (profit >= 0 and "+" or "") .. comma(profit) .. ")" },
        { emoji.uws .. " UWS", count(UWS_ID) .. " !" },
        { emoji.time .. " Avg. Time PTHT", duration(average) },
    }, "Uptime : " .. duration(uptime), test)
end

local function report()
    local gems = GetPlayerInfo().gems
    local profit = gems - cycleGems
    cycleGems = gems
    cycles, cycleTotal = cycles + 1, cycleTotal + os.time() - cycleStart
    sendLog(gems, profit, cycleTotal // cycles, os.time() - startedAt)
end

-- Sends a sample log now. Counters are not changed.
testWebhook = function()
    testRequested = false
    if cfg.WebhookUrl == "" then return status("Fill in Webhook URL first") end
    local w, p = world(), me()
    if not w or not p then return status("Enter a world first") end
    if not running then nick, worldName = p.name:gsub("`.", ""), w.name end
    local average = cycles > 0 and cycleTotal // cycles or 0
    local uptime = running and os.time() - startedAt or 0
    status("Sending test webhook...")
    local sent = sendLog(GetPlayerInfo().gems, 0, average, uptime, true)
    status(sent and "Test webhook sent" or "Test webhook failed, see Logs")
end

local function finishCycle(g)
    if planted then
        done, planted = done + 1, false
        progress()
        report()
    end
    phase, stall, cycleStart = "plant", 0, os.time()
    if done >= cfg.TotalPTHT then
        running = false
        status("All PTHT done: " .. done)
        notify(nick .. " completed " .. done .. " PTHT")
    end
end

local function rejoin(g)
    local w = world()
    if w and w.name:upper() == worldName:upper() then return true end
    status("Rejoining " .. worldName)
    notify(nick .. " is reconnecting to " .. worldName)
    while alive(g) do
        SendPacket(3, "action|join_request\nname|" .. worldName .. "\ninvitedWorld|0")
        wait(cfg.DelayEntering, g)
        w = world()
        if w and w.name:upper() == worldName:upper() then
            needRemote, buffs.known, lastBuffCheck = true, false, 0
            if cfg.Radio then send("action|input\n|text|/radio") end
            notify(nick .. " is back in " .. worldName)
            return false
        end
    end
    return false
end

local function step(g)
    if not rejoin(g) then return end
    if kicked then
        kicked = false
        status("Kicked for speed, pausing 5s (raise the delays)")
        wait(5000, g)
        return
    end
    if rebuy then
        rebuy = false
        buyCheats()
        wait(2000, g)
        applyCheats()
        wait(1000, g)
        return
    end
    if os.time() - lastBuffCheck >= 30 then checkBuffs(g) end
    if not alive(g) then return end
    if needRemote then return getRemote(g) end

    if phase == "plant" then
        local columns = farmColumns()
        local before = countSpots(columns, 0)
        if before > cfg.MaxEmpty then
            farmPass(columns, true, g)
            if not alive(g) or needRemote or rebuy or not world() then return end
            local after = countSpots(columns, 0)
            stall = after < before and 0 or stall + 1
            if stall >= 3 then stall, needRemote = 0, true end
            if after > cfg.MaxEmpty then return wait(500, g) end
        end
        phase, planted, stall = "grow", true, 0
    elseif phase == "grow" then
        if cfg.UseUWS then
            if count(UWS_ID) < 1 then
                status("Out of UWS")
                if cfg.TakeUWS then takeUWS(g) end
                if count(UWS_ID) < 1 then
                    say("`4No UWS. Waiting 30s.")
                    notify(nick .. " is out of UWS")
                    wait(30000, g)
                end
                return
            end
            status("Using UWS")
            send("action|dialog_return\ndialog_name|ultraworldspray")
            if cfg.AutoRespawn then respawn() end
            wait(500, g)
            if cfg.AutoBuyCheats then buyCheats() end
            if wait(cfg.DelayUWS, g) then phase = "harvest" end
        else
            local seconds = cfg.GrowSeconds
            if seconds <= 0 then seconds = GetItemInfo(cfg.SeedID).growtime end
            status("Growing for " .. seconds .. "s")
            if wait(seconds * 1000, g) then phase = "harvest" end
        end
    else
        local columns = farmColumns()
        local before = countSpots(columns, cfg.SeedID)
        if before > 0 then
            farmPass(columns, false, g)
            if not alive(g) or needRemote or rebuy or not world() then return end
            local after = countSpots(columns, cfg.SeedID)
            if after > 0 then
                stall = after < before and 0 or stall + 1
                if stall >= 3 then
                    status(after .. " trees not breaking, waiting 10s")
                    stall = 0
                    wait(10000, g)
                end
                return wait(500, g)
            end
        end
        finishCycle(g)
    end
end

local function start()
    local w, p = world(), me()
    if not w or not p then return status("Enter a world first") end
    if cfg.SeedID <= 0 then return status("Set Seed ID first") end
    local x, y = myTile()
    if cfg.PlantY <= 0 then cfg.PlantY = y end
    if cfg.PointX <= 0 and cfg.PointY <= 0 then cfg.PointX, cfg.PointY = x, y end
    worldName = w.name
    nick = p.name:gsub("`.", "")
    gen, running = gen + 1, true
    done, planted, stall, emptyHits = cfg.StartCount, false, 0, 0
    phase = cfg.StartPhase == 2 and "plant" or "harvest"
    needRemote, rebuy, lastBuffCheck = true, cfg.AutoBuyCheats, 0
    startedAt, cycleStart = os.time(), os.time()
    cycleGems, cycles, cycleTotal = GetPlayerInfo().gems, 0, 0
    EditToggle("Tile Prediction", cfg.TilePrediction)
    EditToggle("Ghost Fly", cfg.GhostFly)
    scanMagplants()
    if not cfg.AutoBuyCheats then applyCheats() end
    if cfg.Radio then send("action|input\n|text|/radio") end
    progress()
    status("Running")
end

local function stop()
    gen, running = gen + 1, false
    status("Stopped")
end

---------------------------------------------------------------- hooks
Script.On("OnVariant", "ptht", function(v)
    local event = v[0]
    local a = type(v[1]) == "string" and v[1] or ""
    local b = type(v[2]) == "string" and v[2] or ""
    if event == "OnDialogRequest" then
        if waitBuffDialog and a:find("backpack slots.", 1, true) then
            buffs.known = true
            buffs.ghost = a:find("Ghost in the shell", 1, true) ~= nil
            buffs.lucky = a:find("Lucky!", 1, true) ~= nil
            buffs.cheat = a:find("Cheater", 1, true) ~= nil
            return true
        end
        if waitRemoteDialog and a:find("magplant_edit", 1, true) then
            if not a:find("Seed", 1, true) or a:find("DISABLED", 1, true)
                or a:find("The machine is disabled.", 1, true) then
                nextMag()
            elseif a:find("ACTIVE", 1, true) then
                takeRemote = true
            end
            return true
        end
    elseif event == "OnTalkBubble" then
        if b:find("MAGPLANT 5000 is empty", 1, true) then emptyHits = emptyHits + 6
        elseif b:find("You received a MAGPLANT 5000 Remote", 1, true) then gotRemote = true end
    elseif event == "OnConsoleMessage" and running and cfg.AutoBuyCheats
        and a:find("boringness.", 1, true) then
        rebuy = true
    elseif event == "OnConsoleMessage" and running and a:find("for cheating of type:", 1, true)
        and a:find(nick, 1, true) then
        kicked = true
    end
    return false
end)

---------------------------------------------------------------- UI
local pages = {
    { "Farm", {
        { "SeedID", "Seed ID" }, { "BackgroundID", "Magplant background ID" },
        { "StartCount", "Start count" }, { "TotalPTHT", "Total PTHT" },
        { "PlantY", "Plant Y (bottom row)" }, { "MaxEmpty", "Max empty spots" },
        { "StartPhase", "Start with", "Harvest|Plant" },
        { "UseMRAY", "Use MRAY" }, { "MirrorPlant", "Mirror (second account)" },
    } },
    { "Timing", {
        { "DelayPlant", "Plant delay ms" }, { "DelayHarvest", "Harvest delay ms" },
        { "DelayLongPath", "Long path delay ms" }, { "DelayUWS", "After UWS ms" },
        { "DelayTake", "Take delay ms" }, { "DelayEntering", "Entering delay ms" },
        { "GrowSeconds", "Grow wait s (no UWS)" },
    } },
    { "UWS", {
        { "UseUWS", "Use UWS" }, { "TakeUWS", "Auto take UWS" }, { "UseVending", "Take from vending" },
        { "VendingX", "Vending X" }, { "VendingY", "Vending Y" },
    } },
    { "Other", {
        { "PointX", "Checkpoint X" }, { "PointY", "Checkpoint Y" },
        { "AutoRespawn", "Auto respawn" }, { "AutoGhost", "Auto /ghost" },
        { "ConsumeLucky", "Auto consume lucky" }, { "Radio", "Send /radio" },
        { "AutoBuyCheats", "Auto buy cheats" }, { "AutoRemote", "Cheat auto remote" },
        { "Lonely", "Cheat lonely" }, { "TilePrediction", "Tile Prediction" },
        { "GhostFly", "Ghost Fly" },
    } },
    { "Webhook", { { "Webhook", "Send webhook" }, { "WebhookUrl", "Webhook URL" },
        { "WebhookTitle", "Title" }, { "WebhookImage", "Image link" }, { "WebhookFooter", "Footer text" } } },
}

local shown = {}

local function add(kind, id, props)
    props.parent = "win"
    UI.Create(kind, id, props)
    shown[#shown + 1] = id
end

local function showPage()
    for _, id in ipairs(shown) do UI.Remove(id) end
    shown = {}
    for _, f in ipairs(pages[page][2]) do
        local key, label, items = f[1], f[2], f[3]
        if items then
            add("combo", key, { text = label, items = items, value = cfg[key] })
        elseif type(cfg[key]) == "boolean" then
            add("checkbox", key, { text = label, value = cfg[key] })
        else
            add("input", key, { text = label, value = tostring(cfg[key]) })
        end
    end
    local name = pages[page][1]
    if name == "Webhook" then
        add("button", "test", { text = "Test webhook" })
    end
    if name == "Farm" then
        add("button", "here_plant", { text = "Plant Y = my row" })
        add("button", "scan", { text = "Scan magplants" })
    elseif name == "UWS" then
        add("button", "here_vend", { text = "Vending = my position" })
    elseif name == "Other" then
        add("button", "here_point", { text = "Checkpoint = my position" })
        add("button", "fps30", { text = "30 FPS" })
        add("sameline", "sl_fps", {})
        add("button", "fps60", { text = "60 FPS" })
    end
end

UI.Window("win", { title = "PTHT Creative Growtopia", width = 420, height = 460 })
UI.Text("status", { parent = "win", text = "Stopped" })
UI.Progress("bar", { parent = "win", value = 0, text = "0 / " .. cfg.TotalPTHT })
UI.Button("start", { parent = "win", text = "START" })
UI.SameLine("sl_run", { parent = "win" })
UI.Button("stop", { parent = "win", text = "STOP" })
UI.SameLine("sl_print", { parent = "win" })
UI.Button("print", { parent = "win", text = "Print settings" })
UI.SameLine("sl_def", { parent = "win" })
UI.Button("defaults", { parent = "win", text = "Defaults" })
UI.Combo("page", { parent = "win", text = "Page", items = "Farm|Timing|UWS|Other|Webhook", value = 1 })
UI.Separator("line", { parent = "win" })
showPage()

local startRequested, scanRequested = false, false

local function setHere(keyX, keyY)
    local x, y = myTile()
    if not x then return status("Enter a world first") end
    if keyX then cfg[keyX] = x end
    cfg[keyY] = y
    showPage()
end

Script.On("OnUI", "ptht", function(id, event, value)
    if event == "close" and id == "win" then
        stop()
        UI.Clear()
        KillMe()
    elseif event == "click" then
        if id == "start" then startRequested = not running
        elseif id == "stop" then startRequested = false; stop()
        elseif id == "defaults" then
            if running then return status("Press STOP before loading defaults") end
            for k, v in pairs(defaults) do cfg[k] = v end
            showPage()
            progress()
        elseif id == "test" then testRequested = true
        elseif id == "scan" then scanRequested = true
        elseif id == "here_plant" then setHere(nil, "PlantY")
        elseif id == "here_vend" then setHere("VendingX", "VendingY")
        elseif id == "here_point" then setHere("PointX", "PointY")
        elseif id == "fps30" then SetFPSLimit(30)
        elseif id == "fps60" then SetFPSLimit(60)
        elseif id == "print" then
            for _, p in ipairs(pages) do
                for _, f in ipairs(p[2]) do
                    if f[1] ~= "WebhookUrl" then Log(f[1] .. " = " .. tostring(cfg[f[1]]) .. ",") end
                end
            end
            status("Settings printed to the Logs tab")
        end
    elseif event == "change" then
        if id == "page" then
            page = math.floor(tonumber(value) or 1)
            showPage()
            return
        end
        local old = cfg[id]
        if type(old) == "boolean" then
            cfg[id] = value == true or value == 1
            if id == "GhostFly" then EditToggle("Ghost Fly", cfg[id])
            elseif id == "TilePrediction" then EditToggle("Tile Prediction", cfg[id]) end
        elseif type(old) == "number" then
            local n = tonumber(value)
            if n and n >= 0 then cfg[id] = math.floor(n) end
        elseif type(old) == "string" then
            cfg[id] = tostring(value)
        end
    end
end)

while true do
    if startRequested then
        startRequested = false
        start()
    end
    if testRequested then testWebhook() end
    if scanRequested then
        scanRequested = false
        scanMagplants()
        status("Magplants: " .. #mags)
    end
    if running then
        local g = gen
        local ok, err = pcall(step, g)
        if not ok then
            say("`4Error: " .. tostring(err))
            Sleep(2000)
        end
    end
    Sleep(100)
end
